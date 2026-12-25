-module(asobi_match_controller).
-moduledoc "Match history and the list of live matches.".

-export([show/1, index/1, live/1]).

-doc """
Projection of a persisted match record for callers who were not in it.

`asobi_world_server:persist_result/1` and `asobi_match_server` both write
`players` (the full roster) into the record, and these endpoints are open
to any authenticated player, so the roster is dropped on the way out.

`result` is game-authored and stays: games use it for public post-match
summaries. A game that puts per-player data there is choosing to publish it.
""".
-spec public_record(map()) -> map().
public_record(Record) ->
    maps:with([id, mode, status, result, started_at, finished_at, inserted_at], Record).

-doc """
`GET /api/v1/matches/live`: live, joinable matches. `index/1` reads the record
table, which is finished-match history; this enumerates running match
processes.
""".
-spec live(cowboy_req:req()) -> {json, map()}.
live(#{qs := Qs} = _Req) when is_binary(Qs) ->
    Params = cow_qs:parse_qs(Qs),
    Filters0 = #{},
    Filters1 =
        case proplists:get_value(~"mode", Params) of
            undefined -> Filters0;
            Mode -> Filters0#{mode => Mode}
        end,
    Filters2 =
        case proplists:get_value(~"has_capacity", Params) of
            ~"true" -> Filters1#{has_capacity => true};
            _ -> Filters1
        end,
    Filters =
        case proplists:get_value(~"joinable", Params) of
            ~"true" -> Filters2#{joinable => true};
            ~"false" -> Filters2#{joinable => false};
            _ -> Filters2
        end,
    {json, #{matches => asobi_match_lobby:list_matches_cached(Filters)}};
live(_Req) ->
    {json, #{matches => asobi_match_lobby:list_matches_cached(#{})}}.

-doc "`GET /api/v1/matches/:id`: one finished match record, without its player roster.".
-spec show(cowboy_req:req()) -> {json, map()} | {asobi_error, asobi_error:code()}.
show(#{bindings := #{~"id" := MatchId}} = _Req) ->
    case asobi_repo:get(asobi_match_record, MatchId) of
        {ok, Record} -> {json, public_record(Record)};
        {error, not_found} -> {asobi_error, ~"match.not_found"}
    end.

-doc """
`GET /api/v1/matches`: finished match records, newest first, optionally filtered
by `mode` and `status`. `limit` defaults to 50, at most 200.
""".
-spec index(cowboy_req:req()) -> {json, map()}.
index(#{qs := Qs} = _Req) when is_binary(Qs) ->
    Params = cow_qs:parse_qs(Qs),
    Q0 = kura_query:from(asobi_match_record),
    Q1 =
        case proplists:get_value(~"mode", Params) of
            undefined -> Q0;
            Mode -> kura_query:where(Q0, {mode, Mode})
        end,
    Q2 =
        case proplists:get_value(~"status", Params) of
            undefined -> Q1;
            Status -> kura_query:where(Q1, {status, Status})
        end,
    Limit = asobi_qs:integer(~"limit", Params, 50, 1, 200),
    Q3 = kura_query:limit(kura_query:order_by(Q2, [{inserted_at, desc}]), Limit),
    {ok, Records} = asobi_repo:all(Q3),
    {json, #{matches => [public_record(R) || R <- Records]}}.
