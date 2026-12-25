-module(asobi_spatial_grid).

-moduledoc """
Cell-based spatial index over entity positions, used by `m:asobi_zone` to
answer radius and rectangle queries without scanning every entity. Pure
functional: no process, no state.
""".

-export([new/1]).
-export([insert/3, update/3, remove/2]).
-export([query_radius/3, query_rect/3]).
-export([entities_in_cell/2, size/1]).

-export_type([grid/0, cell_coords/0, pos/0]).

-doc "The coordinates of one grid cell.".
-type cell_coords() :: {integer(), integer()}.
-doc "An entity position.".
-type pos() :: {number(), number()}.
-doc "The index: entity positions bucketed by cell.".
-type grid() :: #{
    cell_size := number(),
    cells := #{cell_coords() => #{binary() => pos()}},
    entity_cells := #{binary() => cell_coords()}
}.

%% -------------------------------------------------------------------
%% Construction
%% -------------------------------------------------------------------

-doc "An empty grid with square cells of side `CellSize`.".
-spec new(number()) -> grid().
new(CellSize) when CellSize > 0 ->
    #{
        cell_size => CellSize,
        cells => #{},
        entity_cells => #{}
    }.

%% -------------------------------------------------------------------
%% Mutations
%% -------------------------------------------------------------------

