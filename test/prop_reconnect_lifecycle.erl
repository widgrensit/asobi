-module(prop_reconnect_lifecycle).
-include_lib("eunit/include/eunit.hrl").
-undef(LET).
-include_lib("proper/include/proper.hrl").
-include_lib("proctor/include/wait.hrl").

%% PropEr: random sequences of join / disconnect / reconnect against a
%% world configured with `player_ttl_ms`. Invariants:
%%
%%   - A reconnect within the grace window leaves the player visible
%%     (player_count stays at the model's joined count).
%%   - A reconnect after a successful disconnect+reconnect cycle is
%%     idempotent (no double-bump of player_count).
%%   - leave/2 always settles to player_count == |joined|.
%%
%% Catches regressions in the DOWN handler / asobi_reconnect:disconnect
%% bookkeeping and in `running({call, _}, {reconnect, _}, _)` paths.

-define(MAX_PLAYERS, 5).
-define(TTL_MS, 60_000).
-define(NUMTESTS, list_to_integer(os:getenv("PROPER_NUMTESTS", "25"))).
-define(BASE_CONFIG, #{
    game_module => asobi_test_world_game,
    grid_size => 2,
    zone_size => 100,
    tick_rate => 50,
    max_players => ?MAX_PLAYERS,
    view_radius => 1,
    %% Long grace so disconnects don't lapse during the property iteration.
    player_ttl_ms => ?TTL_MS,
    empty_grace_ms => 600000,
    persistent => true
}).

