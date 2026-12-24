-module(asobi_zone_snapshotter).

-moduledoc """
Batched asynchronous writer for zone snapshots. `snapshot/1` keeps only the
latest snapshot per zone and the pending set is upserted into
`m:asobi_zone_snapshot` every second. A write that fails or crashes is logged
and costs only that zone's snapshot for that round.
""".

-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([start_link/0]).
-export([snapshot/1, snapshot_sync/1, delete_world/1]).
-export([load_snapshots/1, load_snapshot/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-define(FLUSH_INTERVAL, 1000).

%% --- Public API ---

-doc "Starts the snapshotter, registered locally as `asobi_zone_snapshotter`.".
-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc """
Queues a zone snapshot for the next flush, replacing any pending snapshot of
the same zone. `Data` needs `world_id` and `coords` and may carry
`entities`, `zone_state`, `entity_timers`, `spawner_state` and `tick`.
""".
-spec snapshot(map()) -> ok.
snapshot(Data) ->
    gen_server:cast(?MODULE, {snapshot, Data}).

-doc """
Writes a zone snapshot now and waits for it, up to 10 seconds. Takes the
same `Data` as `snapshot/1`.
""".
-spec snapshot_sync(map()) -> ok.
snapshot_sync(Data) ->
    ok = gen_server:call(?MODULE, {snapshot_sync, Data}, 10000).

-doc "Deletes every snapshot of a world. Asynchronous.".
-spec delete_world(binary()) -> ok.
delete_world(WorldId) ->
    gen_server:cast(?MODULE, {delete_world, WorldId}).

-doc "Every zone snapshot row of a world, keyed by `{ZoneX, ZoneY}`.".
-spec load_snapshots(binary()) -> {ok, map()} | {error, term()}.
load_snapshots(WorldId) ->
    Q = kura_query:where(kura_query:from(asobi_zone_snapshot), {world_id, WorldId}),
    case asobi_repo:all(Q) of
        {ok, Rows} ->
            {ok, rows_to_map(Rows, #{})};
        {error, _} = Err ->
            Err
    end.

%% Load a single zone's snapshot. Used on cold (lazy/reaped) zone start so the
%% load runs in the zone process rather than scanning the whole world.
-doc "The snapshot row of one zone, or `{error, not_found}`.".
-spec load_snapshot(binary(), {integer(), integer()}) ->
    {ok, map()} | {error, not_found} | {error, term()}.
load_snapshot(WorldId, {ZX, ZY}) ->
    Q = kura_query:limit(
        kura_query:where(
            kura_query:where(
                kura_query:where(
                    kura_query:from(asobi_zone_snapshot), {world_id, WorldId}
                ),
                {zone_x, ZX}
            ),
            {zone_y, ZY}
        ),
        1
    ),
    case asobi_repo:all(Q) of
        {ok, [Row | _]} -> {ok, Row};
        {ok, []} -> {error, not_found};
        {error, _} = Err -> Err
    end.

-spec rows_to_map([map()], map()) -> map().
rows_to_map([], Acc) ->
    Acc;
rows_to_map([#{zone_x := ZX, zone_y := ZY} = Row | Rest], Acc) ->
    rows_to_map(Rest, Acc#{{ZX, ZY} => Row}).

%% --- gen_server callbacks ---

-doc false.
-spec init([]) -> {ok, map()}.
init([]) ->
    erlang:send_after(?FLUSH_INTERVAL, self(), flush),
    {ok, #{pending => #{}}}.

-doc false.
-spec handle_call(term(), gen_server:from(), map()) -> {reply, term(), map()}.
handle_call({snapshot_sync, Data}, _From, State) ->
    safe_write_snapshot(Data),
    {reply, ok, State};
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_request}, State}.

-doc false.
-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast({snapshot, Data}, #{pending := Pending} = State) when is_map(Data) ->
    Key = {maps:get(world_id, Data), maps:get(coords, Data)},
    {noreply, State#{pending => Pending#{Key => Data}}};
handle_cast({delete_world, WorldId}, State) ->
    do_delete_world(WorldId),
    {noreply, State};
handle_cast(_Msg, State) ->
    {noreply, State}.

-doc false.
-spec handle_info(term(), map()) -> {noreply, map()}.
handle_info(flush, #{pending := Pending} = State) ->
    maps:foreach(fun(_Key, Data) -> safe_write_snapshot(Data) end, Pending),
    erlang:send_after(?FLUSH_INTERVAL, self(), flush),
    {noreply, State#{pending => #{}}};
handle_info(_Info, State) ->
    {noreply, State}.

%% --- Internal ---

%% One poison zone (e.g. a game_state term jsonb cannot encode) must not crash
%% the snapshotter or drop every other zone in the same flush. Isolate each
%% write; a failure costs only that zone's snapshot this round.
safe_write_snapshot(Data) ->
    try
        write_snapshot(Data)
    catch
        Class:Reason:Stacktrace ->
            ?LOG_WARNING(#{
                event => zone_snapshot_write_crashed,
                world_id => maps:get(world_id, Data, undefined),
                coords => maps:get(coords, Data, undefined),
                class => Class,
                reason => Reason,
                stacktrace => Stacktrace
            }),
            ok
    end.

write_snapshot(#{world_id := WorldId, coords := {ZX, ZY}} = Data) ->
    Entities = maps:get(entities, Data, #{}),
    ZoneState = maps:get(zone_state, Data, #{}),
    EntityTimers = maps:get(entity_timers, Data, #{}),
    SpawnerState = maps:get(spawner_state, Data, #{}),
    Tick = maps:get(tick, Data, 0),
    %% kura's `utc_datetime` cast wants a calendar:datetime() tuple, not a
    %% raw millisecond integer; passing an integer rejects the changeset
    %% with `cannot cast to utc_datetime` and the row is silently dropped.
    Now = calendar:system_time_to_universal_time(
        erlang:system_time(millisecond), millisecond
    ),
    Fields = #{
        id => asobi_id:generate(),
        world_id => WorldId,
        zone_x => ZX,
        zone_y => ZY,
        entities => Entities,
        zone_state => ZoneState,
        entity_timers => EntityTimers,
        spawner_state => SpawnerState,
        tick => Tick,
        snapshot_at => Now
    },
    AllFields = [
        id,
        world_id,
        zone_x,
        zone_y,
        entities,
        zone_state,
        entity_timers,
        spawner_state,
        tick,
        snapshot_at
    ],
    CS = kura_changeset:cast(asobi_zone_snapshot, #{}, Fields, AllFields),
    ConflictFields = [entities, zone_state, entity_timers, spawner_state, tick, snapshot_at],
    %% kura's `create_index ... unique => true` emits a unique INDEX,
    %% not a CONSTRAINT — so postgres accepts `ON CONFLICT (cols)` but
    %% not `ON CONFLICT ON CONSTRAINT name`. Match by column list.
    Opts = #{
        on_conflict => {
            {columns, [world_id, zone_x, zone_y]}, {replace, ConflictFields}
        }
    },
    case asobi_repo:insert(CS, Opts) of
        {ok, _} ->
            ok;
        {error, Reason} ->
            ?LOG_WARNING(#{event => zone_snapshot_write_failed, reason => Reason}),
            ok
    end.

do_delete_world(WorldId) ->
    Q = kura_query:where(kura_query:from(asobi_zone_snapshot), {world_id, WorldId}),
    case asobi_repo:delete_all(Q) of
        {ok, _} ->
            ok;
        {error, Reason} ->
            ?LOG_WARNING(#{event => zone_snapshot_cleanup_failed, reason => Reason}),
            ok
    end.
