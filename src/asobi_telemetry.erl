-module(asobi_telemetry).
-moduledoc """
asobi's `telemetry` events, one emitter function per event.

Every event carries a `count` measurement. `events/0` is the full list of event
names, for a consumer that attaches to the whole surface; `setup/0` attaches a
handler that logs each event at debug level. See the
[Observability](observability.md) guide for what each event means and which
metadata is safe as a metric label.
""".
-include_lib("kernel/include/logger.hrl").

-export([setup/0]).
-export([match_started/2, match_finished/3, match_player_joined/2, match_player_left/2]).
-export([world_started/2, world_finished/3, world_player_joined/2, world_player_left/2]).
-export([world_phase_changed/3, world_tick/4]).
-export([zone_opened/2, zone_closed/2, zone_tick_skipped/2]).
-export([zone_cold/2, zone_hot/2]).
-export([lua_state_size/2]).
-export([
    matchmaker_queued/2,
    matchmaker_deduped/2,
    matchmaker_removed/2,
    matchmaker_formed/3,
    matchmaker_failed/2,
    matchmaker_dropped/2
]).
-export([session_connected/1, session_disconnected/2]).
-export([
    ws_connected/0,
    ws_disconnected/0,
    ws_message_in/1,
    ws_message_out/1,
    ws_connect_rate_limited/1,
    join_rate_limited/1,
    rehome_rate_limited/1,
    ws_idle_auth_timeout/0,
    ws_origin_rejected/0,
    ws_legacy_input_unwrap/0,
    binary_wire_refused/1
]).
-export([anticheat_violation/3]).
-export([game_error/1, game_error/2]).

-doc """
A category of game-code error, the `kind` of an `[asobi, error]` event.

A fixed literal set on purpose: a kind is never derived from untrusted input.
""".
-type game_error_kind() ::
    lua_error
    | unknown_spawn_template
    | zone_unavailable
    | no_input_handler
    | batch_contract
    | unknown_outcome
    | input_rejected
    | invalid_consumed_seq
    | effect_queue_full
    | no_effect_handler
    | bad_effects_return
    | bad_zone_busy
    | bad_zone_dirty
    | join_no_live_session.
-export_type([game_error_kind/0]).
-export([economy_transaction/4, store_purchase/3]).
-export([chat_message_sent/2]).
-export([vote_started/2, vote_cast/2, vote_resolved/3]).
-export([auth_cache_hit/1, auth_cache_miss/1, auth_cache_sweep/0]).
-export([handle_event/4]).
-export([events/0]).

-doc """
Every event name this module emits - the surface locked by ADR 0005
(`docs/adr/0005-telemetry-event-surface.md`).

Exported so a consumer attaches to the whole surface without restating it.
Restating it is what let the built-in debug logger and `opentelemetry_asobi`
both drift to the same stale 24-name subset, leaving the failure and abuse
signals (rate limits, anticheat, `[asobi, error]`) invisible in dev (#312).
`asobi_telemetry_tests` asserts this list against the names actually passed
to `telemetry:execute/3` in this module, so the two cannot drift again.
""".
-spec events() -> [telemetry:event_name()].
events() ->
    %% The datagram plane's events are defined in the gateway application, which
    %% is a release of its own and cannot call into this one. Folded in here so
    %% an operator still has a single list to attach to.
    [
        [asobi, match, started],
        [asobi, match, finished],
        [asobi, match, player_joined],
        [asobi, match, player_left],
        [asobi, world, started],
        [asobi, world, finished],
        [asobi, world, player_joined],
        [asobi, world, player_left],
        [asobi, world, phase_changed],
        [asobi, world, tick],
        [asobi, zone, opened],
        [asobi, zone, closed],
        [asobi, zone, tick_skipped],
        [asobi, zone, cold],
        [asobi, zone, hot],
        [asobi, lua, state],
        [asobi, matchmaker, queued],
        [asobi, matchmaker, deduped],
        [asobi, matchmaker, removed],
        [asobi, matchmaker, formed],
        [asobi, matchmaker, failed],
        [asobi, matchmaker, dropped],
        [asobi, session, connected],
        [asobi, session, disconnected],
        [asobi, ws, connected],
        [asobi, ws, disconnected],
        [asobi, ws, message_in],
        [asobi, ws, message_out],
        [asobi, wire, binary_refused],
        [asobi, ws, connect_rate_limited],
        [asobi, ws, idle_auth_timeout],
        [asobi, ws, origin_rejected],
        [asobi, ws, legacy_input_unwrap],
        [asobi, join, rate_limited],
        [asobi, rehome, rate_limited],
        [asobi, anticheat, violation],
        [asobi, error],
        [asobi, economy, transaction],
        [asobi, store, purchase],
        [asobi, chat, message_sent],
        [asobi, vote, started],
        [asobi, vote, cast],
        [asobi, vote, resolved],
        [asobi, auth_cache, hit],
        [asobi, auth_cache, miss],
        [asobi, auth_cache, sweep]
    ] ++ asobi_dgram_telemetry:events().

