-module(asobi_phase).

-moduledoc """
Phase engine for match and world servers. A phase list describes the
lifecycle of a game session: each phase has a name, an optional start
condition and duration, and optional `m:asobi_timer` timers that run while it
is active. Pure functional; the owning server calls `tick/2` each game tick.
""".

-export([init/1, tick/2]).
-export([notify/2, pause/1, resume/1]).
-export([current/1, remaining/1, config/1, timers_info/1, info/1, is_complete/1]).

-export_type([phase_state/0, phase_def/0, phase_event/0]).

-doc """
When a phase starts: as soon as the previous one ends (`prev_ended`, the
default), on a player count or ratio, when all players are ready, on a named
event, or after `{timer, Ms}` of waiting.
""".
-type phase_start() ::
    prev_ended
    | {players, pos_integer()}
    | {players_ratio, float()}
    | all_ready
    | {event, atom()}
    | {timer, pos_integer()}.

-doc """
One phase. `duration` is in milliseconds; `timers` are `m:asobi_timer`
configs with a `type` and a binary `id`; `config` is returned by `config/1`
while the phase is active.
""".
-type phase_def() :: #{
    name := binary(),
    start => phase_start(),
    duration => pos_integer() | infinity,
    end_condition => fun((term()) -> boolean()),
    timers => [map()],
    config => map()
}.

-doc """
An event emitted by `init/1`, `tick/2` or `notify/2`, including the events of
the phase's timers.
""".
-type phase_event() ::
    {phase_started, binary()}
    | {phase_ended, binary()}
    | {all_phases_complete}
    | asobi_timer:timer_event().

-doc "The engine state for one phase list.".
-opaque phase_state() :: #{
    phases := [phase_def()],
    current_index := non_neg_integer(),
    current_started := boolean(),
    wait_elapsed := non_neg_integer(),
    active_timers := #{binary() => asobi_timer:timer()},
    paused := boolean(),
    complete := boolean()
}.

%% -------------------------------------------------------------------
%% Init
%% -------------------------------------------------------------------

-doc """
Builds the engine state for a phase list. If the first phase starts on
`prev_ended` it starts immediately and its `phase_started` event is returned,
so the caller can run its start callback. An empty list is complete at once.
""".
-spec init([phase_def()]) -> {[phase_event()], phase_state()}.
init([]) ->
    {[], #{
        phases => [],
        current_index => 0,
        current_started => true,
        wait_elapsed => 0,
        active_timers => #{},
        paused => false,
        complete => true
    }};
init(Phases) ->
    State = #{
        phases => Phases,
        current_index => 0,
        current_started => false,
        wait_elapsed => 0,
        active_timers => #{},
        paused => false,
        complete => false
    },
    Phase =
        case lists:nth(1, Phases) of
            P when is_map(P) -> P
        end,
    case maps:get(start, Phase, prev_ended) of
        prev_ended ->
            %% Auto-start the first phase immediately and return its events
            %% so the caller can drive on_phase_started callbacks for phase 1.
            %% Without surfacing these, the first phase's start callback
            %% silently never fires.
            start_current_phase(State);
        _ ->
            {[], State}
    end.

%% -------------------------------------------------------------------
%% Tick — advance by DeltaMs, return {Events, PhaseState1}
%% -------------------------------------------------------------------

