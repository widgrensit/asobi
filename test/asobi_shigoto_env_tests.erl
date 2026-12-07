-module(asobi_shigoto_env_tests).

-include_lib("eunit/include/eunit.hrl").

shipped_configs_test_() ->
    [
        {File, fun() ->
            ?assertEqual(ok, with_env(shigoto_env(File), fun shigoto_config:check/0))
        end}
     || File <- ["config/dev_sys.config.src", "config/prod_sys.config.src"]
    ].

behaviour_test() ->
    ?assertEqual(
        [asobi_fixture_quests_job],
        asobi_extension_reserved:workers([
            asobi_fixture_quests_job,
            asobi_fixture_perform_only,
            asobi_fixture_worker,
            no_such_module
        ])
    ).

core_workers_test() ->
    ?assertEqual([asobi_broadcast_worker], asobi_extension_reserved:core_workers()).

workers_test() ->
    installed(fun() ->
        ?assertEqual(
            [asobi_broadcast_worker, asobi_fixture_quests_job], asobi_shigoto_env:workers()
        )
    end).

extend_test() ->
    Env = [
        {workers, [asobi_broadcast_worker, host_worker]},
        {queues, [{~"default", 1}]},
        {fanout_queues, [{~"broadcast", 1, #{}}]}
    ],
    ok = logger:add_handler(asobi_fixture_log, asobi_fixture_log_handler, #{
        level => all, config => #{pid => self()}
    }),
    try
        Workers = installed(fun() ->
            with_env(Env, fun() ->
                ok = asobi_shigoto_env:apply(),
                shigoto_config:workers()
            end)
        end),
        ?assertEqual([asobi_broadcast_worker, asobi_fixture_quests_job, host_worker], Workers),
        ?assertMatch(
            [#{queue := ~"quests", worker := asobi_fixture_quests_job}],
            logged(~"shigoto_queue_not_configured")
        )
    after
        _ = logger:remove_handler(asobi_fixture_log)
    end.

keep_configured_test() ->
    Configured = [host_worker, asobi_fixture_quests_job, asobi_broadcast_worker],
    Env = [{workers, Configured}, {queues, []}],
    ?assertEqual(
        Configured,
        installed(fun() ->
            with_env(Env, fun() ->
                ok = asobi_shigoto_env:apply(),
                shigoto_config:workers()
            end)
        end)
    ).

installed(Run) ->
    asobi_extensions:reset(),
    ok = asobi_fixture_app:install(
        asobi_fixture_minimal,
        [asobi_fixture_minimal_extension, asobi_fixture_quests_job, asobi_fixture_perform_only],
        []
    ),
    try
        Run()
    after
        asobi_fixture_app:uninstall(asobi_fixture_minimal),
        asobi_extensions:reset()
    end.

logged(Msg) ->
    receive
        {log_event, #{msg := {report, #{msg := Msg} = Report}}} -> [Report | logged(Msg)];
        {log_event, _Other} -> logged(Msg)
    after 100 -> []
    end.

with_env(Env, Run) ->
    _ = application:load(shigoto),
    Saved = application:get_all_env(shigoto),
    [application:unset_env(shigoto, Key) || {Key, _} <- Saved],
    [application:set_env(shigoto, Key, Value) || {Key, Value} <- Env],
    try
        Run()
    after
        [application:unset_env(shigoto, Key) || {Key, _} <- application:get_all_env(shigoto)],
        [application:set_env(shigoto, Key, Value) || {Key, Value} <- Saved]
    end.

-spec shigoto_env(string()) -> dynamic().
shigoto_env(File) ->
    {ok, Text} = file:read_file(File),
    Quoted = re:replace(Text, ~"\"\\$\\{[A-Z_]+\\}\"", ~"\"x\"", [global, {return, binary}]),
    Bare = re:replace(Quoted, ~"\\$\\{[A-Z_]+\\}", ~"0", [global, {return, list}]),
    {ok, Tokens, _} = erl_scan:string(Bare),
    {ok, [_ | _] = Config} = erl_parse:parse_term(Tokens),
    proplists:get_value(shigoto, Config).