-doc """
Attaches a handler to every event in `events/0` that logs it at debug level.
Called once at application start.
""".
-spec setup() -> ok.
setup() ->
    ok = telemetry:attach_many(
        <<"asobi-metrics-logger">>,
        events(),
        fun ?MODULE:handle_event/4,
        #{}
    ),
    ok.

%% --- Match Events ---

-doc "Emits `[asobi, match, started]`. Metadata `match_id`, `mode`.".
-spec match_started(binary(), binary() | undefined) -> ok.
match_started(MatchId, Mode) ->
    telemetry:execute([asobi, match, started], #{count => 1}, #{
        match_id => MatchId, mode => Mode
    }).

-doc """
Emits `[asobi, match, finished]` with `duration_ms`. Metadata `match_id`,
`result`.
""".
-spec match_finished(binary(), pos_integer(), map()) -> ok.
match_finished(MatchId, DurationMs, Result) ->
    telemetry:execute([asobi, match, finished], #{duration_ms => DurationMs, count => 1}, #{
        match_id => MatchId, result => Result
    }).

-doc "Emits `[asobi, match, player_joined]`. Metadata `match_id`, `player_id`.".
-spec match_player_joined(binary(), binary()) -> ok.
match_player_joined(MatchId, PlayerId) ->
    telemetry:execute([asobi, match, player_joined], #{count => 1}, #{
        match_id => MatchId, player_id => PlayerId
    }).

-doc "Emits `[asobi, match, player_left]`. Metadata `match_id`, `player_id`.".
-spec match_player_left(binary(), binary()) -> ok.
match_player_left(MatchId, PlayerId) ->
    telemetry:execute([asobi, match, player_left], #{count => 1}, #{
        match_id => MatchId, player_id => PlayerId
    }).

%% --- World Events ---

-doc "Emits `[asobi, world, started]`. Metadata `world_id`, `mode`.".
-spec world_started(binary(), binary() | undefined) -> ok.
world_started(WorldId, Mode) ->
    telemetry:execute([asobi, world, started], #{count => 1}, #{
        world_id => WorldId, mode => Mode
    }).

-doc """
Emits `[asobi, world, finished]` with `duration_ms`. Metadata `world_id`,
`result`.
""".
-spec world_finished(binary(), pos_integer(), map()) -> ok.
world_finished(WorldId, DurationMs, Result) ->
    telemetry:execute([asobi, world, finished], #{duration_ms => DurationMs, count => 1}, #{
        world_id => WorldId, result => Result
    }).

-doc "Emits `[asobi, world, player_joined]`. Metadata `world_id`, `player_id`.".
-spec world_player_joined(binary(), binary()) -> ok.
world_player_joined(WorldId, PlayerId) ->
    telemetry:execute([asobi, world, player_joined], #{count => 1}, #{
        world_id => WorldId, player_id => PlayerId
    }).

