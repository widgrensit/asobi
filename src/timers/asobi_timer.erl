-module(asobi_timer).

-moduledoc """
Pure functional timer primitives: `countdown/1`, `conditional/1`, `cycle/1`
and `scheduled/1`. A timer owns no process; it is state the owning server
advances each tick with `tick/2`, which keeps timer logic testable and avoids
per-timer process overhead.
""".

-export([countdown/1, conditional/1, cycle/1, scheduled/1]).
-export([tick/2, notify/3, pause/1, resume/1]).
-export([is_expired/1, is_started/1, is_paused/1]).
-export([remaining/1, current_phase/1, info/1]).

-export_type([timer/0, timer_event/0]).

-doc "A timer of any kind. Build one with a constructor and advance it with `tick/2`.".
-opaque timer() :: #{
    type := countdown | conditional | cycle | scheduled,
    id := binary(),
    _ => _
}.

-doc "An event emitted by `tick/2` or `notify/3`, tagged with the timer id.".
-type timer_event() ::
    {timer_started, binary()}
    | {timer_warning, binary(), pos_integer()}
    | {timer_expired, binary()}
    | {phase_changed, binary(), binary()}
    | {window_open, binary()}
    | {window_close, binary()}
    | {scheduled_fire, binary()}.

%% -------------------------------------------------------------------
%% Constructors
%% -------------------------------------------------------------------

-doc """
Builds a countdown timer from `id` and `duration` (ms), with optional
`warnings`: remaining-ms thresholds that each fire one `timer_warning` event.
`on_expire` and `pause_on_empty` are stored on the timer but `tick/2` does not
read them.
""".
-spec countdown(map()) -> timer().
countdown(Config) ->
    Id = maps:get(id, Config),
    Duration = maps:get(duration, Config),
    Warnings = maps:get(warnings, Config, []),
    OnExpire = maps:get(on_expire, Config, timer_expired),
    PauseOnEmpty = maps:get(pause_on_empty, Config, false),
    #{
        type => countdown,
        id => Id,
        duration => Duration,
        remaining => Duration,
        warnings => lists:sort(fun erlang:'>='/2, Warnings),
        warnings_fired => [],
        on_expire => OnExpire,
        pause_on_empty => PauseOnEmpty,
        started_at => erlang:system_time(millisecond),
        paused => false,
        expired => false
    }.

-doc """
Builds a timer that waits for `start_condition` before counting down
`duration` (ms). If `fallback_timeout` (ms, default `infinity`) passes first,
it starts anyway. Takes the same `warnings` option as `countdown/1`.

Conditions are `{players, N}`, `{players_ratio, R}`, `{all_ready}`,
`{event, Name}` and `{prev_expired, TimerId}`, checked by `notify/3`.
""".
-spec conditional(map()) -> timer().
conditional(Config) ->
    Id = maps:get(id, Config),
    Duration = maps:get(duration, Config),
    Fallback = maps:get(fallback_timeout, Config, infinity),
    Condition = maps:get(start_condition, Config),
    Warnings = maps:get(warnings, Config, []),
    OnExpire = maps:get(on_expire, Config, timer_expired),
    #{
        type => conditional,
        id => Id,
        duration => Duration,
        remaining => Duration,
        fallback_timeout => Fallback,
        fallback_elapsed => 0,
        start_condition => Condition,
        started => false,
        warnings => lists:sort(fun erlang:'>='/2, Warnings),
        warnings_fired => [],
        on_expire => OnExpire,
        paused => false,
        expired => false
    }.

