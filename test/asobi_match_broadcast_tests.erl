-module(asobi_match_broadcast_tests).
-include_lib("eunit/include/eunit.hrl").
-include_lib("proctor/include/wait.hrl").

%% Verifies the broadcast_state/1 dispatch in asobi_match_server: when the
%% game module exports get_state/1, the match server encodes once and sends
%% the same pre-encoded binary to every player. When only get_state/2 is
%% exported, the legacy per-player path runs.

-define(SENT_TAB, asobi_match_broadcast_tests_sent).

setup() ->
    case ets:whereis(asobi_match_state) of
        undefined -> ets:new(asobi_match_state, [named_table, public, set]);
        _ -> ok
    end,
    case ets:whereis(?SENT_TAB) of
        undefined -> ets:new(?SENT_TAB, [named_table, public, duplicate_bag]);
        _ -> ets:delete_all_objects(?SENT_TAB)
    end,
    case whereis(nova_scope) of
        undefined -> pg:start_link(nova_scope);
        _ -> ok
    end,
    asobi_mock:new(asobi_repo, [no_link]),
    asobi_mock:expect(asobi_repo, insert, fun(_CS) -> {ok, #{}} end),
    asobi_mock:expect(asobi_repo, insert, fun(_CS, _Opts) -> {ok, #{}} end),
    asobi_mock:new(asobi_presence, [non_strict, no_link]),
    asobi_mock:expect(asobi_presence, send, fun(PlayerId, Msg) ->
        ets:insert(?SENT_TAB, {PlayerId, Msg}),
        ok
    end),
    asobi_mock:expect(asobi_presence, send_match_state, fun(PlayerId, SharedState, PreEncoded) ->
        ets:insert(?SENT_TAB, {PlayerId, {match_state_shared, SharedState, PreEncoded}}),
        ok
    end),
    ok.

cleanup(_) ->
    asobi_mock:unload(asobi_presence),
    asobi_mock:unload(asobi_repo),
    ok.

broadcast_test_() ->
    {setup, fun setup/0, fun cleanup/1, [
        {"per-player path delivers match_state per player", fun per_player_path/0},
        {"shared path hands presence one term and one binary per tick", fun shared_path/0},
        {"#304: oversized game.broadcast payload is not fanned out to players",
            fun oversized_broadcast_rejected/0},
        {"#304: normal-size game.broadcast payload is still delivered",
            fun normal_broadcast_delivered/0}
    ]}.

per_player_path() ->
    ets:delete_all_objects(?SENT_TAB),
    Pid = start_match(asobi_test_game),
    ok = asobi_match_server:join(Pid, ~"p1"),
    ok = asobi_match_server:join(Pid, ~"p2"),
    ?wait_until([X || X = {_, {match_state, _}} <- ets:tab2list(?SENT_TAB)] =/= []),
    Sent = ets:tab2list(?SENT_TAB),
    PerPlayer = [X || X = {_, {match_state, _}} <- Sent],
    Raw = [X || X = {_, {match_state_raw, _}} <- Sent],
    ?assert(length(PerPlayer) >= 1),
    ?assertEqual([], Raw),
    stop(Pid).

shared_path() ->
    ets:delete_all_objects(?SENT_TAB),
    Pid = start_match(asobi_test_game_shared),
    ok = asobi_match_server:join(Pid, ~"p1"),
    ok = asobi_match_server:join(Pid, ~"p2"),
    ?wait_until(
        length([B || {_, {match_state_shared, _, B}} <- ets:tab2list(?SENT_TAB), is_binary(B)]) >= 2
    ),
    Sent = ets:tab2list(?SENT_TAB),
    PerPlayer = [X || X = {_, {match_state, _}} <- Sent],
    Shared = [{P, S, B} || {P, {match_state_shared, S, B}} <- Sent, is_binary(B)],
    ?assertEqual([], PerPlayer),
    ?assert(length(Shared) >= 2),
    %% In any single tick the binary is identical for every player - the
    %% encode-once win - and the term beside it is the payload that binary
    %% carries, which is what a bot reads instead of decoding.
    LastByPlayer = #{P => {S, B} || {P, S, B} <- Shared},
    case maps:values(LastByPlayer) of
        [{S1, B1}, {_S2, B2} | _] ->
            ?assertEqual(B1, B2),
            Decoded = json:decode(B1),
            ?assertMatch(#{~"type" := ~"match.state", ~"payload" := _}, Decoded),
            ?assertMatch(#{~"world" := _, ~"tick" := _}, S1),
            #{~"payload" := #{~"tick" := Tick}} = Decoded,
            ?assertEqual(maps:get(~"tick", S1), Tick);
        _ ->
            ?assert(false)
    end,
    stop(Pid).

%% #304: ?WS_MAX_PAYLOAD_BYTES caps inbound frames but nothing capped what
%% game.broadcast fanned out to every player in the match - a large payload
%% multiplied egress bandwidth and per-socket buffer memory by player count.
%% broadcast_match_event/3 must reject an oversized payload instead of
%% fanning it out.
oversized_broadcast_rejected() ->
    ets:delete_all_objects(?SENT_TAB),
    Pid = start_match(asobi_test_game),
    ok = asobi_match_server:join(Pid, ~"p1"),
    ets:delete_all_objects(?SENT_TAB),
    HugePayload = #{data => binary:copy(~"a", 70000)},
    asobi_match_server:broadcast_event(Pid, ~"huge", HugePayload),
    _ = sys:get_state(Pid),
    Sent = ets:tab2list(?SENT_TAB),
    MatchEvents = [X || X = {_, {match_event, ~"huge", _}} <- Sent],
    ?assertEqual([], MatchEvents),
    stop(Pid).

normal_broadcast_delivered() ->
    ets:delete_all_objects(?SENT_TAB),
    Pid = start_match(asobi_test_game),
    ok = asobi_match_server:join(Pid, ~"p1"),
    ets:delete_all_objects(?SENT_TAB),
    asobi_match_server:broadcast_event(Pid, ~"small", #{msg => ~"hi"}),
    _ = sys:get_state(Pid),
    Sent = ets:tab2list(?SENT_TAB),
    MatchEvents = [X || X = {_, {match_event, ~"small", _}} <- Sent],
    ?assert(length(MatchEvents) >= 1),
    stop(Pid).

%% --- Helpers ---

start_match(GameModule) ->
    Config = #{
        game_module => GameModule,
        min_players => 2,
        max_players => 4,
        tick_rate => 30
    },
    %% Unlinked: see the note in asobi_match_server_tests (asobi#376).
    {ok, Pid} = asobi_match_server:start_link(Config),
    unlink(Pid),
    Pid.

stop(Pid) ->
    case is_process_alive(Pid) of
        true ->
            unlink(Pid),
            Ref = monitor(process, Pid),
            exit(Pid, shutdown),
            receive
                {'DOWN', Ref, process, Pid, _} -> ok
            after 5000 -> ok
            end;
        false ->
            ok
    end.