-doc "Emits `[asobi, world, player_left]`. Metadata `world_id`, `player_id`.".
-spec world_player_left(binary(), binary()) -> ok.
world_player_left(WorldId, PlayerId) ->
    telemetry:execute([asobi, world, player_left], #{count => 1}, #{
        world_id => WorldId, player_id => PlayerId
    }).

-doc """
Emits `[asobi, world, phase_changed]`. Metadata `world_id`, `from_phase`,
`to_phase`.
""".
-spec world_phase_changed(binary(), binary(), binary()) -> ok.
world_phase_changed(WorldId, FromPhase, ToPhase) ->
    telemetry:execute([asobi, world, phase_changed], #{count => 1}, #{
        world_id => WorldId, from_phase => FromPhase, to_phase => ToPhase
    }).

-doc """
asobi#313: how long a world tick took, sampled.

A world tick is the fan-out to every zone plus the fan-in of their
`tick_done` replies, so this is the saturation signal that degrades first
under entity load. Emitting it at the world tick rate (20 Hz by default) is
too hot for a raw sink, so `asobi_world_ticker` samples roughly once a second
and carries `max_duration_ms` - the worst tick in the sampled window -
alongside the sampled tick's own `duration_ms`. Alert on the max; a sampled
duration alone hides exactly the spikes worth paging on.

`zone_count` is how many zones that tick fanned out to. `world_id` is
unbounded (one per live world) - never a metric label.
""".
-spec world_tick(binary() | undefined, non_neg_integer(), non_neg_integer(), non_neg_integer()) ->
    ok.
world_tick(WorldId, DurationMs, MaxDurationMs, ZoneCount) ->
    telemetry:execute(
        [asobi, world, tick],
        #{
            duration_ms => DurationMs,
            max_duration_ms => MaxDurationMs,
            zone_count => ZoneCount,
            count => 1
        },
        #{world_id => WorldId}
    ).

-doc """
asobi#313: a zone process started. Zones are lazy, so live-zone count is not
derivable from world count; pair this with `zone_closed/2` and track the
difference as a gauge. Both metadata keys are unbounded - never a label.
""".
-spec zone_opened(binary() | undefined, {integer(), integer()}) -> ok.
zone_opened(WorldId, Coords) ->
    telemetry:execute([asobi, zone, opened], #{count => 1}, #{
        world_id => WorldId, coords => Coords
    }).

-doc "asobi#313: a zone process went away (reaped, crashed, or world shutdown). See `zone_opened/2`.".
-spec zone_closed(binary() | undefined, {integer(), integer()}) -> ok.
zone_closed(WorldId, Coords) ->
    telemetry:execute([asobi, zone, closed], #{count => 1}, #{
        world_id => WorldId, coords => Coords
    }).

-doc """
asobi#543: a zone stopped simulating at full rate, because it has no entities,
no queued input, no live entity timer and no pending respawn. It now ticks once
every `cold_tick_divisor` ticks until something gives it work.

Pair with `zone_hot/2` and track the difference as a gauge: on a large lazy
world most zones should be cold most of the time, and a world where none are is
a world paying the full per-callback cost for empty space. The direction that
needs an alert is the other one - a zone that goes cold and never comes back is
a zone that has stopped responding to the players in it.

Both metadata keys are unbounded - never a label, same as `zone_opened/2`.
""".
-spec zone_cold(binary() | undefined, {integer(), integer()}) -> ok.
zone_cold(WorldId, Coords) ->
    telemetry:execute([asobi, zone, cold], #{count => 1}, #{
        world_id => WorldId, coords => Coords
    }).

-doc "asobi#543: a cold zone was given work and is back at full tick rate. See `zone_cold/2`.".
-spec zone_hot(binary() | undefined, {integer(), integer()}) -> ok.
zone_hot(WorldId, Coords) ->
    telemetry:execute([asobi, zone, hot], #{count => 1}, #{
        world_id => WorldId, coords => Coords
    }).