-doc """
Advances the current phase and its timers by `DeltaMs`. A phase still waiting
on `{timer, Ms}` starts when that much time has passed. When an active phase's
duration runs out it ends, and the next phase starts at once if it starts on
`prev_ended`; after the last phase `all_phases_complete` is emitted.
""".
-spec tick(pos_integer(), phase_state()) -> {[phase_event()], phase_state()}.
tick(_DeltaMs, #{complete := true} = PS) ->
    {[], PS};
tick(_DeltaMs, #{paused := true} = PS) ->
    {[], PS};
tick(DeltaMs, #{current_started := false} = PS) ->
    tick_waiting(DeltaMs, PS);
tick(DeltaMs, PS) ->
    tick_active(DeltaMs, PS).

%% -------------------------------------------------------------------
%% Notify — feed events for conditional phase/timer starts
%% -------------------------------------------------------------------

-doc """
Feeds a game event to the engine. `{player_joined, Count}`, `{all_ready}` and
`{event, Name}` can start a waiting phase whose start condition they meet. An
atom event is passed to the active phase's timers with `asobi_timer:notify/3`.
""".
-spec notify(term(), phase_state()) -> {[phase_event()], phase_state()}.
notify(_Event, #{complete := true} = PS) ->
    {[], PS};
notify({player_joined, Count}, #{current_started := false} = PS) ->
    Phase = current_phase_def(PS),
    case maps:get(start, Phase, prev_ended) of
        {players, N} when Count >= N ->
            start_current_phase(PS);
        {players_ratio, Ratio} when Count >= Ratio ->
            start_current_phase(PS);
        _ ->
            {[], PS}
    end;
notify({all_ready}, #{current_started := false} = PS) ->
    Phase = current_phase_def(PS),
    case maps:get(start, Phase, prev_ended) of
        all_ready -> start_current_phase(PS);
        _ -> {[], PS}
    end;
notify({event, Name}, #{current_started := false} = PS) ->
    Phase = current_phase_def(PS),
    case maps:get(start, Phase, prev_ended) of
        {event, Name} -> start_current_phase(PS);
        _ -> {[], PS}
    end;
notify(Event, #{active_timers := Timers} = PS) when is_atom(Event) ->
    {AllEvents, Timers1} = maps:fold(
        fun(TId, T, {Evts, Acc}) ->
            {TEvts, T1} = asobi_timer:notify(Event, undefined, T),
            {TEvts ++ Evts, Acc#{TId => T1}}
        end,
        {[], #{}},
        Timers
    ),
    {AllEvents, PS#{active_timers => Timers1}};
notify(_Event, PS) ->
    {[], PS}.

%% -------------------------------------------------------------------
%% Pause / Resume
%% -------------------------------------------------------------------

-doc "Pauses the engine and every active timer.".
-spec pause(phase_state()) -> phase_state().
pause(#{active_timers := Timers} = PS) ->
    Timers1 = maps:map(fun(_Id, T) -> asobi_timer:pause(T) end, Timers),
    PS#{paused => true, active_timers => Timers1}.

-doc "Resumes the engine and every active timer.".
-spec resume(phase_state()) -> phase_state().
resume(#{active_timers := Timers} = PS) ->
    Timers1 = maps:map(fun(_Id, T) -> asobi_timer:resume(T) end, Timers),
    PS#{paused => false, active_timers => Timers1}.

%% -------------------------------------------------------------------
%% Queries
%% -------------------------------------------------------------------

-doc "The name of the current phase, or `undefined` once all phases are complete.".
-spec current(phase_state()) -> binary() | undefined.
current(#{complete := true}) ->
    undefined;
current(PS) ->
    Phase = current_phase_def(PS),
    maps:get(name, Phase).

-doc """
Milliseconds left in the current phase: `infinity` while it waits to start or
has no duration, 0 once all phases are complete.
""".
-spec remaining(phase_state()) -> pos_integer() | infinity.
remaining(#{complete := true}) ->
    0;
remaining(#{current_started := false}) ->
    infinity;
remaining(PS) ->
    Phase = current_phase_def(PS),
    case maps:get(duration, Phase, infinity) of
        infinity -> infinity;
        _Duration -> maps:get(phase_remaining, PS, infinity)
    end.

-doc """
The `config` map of the current phase, or an empty map once all phases are
complete.
""".
-spec config(phase_state()) -> map().
config(#{complete := true}) ->
    #{};
config(PS) ->
    Phase = current_phase_def(PS),
    maps:get(config, Phase, #{}).

-doc "`asobi_timer:info/1` for each active timer, keyed by timer id.".
-spec timers_info(phase_state()) -> #{binary() => map()}.
timers_info(#{active_timers := Timers}) ->
    maps:map(fun(_Id, T) -> asobi_timer:info(T) end, Timers).

-doc """
Whether all phases are complete. Returns `false` for `undefined` or any value
that is not a completed phase state.
""".
-spec is_complete(undefined | phase_state() | map()) -> boolean().
is_complete(undefined) -> false;
is_complete(#{complete := true}) -> true;
is_complete(_) -> false.

-doc """
A plain map describing the engine's status (`waiting`, `active` or
`complete`), current phase, and for an active phase its remaining time, config
and timers.
""".
-spec info(phase_state()) -> map().
info(#{complete := true}) ->
    #{status => complete, phase => undefined};
info(#{current_started := false} = PS) ->
    Phase = current_phase_def(PS),
    #{
        status => waiting,
        phase => maps:get(name, Phase),
        start_condition => format_condition(maps:get(start, Phase, prev_ended))
    };
info(PS) ->
    Phase = current_phase_def(PS),
    #{
        status => active,
        phase => maps:get(name, Phase),
        remaining_ms => remaining(PS),
        config => maps:get(config, Phase, #{}),
        timers => timers_info(PS)
    }.

format_condition({Type, Value}) ->
    #{type => Type, value => Value};
format_condition(Atom) when is_atom(Atom) ->
    Atom;
format_condition(Other) ->
    Other.

%% -------------------------------------------------------------------
%% Internal — waiting for phase start condition
%% -------------------------------------------------------------------

tick_waiting(DeltaMs, #{wait_elapsed := Elapsed} = PS) ->
    Phase = current_phase_def(PS),
    Elapsed1 = Elapsed + DeltaMs,
    case maps:get(start, Phase, prev_ended) of
        {timer, FallbackMs} when Elapsed1 >= FallbackMs ->
            start_current_phase(PS#{wait_elapsed => Elapsed1});
        _ ->
            {[], PS#{wait_elapsed => Elapsed1}}
    end.

%% -------------------------------------------------------------------
%% Internal — active phase ticking
%% -------------------------------------------------------------------

tick_active(DeltaMs, PS) ->
    %% Tick all active timers
    {TimerEvents, PS1} = tick_timers(DeltaMs, PS),

    %% Check phase duration
    Phase = current_phase_def(PS1),
    case maps:get(duration, Phase, infinity) of
        infinity ->
            {TimerEvents, PS1};
        _Duration ->
            Rem = maps:get(phase_remaining, PS1),
            Rem1 = Rem - DeltaMs,
            case Rem1 =< 0 of
                true ->
                    {TransEvents, PS2} = advance_phase(PS1#{phase_remaining => 0}),
                    {TimerEvents ++ TransEvents, PS2};
                false ->
                    {TimerEvents, PS1#{phase_remaining => Rem1}}
            end
    end.

tick_timers(DeltaMs, #{active_timers := Timers} = PS) ->
    {AllEvents, Timers1} = maps:fold(
        fun(TId, T, {Evts, Acc}) ->
            {TEvts, T1} = asobi_timer:tick(DeltaMs, T),
            {TEvts ++ Evts, Acc#{TId => T1}}
        end,
        {[], #{}},
        Timers
    ),
    {AllEvents, PS#{active_timers => Timers1}}.

%% -------------------------------------------------------------------
%% Internal — phase transitions
%% -------------------------------------------------------------------

start_current_phase(PS) ->
    Phase = current_phase_def(PS),
    PhaseName = maps:get(name, Phase),
    Duration = maps:get(duration, Phase, infinity),
    PhaseTimers = build_timers(maps:get(timers, Phase, [])),
    PS1 = PS#{
        current_started => true,
        wait_elapsed => 0,
        active_timers => PhaseTimers,
        phase_remaining => Duration
    },
    {[{phase_started, PhaseName}], PS1}.

advance_phase(PS) ->
    #{phases := Phases, current_index := Idx} = PS,
    Phase = current_phase_def(PS),
    PhaseName = maps:get(name, Phase),
    EndEvents = [{phase_ended, PhaseName}],

    NextIdx = Idx + 1,
    case NextIdx >= length(Phases) of
        true ->
            {EndEvents ++ [{all_phases_complete}], PS#{complete => true, active_timers => #{}}};
        false ->
            NextPhase =
                case lists:nth(NextIdx + 1, Phases) of
                    P when is_map(P) -> P
                end,
            PS1 = PS#{
                current_index => NextIdx,
                current_started => false,
                wait_elapsed => 0,
                active_timers => #{}
            },
            case maps:get(start, NextPhase, prev_ended) of
                prev_ended ->
                    {StartEvents, PS2} = start_current_phase(PS1),
                    {EndEvents ++ StartEvents, PS2};
                _ ->
                    {EndEvents, PS1}
            end
    end.

%% -------------------------------------------------------------------
%% Internal — helpers
%% -------------------------------------------------------------------

current_phase_def(#{phases := Phases, current_index := Idx}) ->
    lists:nth(Idx + 1, Phases).

-spec build_timers([term()]) -> #{binary() => asobi_timer:timer()}.
build_timers([]) ->
    #{};
build_timers([Config | Rest]) when is_map(Config) ->
    Type = maps:get(type, Config),
    Id = maps:get(id, Config),
    Timer =
        case Type of
            countdown -> asobi_timer:countdown(Config);
            conditional -> asobi_timer:conditional(Config);
            cycle -> asobi_timer:cycle(Config);
            scheduled -> asobi_timer:scheduled(Config)
        end,
    Acc = build_timers(Rest),
    case Id of
        IdBin when is_binary(IdBin) -> Acc#{IdBin => Timer}
    end;
build_timers([_ | Rest]) ->
    build_timers(Rest).
