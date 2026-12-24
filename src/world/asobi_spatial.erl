-module(asobi_spatial).
-moduledoc """
Spatial query primitives over zone entities: radius and rectangle queries,
nearest-neighbour, range and distance helpers. Pure functional - no
process, no state - operating on entity maps, so `asobi_zone` and game code
can call it directly.
""".

-export([query_radius/3, query_radius/4]).
-export([query_rect/3, query_rect/4]).
-export([nearest/3, nearest/4]).
-export([in_range/3, distance/2, distance_pos/2]).
-export([honours_opt/2, opt_keys/0]).

-export_type([query_opts/0, query_kind/0, opt_key/0]).

-doc """
Options for every query: `type` keeps entities whose `type` is one of the
given values, `exclude` drops the given entity ids, `max_results` caps the
result, `sort` orders by distance and `filter` keeps entities the function
accepts. Not every query reads every option; see `honours_opt/2`.
""".
-type query_opts() :: #{
    type => binary() | [binary()],
    exclude => binary() | [binary()],
    max_results => pos_integer(),
    sort => nearest | farthest | none,
    filter => fun((binary(), map()) -> boolean())
}.

-doc "The three query shapes, as named by `honours_opt/2`.".
-type query_kind() :: radius | rect | nearest.
-doc "A query option name that `honours_opt/2` answers for.".
-type opt_key() :: type | exclude | max_results | sort.

-doc "Every option name this module understands, honoured or not.".
-spec opt_keys() -> [opt_key()].
opt_keys() -> [type, exclude, max_results, sort].

-doc """
Whether a query actually reads an option, which is not uniform across the
three: a rect result carries no distance to sort by, and `nearest/4` takes its
cap from `n` rather than from `max_results`.

Exported because the Lua bridge has to reject an option the query would
otherwise accept and ignore (widgrensit/asobi#544), and a copy of this table
kept over there would drift the moment one of these grows a capability - in the
silent direction, since nothing would fail.
""".
-spec honours_opt(query_kind(), opt_key()) -> boolean().
honours_opt(radius, _Key) -> true;
honours_opt(rect, Key) -> Key =/= sort;
honours_opt(nearest, Key) -> Key =/= max_results.

%% -------------------------------------------------------------------
%% Radius queries
%% -------------------------------------------------------------------

-doc "`query_radius/4` with no options.".
-spec query_radius(map(), {number(), number()}, number()) ->
    [{binary(), map(), float()}].