-doc "Adds an entity at `Pos`.".
-spec insert(binary(), pos(), grid()) -> grid().
insert(EntityId, {X, Y} = Pos, #{cell_size := CS, cells := Cells, entity_cells := EC} = Grid) ->
    Cell = pos_to_cell(X, Y, CS),
    CellEntities = maps:get(Cell, Cells, #{}),
    Grid#{
        cells := Cells#{Cell => CellEntities#{EntityId => Pos}},
        entity_cells := EC#{EntityId => Cell}
    }.

-doc "Moves an entity to `Pos`, adding it if it is not in the grid.".
-spec update(binary(), pos(), grid()) -> grid().
update(EntityId, {X, Y} = Pos, #{cell_size := CS, cells := Cells, entity_cells := EC} = Grid) ->
    NewCell = pos_to_cell(X, Y, CS),
    case maps:find(EntityId, EC) of
        {ok, NewCell} ->
            CellEntities = maps:get(NewCell, Cells, #{}),
            Grid#{cells := Cells#{NewCell => CellEntities#{EntityId => Pos}}};
        {ok, OldCell} ->
            OldCellEntities = maps:remove(EntityId, maps:get(OldCell, Cells, #{})),
            Cells1 =
                case map_size(OldCellEntities) of
                    0 -> maps:remove(OldCell, Cells);
                    _ -> Cells#{OldCell => OldCellEntities}
                end,
            NewCellEntities = maps:get(NewCell, Cells1, #{}),
            Grid#{
                cells := Cells1#{NewCell => NewCellEntities#{EntityId => Pos}},
                entity_cells := EC#{EntityId => NewCell}
            };
        error ->
            insert(EntityId, Pos, Grid)
    end.

-doc "Removes an entity. Unknown ids are ignored.".
-spec remove(binary(), grid()) -> grid().
remove(EntityId, #{cells := Cells, entity_cells := EC} = Grid) ->
    case maps:find(EntityId, EC) of
        {ok, Cell} ->
            CellEntities = maps:remove(EntityId, maps:get(Cell, Cells, #{})),
            Cells1 =
                case map_size(CellEntities) of
                    0 -> maps:remove(Cell, Cells);
                    _ -> Cells#{Cell => CellEntities}
                end,
            Grid#{
                cells := Cells1,
                entity_cells := maps:remove(EntityId, EC)
            };
        error ->
            Grid
    end.

%% -------------------------------------------------------------------
%% Queries
%% -------------------------------------------------------------------

-doc """
Every entity within `Radius` of `Center`, with its position.

```erlang
1> asobi_spatial_grid:query_radius({0, 0}, 10, asobi_spatial_grid:insert(~"a", {3, 4}, asobi_spatial_grid:new(10))).
[{<<"a">>,{3,4}}]
```
""".
-spec query_radius(pos(), number(), grid()) -> [{binary(), pos()}].
query_radius({CX, CY}, Radius, #{cell_size := CS, cells := Cells}) ->
    R2 = Radius * Radius,
    {MinCellX, MinCellY} = pos_to_cell(CX - Radius, CY - Radius, CS),
    {MaxCellX, MaxCellY} = pos_to_cell(CX + Radius, CY + Radius, CS),
    scan_cells(
        MinCellX,
        MinCellY,
        MaxCellX,
        MaxCellY,
        Cells,
        fun(_, {X, Y}) ->
            DX = X - CX,
            DY = Y - CY,
            DX * DX + DY * DY =< R2
        end
    ).

-doc """
Every entity inside the rectangle with the two given corners, edges included,
with its position.
""".
-spec query_rect(pos(), pos(), grid()) -> [{binary(), pos()}].
query_rect({X1, Y1}, {X2, Y2}, #{cell_size := CS, cells := Cells}) ->
    {MinX, MaxX} = order_pair(X1, X2),
    {MinY, MaxY} = order_pair(Y1, Y2),
    {MinCellX, MinCellY} = pos_to_cell(MinX, MinY, CS),
    {MaxCellX, MaxCellY} = pos_to_cell(MaxX, MaxY, CS),
    scan_cells(
        MinCellX,
        MinCellY,
        MaxCellX,
        MaxCellY,
        Cells,
        fun(_, {X, Y}) ->
            X >= MinX andalso X =< MaxX andalso Y >= MinY andalso Y =< MaxY
        end
    ).

-spec order_pair(number(), number()) -> {number(), number()}.
order_pair(A, B) when A =< B -> {A, B};
order_pair(A, B) -> {B, A}.

-doc "Every entity in one cell, with its position.".
-spec entities_in_cell(cell_coords(), grid()) -> [{binary(), pos()}].
entities_in_cell(Cell, #{cells := Cells}) ->
    maps:to_list(maps:get(Cell, Cells, #{})).

-doc "The number of entities in the grid.".
-spec size(grid()) -> non_neg_integer().
size(#{entity_cells := EC}) ->
    map_size(EC).

%% -------------------------------------------------------------------
%% Internal
%% -------------------------------------------------------------------

-spec pos_to_cell(number(), number(), number()) -> cell_coords().
pos_to_cell(X, Y, CS) ->
    {floor(X / CS), floor(Y / CS)}.

-spec scan_cells(
    integer(),
    integer(),
    integer(),
    integer(),
    #{cell_coords() => #{binary() => pos()}},
    fun((binary(), pos()) -> boolean())
) -> [{binary(), pos()}].
scan_cells(MinCX, MinCY, MaxCX, MaxCY, Cells, Filter) ->
    scan_cells_x(lists:seq(MinCX, MaxCX), MinCY, MaxCY, Cells, Filter, []).

-spec scan_cells_x(
    [integer()],
    integer(),
    integer(),
    #{cell_coords() => #{binary() => pos()}},
    fun((binary(), pos()) -> boolean()),
    [{binary(), pos()}]
) -> [{binary(), pos()}].
scan_cells_x([], _MinCY, _MaxCY, _Cells, _Filter, Acc) ->
    Acc;
scan_cells_x([CellX | Rest], MinCY, MaxCY, Cells, Filter, Acc) ->
    Acc1 = scan_cells_y(lists:seq(MinCY, MaxCY), CellX, Cells, Filter, Acc),
    scan_cells_x(Rest, MinCY, MaxCY, Cells, Filter, Acc1).

-spec scan_cells_y(
    [integer()],
    integer(),
    #{cell_coords() => #{binary() => pos()}},
    fun((binary(), pos()) -> boolean()),
    [{binary(), pos()}]
) -> [{binary(), pos()}].
scan_cells_y([], _CellX, _Cells, _Filter, Acc) ->
    Acc;
scan_cells_y([CellY | Rest], CellX, Cells, Filter, Acc) ->
    Acc1 =
        case maps:find({CellX, CellY}, Cells) of
            {ok, CellEntities} ->
                maps:fold(
                    fun(Id, Pos, A) ->
                        case Filter(Id, Pos) of
                            true -> [{Id, Pos} | A];
                            false -> A
                        end
                    end,
                    Acc,
                    CellEntities
                );
            error ->
                Acc
        end,
    scan_cells_y(Rest, CellX, Cells, Filter, Acc1).
