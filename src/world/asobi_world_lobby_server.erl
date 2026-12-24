-module(asobi_world_lobby_server).
-moduledoc """
Single point of serialization for `asobi_world_lobby:find_or_create/1`.

The naive `find_or_create` implementation has a TOCTOU race: two
clients calling at the same time both see `list_worlds(...) = []`
because neither has finished `create_world/1` yet, and both end up
spawning a new world for the same mode. Customer-visible symptom:
two players opening barrow at the same instant land in different
hub worlds and never see each other.

This gen_server forces all `find_or_create` calls through a single
process. The handler runs the existing `list_worlds` + `create_world`
sequence atomically with respect to other callers, so the second
caller sees the world the first one just spawned.

Calls are sequential, but `create_world/1` is the slowest step and
takes <100ms in practice; for the small number of distinct modes a
typical deployment supports, the queue stays empty.

It also owns the protected ETS table backing the cached discovery
listings for both worlds and matches. Callers read the table directly
(protected reads); only this server writes, via `cache_listing/3`.
""".
-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([start_link/0, find_or_create/1, find_or_create/2, cache_listing/3]).
-export([find_or_create_match/2]).
-export([init/1, handle_call/3, handle_cast/2]).

-define(CALL_TIMEOUT, 30000).
-define(LIST_CACHE_TAB, asobi_world_lobby_cache).

-doc "Starts the lobby server, registered locally as `asobi_world_lobby_server`.".
-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc """
Atomic version of `asobi_world_lobby:find_or_create/1`. Public
callers should always go through this — calling the inner function
directly is racy.
""".
-spec find_or_create(binary()) -> {ok, pid(), map()} | {error, term()}.
find_or_create(Mode) ->
    find_or_create(Mode, undefined).

-doc """
`find_or_create/1` on behalf of `PlayerId`, which the world lobby uses to
apply its per-player limit on world creation. `undefined` means no player.
""".
-spec find_or_create(binary(), binary() | undefined) ->
    {ok, pid(), map()} | {error, term()}.
find_or_create(Mode, PlayerId) ->
    case gen_server:call(?MODULE, {find_or_create, Mode, PlayerId}, ?CALL_TIMEOUT) of
        {ok, Pid, Meta} when is_pid(Pid), is_map(Meta) -> {ok, Pid, Meta};
        {error, Reason} -> {error, Reason};
        Other -> {error, {unexpected_reply, Other}}
    end.

-doc """
Atomic `asobi_match_lobby:find_or_create_unsafe/2`. Matches serialize through
the same process as worlds rather than a twin: this server already owns the
shared listing cache for both, so one serialization point stays one.
""".
-spec find_or_create_match(binary(), binary() | undefined) ->
    {ok, pid(), map()} | {error, term()}.
find_or_create_match(Mode, PlayerId) ->
    case gen_server:call(?MODULE, {find_or_create_match, Mode, PlayerId}, ?CALL_TIMEOUT) of
        {ok, Pid, Meta} when is_pid(Pid), is_map(Meta) -> {ok, Pid, Meta};
        {error, Reason} -> {error, Reason};
        Other -> {error, {unexpected_reply, Other}}
    end.

-doc """
Store a computed listing against a bounded key with an absolute expiry.
Async: the caller keeps the value it already computed; this only seeds the
shared cache for the next reader.

The key is `{ServerMod, HasCapacity}` for worlds and
`{ServerMod, HasCapacity, Joinable}` for matches - eight keys total across
the two, two for worlds and six for matches, `Joinable` being `undefined`
when the caller did not ask. Every element after the module has to be a bounded, non-client-controlled
value: keying on `mode` would let a client cycle distinct modes to miss on
every request and grow the table without bound. The guard enforces that shape
rather than trusting the caller, which is why it is not simply `is_tuple/1`.
""".
-spec cache_listing(
    {module(), boolean()} | {module(), boolean(), boolean() | undefined}, [map()], integer()
) ->
    ok.
cache_listing({Mod, HasCapacity} = Key, Listing, ExpiresAt) when
    is_atom(Mod), is_boolean(HasCapacity)
->
    gen_server:cast(?MODULE, {cache_listing, Key, Listing, ExpiresAt});
cache_listing({Mod, HasCapacity, Joinable} = Key, Listing, ExpiresAt) when
    is_atom(Mod),
    is_boolean(HasCapacity),
    is_boolean(Joinable) orelse Joinable =:= undefined
->
    gen_server:cast(?MODULE, {cache_listing, Key, Listing, ExpiresAt}).

%%--------------------------------------------------------------------
%% gen_server
%%--------------------------------------------------------------------

-doc false.
-spec init([]) -> {ok, #{}}.
init([]) ->
    %% H3 (2026-05-19): ETS-backed TTL cache for asobi_world_lobby:list_worlds/1.
    %% Protected so any caller can read without a round-trip, but only this
    %% server writes it (no in-node process can poison the shared list). Survives
    %% crashes of any single caller because the server owns it.
    case ets:info(?LIST_CACHE_TAB, name) of
        undefined ->
            ?LIST_CACHE_TAB = ets:new(?LIST_CACHE_TAB, [
                set, protected, named_table, {read_concurrency, true}
            ]),
            ok;
        _ ->
            ok
    end,
    {ok, #{}}.

-doc false.
-spec handle_call(term(), gen_server:from(), map()) ->
    {reply, term(), map()}.
handle_call({find_or_create, Mode, PlayerId}, _From, State) when
    is_binary(Mode), (is_binary(PlayerId) orelse PlayerId =:= undefined)
->
    Result = asobi_world_lobby:find_or_create_unsafe(Mode, PlayerId),
    {reply, Result, State};
handle_call({find_or_create_match, Mode, PlayerId}, _From, State) when
    is_binary(Mode), (is_binary(PlayerId) orelse PlayerId =:= undefined)
->
    Result = asobi_match_lobby:find_or_create_unsafe(Mode, PlayerId),
    {reply, Result, State};
handle_call(_Other, _From, State) ->
    {reply, {error, unknown_request}, State}.

-doc false.
-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast({cache_listing, Key, Listing, ExpiresAt}, State) when
    is_tuple(Key), is_list(Listing), is_integer(ExpiresAt)
->
    %% Every element checked here, once per cache fill, rather than on every
    %% read: asobi_discovery:cache_lookup/2 promises [map()], and the elements
    %% come from a ServerMod:listing_info/1 callback implemented outside this
    %% module - including by extensions. A bad element refuses the write, so a
    %% browse never serves a listing that is quietly short one world.
    case lists:all(fun is_map/1, Listing) of
        true ->
            ets:insert(?LIST_CACHE_TAB, {Key, Listing, ExpiresAt});
        false ->
            ?LOG_WARNING(#{
                msg => ~"discovery listing not cached: an entry is not a map",
                key => Key
            })
    end,
    {noreply, State};
handle_cast(_Msg, State) ->
    {noreply, State}.
