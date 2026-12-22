-module(asobi_app_tests).

-include_lib("eunit/include/eunit.hrl").

-define(READY_KEY, nova_resilience_ready).

%% A suite that stops asobi while the node keeps running must get its listeners
%% and readiness back on restart, so nothing is drained outside node shutdown.
prep_stop_outside_shutdown_test() ->
    persistent_term:put(?READY_KEY, true),
    try
        ?assertEqual(state, asobi_app:prep_stop(state)),
        ?assert(nova_resilience_gate:is_ready())
    after
        persistent_term:erase(?READY_KEY)
    end.
