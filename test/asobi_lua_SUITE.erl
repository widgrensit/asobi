-module(asobi_lua_SUITE).
-include_lib("common_test/include/ct.hrl").
-include_lib("stdlib/include/assert.hrl").
-include_lib("proctor/include/wait.hrl").

-export([
    all/0,
    groups/0,
    init_per_suite/1,
    end_per_suite/1,
    init_per_testcase/2,
    end_per_testcase/2
]).

-export([
    lua_match_lifecycle/1,
    lua_match_with_input/1,
    lua_match_finishes/1,
    lua_bot_joins_and_plays/1,
    lua_bot_with_script/1,
    lua_bot_default_ai/1,
    lua_match_server_integration/1,
    lua_match_server_finished/1
]).

all() ->
    [{group, lua_match}, {group, lua_bot}, {group, lua_integration}].

groups() ->
    [
        {lua_match, [sequence], [
            lua_match_lifecycle,
            lua_match_with_input,
            lua_match_finishes
        ]},
        {lua_bot, [sequence], [
            lua_bot_default_ai,
            lua_bot_with_script,
            lua_bot_joins_and_plays
        ]},
        {lua_integration, [sequence], [
            lua_match_server_integration,
            lua_match_server_finished
        ]}
    ].

init_per_suite(Config) ->
    case ets:whereis(asobi_match_state) of
        undefined -> ets:new(asobi_match_state, [named_table, public, set]);
        _ -> ok
    end,
    case whereis(nova_scope) of
        undefined ->
            {ok, Pg} = pg:start_link(nova_scope),
            unlink(Pg);
        _ ->
            ok
    end,
    {ok, LibDir} = safe_lib_dir(),
    FixtureDir = filename:absname(
        filename:join([LibDir, "test", "fixtures", "lua"])
    ),
    [{fixture_dir, FixtureDir} | Config].

end_per_suite(_Config) ->
    ok.