query_radius(Entities, Center, Radius) ->
    query_radius(Entities, Center, Radius, #{}).

-doc """
Entities within `Radius` of `Center`, each with its distance. Entities
without a numeric `x` and `y` (atom or binary keys) are skipped. Unsorted
unless `sort` is given.
""".
-spec query_radius(map(), {number(), number()}, number(), query_opts()) ->
    [{binary(), map(), float()}].
query_radius(Entities, {CX, CY}, Radius, Opts) ->
    R2 = Radius * Radius,
    TypeFilter = type_filter(Opts),
    Exclude = exclude_set(Opts),
    CustomFilter = maps:get(filter, Opts, fun(_, _) -> true end),
    Results = maps:fold(
        fun(Id, Entity, Acc) ->
            case pos(Entity) of
                {X, Y} ->
                    D2 = (X - CX) * (X - CX) + (Y - CY) * (Y - CY),
                    case
                        D2 =< R2 andalso
                            TypeFilter(Entity) andalso
                            not maps:is_key(Id, Exclude) andalso
                            CustomFilter(Id, Entity)
                    of
                        true -> [{Id, Entity, math:sqrt(D2)} | Acc];
                        false -> Acc
                    end;
                undefined ->
                    Acc
            end
        end,
        [],
        Entities
    ),
    sort_and_limit(Results, Opts).

%% -------------------------------------------------------------------
%% Rectangle queries
%% -------------------------------------------------------------------

-doc "`query_rect/4` with no options.".
-spec query_rect(map(), {number(), number()}, {number(), number()}) ->
    [{binary(), map()}].
query_rect(Entities, TopLeft, BottomRight) ->
    query_rect(Entities, TopLeft, BottomRight, #{}).

-doc """
Entities whose position lies inside the rectangle from `TopLeft` to
`BottomRight`, edges included. `sort` is ignored.
""".
-spec query_rect(map(), {number(), number()}, {number(), number()}, query_opts()) ->
    [{binary(), map()}].
query_rect(Entities, {MinX, MinY}, {MaxX, MaxY}, Opts) ->
    TypeFilter = type_filter(Opts),
    Exclude = exclude_set(Opts),
    CustomFilter = maps:get(filter, Opts, fun(_, _) -> true end),
    Results = maps:fold(
        fun(Id, Entity, Acc) ->
            case pos(Entity) of
                {X, Y} ->
                    case
                        X >= MinX andalso X =< MaxX andalso
                            Y >= MinY andalso Y =< MaxY andalso
                            TypeFilter(Entity) andalso
                            not maps:is_key(Id, Exclude) andalso
                            CustomFilter(Id, Entity)
                    of
                        true -> [{Id, Entity} | Acc];
                        false -> Acc
                    end;
                undefined ->
                    Acc
            end
        end,
        [],
        Entities
    ),
    maybe_limit(Results, Opts).

%% -------------------------------------------------------------------
%% Nearest-N queries
%% -------------------------------------------------------------------

-doc "`nearest/4` with no options.".
-spec nearest(map(), {number(), number()}, pos_integer()) ->
    [{binary(), map(), float()}].
nearest(Entities, Center, N) ->
    nearest(Entities, Center, N, #{}).

-doc """
The `N` entities nearest `Center`, closest first, each with its distance.
`sort => farthest` returns the `N` farthest instead. `max_results` is ignored.
""".
-spec nearest(map(), {number(), number()}, pos_integer(), query_opts()) ->
    [{binary(), map(), float()}].
nearest(Entities, {CX, CY}, N, Opts) ->
    TypeFilter = type_filter(Opts),
    Exclude = exclude_set(Opts),
    CustomFilter = maps:get(filter, Opts, fun(_, _) -> true end),
    All = collect_with_distance(
        maps:to_list(Entities), CX, CY, TypeFilter, Exclude, CustomFilter, []
    ),
    Sorted = order_by(maps:get(sort, Opts, nearest), keysort_by_distance(All)),
    format_nearest(take(Sorted, N)).

%% "the n farthest" is a query games want - disengage from the farthest threat,
%% prune the farthest node - and the sorted list is already built, so it is a
%% reverse rather than a second sort.
order_by(farthest, Sorted) -> lists:reverse(Sorted);
order_by(_, Sorted) -> Sorted.

%% The first element is a *squared* distance, and squaring integer
%% coordinates gives an integer - only format_nearest/1 takes the sqrt that
%% makes it a float.
-spec keysort_by_distance([T]) -> [T] when T :: {number(), binary(), map()}.
keysort_by_distance(L) -> lists:keysort(1, L).

-spec take([T], non_neg_integer()) -> [T].
take(_, 0) -> [];
take([], _) -> [];
take([H | T], N) -> [H | take(T, N - 1)].

-spec collect_with_distance(
    [{binary(), map()}],
    number(),
    number(),
    fun((map()) -> boolean()),
    map(),
    fun((binary(), map()) -> boolean()),
    [{number(), binary(), map()}]
) -> [{number(), binary(), map()}].
collect_with_distance([], _, _, _, _, _, Acc) ->
    Acc;
collect_with_distance([{Id, Entity} | Rest], CX, CY, TF, Excl, CF, Acc) when is_map(Entity) ->
    case pos(Entity) of
        {X, Y} ->
            case TF(Entity) andalso not maps:is_key(Id, Excl) andalso CF(Id, Entity) of
                true ->
                    D2 = (X - CX) * (X - CX) + (Y - CY) * (Y - CY),
                    collect_with_distance(Rest, CX, CY, TF, Excl, CF, [{D2, Id, Entity} | Acc]);
                false ->
                    collect_with_distance(Rest, CX, CY, TF, Excl, CF, Acc)
            end;
        undefined ->
            collect_with_distance(Rest, CX, CY, TF, Excl, CF, Acc)
    end;
collect_with_distance([_ | Rest], CX, CY, TF, Excl, CF, Acc) ->
    collect_with_distance(Rest, CX, CY, TF, Excl, CF, Acc).

-spec format_nearest([{number(), binary(), map()}]) -> [{binary(), map(), float()}].
format_nearest([]) ->
    [];
format_nearest([{D2, Id, E} | Rest]) ->
    [{Id, E, math:sqrt(D2)} | format_nearest(Rest)].

%% -------------------------------------------------------------------
%% Point utilities
%% -------------------------------------------------------------------

-doc """
`{error, {no_position, a | b}}` when that entity has no usable `x`/`y`.

`pos/1` already answers `undefined` for an entity a game never gave a position,
and both of these fed that straight into a `{X, Y}` pattern. The only callers
are `game.spatial.in_range/distance`, so a missing field took the calling Lua
callback down with a `badmatch` rather than saying what was wrong.

Tagged rather than a bare `undefined`: `in_range/3` answers a boolean, and an
untagged `undefined` sitting in that position reads as truthy to a caller and
turns a `badmatch` into a `case_clause`. Naming which of the two entities is at
fault follows `docs/adr/0020-spatial-opts-are-validated-per-query.md`.
""".
-spec in_range(map(), map(), number()) -> {ok, boolean()} | {error, {no_position, a | b}}.
in_range(A, B, Range) ->
    case {pos(A), pos(B)} of
        {{X1, Y1}, {X2, Y2}} ->
            DX = X2 - X1,
            DY = Y2 - Y1,
            {ok, DX * DX + DY * DY =< Range * Range};
        {undefined, _} ->
            {error, {no_position, a}};
        _ ->
            {error, {no_position, b}}
    end.

-doc "`{error, {no_position, a | b}}` when that entity has no usable `x`/`y`. See `in_range/3`.".
-spec distance(map(), map()) -> {ok, float()} | {error, {no_position, a | b}}.
distance(A, B) ->
    case {pos(A), pos(B)} of
        {{_, _} = PA, {_, _} = PB} -> {ok, distance_pos(PA, PB)};
        {undefined, _} -> {error, {no_position, a}};
        _ -> {error, {no_position, b}}
    end.

-doc """
The Euclidean distance between two points.

```erlang
1> asobi_spatial:distance_pos({0, 0}, {3, 4}).
5.0
```
""".
-spec distance_pos({number(), number()}, {number(), number()}) -> float().
distance_pos({X1, Y1}, {X2, Y2}) ->
    DX = X2 - X1,
    DY = Y2 - Y1,
    math:sqrt(DX * DX + DY * DY).

%% -------------------------------------------------------------------
%% Internal
%% -------------------------------------------------------------------

type_filter(#{type := Types}) when is_list(Types) ->
    Set = maps:from_keys(Types, true),
    fun(E) -> maps:is_key(entity_type(E), Set) end;
type_filter(#{type := Type}) ->
    fun(E) -> entity_type(E) =:= Type end;
type_filter(_) ->
    fun(_) -> true end.

%% Entity maps are game-supplied: an Erlang game module hands them over
%% atom-keyed, the Lua bridge hands them over binary-keyed. Read both, or
%% every query silently skips every entity a Lua world owns. See
%% widgrensit/asobi#269.
-spec pos(term()) -> {number(), number()} | undefined.
pos(#{x := X, y := Y}) when is_number(X), is_number(Y) -> {X, Y};
pos(#{~"x" := X, ~"y" := Y}) when is_number(X), is_number(Y) -> {X, Y};
pos(_Entity) -> undefined.

-spec entity_type(term()) -> term().
entity_type(#{type := T}) -> T;
entity_type(#{~"type" := T}) -> T;
entity_type(_Entity) -> undefined.

exclude_set(#{exclude := Ids}) when is_list(Ids) ->
    maps:from_keys(Ids, true);
exclude_set(#{exclude := Id}) when is_binary(Id) ->
    #{Id => true};
exclude_set(_) ->
    #{}.

sort_and_limit(Results, Opts) ->
    Sorted =
        case maps:get(sort, Opts, none) of
            nearest -> lists:sort(fun({_, _, D1}, {_, _, D2}) -> D1 =< D2 end, Results);
            farthest -> lists:sort(fun({_, _, D1}, {_, _, D2}) -> D1 >= D2 end, Results);
            none -> Results
        end,
    case maps:get(max_results, Opts, infinity) of
        infinity -> Sorted;
        Max -> lists:sublist(Sorted, Max)
    end.

maybe_limit(Results, #{max_results := Max}) ->
    lists:sublist(Results, Max);
maybe_limit(Results, _) ->
    Results.