-doc """
asobi#426: `count` zones were skipped by this world tick because they had not
yet retired the previous one.

This is the back-pressure signal. A steady trickle is a world running close to
its tick budget; a count that climbs toward the world's zone count and stays
there is a world that can no longer keep up, and before #426 the only symptom
of that was CPU. Unlike `world_tick/4` this is **not** sampled - it is emitted
only on a tick that actually skipped, so a healthy world emits nothing at all.
""".
-spec zone_tick_skipped(binary() | undefined, pos_integer()) -> ok.
zone_tick_skipped(WorldId, Count) ->
    telemetry:execute([asobi, zone, tick_skipped], #{count => Count}, #{world_id => WorldId}).

-doc """
asobi#536: how large the Luerl state behind one Lua bridge (a zone, a world or
a match) has grown, sampled by `asobi_lua_loader:collect_state/1` roughly once
a second per bridge (`asobi_lua.state_sample_interval_ms`).

This is the number that decides what a Lua tick costs. `asobi_lua_loader`
copies the whole state into the eval worker on every bounded callback, at
roughly 7 ms per MB, so a state that reaches tens of MB pushes a zone past its
tick budget on its own - with no other symptom than CPU and, eventually, dead
zones.

Metadata is `#{script, kind, world_id | match_id | bot_id, coords}`. `script`
and `kind` (`zone | world | match | bot`) are label-safe; the identifiers and
`coords` are unbounded and must never be a label. One event is emitted per
bridge *process*, so a world with a hundred live zones produces a hundred
series - key them on `coords`, or the last zone to report overwrites every other
one and the result reads as a single flapping gauge. A bot carries `bot_id` and
`match_id` but is not separable that way: a bot id is minted per bot instance
with a random discriminator and is never reused, so it is a correlation aid in a
trace, never a label. Group a match's bots on `match_id`.

Alert on the trend, not a threshold. A healthy zone's state is flat; one that
climbs across a session is a script holding more alive between callbacks than
the collector can reclaim.
""".
-spec lua_state_size(map(), non_neg_integer()) -> ok.
lua_state_size(Meta, Words) when is_map(Meta) ->
    telemetry:execute(
        [asobi, lua, state],
        %% `count` is in here because ADR 0005's conventions say every event
        %% carries it, and an exporter written against that convention finds
        %% nothing without it - even the other gauge-shaped event,
        %% `[asobi, world, tick]`, carries one.
        #{words => Words, bytes => Words * erlang:system_info(wordsize), count => 1},
        Meta
    ).

%% --- Matchmaker Events ---

-doc """
Emits `[asobi, matchmaker, queued]`: a player joined the queue. Metadata
`player_id`, `mode`.
""".
-spec matchmaker_queued(binary(), binary() | undefined) -> ok.
matchmaker_queued(PlayerId, Mode) ->
    telemetry:execute([asobi, matchmaker, queued], #{count => 1}, #{
        player_id => PlayerId, mode => Mode
    }).

-doc """
Emits `[asobi, matchmaker, deduped]`: a matchmaker add returned the player's
existing ticket for the mode instead of minting a new one. Metadata
`player_id`, `mode`.

A hint rather than a diagnosis: a double-tapped "find match" dedupes exactly
like two clients sharing an identity.
""".
-spec matchmaker_deduped(binary(), binary()) -> ok.
matchmaker_deduped(PlayerId, Mode) ->
    telemetry:execute([asobi, matchmaker, deduped], #{count => 1}, #{
        player_id => PlayerId, mode => Mode
    }).

-doc """
Emits `[asobi, matchmaker, removed]`: a ticket left the queue. Metadata
`player_id`, `reason`.
""".
-spec matchmaker_removed(binary(), atom()) -> ok.
matchmaker_removed(PlayerId, Reason) ->
    telemetry:execute([asobi, matchmaker, removed], #{count => 1}, #{
        player_id => PlayerId, reason => Reason
    }).

