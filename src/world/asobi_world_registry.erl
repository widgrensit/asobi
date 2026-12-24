-module(asobi_world_registry).

-moduledoc """
Node-local registry of world metadata keyed by world id. Worlds are found
across the cluster through `pg` (see `asobi_world_server:whereis/1`); this
registry only holds the metadata given to `register_world/2`.
""".

-behaviour(gen_server).

-export([start_link/0]).
-export([register_world/2, unregister_world/1, get_world/1, list_worlds/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-doc "Starts the registry, registered locally as `asobi_world_registry`.".
-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc "Stores `Meta` for `WorldId`, replacing any earlier entry. Asynchronous.".
-spec register_world(binary(), map()) -> ok.
register_world(WorldId, Meta) ->
    gen_server:cast(?MODULE, {register, WorldId, Meta}).

-doc "Removes `WorldId`'s entry. Asynchronous.".
-spec unregister_world(binary()) -> ok.
unregister_world(WorldId) ->
    gen_server:cast(?MODULE, {unregister, WorldId}).

-doc "The metadata registered for `WorldId`, or `error`.".
-spec get_world(binary()) -> {ok, map()} | error.
get_world(WorldId) ->
    case gen_server:call(?MODULE, {get, WorldId}) of
        {ok, M} when is_map(M) -> {ok, M};
        error -> error
    end.

-doc "The metadata of every registered world.".
-spec list_worlds() -> [map()].
list_worlds() ->
    narrow_map_list(gen_server:call(?MODULE, list)).

-spec narrow_map_list(term()) -> [map()].
narrow_map_list([]) -> [];
narrow_map_list([M | Rest]) when is_map(M) -> [M | narrow_map_list(Rest)].

-doc false.
-spec init([]) -> {ok, map()}.
init([]) ->
    {ok, #{worlds => #{}}}.

-doc false.
-spec handle_call(term(), gen_server:from(), map()) -> {reply, term(), map()}.
handle_call({get, WorldId}, _From, #{worlds := Worlds} = State) ->
    case Worlds of
        #{WorldId := Meta} -> {reply, {ok, Meta}, State};
        _ -> {reply, error, State}
    end;
handle_call(list, _From, #{worlds := Worlds} = State) ->
    {reply, maps:values(Worlds), State};
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_request}, State}.

-doc false.
-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast({register, WorldId, Meta}, #{worlds := Worlds} = State) ->
    {noreply, State#{worlds => Worlds#{WorldId => Meta}}};
handle_cast({unregister, WorldId}, #{worlds := Worlds} = State) ->
    {noreply, State#{worlds => maps:remove(WorldId, Worlds)}};
handle_cast(_Msg, State) ->
    {noreply, State}.

-doc false.
-spec handle_info(term(), map()) -> {noreply, map()}.
handle_info(_Info, State) ->
    {noreply, State}.
