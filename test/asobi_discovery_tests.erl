-module(asobi_discovery_tests).
-include_lib("eunit/include/eunit.hrl").

info_call_timeout_test_() ->
    {foreach, fun() -> ok end, fun(_) -> application:unset_env(asobi, info_call_timeout_ms) end, [
        {"5000 when unset", fun() ->
            ?assertEqual(5000, asobi_discovery:info_call_timeout())
        end},
        {"the configured value from 100 to 60000", fun() ->
            [
                begin
                    application:set_env(asobi, info_call_timeout_ms, Ms),
                    ?assertEqual(Ms, asobi_discovery:info_call_timeout())
                end
             || Ms <- [100, 2500, 60000]
            ]
        end},
        {"5000 for a value out of range or not an integer", fun() ->
            [
                begin
                    application:set_env(asobi, info_call_timeout_ms, Bad),
                    ?assertEqual(5000, asobi_discovery:info_call_timeout())
                end
             || Bad <- [0, 99, 60001, infinity, ~"5000"]
            ]
        end}
    ]}.

a_server_that_does_not_answer_is_skipped_test() ->
    case whereis(nova_scope) of
        undefined ->
            {ok, Scope} = pg:start_link(nova_scope),
            unlink(Scope);
        _ ->
            ok
    end,
    application:set_env(asobi, info_call_timeout_ms, 100),
    Stuck = spawn(fun() ->
        receive
            never -> ok
        end
    end),
    ok = pg:join(nova_scope, {asobi_world_server, ~"discovery_stuck"}, Stuck),
    try
        {Micros, Listed} = timer:tc(fun() ->
            asobi_discovery:enumerate(asobi_world_server, #{}, fun(_, _) -> true end)
        end),
        ?assertEqual([], Listed),
        ?assert(Micros < 2000000)
    after
        exit(Stuck, kill),
        application:unset_env(asobi, info_call_timeout_ms)
    end.