reconnect_lifecycle_test_() ->
    %% Two timeouts, because there are two ways this cancels a group with
    %% zero failures and nothing named. The outer one covers setup/0 and
    %% cleanup/1, which otherwise run under eunit's 5s default; the inner one
    %% is the property's own, and its floor is 300s rather than 60s because 60
    %% is a performance budget, not a hang detector (asobi#376).
    %%
    %% The outer MUST outlast the inner. It covers the whole fixture, tests
    %% included, so a shorter outer silently pre-empts the inner and cancels
    %% the group - which is exactly what #374 did, moving the failure from one
    %% property module to the next.
    {timeout, 900,
        {setup, fun setup/0, fun cleanup/1, fun(Ctx) ->
            [
                {timeout, max(300, ?NUMTESTS div 2),
                    ?_assert(
                        proper:quickcheck(prop_reconnect_lifecycle(Ctx), [
                            {numtests, ?NUMTESTS}, {to_file, user}
                        ])
                    )}
            ]
        end}}.

setup() ->
    {ok, _} = application:ensure_all_started(telemetry),
    case whereis(nova_scope) of
        undefined -> pg:start(nova_scope);
        _ -> ok
    end,
    case ets:info(asobi_player_worlds) of
        undefined ->
            ets:new(asobi_player_worlds, [named_table, public, set, {read_concurrency, true}]);
        _ ->
            ets:delete_all_objects(asobi_player_worlds)
    end,
    %% `no_link` mocks outlive the process that created them, so one left
    %% behind by an earlier module makes this asobi_mock:new/2 raise
    %% `already_started` - a fixture that fails in milliseconds, which eunit
    %% reports as a cancelled group with nothing named. Clear first.
    unload_stale([asobi_repo, asobi_presence]),
    asobi_mock:new(asobi_repo, [no_link]),
    asobi_mock:expect(asobi_repo, insert, fun(_CS) -> {ok, #{}} end),
    asobi_mock:expect(asobi_repo, insert, fun(_CS, _Opts) -> {ok, #{}} end),
    asobi_mock:new(asobi_presence, [non_strict, no_link]),
    asobi_mock:expect(asobi_presence, send, fun(_, _) -> ok end),
    start_world().

cleanup(#{instance_pid := InstancePid}) ->
    catch exit(InstancePid, shutdown),
    ?wait_until(not is_process_alive(InstancePid)),
    catch asobi_mock:unload(asobi_presence),
    catch asobi_mock:unload(asobi_repo),
    ok.

%% --- Property ---

prop_reconnect_lifecycle(Ctx) ->
    ?FORALL(
        Cmds,
        proper_types:list(command()),
        run_iteration(Ctx, narrow_list(Cmds))
    ).

command() ->
    proper_types:oneof([
        {join, player_id()},
        {disconnect, player_id()},
        {reconnect, player_id()},
        {leave, player_id()}
    ]).

player_id() ->
    proper_types:elements([~"r1", ~"r2", ~"r3", ~"r4", ~"r5"]).

%% --- Runner ---

-spec run_iteration(map(), [term()]) -> boolean().
run_iteration(Ctx, Cmds) ->
    cleanup_world(Ctx),
    Final = lists:foldl(fun(C, S) -> step(C, Ctx, S) end, init_state(), Cmds),
    try
        _ = sys:get_state(maps:get(world_pid, Ctx)),
        check(Ctx, Final)
    after
        %% The player ids are drawn from a fixed set of five, so a session left
        %% alive here is still registered when the NEXT iteration joins the
        %% same id - and `find_player_pid/1` takes the head of the group, so
        %% the world would monitor a session this test no longer controls.
        %% Nothing in `check/2` would notice: it compares player_count against
        %% the model, and a disconnected player stays joined during grace.
        release_sessions(Final)
    end.

%% `lists:foldl/3` erases the accumulator, so the model comes back `term()`.
-spec release_sessions(term()) -> ok.
release_sessions(#{sessions := Sessions}) when is_map(Sessions) ->
    maps:foreach(fun release_one/2, Sessions).

-spec release_one(term(), term()) -> ok.
release_one(PlayerId, Pid) when is_binary(PlayerId), is_pid(Pid) ->
    asobi_test_helpers:release_session(PlayerId, Pid);
release_one(_PlayerId, _Pid) ->
    ok.

init_state() ->
    %% joined = players currently expected to be in the world (whether
    %% disconnected within grace or actively connected).
    %% sessions = pid registered for that player.
    #{joined => sets:new(), sessions => #{}}.

step({join, P}, #{world_pid := Pid}, #{joined := J, sessions := Ss} = S) ->
    case sets:is_element(P, J) orelse sets:size(J) >= ?MAX_PLAYERS of
        true ->
            S;
        false ->
            SessionPid = asobi_test_helpers:fake_session(P),
            case asobi_world_server:join(Pid, P) of
                ok ->
                    S#{
                        joined => sets:add_element(P, J),
                        sessions => Ss#{P => SessionPid}
                    };
                {error, _} ->
                    catch exit(SessionPid, kill),
                    S
            end
    end;
step({disconnect, P}, #{world_pid := Pid}, #{joined := J, sessions := Ss} = S) ->
    case {sets:is_element(P, J), maps:get(P, Ss, undefined)} of
        {true, SessionPid} when is_pid(SessionPid) ->
            exit(SessionPid, kill),
            ok = session_gone(Pid, P, SessionPid),
            S#{sessions => maps:remove(P, Ss)};
        _ ->
            S
    end;
step({reconnect, P}, #{world_pid := Pid}, #{joined := J, sessions := Ss} = S) ->
    case sets:is_element(P, J) andalso not maps:is_key(P, Ss) of
        true ->
            SessionPid = asobi_test_helpers:fake_session(P),
            case asobi_world_server:reconnect(Pid, P) of
                ok ->
                    S#{sessions => Ss#{P => SessionPid}};
                {error, _} ->
                    catch exit(SessionPid, kill),
                    S
            end;
        false ->
            S
    end;
step({leave, P}, #{world_pid := Pid}, #{joined := J, sessions := Ss} = S) ->
    case sets:is_element(P, J) of
        true ->
            asobi_world_server:leave(Pid, P),
            case maps:get(P, Ss, undefined) of
                SessionPid when is_pid(SessionPid) ->
                    exit(SessionPid, kill),
                    ok = session_gone(Pid, P, SessionPid);
                _ ->
                    _ = sys:get_state(Pid),
                    ok
            end,
            S#{joined => sets:del_element(P, J), sessions => maps:remove(P, Ss)};
        false ->
            S
    end.

check(#{world_pid := Pid}, #{joined := J}) ->
    Info = asobi_world_server:get_info(Pid),
    Got = maps:get(player_count, Info, -1),
    Want = sets:size(J),
    case Got =:= Want of
        true ->
            true;
        false ->
            io:format(
                user,
                "~nplayer_count mismatch: got=~p want=~p (joined=~p, info=~p)~n",
                [Got, Want, sets:to_list(J), Info]
            ),
            false
    end.

%% --- Fixture ---

cleanup_world(#{world_pid := Pid}) ->
    Info = asobi_world_server:get_info(Pid),
    [asobi_world_server:leave(Pid, P) || P <- maps:get(players, Info, [])],
    _ = sys:get_state(Pid),
    ok.

%% A killed session is gone once pg has dropped it and the world has handled
%% its DOWN: the monitor leaves the world's list when the DOWN is queued, and
%% the sys call behind it returns once the DOWN has been handled.
session_gone(WorldPid, PlayerId, SessionPid) ->
    ?wait_until(not lists:member(SessionPid, pg:get_members(nova_scope, {player, PlayerId}))),
    ?wait_until(not lists:member({process, SessionPid}, monitors(WorldPid))),
    _ = sys:get_state(WorldPid),
    ok.

monitors(Pid) ->
    {monitors, Monitors} = process_info(Pid, monitors),
    Monitors.

start_world() ->
    {ok, InstancePid} = asobi_world_instance:start_link(?BASE_CONFIG),
    unlink(InstancePid),
    ServerPid = asobi_world_instance:get_child(InstancePid, asobi_world_server),
    ?wait_until(status(ServerPid) =:= running),
    #{instance_pid => InstancePid, world_pid => ServerPid}.

status(Pid) ->
    maps:get(status, asobi_world_server:get_info(Pid)).

-spec narrow_list(term()) -> [term()].
narrow_list(L) when is_list(L) -> L.

unload_stale(Modules) ->
    [
        try
            asobi_mock:unload(M)
        catch
            _:_ -> ok
        end
     || M <- Modules
    ],
    ok.
