-module(asobi_rehome_limiter_tests).
-include_lib("eunit/include/eunit.hrl").

%% asobi#248: asobi_rehome_limiter:allow/1 runs inside a zone's tick handler,
%% so any failure checking the underlying seki limiters must fail open
%% (allow) rather than crash the zone - a crash there cascades through
%% asobi_zone_sup's restart intensity to the whole world instance
%% (one_for_all). These pin the two failure modes found in review.

unregistered_limiter_fails_open_test() ->
    catch seki:delete_limiter(asobi_rehome_limiter),
    ?assert(asobi_rehome_limiter:allow(~"p1")).

%% `limit => 0` is a natural way to try to express "never allow" in
%% rate_limits config. seki before 0.6 registered it and then raised badarith
%% on the first check; seki 0.6 refuses it at registration. Either way the
%% limiter is unusable, and allow/1 has to fail open.
zero_limit_fails_open_test() ->
    {ok, _} = application:ensure_all_started(seki),
    %% Delete first: seki:new_limiter/2 returns {error, already_registered}
    %% if another test in this run already registered this name.
    catch seki:delete_limiter(asobi_rehome_limiter),
    ?assertEqual(
        {error, {invalid_option, limit}},
        seki:new_limiter(asobi_rehome_limiter, #{
            algorithm => sliding_window, limit => 0, window => 1000
        })
    ),
    ?assert(asobi_rehome_limiter:allow(~"p1")).
