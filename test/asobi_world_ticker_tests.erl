-module(asobi_world_ticker_tests).
-include_lib("eunit/include/eunit.hrl").
-include_lib("proctor/include/wait.hrl").

start_ticker() ->
    start_ticker(#{}).

start_ticker(Overrides) ->
    Config = maps:merge(#{tick_rate => 100}, Overrides),
    {ok, Pid} = asobi_world_ticker:start_link(Config),
    Pid.

-spec get_state_map(pid()) -> map().
get_state_map(Pid) ->
    case sys:get_state(Pid) of
        S when is_map(S) -> S
    end.

ticker_test_() ->
    {foreach,
        fun() ->
            {ok, _} = application:ensure_all_started(telemetry),
            ok
        end,
        fun(_) -> ok end, [
            {"get_tick starts at 0", fun get_tick_starts_at_zero/0},
            {"set_zones puts all zones in hot", fun set_zones_all_hot/0},
            {"promote_zone adds to hot", fun promote_zone_adds_to_hot/0},
            {"demote_zone moves to cold", fun demote_zone_moves_to_cold/0},
            {"remove_zone removes from both", fun remove_zone_removes/0},
            {"promote is idempotent", fun promote_idempotent/0},
            {"demote is idempotent", fun demote_idempotent/0},
            {"cold_tick_divisor defaults to 10", fun cold_divisor_default/0},
            {"cold_tick_divisor is configurable", fun cold_divisor_configurable/0},
            {"world tick emits telemetry", fun world_tick_emits_telemetry/0},
            {"world tick telemetry is sampled", fun world_tick_telemetry_is_sampled/0},
            {"sample interval defaults to ~1s", fun sample_every_defaults_to_one_second/0},
            {"a busy zone is skipped, not queued", fun busy_zone_is_skipped/0},
            {"a skipped zone resumes once it replies", fun skipped_zone_resumes/0},
            {"a late reply frees the zone", fun late_reply_frees_zone/0},
            {"a fast zone keeps ticking past a slow one", fun fast_zone_unaffected_by_slow/0},
            {"pending drops zones that went away", fun pending_drops_departed_zones/0},
            {"skipping emits telemetry", fun skipped_emits_telemetry/0},
            {"a healthy world emits no skip events", fun healthy_world_emits_no_skips/0},
            {"post_tick never runs backwards", fun post_tick_is_monotonic/0},
            {"the world keeps posting while saturated", fun post_tick_survives_saturation/0},
            {"set_zones twice arms one timer", fun set_zones_twice_arms_one_timer/0},
            {"a demoted zone stays cold while its neighbour stays hot",
                fun demoted_zone_stays_cold/0},
            {"set_zones releases the monitors it drops", fun set_zones_releases_monitors/0},
            {"a non-integer cold_tick_divisor takes the default", fun bad_cold_divisor_defaults/0},
            {"cold_tick_divisor 0 never ticks a cold zone", fun cold_divisor_zero_never_ticks/0},
            {"a divisor of 0 still ticks hot zones", fun cold_divisor_zero_ticks_hot/0},
            {"a warmed zone at divisor 0 ticks again", fun cold_divisor_zero_warms_back/0},
            {"a cold zone is skipped on an off-divisor tick", fun cold_zone_skipped/0},
            {"a reaped cold zone drops out of the cold set", fun cold_set_prunes_dead_zones/0}
        ]}.

%% widgrensit/asobi#543: the ticker used to overwrite its own hot/cold split
%% with "every active zone is hot", which made cold_tick_divisor inert for
%% every world running lazy zones. Since widgrensit/asobi#560 the split IS the
%% active set - nothing asks a manager for a list any more, which is why this
%% no longer involves one.
demoted_zone_stays_cold() ->
    Z1 = idle_proc(),
    Z2 = idle_proc(),
    Pid = start_ticker(#{tick_rate => 20}),
    asobi_world_ticker:set_zones(Pid, [Z1, Z2], self()),
    asobi_world_ticker:demote_zone(Pid, Z1),
    ?wait_until(asobi_world_ticker:get_tick(Pid) >= 4),
    State = get_state_map(Pid),
    ?assertEqual([Z1], maps:keys(maps:get(cold_zones, State))),
    ?assertEqual([Z2], maps:keys(maps:get(hot_zones, State))).

%% "set" replaces, and since widgrensit/asobi#560 the ticker holds a monitor
%% per zone - so a zone it drops has to lose its monitor too, or the ticker
%% leaks one per zone for the life of the world.
set_zones_releases_monitors() ->
    Z1 = idle_proc(),
    Z2 = idle_proc(),
    Pid = start_ticker(),
    asobi_world_ticker:add_zone(Pid, Z1),
    asobi_world_ticker:set_zones(Pid, [Z2], self()),
    State = get_state_map(Pid),
    ?assertEqual([Z2], maps:keys(maps:get(hot_zones, State))),
    ?assertEqual([Z2], maps:keys(maps:get(zone_monitors, State))),
    %% Dropped means dropped: Z1 dying is now a DOWN the ticker must ignore.
    Z1 ! stop,
    timer:sleep(40),
    ?assertEqual([Z2], maps:keys(maps:get(hot_zones, get_state_map(Pid)))).

%% A bad divisor must take the documented default, not the never-tick regime -
%% landing in ADR 0021's semantics by typo is exactly what the hardening in
%% cold_divisor/1 exists to stop.
bad_cold_divisor_defaults() ->
    Pid = start_ticker(#{cold_tick_divisor => ~"10"}),
    ?assertEqual(10, maps:get(cold_tick_divisor, get_state_map(Pid))),
    Neg = start_ticker(#{cold_tick_divisor => -1}),
    ?assertEqual(10, maps:get(cold_tick_divisor, get_state_map(Neg))).

cold_zone_skipped() ->
    Z1 = counting_proc(),
    Z2 = counting_proc(),
    Pid = start_ticker(#{tick_rate => 10, cold_tick_divisor => 100}),
    asobi_world_ticker:add_zone(Pid, Z1),
    asobi_world_ticker:add_zone(Pid, Z2),
    %% Each stand-in must retire its tick, or the ticker's saturation guard
    %% skips it from the second tick onwards and both counts stay at 1.
    Z1 ! {ticker, Pid},
    Z2 ! {ticker, Pid},
    asobi_world_ticker:set_zones(Pid, [Z1, Z2], self()),
    asobi_world_ticker:demote_zone(Pid, Z1),
    ?wait_until(asobi_world_ticker:get_tick(Pid) >= 15),
    Hot = tick_count(Z2),
    %% Exact rather than "fewer": with a divisor of 100 and 15 world ticks
    %% waited for, the cold zone should not have been reached once.
    ?assertEqual(0, tick_count(Z1)),
    %% Deliberately loose: this box runs eunit modules in parallel, so a 10ms
    %% ticker's dispatch count over 150ms is not something to assert tightly.
    ?assert(Hot >= 3).

%% widgrensit/asobi#561: the opt-in last step past ADR 0016. At a divisor of
%% 10 an idle zone still pays a full do_tick twice a second, plus a
%% full-sweep GC per hibernate/wake cycle; at 0 it pays nothing until a
%% message gives it work.
cold_divisor_zero_never_ticks() ->
    Z = counting_proc(),
    Pid = start_ticker(#{tick_rate => 10, cold_tick_divisor => 0}),
    Z ! {ticker, Pid},
    asobi_world_ticker:set_zones(Pid, [], self()),
    asobi_world_ticker:add_zone(Pid, Z),
    asobi_world_ticker:demote_zone(Pid, Z),
    ?wait_until(asobi_world_ticker:get_tick(Pid) >= 15),
    ?assertEqual(0, tick_count(Z)).

%% The knob must not be a world-wide off switch: only the cold set is skipped.
cold_divisor_zero_ticks_hot() ->
    Z = counting_proc(),
    Pid = start_ticker(#{tick_rate => 10, cold_tick_divisor => 0}),
    Z ! {ticker, Pid},
    asobi_world_ticker:set_zones(Pid, [], self()),
    asobi_world_ticker:add_zone(Pid, Z),
    ?wait_until(tick_count(Z) >= 3),
    ?assert(tick_count(Z) >= 3).

%% Promotion is the only transition left for a zone that never ticks, so if
%% warming did not bring it back it would be dead rather than dormant.
cold_divisor_zero_warms_back() ->
    Z = counting_proc(),
    Pid = start_ticker(#{tick_rate => 10, cold_tick_divisor => 0}),
    Z ! {ticker, Pid},
    asobi_world_ticker:set_zones(Pid, [], self()),
    asobi_world_ticker:add_zone(Pid, Z),
    asobi_world_ticker:demote_zone(Pid, Z),
    ?wait_until(asobi_world_ticker:get_tick(Pid) >= 10),
    ?assertEqual(0, tick_count(Z)),
    asobi_world_ticker:promote_zone(Pid, Z),
    ?wait_until(tick_count(Z) >= 3),
    ?assert(tick_count(Z) >= 3).

cold_set_prunes_dead_zones() ->
    Z1 = idle_proc(),
    Pid = start_ticker(#{tick_rate => 20}),
    asobi_world_ticker:set_zones(Pid, [Z1], self()),
    asobi_world_ticker:demote_zone(Pid, Z1),
    ?wait_until(asobi_world_ticker:get_tick(Pid) >= 3),
    ?assertEqual([Z1], maps:keys(maps:get(cold_zones, get_state_map(Pid)))),
    %% The zone is reaped. Nothing sends remove_zone, so the ticker's own
    %% monitor has to prune it or both sets grow for the life of the world -
    %% which is what re-deriving them from the manager's list used to do for
    %% free (widgrensit/asobi#560).
    Z1 ! stop,
    ?wait_until(maps:get(cold_zones, get_state_map(Pid)) =:= #{}),
    ?assertEqual(#{}, maps:get(cold_zones, get_state_map(Pid))),
    ?assertEqual(#{}, maps:get(hot_zones, get_state_map(Pid))).

idle_proc() ->
    spawn(fun() ->
        receive
            stop -> ok
        end
    end).

%% A zone stand-in that counts the ticks it is sent.
counting_proc() ->
    spawn(fun() -> counting_loop(0, undefined) end).

counting_loop(N, Ticker) ->
    receive
        {ticker, Pid} ->
            counting_loop(N, Pid);
        {'$gen_cast', {tick, T}} ->
            case Ticker of
                undefined -> ok;
                _ -> asobi_world_ticker:tick_done(Ticker, self(), T)
            end,
            counting_loop(N + 1, Ticker);
        {count, From} ->
            From ! {count, N},
            counting_loop(N, Ticker);
        stop ->
            ok
    end.

tick_count(Pid) ->
    Pid ! {count, self()},
    receive
        {count, N} -> N
    after 1000 -> error(no_count)
    end.

get_tick_starts_at_zero() ->
    Pid = start_ticker(),
    ?assertEqual(0, asobi_world_ticker:get_tick(Pid)).

set_zones_all_hot() ->
    Pid = start_ticker(),
    Z1 = spawn(fun() ->
        receive
            stop -> ok
        end
    end),
    Z2 = spawn(fun() ->
        receive
            stop -> ok
        end
    end),
    asobi_world_ticker:set_zones(Pid, [Z1, Z2], self()),
    State = get_state_map(Pid),
    ?assertEqual(lists:sort([Z1, Z2]), lists:sort(maps:keys(maps:get(hot_zones, State)))),
    ?assertEqual(#{}, maps:get(cold_zones, State)).

promote_zone_adds_to_hot() ->
    Pid = start_ticker(),
    Z1 = spawn(fun() ->
        receive
            stop -> ok
        end
    end),
    asobi_world_ticker:promote_zone(Pid, Z1),
    State = get_state_map(Pid),
    ?assert(is_map_key(Z1, maps:get(hot_zones, State))),
    ?assertNot(is_map_key(Z1, maps:get(cold_zones, State))).

demote_zone_moves_to_cold() ->
    Pid = start_ticker(),
    Z1 = spawn(fun() ->
        receive
            stop -> ok
        end
    end),
    asobi_world_ticker:promote_zone(Pid, Z1),
    asobi_world_ticker:demote_zone(Pid, Z1),
    State = get_state_map(Pid),
    ?assertNot(is_map_key(Z1, maps:get(hot_zones, State))),
    ?assert(is_map_key(Z1, maps:get(cold_zones, State))).

remove_zone_removes() ->
    Pid = start_ticker(),
    Z1 = spawn(fun() ->
        receive
            stop -> ok
        end
    end),
    asobi_world_ticker:promote_zone(Pid, Z1),
    asobi_world_ticker:remove_zone(Pid, Z1),
    State = get_state_map(Pid),
    ?assertNot(is_map_key(Z1, maps:get(hot_zones, State))),
    ?assertNot(is_map_key(Z1, maps:get(cold_zones, State))).

promote_idempotent() ->
    Pid = start_ticker(),
    Z1 = spawn(fun() ->
        receive
            stop -> ok
        end
    end),
    asobi_world_ticker:promote_zone(Pid, Z1),
    asobi_world_ticker:promote_zone(Pid, Z1),
    State = get_state_map(Pid),
    ?assertEqual([Z1], maps:keys(maps:get(hot_zones, State))).

demote_idempotent() ->
    Pid = start_ticker(),
    Z1 = spawn(fun() ->
        receive
            stop -> ok
        end
    end),
    asobi_world_ticker:demote_zone(Pid, Z1),
    asobi_world_ticker:demote_zone(Pid, Z1),
    State = get_state_map(Pid),
    ?assertEqual([Z1], maps:keys(maps:get(cold_zones, State))).

cold_divisor_default() ->
    Pid = start_ticker(),
    State = get_state_map(Pid),
    ?assertEqual(10, maps:get(cold_tick_divisor, State)).

cold_divisor_configurable() ->
    Pid = start_ticker(#{cold_tick_divisor => 5}),
    State = get_state_map(Pid),
    ?assertEqual(5, maps:get(cold_tick_divisor, State)).

%% --- #313: world tick telemetry ---
%%
%% Before this, asobi_world_ticker emitted nothing at all, so there was no way
%% for an operator to see how long a world tick takes - the signal that
%% degrades first under entity load.

world_tick_emits_telemetry() ->
    Pid = start_ticker(#{
        tick_rate => 10, tick_sample_interval_ms => 10, world_id => ~"w-tick-1"
    }),
    Events = with_subscription([asobi, world, tick], ~"w-tick-1", fun(Ref) ->
        asobi_world_ticker:set_zones(Pid, [], self()),
        collect_for(Ref, 200)
    end),
    ?assert(length(Events) >= 1),
    [{Measurements, Metadata} | _] = Events,
    ?assertEqual(~"w-tick-1", maps:get(world_id, Metadata)),
    ?assertEqual(1, maps:get(count, Measurements)),
    ?assertEqual(0, maps:get(zone_count, Measurements)),
    ?assert(is_integer(maps:get(duration_ms, Measurements))),
    ?assert(maps:get(max_duration_ms, Measurements) >= maps:get(duration_ms, Measurements)).

%% One event per tick per world (20 Hz by default) is too hot for a raw sink,
%% so the ticker samples. Compare events against ticks actually taken in the
%% same window rather than against wall clock, which keeps this honest on a
%% loaded machine.
world_tick_telemetry_is_sampled() ->
    Pid = start_ticker(#{
        tick_rate => 10, tick_sample_interval_ms => 50, world_id => ~"w-tick-2"
    }),
    ?assertEqual(5, maps:get(sample_every, get_state_map(Pid))),
    {Events, Ticks} = with_subscription([asobi, world, tick], ~"w-tick-2", fun(Ref) ->
        asobi_world_ticker:set_zones(Pid, [], self()),
        Before = asobi_world_ticker:get_tick(Pid),
        Collected = collect_for(Ref, 300),
        {Collected, asobi_world_ticker:get_tick(Pid) - Before}
    end),
    ?assert(Ticks >= 5),
    ?assert(length(Events) >= 1),
    ?assert(length(Events) * 2 =< Ticks).

sample_every_defaults_to_one_second() ->
    ?assertEqual(20, maps:get(sample_every, get_state_map(start_ticker(#{tick_rate => 50})))),
    ?assertEqual(10, maps:get(sample_every, get_state_map(start_ticker(#{tick_rate => 100})))),
    %% A tick slower than the sample interval still samples every tick.
    ?assertEqual(1, maps:get(sample_every, get_state_map(start_ticker(#{tick_rate => 5000})))).

%% --- #426: fan-out back-pressure ---
%%
%% Before this, the fan-out never consulted `pending`: a zone whose `zone_tick`
%% outran `tick_rate` was sent a tick every tick_rate ms regardless, so its
%% mailbox grew without bound until the node died. These drive the tick by hand
%% (`tick_rate` is parked at 60s so the ticker's own timer never fires inside a
%% test) and assert on what each zone actually received.

busy_zone_is_skipped() ->
    Pid = start_ticker(#{tick_rate => 60000}),
    Z = fake_zone(),
    asobi_world_ticker:set_zones(Pid, [Z], self()),
    drive_tick(Pid),
    ?assertEqual([1], zone_ticks(Z)),
    %% Z has not replied, so the second fan-out must not reach it.
    drive_tick(Pid),
    ?assertEqual([1], zone_ticks(Z)),
    ?assertEqual(2, asobi_world_ticker:get_tick(Pid)),
    ?assertEqual(#{Z => 1}, maps:get(pending, get_state_map(Pid))).

skipped_zone_resumes() ->
    Pid = start_ticker(#{tick_rate => 60000}),
    Z = fake_zone(),
    asobi_world_ticker:set_zones(Pid, [Z], self()),
    drive_tick(Pid),
    drive_tick(Pid),
    asobi_world_ticker:tick_done(Pid, Z, 1),
    drive_tick(Pid),
    %% Tick 2 was dropped while Z was busy; tick 3 carries the same upkeep.
    ?assertEqual([1, 3], zone_ticks(Z)).

%% The reply that arrives after the ticker has moved on is the case the
%% obvious one-line version of this fix gets wrong: gating the `pending`
%% removal on the reply matching the ticker's current tick strands the zone in
%% `pending` and it is never ticked again. A ticker restart under a running
%% zone produces the extreme form - a reply for a tick this ticker never
%% dispatched.
late_reply_frees_zone() ->
    Pid = start_ticker(#{tick_rate => 60000}),
    Z = fake_zone(),
    asobi_world_ticker:set_zones(Pid, [Z], self()),
    drive_tick(Pid),
    drive_tick(Pid),
    drive_tick(Pid),
    asobi_world_ticker:tick_done(Pid, Z, 9999),
    ?assertEqual(#{}, maps:get(pending, get_state_map(Pid))),
    drive_tick(Pid),
    ?assertEqual([1, 4], zone_ticks(Z)).

fast_zone_unaffected_by_slow() ->
    Pid = start_ticker(#{tick_rate => 60000}),
    Slow = fake_zone(),
    Fast = fake_zone(),
    asobi_world_ticker:set_zones(Pid, [Slow, Fast], self()),
    drive_tick(Pid),
    asobi_world_ticker:tick_done(Pid, Fast, 1),
    drive_tick(Pid),
    asobi_world_ticker:tick_done(Pid, Fast, 2),
    drive_tick(Pid),
    ?assertEqual([1, 2, 3], zone_ticks(Fast)),
    ?assertEqual([1], zone_ticks(Slow)).

%% A zone that goes away while still pending must not hold its slot: nothing
%% will ever reply for it, and `pending` is consulted on every fan-out.
pending_drops_departed_zones() ->
    Pid = start_ticker(#{tick_rate => 60000}),
    Z1 = fake_zone(),
    Z2 = fake_zone(),
    asobi_world_ticker:set_zones(Pid, [Z1, Z2], self()),
    drive_tick(Pid),
    ?assertEqual([Z1, Z2], lists:sort(maps:keys(maps:get(pending, get_state_map(Pid))))),
    asobi_world_ticker:remove_zone(Pid, Z2),
    drive_tick(Pid),
    ?assertEqual([Z1], maps:keys(maps:get(pending, get_state_map(Pid)))).

skipped_emits_telemetry() ->
    Pid = start_ticker(#{tick_rate => 60000, world_id => ~"w-skip-1"}),
    Z = fake_zone(),
    Events = with_subscription([asobi, zone, tick_skipped], ~"w-skip-1", fun(Ref) ->
        asobi_world_ticker:set_zones(Pid, [Z], self()),
        drive_tick(Pid),
        drive_tick(Pid),
        collect_for(Ref, 50)
    end),
    ?assertMatch([{#{count := 1}, #{world_id := ~"w-skip-1"}}], Events).

healthy_world_emits_no_skips() ->
    Pid = start_ticker(#{tick_rate => 60000, world_id => ~"w-skip-2"}),
    Z = fake_zone(),
    Events = with_subscription([asobi, zone, tick_skipped], ~"w-skip-2", fun(Ref) ->
        asobi_world_ticker:set_zones(Pid, [Z], self()),
        drive_tick(Pid),
        asobi_world_ticker:tick_done(Pid, Z, 1),
        drive_tick(Pid),
        asobi_world_ticker:tick_done(Pid, Z, 2),
        collect_for(Ref, 50)
    end),
    ?assertEqual([], Events).

%% `post_tick` drives phase timers and reconnect deadlines in the world server,
%% so a tick completing out of order must not replay it backwards.
post_tick_is_monotonic() ->
    Pid = start_ticker(#{tick_rate => 60000}),
    Z = fake_zone(),
    asobi_world_ticker:set_zones(Pid, [Z], self()),
    flush_post_ticks(),
    drive_tick(Pid),
    asobi_world_ticker:tick_done(Pid, Z, 1),
    drive_tick(Pid),
    drive_tick(Pid),
    %% Tick 2's reply lands after tick 3 already posted, so it is dropped.
    asobi_world_ticker:tick_done(Pid, Z, 2),
    _ = get_state_map(Pid),
    ?assertEqual([1, 3], collect_post_ticks()).

%% Before #426 the world stopped posting entirely once any zone fell behind -
%% phases and reconnect deadlines froze, and the sampled tick telemetry (which
%% only fires on a completed tick) went silent at the exact moment it mattered.
post_tick_survives_saturation() ->
    Pid = start_ticker(#{tick_rate => 60000}),
    Z = fake_zone(),
    asobi_world_ticker:set_zones(Pid, [Z], self()),
    flush_post_ticks(),
    lists:foreach(fun(_) -> drive_tick(Pid) end, lists:seq(1, 5)),
    ?assertEqual([2, 3, 4, 5], collect_post_ticks()).

%% Both entry points armed a timer unconditionally, so a world that called
%% either one twice ran two tick loops against one ticker - double the fan-out
%% rate into the same zones.
set_zones_twice_arms_one_timer() ->
    Pid = start_ticker(#{tick_rate => 20}),
    asobi_world_ticker:set_zones(Pid, [], self()),
    asobi_world_ticker:set_zones(Pid, [], self()),
    timer:sleep(300),
    Ticks = asobi_world_ticker:get_tick(Pid),
    ?assert(Ticks >= 5),
    ?assert(Ticks =< 22).

%% Drive one fan-out and wait for the ticker to finish handling it. The
%% `sys:get_state/1` call is the barrier: it cannot be served until the `tick`
%% ahead of it in the mailbox has been processed.
drive_tick(Pid) ->
    Pid ! tick,
    _ = get_state_map(Pid),
    ok.

fake_zone() ->
    spawn(fun() -> fake_zone_loop([]) end).

fake_zone_loop(Ticks) ->
    receive
        {'$gen_cast', {tick, N}} ->
            fake_zone_loop([N | Ticks]);
        {ticks, From} ->
            From ! {ticks, self(), lists:reverse(Ticks)},
            fake_zone_loop(Ticks)
    end.

zone_ticks(Zone) ->
    Zone ! {ticks, self()},
    receive
        {ticks, Zone, Ticks} -> Ticks
    after 1000 -> error(zone_did_not_answer)
    end.

flush_post_ticks() ->
    receive
        {'$gen_cast', {post_tick, _}} -> flush_post_ticks()
    after 0 -> ok
    end.

collect_post_ticks() ->
    lists:reverse(collect_post_ticks([])).

collect_post_ticks(Acc) ->
    receive
        {'$gen_cast', {post_tick, N}} -> collect_post_ticks([N | Acc])
    after 0 -> Acc
    end.

%% Filter on world_id: a ticker start_link'ed by an earlier test outlives that
%% test's process (a non-trapping process ignores a `normal` exit signal from
%% its link) and keeps emitting, so an unfiltered subscription counts events
%% from tickers this test never started.
with_subscription(Event, WorldId, Fun) ->
    {ok, _} = application:ensure_all_started(telemetry),
    Self = self(),
    Ref = make_ref(),
    telemetry:attach(
        Ref,
        Event,
        fun
            (_E, M, #{world_id := W} = Meta, _) when W =:= WorldId -> Self ! {Ref, M, Meta};
            (_E, _M, _Meta, _) -> ok
        end,
        []
    ),
    try
        Fun(Ref)
    after
        telemetry:detach(Ref)
    end.

collect_for(Ref, WindowMs) ->
    collect_until(Ref, erlang:monotonic_time(millisecond) + WindowMs, []).

%% erlang:max/2 is specced term() -> term(); a receive timeout needs an
%% integer. See docs/eqwalizer-idioms.md.
-spec wait_ms(integer()) -> non_neg_integer().
wait_ms(Ms) when Ms > 0 -> Ms;
wait_ms(_Ms) -> 0.

collect_until(Ref, Deadline, Acc) ->
    Wait = wait_ms(Deadline - erlang:monotonic_time(millisecond)),
    receive
        {Ref, M, Meta} -> collect_until(Ref, Deadline, [{M, Meta} | Acc])
    after Wait -> lists:reverse(Acc)
    end.