-doc """
A ticket that was matched but could not be seated.

Distinct from `[asobi, error]` on purpose: a player disconnecting while queued
is routine, not a game-code fault, and on mobile it is the ordinary consequence
of backgrounding the app or moving between networks. Counting it as an error
would make the node's error rate track connection churn.

`mode` is label-safe on the same grounds as the other matchmaker events;
`reason` is a bounded atom.
""".
-spec matchmaker_dropped(binary(), atom()) -> ok.
matchmaker_dropped(Mode, Reason) ->
    telemetry:execute([asobi, matchmaker, dropped], #{count => 1}, #{
        mode => Mode, reason => Reason
    }).

-doc """
Emits `[asobi, matchmaker, formed]` with `player_count` and `wait_ms`, the
group's average time in the queue: a match was formed and started. Metadata
`mode`.
""".
-spec matchmaker_formed(binary(), pos_integer(), pos_integer()) -> ok.
matchmaker_formed(Mode, PlayerCount, WaitMs) ->
    telemetry:execute(
        [asobi, matchmaker, formed],
        #{
            player_count => PlayerCount, wait_ms => WaitMs, count => 1
        },
        #{mode => Mode}
    ).

-doc """
Emits `[asobi, matchmaker, failed]` with `player_count`: the match or world
for a matched group could not be started, or joining its players to it crashed.
Metadata `mode`.
""".
-spec matchmaker_failed(binary(), non_neg_integer()) -> ok.
matchmaker_failed(Mode, PlayerCount) ->
    telemetry:execute(
        [asobi, matchmaker, failed],
        #{player_count => PlayerCount, count => 1},
        #{mode => Mode}
    ).

%% --- Session Events ---

-doc "Emits `[asobi, session, connected]`. Metadata `player_id`.".
-spec session_connected(binary()) -> ok.
session_connected(PlayerId) ->
    telemetry:execute([asobi, session, connected], #{count => 1}, #{
        player_id => PlayerId
    }).

-doc """
Emits `[asobi, session, disconnected]` with `duration_ms`, the session's length.
Metadata `player_id`.
""".
-spec session_disconnected(binary(), pos_integer()) -> ok.
session_disconnected(PlayerId, DurationMs) ->
    telemetry:execute(
        [asobi, session, disconnected],
        #{
            duration_ms => DurationMs, count => 1
        },
        #{player_id => PlayerId}
    ).

%% --- WebSocket Events ---

