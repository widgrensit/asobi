-module(asobi_discovery).
-moduledoc """
Shared enumeration for the discovery surfaces.

Worlds and matches both register as `{ServerMod, Id}` in the `nova_scope`
pg scope and both expose `get_info/2` (the `listing` variant, asobi#194)
plus `listing_info/1`, so browsing either is the same walk: enumerate the
live processes, apply the caller's filter to the listing info, and return
the listing projection.

Enumeration is a pull, not a push. Worlds churn on *attributes* — the set
of worlds is near-static while occupancy changes constantly — so a delta
stream would fan out at a rate set by other players' behaviour, with no
ceiling. The 500ms cache in front of this is a hard ceiling of two
refreshes per second regardless of load. See `asobi_world_lobby`.
""".

-export([enumerate/3, cache_lookup/2, info_call_timeout/0]).

-define(PG_SCOPE, nova_scope).
-define(LIST_CACHE_TAB, asobi_world_lobby_cache).
-define(DEFAULT_INFO_CALL_TIMEOUT_MS, 5000).

-doc """
List live `ServerMod` processes whose info satisfies `FilterFun`, each as
its `ServerMod:listing_info/1` projection.

`ServerMod` is both the pg group tag and the module supplying `get_info/2`
and `listing_info/1`. A process that dies mid-enumeration, or whose
`get_info/2` fails, is skipped rather than failing the whole listing.

asobi#194: uses `get_info(Pid, listing)`, not `get_info/1` - the roster
(`players`) is not read by any consumer here (`FilterFun` only reads
scalar fields like `player_count`; `listing_info/1` never projects
`players` into its output either), so fanning it out to every process just
to discard it was copying up to `max_players` binaries per process, per
call, for nothing. At up to 1000 worlds of up to 500 players that is up to
500k discarded binaries per enumeration.
""".
-spec enumerate(module(), map(), fun((map(), map()) -> boolean())) -> [map()].
enumerate(ServerMod, Filters, FilterFun) ->
    Pids = [
        Pid
     || {Mod, _Id} = Group <- pg:which_groups(?PG_SCOPE),
        Mod =:= ServerMod,
        Pid <- take_first(pg:get_members(?PG_SCOPE, Group))
    ],
    lists:filtermap(
        fun(Pid) ->
            try ServerMod:get_info(Pid, listing) of
                Info when is_map(Info) ->
                    case FilterFun(Info, Filters) of
                        true -> {true, ServerMod:listing_info(Info)};
                        false -> false
                    end;
                _ ->
                    false
            catch
                _:_ -> false
            end
        end,
        Pids
    ).

-doc """
How long a caller waits for a match or world to answer `get_info/1,2`:
`asobi.info_call_timeout_ms`, from 100 to 60000, and 5000 when unset or out of
range. A server that does not answer in time is skipped by `enumerate/3`. With
no bound, one match that stopped answering held `asobi_world_lobby_server`,
which serves every `find_or_create`, for good.
""".
-spec info_call_timeout() -> pos_integer().
info_call_timeout() ->
    case application:get_env(asobi, info_call_timeout_ms) of
        {ok, Ms} when is_integer(Ms), Ms >= 100, Ms =< 60000 -> Ms;
        _ -> ?DEFAULT_INFO_CALL_TIMEOUT_MS
    end.

-doc """
Read a cached listing, or `miss` if absent or expired.

The table is owned and written by `asobi_world_lobby_server`; reads are
direct (the table is protected) so a browse costs no round-trip.
`badarg` before the owner has started is a miss, not a crash.
""".
%% [map()] holds because asobi_world_lobby_server checks every element before
%% it writes. Checking on the read instead would either drop a world from a
%% browse silently or rebuild the list on every hit.
-spec cache_lookup(term(), integer()) -> {hit, [map()]} | miss.
cache_lookup(Key, Now) ->
    try ets:lookup(?LIST_CACHE_TAB, Key) of
        [{_, Listing, ExpiresAt}] when is_list(Listing), ExpiresAt > Now ->
            {hit, [L || L <- Listing, is_map(L)]};
        _ ->
            miss
    catch
        error:badarg -> miss
    end.

%% A pg group holds one pid per world/match; extra members would mean a
%% duplicate registration, and listing the same world twice is worse than
%% ignoring the duplicate.
-spec take_first([pid()]) -> [pid()].
take_first([Pid | _]) -> [Pid];
take_first([]) -> [].
