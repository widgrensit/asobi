-module(asobi_economy_controller).
-moduledoc """
Wallets, transaction history and the store. See the economy guide and
`m:asobi_economy`.
""".

-export([wallets/1, history/1, store/1, purchase/1]).

-doc "`GET /api/v1/wallets`: the caller's balance in each currency.".
-spec wallets(cowboy_req:req()) -> {json, map()}.
wallets(#{auth_data := #{player_id := PlayerId}} = _Req) when is_binary(PlayerId) ->
    {ok, Wallets} = asobi_economy:get_wallets(PlayerId),
    {json, #{wallets => [maps:with([currency, balance], W) || W <- Wallets]}}.

-doc """
`GET /api/v1/wallets/:currency/history`: the caller's transactions in one
currency, newest first. `limit` defaults to 50, at most 200.
""".
-spec history(cowboy_req:req()) -> {json, map()}.
history(
    #{bindings := #{~"currency" := Currency}, auth_data := #{player_id := PlayerId}, qs := Qs} =
        _Req
) when is_binary(PlayerId), is_binary(Currency), is_binary(Qs) ->
    Params = cow_qs:parse_qs(Qs),
    Limit = asobi_qs:integer(~"limit", Params, 50, 1, 200),
    {ok, Transactions} = asobi_economy:get_history(PlayerId, Currency, #{limit => Limit}),
    {json, #{transactions => Transactions}}.

-doc "`GET /api/v1/store`: the active store listings, optionally filtered by `currency`.".
-spec store(cowboy_req:req()) -> {json, map()}.
store(#{qs := Qs} = _Req) ->
    Params = cow_qs:parse_qs(Qs),
    Q0 = kura_query:where(kura_query:from(asobi_store_listing), {active, true}),
    Q1 =
        case proplists:get_value(~"currency", Params) of
            undefined -> Q0;
            Currency -> kura_query:where(Q0, {currency, Currency})
        end,
    {ok, Listings} = asobi_repo:all(Q1),
    {json, #{listings => Listings}}.

-doc """
`POST /api/v1/store/purchase`: buy `listing_id` with the caller's wallet and
answer with the granted item.
""".
-spec purchase(cowboy_req:req()) ->
    {json, integer(), map(), map()} | {asobi_error, asobi_error:code()}.
purchase(
    #{json := #{~"listing_id" := ListingId}, auth_data := #{player_id := PlayerId}} = _Req
) when is_binary(PlayerId), is_binary(ListingId) ->
    case asobi_economy:purchase(PlayerId, ListingId) of
        {ok, Item} ->
            {json, 200, #{}, #{success => true, item => Item}};
        {error, insufficient_funds} ->
            {asobi_error, ~"economy.insufficient_funds"};
        {error, listing_inactive} ->
            {asobi_error, ~"economy.listing_inactive"};
        {error, _Reason} ->
            {asobi_error, ~"economy.purchase_failed"}
    end.