init_per_testcase(_TC, Config) ->
    asobi_mock:new(asobi_repo, [no_link]),
    asobi_mock:expect(asobi_repo, insert, fun(_CS) -> {ok, #{}} end),
    asobi_mock:expect(asobi_repo, insert, fun(_CS, _Opts) -> {ok, #{}} end),
    %% asobi#329 wrapped the match-result write in a transaction so the record
    %% and the stats bump land together. The mock is strict, so every repo
    %% function the finish path reaches has to be stubbed or it is `undef` -
    %% which kills the match server mid-finish and surfaces here only as
    %% `match_did_not_finish`. This suite runs without a repo pool, so run the
    %% fun inline rather than reaching for a database that is not there.
    asobi_mock:expect(asobi_repo, transaction, fun(Fun) -> {ok, Fun()} end),
    %% Stats persistence has its own tests; this suite is the Lua match
    %% lifecycle and should not need to know how a stats row is written.
    asobi_mock:new(asobi_player_stats, [no_link]),
    asobi_mock:expect(asobi_player_stats, record_match, fun(_Participants, _Result) -> ok end),
    asobi_mock:new(asobi_presence, [non_strict, no_link]),
    asobi_mock:expect(asobi_presence, send, fun(_PlayerId, _Msg) -> ok end),
    %% Bots now register themselves as delivery targets. The mock replaces the
    %% whole module, so anything asobi_bot reaches for and this suite has not
    %% stubbed is `undef` and kills the bot at init - surfacing here as a bot
    %% that never joined rather than as a missing stub.
    asobi_mock:expect(asobi_presence, track_bot, fun(_BotId, _Pid) -> ok end),
    asobi_mock:expect(asobi_presence, untrack_bot, fun(_BotId, _Pid) -> ok end),
    Config.

end_per_testcase(_TC, _Config) ->
    asobi_mock:unload(asobi_presence),
    asobi_mock:unload(asobi_player_stats),
    asobi_mock:unload(asobi_repo),
    ok.

%% --- Helpers ---

safe_lib_dir() ->
    case code:lib_dir(asobi) of
        {error, bad_name} -> error(asobi_not_loaded);
        Dir -> {ok, Dir}
    end.

fixture(Config, Name) ->
    filename:join(?config(fixture_dir, Config), Name).

start_lua_match(Config) ->
    start_lua_match(Config, "test_match.lua", #{}).

start_lua_match(Config, Script, Extra) ->
    ScriptPath = fixture(Config, Script),
    MatchConfig = maps:merge(
        #{
            game_module => asobi_lua_match,
            game_config => #{lua_script => ScriptPath},
            min_players => 2,
            max_players => 4,
            tick_rate => 50,
            mode => ~"test"
        },
        Extra
    ),
    %% Unlinked: a match left in `waiting` stops with {shutdown, timeout}
    %% after ?WAITING_TIMEOUT, and a still-linked one takes the test process
    %% with it long after the case that started it (asobi#376).
    {ok, Pid} = asobi_match_server:start_link(MatchConfig),
    unlink(Pid),
    Pid.

running(Pid) ->
    ?wait_until(maps:get(status, asobi_match_server:get_info(Pid)) =:= running).

inputs_applied(Pid) ->
    ?wait_match({running, #{input_queue := []}}, sys:get_state(Pid)).

has_player(Pid, PlayerId) ->
    ?wait_until(lists:member(PlayerId, maps:get(players, asobi_match_server:get_info(Pid)))).

dead(Pid) ->
    ?wait_until(not is_process_alive(Pid)).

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

%% --- lua_match group ---

lua_match_lifecycle(Config) ->
    Pid = start_lua_match(Config),
    Info1 = asobi_match_server:get_info(Pid),
    ?assertEqual(waiting, maps:get(status, Info1)),

    ok = asobi_match_server:join(Pid, ~"p1"),
    ok = asobi_match_server:join(Pid, ~"p2"),
    running(Pid),

    Info2 = asobi_match_server:get_info(Pid),
    ?assertEqual(running, maps:get(status, Info2)),
    ?assertEqual(2, maps:get(player_count, Info2)),

    asobi_match_server:leave(Pid, ~"p1"),
    ?wait_until(maps:get(player_count, asobi_match_server:get_info(Pid)) =:= 1),
    Info3 = asobi_match_server:get_info(Pid),
    ?assertEqual(1, maps:get(player_count, Info3)),

    stop(Pid).

lua_match_with_input(Config) ->
    Pid = start_lua_match(Config),
    ok = asobi_match_server:join(Pid, ~"p1"),
    ok = asobi_match_server:join(Pid, ~"p2"),
    running(Pid),

    asobi_match_server:handle_input(Pid, ~"p1", #{
        ~"right" => true, ~"left" => false, ~"up" => false, ~"down" => false
    }),
    inputs_applied(Pid),

    asobi_match_server:handle_input(Pid, ~"p1", #{
        ~"shoot" => true, ~"aim_x" => 200.0, ~"aim_y" => 150.0
    }),
    inputs_applied(Pid),

    Info = asobi_match_server:get_info(Pid),
    ?assertEqual(running, maps:get(status, Info)),

    stop(Pid).

lua_match_finishes(Config) ->
    Pid = start_lua_match(Config, "finish_immediately.lua", #{}),
    unlink(Pid),
    Ref = monitor(process, Pid),

    ok = asobi_match_server:join(Pid, ~"p1"),
    ok = asobi_match_server:join(Pid, ~"p2"),

    receive
        {'DOWN', Ref, process, Pid, normal} -> ok
    after 10000 ->
        stop(Pid),
        ct:fail(match_did_not_finish)
    end.

%% --- lua_bot group ---

lua_bot_default_ai(Config) ->
    Pid = start_lua_match(Config),
    ok = asobi_match_server:join(Pid, ~"p1"),

    {ok, BotPid} = asobi_bot:start_link(Pid, ~"bot_Test", undefined),
    unlink(BotPid),
    has_player(Pid, ~"bot_Test"),

    Info = asobi_match_server:get_info(Pid),
    ?assert(lists:member(~"bot_Test", maps:get(players, Info))),
    ?assertEqual(running, maps:get(status, Info)),

    exit(BotPid, shutdown),
    dead(BotPid),
    stop(Pid).

lua_bot_with_script(Config) ->
    Pid = start_lua_match(Config),
    ok = asobi_match_server:join(Pid, ~"p1"),

    BotScript = fixture(Config, "bots/chaser.lua"),
    {ok, BotPid} = asobi_bot:start_link(Pid, ~"bot_Chaser", BotScript),
    unlink(BotPid),
    has_player(Pid, ~"bot_Chaser"),

    Info = asobi_match_server:get_info(Pid),
    ?assert(lists:member(~"bot_Chaser", maps:get(players, Info))),
    ?assertEqual(running, maps:get(status, Info)),

    exit(BotPid, shutdown),
    dead(BotPid),
    stop(Pid).

lua_bot_joins_and_plays(Config) ->
    Pid = start_lua_match(Config),
    ok = asobi_match_server:join(Pid, ~"p1"),

    {ok, BotPid} = asobi_bot:start_link(Pid, ~"bot_Active", undefined),
    unlink(BotPid),
    running(Pid),

    ?assert(is_process_alive(BotPid)),
    Info = asobi_match_server:get_info(Pid),
    ?assertEqual(running, maps:get(status, Info)),
    ?assertEqual(2, maps:get(player_count, Info)),

    exit(BotPid, shutdown),
    dead(BotPid),
    stop(Pid).

%% --- lua_integration group ---

lua_match_server_integration(Config) ->
    Pid = start_lua_match(Config),

    ok = asobi_match_server:join(Pid, ~"p1"),
    ok = asobi_match_server:join(Pid, ~"p2"),
    running(Pid),

    Send = fun(I) when is_integer(I) ->
        asobi_match_server:handle_input(Pid, ~"p1", #{
            ~"right" => I rem 2 =:= 0,
            ~"left" => I rem 2 =:= 1,
            ~"up" => false,
            ~"down" => false,
            ~"shoot" => true,
            ~"aim_x" => float(I * 10),
            ~"aim_y" => 100.0
        }),
        inputs_applied(Pid)
    end,
    lists:foreach(Send, lists:seq(1, 10)),

    Info = asobi_match_server:get_info(Pid),
    ?assertEqual(running, maps:get(status, Info)),

    asobi_match_server:handle_input(Pid, ~"p1", #{
        ~"type" => ~"boon_pick", ~"boon_id" => ~"hp_boost"
    }),
    inputs_applied(Pid),

    stop(Pid).

lua_match_server_finished(Config) ->
    Pid = start_lua_match(Config, "finish_immediately.lua", #{}),
    unlink(Pid),
    Ref = monitor(process, Pid),

    ok = asobi_match_server:join(Pid, ~"p1"),
    ok = asobi_match_server:join(Pid, ~"p2"),

    receive
        {'DOWN', Ref, process, Pid, normal} ->
            ?assert(asobi_mock:called(asobi_presence, send, [~"p1", '_'])),
            ?assert(asobi_mock:called(asobi_presence, send, [~"p2", '_']))
    after 10000 ->
        stop(Pid),
        ct:fail(match_did_not_finish)
    end.
