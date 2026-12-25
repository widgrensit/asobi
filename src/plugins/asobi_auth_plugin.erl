-module(asobi_auth_plugin).
-moduledoc """
The bearer-token check for player-scoped routes, mounted as the route groups'
`security` function in `m:asobi_router`.
""".

-export([verify/1]).

-doc """
Resolve the request's `Authorization: Bearer` token through
`m:asobi_auth_cache`. Answers `{true, #{player_id => Id}}`, which Nova puts in
`auth_data`, or `false` for a missing, unknown, expired or banned token.
""".
-spec verify(cowboy_req:req()) -> true | false | {true, map()}.
verify(Req) ->
    case cowboy_req:header(~"authorization", Req) of
        undefined ->
            false;
        <<"Bearer ", Token/binary>> ->
            case asobi_auth_cache:resolve_token(Token) of
                {ok, Player} ->
                    {true, #{player_id => maps:get(id, Player)}};
                {error, _} ->
                    false
            end;
        _ ->
            false
    end.