-doc "Emits `[asobi, ws, connected]`: a WebSocket connection opened.".
-spec ws_connected() -> ok.
ws_connected() ->
    telemetry:execute([asobi, ws, connected], #{count => 1}, #{}).

-doc "Emits `[asobi, ws, disconnected]`: a WebSocket connection closed.".
-spec ws_disconnected() -> ok.
ws_disconnected() ->
    telemetry:execute([asobi, ws, disconnected], #{count => 1}, #{}).

-doc "asobi#193: a player hit the per-identity join rate cap.".
-spec join_rate_limited(binary()) -> ok.
join_rate_limited(PlayerId) ->
    telemetry:execute(
        [asobi, join, rate_limited], #{count => 1}, #{player_id => PlayerId}
    ).

-doc """
A `world.tick` the binary encoder refused, sent as text instead.

Not a correctness failure on its own - a client that negotiated binary still
handles text - but a sustained rate is one: an entity introduced by a text frame
carries no slot, so it stays unbound on every binary client and its pose
datagrams are dropped there (asobi#510). `reason` is `dict_too_large` for a frame
past the 32 field names the dictionary can index, `unencodable_field` for a list
or map where the wire carries scalars, `bad_field_name` and `bad_entity_id` for a
name or id that is not text or is past 255 bytes, `ambiguous_field_name` for two
names that collide once atoms are rendered as text, `value_too_large` for a string
past 65535 bytes, and `no_slot` for a slot map that has drifted from the
baseline.
""".
-spec binary_wire_refused(atom()) -> ok.
binary_wire_refused(Reason) ->
    telemetry:execute([asobi, wire, binary_refused], #{count => 1}, #{reason => Reason}).

-doc """
Emits `[asobi, ws, connect_rate_limited]`: a WebSocket connect was refused by
the per-IP rate limit. Metadata `peer_ip`.
""".
-spec ws_connect_rate_limited(binary()) -> ok.
ws_connect_rate_limited(PeerIp) ->
    telemetry:execute(
        [asobi, ws, connect_rate_limited], #{count => 1}, #{peer_ip => PeerIp}
    ).

-doc """
asobi#248: a player hit the per-identity or global zone-crossing rate cap.
Fires per denied crossing - the denied entity is clamped back inside its
current zone (private, see asobi_zone's clamp_to_zone/3), but under
sustained input the crossing is still re-detected (and re-denied) every
tick, so a client thrashing a boundary can drive this at up to the world
tick rate. Aggregate this; do not use `player_id` as a metric label.
""".
-spec rehome_rate_limited(binary()) -> ok.
rehome_rate_limited(PlayerId) ->
    telemetry:execute(
        [asobi, rehome, rate_limited], #{count => 1}, #{player_id => PlayerId}
    ).

-doc """
Emits `[asobi, ws, idle_auth_timeout]`: a WebSocket connection was closed for
not authenticating in time.
""".
-spec ws_idle_auth_timeout() -> ok.
ws_idle_auth_timeout() ->
    telemetry:execute([asobi, ws, idle_auth_timeout], #{count => 1}, #{}).

-doc "#160: a WS upgrade was rejected by the Origin allowlist.".
-spec ws_origin_rejected() -> ok.
ws_origin_rejected() ->
    telemetry:execute([asobi, ws, origin_rejected], #{count => 1}, #{}).

-doc """
Emits `[asobi, ws, legacy_input_unwrap]`: a client sent input wrapped as a sole
`data` key, the deprecated compatibility shape.
""".
-spec ws_legacy_input_unwrap() -> ok.
ws_legacy_input_unwrap() ->
    telemetry:execute([asobi, ws, legacy_input_unwrap], #{count => 1}, #{}).

-doc "Emits `[asobi, anticheat, violation]`. Metadata `player_id`, `type`, `details`.".
-spec anticheat_violation(binary(), atom(), map()) -> ok.
anticheat_violation(PlayerId, Type, Details) ->
    telemetry:execute(
        [asobi, anticheat, violation],
        #{count => 1},
        #{player_id => PlayerId, type => Type, details => Details}
    ).

-doc """
Emit `[asobi, error]` for a game-code error - the game author's logic failing,
e.g. a Lua callback raising. `count => 1`, metadata `#{kind, details}`.

`details` is passed verbatim to every attached handler (which may log or export
it), so emitters MUST keep it bounded and free of sensitive data: no raw player
input, secrets, PII, or file-system paths, and no unbounded values (truncate a
message, classify the reason - never pass a raw luerl/error term, which can
embed interpolated player input). Consumers should aggregate on `kind` only, not
on `details` (this event can fire at high frequency).
""".
-spec game_error(game_error_kind(), map()) -> ok.
game_error(Kind, Details) ->
    telemetry:execute([asobi, error], #{count => 1}, #{kind => Kind, details => Details}).

-doc "Emit `[asobi, error]` with no extra context. See `game_error/2`.".
-spec game_error(game_error_kind()) -> ok.
game_error(Kind) ->
    game_error(Kind, #{}).

-doc "Emits `[asobi, ws, message_in]` for an inbound WebSocket message. Metadata `type`.".
-spec ws_message_in(binary()) -> ok.
ws_message_in(Type) ->
    telemetry:execute([asobi, ws, message_in], #{count => 1}, #{type => Type}).

-doc """
Emits `[asobi, ws, message_out]` for an outbound WebSocket message. Metadata
`type`.
""".
-spec ws_message_out(binary()) -> ok.
ws_message_out(Type) ->
    telemetry:execute([asobi, ws, message_out], #{count => 1}, #{type => Type}).

%% --- Economy Events ---

-doc """
Emits `[asobi, economy, transaction]` with `amount`. Metadata `player_id`,
`currency`, `reason`.
""".
-spec economy_transaction(binary(), binary(), integer(), binary()) -> ok.
economy_transaction(PlayerId, Currency, Amount, Reason) ->
    telemetry:execute([asobi, economy, transaction], #{amount => Amount, count => 1}, #{
        player_id => PlayerId, currency => Currency, reason => Reason
    }).

-doc "Emits `[asobi, store, purchase]` with `cost`. Metadata `player_id`, `item_id`.".
-spec store_purchase(binary(), binary(), integer()) -> ok.
store_purchase(PlayerId, ItemId, Cost) ->
    telemetry:execute([asobi, store, purchase], #{cost => Cost, count => 1}, #{
        player_id => PlayerId, item_id => ItemId
    }).

%% --- Chat Events ---

-doc "Emits `[asobi, chat, message_sent]`. Metadata `channel_id`, `sender_id`.".
-spec chat_message_sent(binary(), binary()) -> ok.
chat_message_sent(ChannelId, SenderId) ->
    telemetry:execute([asobi, chat, message_sent], #{count => 1}, #{
        channel_id => ChannelId, sender_id => SenderId
    }).

%% --- Vote Events ---

-doc "Emits `[asobi, vote, started]`. Metadata `vote_id`, `method`.".
-spec vote_started(binary(), binary()) -> ok.
vote_started(VoteId, Method) ->
    telemetry:execute([asobi, vote, started], #{count => 1}, #{
        vote_id => VoteId, method => Method
    }).

-doc "Emits `[asobi, vote, cast]`. Metadata `vote_id`, `player_id`.".
-spec vote_cast(binary(), binary()) -> ok.
vote_cast(VoteId, PlayerId) ->
    telemetry:execute([asobi, vote, cast], #{count => 1}, #{
        vote_id => VoteId, player_id => PlayerId
    }).

-doc "Emits `[asobi, vote, resolved]` with `duration_ms`. Metadata `vote_id`, `result`.".
-spec vote_resolved(binary(), pos_integer(), map()) -> ok.
vote_resolved(VoteId, DurationMs, Result) ->
    telemetry:execute([asobi, vote, resolved], #{duration_ms => DurationMs, count => 1}, #{
        vote_id => VoteId, result => Result
    }).

%% --- Auth Cache Events ---

-doc "Emits `[asobi, auth_cache, hit]`. Metadata `kind`, `positive` or `negative`.".
-spec auth_cache_hit(positive | negative) -> ok.
auth_cache_hit(Kind) ->
    telemetry:execute([asobi, auth_cache, hit], #{count => 1}, #{kind => Kind}).

-doc "Emits `[asobi, auth_cache, miss]`. Metadata `kind`, `positive` or `negative`.".
-spec auth_cache_miss(positive | negative) -> ok.
auth_cache_miss(Kind) ->
    telemetry:execute([asobi, auth_cache, miss], #{count => 1}, #{kind => Kind}).

-doc "Emits `[asobi, auth_cache, sweep]`: the auth cache swept its expired entries.".
-spec auth_cache_sweep() -> ok.
auth_cache_sweep() ->
    telemetry:execute([asobi, auth_cache, sweep], #{count => 1}, #{}).

%% --- Internal ---

-doc false.
-spec handle_event(
    telemetry:event_name(),
    telemetry:event_measurements(),
    telemetry:event_metadata(),
    telemetry:handler_config()
) -> ok.
handle_event(EventName, Measurements, Metadata, _Config) ->
    %% Macro, not logger:debug/1: the macro's logger:allow/2 guard skips building
    %% this report entirely when debug is off. This runs synchronously inside the
    %% emitting process, which for the matchmaker events is its message loop.
    ?LOG_DEBUG(#{
        msg => ~"telemetry_event",
        event => EventName,
        measurements => Measurements,
        metadata => Metadata
    }),
    ok.