-doc """
Builds a timer that steps through `phases`, a list of maps each with a
`name` and a `duration` (ms). With `repeat` (default `true`) it wraps to the
first phase; otherwise it expires after the last. `start_index` picks the
starting phase (default 0).
""".
-spec cycle(map()) -> timer().
cycle(Config) ->
    Id = maps:get(id, Config),
    Phases =
        case maps:get(phases, Config) of
            Ps when is_list(Ps) -> Ps
        end,
    Repeat = maps:get(repeat, Config, true),
    StartIndex =
        case maps:get(start_index, Config, 0) of
            N when is_integer(N), N >= 0 -> N
        end,
    Phase =
        case lists:nth(StartIndex + 1, Phases) of
            P when is_map(P) -> P
        end,
    PhaseDuration = maps:get(duration, Phase),
    #{
        type => cycle,
        id => Id,
        phases => Phases,
        repeat => Repeat,
        phase_index => StartIndex,
        phase_remaining => PhaseDuration,
        paused => false,
        expired => false
    }.

-doc """
Builds a wall-clock timer from `schedule`: `{window, #{weekday => W,
weekend => W}}`, where `W` is `{StartH, StartM, EndH, EndM}` in UTC, or
`{once, DateTime}`. Each tick emits `window_open` or `window_close` when the
window's state flips.
""".
-spec scheduled(map()) -> timer().
scheduled(Config) ->
    Id = maps:get(id, Config),
    Schedule = maps:get(schedule, Config),
    OnOpen = maps:get(on_open, Config, window_open),
    OnClose = maps:get(on_close, Config, window_close),
    #{
        type => scheduled,
        id => Id,
        schedule => Schedule,
        on_open => OnOpen,
        on_close => OnClose,
        window_active => false,
        last_check => erlang:system_time(second),
        paused => false,
        expired => false
    }.

%% -------------------------------------------------------------------
%% Tick — advance timer by DeltaMs, return {Events, Timer1}
%% -------------------------------------------------------------------

-doc """
Advances the timer by `DeltaMs` and returns the events that fired with the
new timer. A paused or expired timer returns no events and is unchanged. A
cycle timer carries overflow across phase boundaries, so one long tick can
change phase more than once.
""".
-spec tick(pos_integer(), timer()) -> {[timer_event()], timer()}.
tick(_DeltaMs, #{paused := true} = Timer) ->
    {[], Timer};
tick(_DeltaMs, #{expired := true} = Timer) ->
    {[], Timer};
%% Countdown
tick(DeltaMs, #{type := countdown, id := Id, remaining := Rem} = Timer) when is_number(Rem) ->
    Rem1 = Rem - DeltaMs,
    {WarningEvents, Timer1} = check_warnings(Id, Rem1, Timer),
    case Rem1 =< 0 of
        true ->
            Events = WarningEvents ++ [{timer_expired, Id}],
            {Events, Timer1#{remaining => 0, expired => true}};
        false ->
            {WarningEvents, Timer1#{remaining => Rem1}}
    end;
%% Conditional — not yet started, waiting for condition or fallback
tick(DeltaMs, #{type := conditional, started := false} = Timer) ->
    #{id := Id, fallback_timeout := Fallback, fallback_elapsed := Elapsed} = Timer,
    Elapsed1 =
        case Elapsed of
            E when is_number(E) -> E + DeltaMs
        end,
    case Fallback =/= infinity andalso Elapsed1 >= Fallback of
        true ->
            Timer1 = Timer#{
                started => true,
                fallback_elapsed => Elapsed1,
                started_at => erlang:system_time(millisecond)
            },
            {[{timer_started, Id}], Timer1};
        false ->
            {[], Timer#{fallback_elapsed => Elapsed1}}
    end;
%% Conditional — started, counting down
tick(DeltaMs, #{type := conditional, started := true, id := Id, remaining := Rem} = Timer) when
    is_number(Rem)
->
    Rem1 = Rem - DeltaMs,
    {WarningEvents, Timer1} = check_warnings(Id, Rem1, Timer),
    case Rem1 =< 0 of
        true ->
            Events = WarningEvents ++ [{timer_expired, Id}],
            {Events, Timer1#{remaining => 0, expired => true}};
        false ->
            {WarningEvents, Timer1#{remaining => Rem1}}
    end;
%% Scheduled — check wall-clock windows
tick(
    _DeltaMs,
    #{
        type := scheduled,
        id := Id,
        schedule := Schedule,
        window_active := WasActive
    } = Timer
) ->
    Now = erlang:system_time(second),
    IsActive = check_schedule(Schedule, Now),
    Events =
        case {WasActive, IsActive} of
            {false, true} -> [{window_open, Id}];
            {true, false} -> [{window_close, Id}];
            _ -> []
        end,
    {Events, Timer#{window_active => IsActive, last_check => Now}};
%% Cycle
tick(DeltaMs, #{type := cycle} = Timer) ->
    tick_cycle(DeltaMs, Timer, []).

%% -------------------------------------------------------------------
%% Notify — feed events to conditional timers for condition checking
%% -------------------------------------------------------------------

-doc """
Feeds a game event to a conditional timer that has not started yet. If the
event satisfies its start condition, the timer starts and `timer_started` is
returned. Any other timer is returned unchanged.
""".
-spec notify(atom(), term(), timer()) -> {[timer_event()], timer()}.
notify(_Event, _Data, #{type := Type} = Timer) when Type =/= conditional ->
    {[], Timer};
notify(_Event, _Data, #{started := true} = Timer) ->
    {[], Timer};
notify(Event, Data, #{id := Id, start_condition := Condition} = Timer) ->
    case check_condition(Event, Data, Condition) of
        true ->
            Timer1 = Timer#{started => true, started_at => erlang:system_time(millisecond)},
            {[{timer_started, Id}], Timer1};
        false ->
            {[], Timer}
    end.

%% -------------------------------------------------------------------
%% Pause / Resume
%% -------------------------------------------------------------------

-doc "Pauses the timer; `tick/2` leaves it untouched until `resume/1`.".
-spec pause(timer()) -> timer().
pause(Timer) ->
    Timer#{paused => true}.

-doc "Resumes a paused timer.".
-spec resume(timer()) -> timer().
resume(Timer) ->
    Timer#{paused => false}.

%% -------------------------------------------------------------------
%% Queries
%% -------------------------------------------------------------------

-doc "Whether the timer has expired.".
-spec is_expired(timer()) -> boolean().
is_expired(#{expired := Expired}) when is_boolean(Expired) -> Expired.

-doc "Whether the timer is running. Only a conditional timer can be unstarted.".
-spec is_started(timer()) -> boolean().
is_started(#{type := conditional, started := Started}) when is_boolean(Started) -> Started;
is_started(_Timer) -> true.

-doc "Whether the timer is paused.".
-spec is_paused(timer()) -> boolean().
is_paused(#{paused := Paused}) when is_boolean(Paused) -> Paused.

-doc """
Milliseconds left: in the current phase for a cycle timer, `infinity` for a
scheduled timer or a conditional timer that has not started, never below 0.
""".
-spec remaining(timer()) -> number() | infinity.
remaining(#{type := conditional, started := false}) ->
    infinity;
remaining(#{type := scheduled}) ->
    infinity;
remaining(#{type := cycle, phase_remaining := Rem}) when is_number(Rem); Rem =:= infinity ->
    Rem;
remaining(#{remaining := Rem}) when is_number(Rem), Rem > 0 ->
    Rem;
remaining(#{remaining := Rem}) when is_number(Rem) ->
    0.

-doc """
The name of the current phase of a cycle timer, or `undefined` for any other
kind.
""".
-spec current_phase(timer()) -> binary() | undefined.
current_phase(#{type := cycle, phases := Phases, phase_index := Idx}) when
    is_list(Phases), is_integer(Idx)
->
    case lists:nth(Idx + 1, Phases) of
        P when is_map(P) ->
            case maps:get(name, P) of
                Name when is_binary(Name) -> Name;
                _ -> undefined
            end
    end;
current_phase(_) ->
    undefined.

-doc "A plain map describing the timer, suitable for sending to clients.".
-spec info(timer()) -> map().
info(#{type := countdown, id := Id, remaining := Rem, paused := Paused, expired := Expired}) ->
    #{
        type => countdown,
        id => Id,
        remaining_ms => max(0, Rem),
        paused => Paused,
        expired => Expired
    };
info(#{
    type := conditional,
    id := Id,
    started := Started,
    remaining := Rem,
    paused := Paused,
    expired := Expired
}) when is_number(Rem) ->
    #{
        type => conditional,
        id => Id,
        started => Started,
        remaining_ms =>
            case Started of
                true -> max(0, Rem);
                false -> infinity
            end,
        paused => Paused,
        expired => Expired
    };
info(#{
    type := scheduled,
    id := Id,
    window_active := Active,
    paused := Paused,
    expired := Expired
}) ->
    #{
        type => scheduled,
        id => Id,
        window_active => Active,
        paused => Paused,
        expired => Expired
    };
info(#{
    type := cycle,
    id := Id,
    phases := Phases,
    phase_index := Idx,
    phase_remaining := Rem,
    paused := Paused,
    expired := Expired
}) when is_list(Phases), is_integer(Idx), is_number(Rem) ->
    Phase =
        case lists:nth(Idx + 1, Phases) of
            P when is_map(P) -> P
        end,
    #{
        type => cycle,
        id => Id,
        current_phase => maps:get(name, Phase),
        phase_remaining_ms => max(0, Rem),
        phase_index => Idx,
        total_phases => length(Phases),
        paused => Paused,
        expired => Expired,
        modifiers => maps:get(modifiers, Phase, #{})
    }.

%% -------------------------------------------------------------------
%% Internal — cycle ticking
%% -------------------------------------------------------------------

tick_cycle(
    DeltaMs,
    #{
        phases := Phases,
        phase_index := Idx,
        phase_remaining := Rem,
        repeat := Repeat,
        id := Id
    } = Timer,
    Events
) when is_list(Phases), is_integer(Idx), is_number(Rem) ->
    Rem1 = Rem - DeltaMs,
    case Rem1 =< 0 of
        false ->
            {lists:reverse(Events), Timer#{phase_remaining => Rem1}};
        true ->
            Overflow = abs(Rem1),
            NextIdx = Idx + 1,
            case NextIdx >= length(Phases) of
                true when Repeat ->
                    NewPhase =
                        case lists:nth(1, Phases) of
                            P when is_map(P) -> P
                        end,
                    NewDuration = maps:get(duration, NewPhase),
                    PhaseName = maps:get(name, NewPhase),
                    Events1 = [{phase_changed, Id, PhaseName} | Events],
                    Timer1 = Timer#{phase_index => 0, phase_remaining => NewDuration},
                    case Overflow > 0 of
                        true -> tick_cycle(Overflow, Timer1, Events1);
                        false -> {lists:reverse(Events1), Timer1}
                    end;
                true ->
                    Events1 = [{timer_expired, Id} | Events],
                    {lists:reverse(Events1), Timer#{expired => true, phase_remaining => 0}};
                false ->
                    NewPhase =
                        case lists:nth(NextIdx + 1, Phases) of
                            P when is_map(P) -> P
                        end,
                    NewDuration = maps:get(duration, NewPhase),
                    PhaseName = maps:get(name, NewPhase),
                    Events1 = [{phase_changed, Id, PhaseName} | Events],
                    Timer1 = Timer#{phase_index => NextIdx, phase_remaining => NewDuration},
                    case Overflow > 0 of
                        true -> tick_cycle(Overflow, Timer1, Events1);
                        false -> {lists:reverse(Events1), Timer1}
                    end
            end
    end.

%% -------------------------------------------------------------------
%% Internal — warning checks
%% -------------------------------------------------------------------

-spec check_warnings(binary(), number(), timer()) -> {[timer_event()], timer()}.
check_warnings(Id, Remaining, #{warnings := Warnings, warnings_fired := Fired} = Timer) when
    is_list(Warnings), is_list(Fired)
->
    NewEvents = collect_warning_events(Warnings, Id, Remaining, Fired),
    NewFired = collect_warning_fired(Warnings, Remaining, Fired),
    {NewEvents, Timer#{warnings_fired => NewFired}}.

-spec collect_warning_events([term()], binary(), number(), [term()]) -> [timer_event()].
collect_warning_events([], _Id, _Remaining, _Fired) ->
    [];
collect_warning_events([Threshold | Rest], Id, Remaining, Fired) when
    is_integer(Threshold), Threshold > 0
->
    case Remaining =< Threshold andalso not lists:member(Threshold, Fired) of
        true ->
            [{timer_warning, Id, Threshold} | collect_warning_events(Rest, Id, Remaining, Fired)];
        false ->
            collect_warning_events(Rest, Id, Remaining, Fired)
    end;
collect_warning_events([_ | Rest], Id, Remaining, Fired) ->
    collect_warning_events(Rest, Id, Remaining, Fired).

-spec collect_warning_fired([term()], number(), [term()]) -> [term()].
collect_warning_fired([], _Remaining, Fired) ->
    Fired;
collect_warning_fired([Threshold | Rest], Remaining, Fired) when is_number(Threshold) ->
    case Remaining =< Threshold andalso not lists:member(Threshold, Fired) of
        true -> collect_warning_fired(Rest, Remaining, [Threshold | Fired]);
        false -> collect_warning_fired(Rest, Remaining, Fired)
    end;
collect_warning_fired([_ | Rest], Remaining, Fired) ->
    collect_warning_fired(Rest, Remaining, Fired).

%% -------------------------------------------------------------------
%% Internal — condition checking
%% -------------------------------------------------------------------

check_condition(player_joined, PlayerCount, {players, N}) when is_integer(PlayerCount) ->
    PlayerCount >= N;
check_condition(player_joined, PlayerCount, {players_ratio, Ratio}) when is_number(PlayerCount) ->
    PlayerCount >= Ratio;
check_condition(all_ready, true, {all_ready}) ->
    true;
check_condition(Event, _Data, {event, Event}) ->
    true;
check_condition(timer_expired, TimerId, {prev_expired, TimerId}) ->
    true;
check_condition(_Event, _Data, _Condition) ->
    false.

%% -------------------------------------------------------------------
%% Internal — schedule checking
%% -------------------------------------------------------------------

-spec check_schedule(term(), integer()) -> boolean().
check_schedule({window, WindowConfig}, NowSec) when is_map(WindowConfig) ->
    {{_Y, _M, _D} = Date, {H, Mi, _S}} = calendar:system_time_to_universal_time(NowSec, second),
    DayOfWeek = calendar:day_of_the_week(Date),
    Key =
        case DayOfWeek of
            N when N >= 6 -> weekend;
            _ -> weekday
        end,
    case maps:get(Key, WindowConfig, undefined) of
        undefined ->
            false;
        {StartH, StartM, EndH, EndM} when
            is_integer(StartH), is_integer(StartM), is_integer(EndH), is_integer(EndM)
        ->
            NowMins = H * 60 + Mi,
            StartMins = StartH * 60 + StartM,
            EndMins = EndH * 60 + EndM,
            NowMins >= StartMins andalso NowMins < EndMins;
        _ ->
            false
    end;
check_schedule({once, {{Y, Mo, D}, {H, Mi, S}}}, NowSec) when
    is_integer(Y),
    is_integer(Mo),
    is_integer(D),
    is_integer(H),
    is_integer(Mi),
    is_integer(S)
->
    TargetSec =
        calendar:datetime_to_gregorian_seconds({{Y, Mo, D}, {H, Mi, S}}) -
            calendar:datetime_to_gregorian_seconds({{1970, 1, 1}, {0, 0, 0}}),
    NowSec >= TargetSec;
check_schedule(_Schedule, _NowSec) ->
    false.
