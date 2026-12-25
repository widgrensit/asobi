-module(asobi_matchmaker_controller).
-moduledoc "Matchmaker tickets over HTTP. See the matchmaking guide and `m:asobi_matchmaker`.".

-export([add/1, remove/1, status/1]).

-doc """
`POST /api/v1/matchmaker`: queue the caller for `mode` (default `default`) with
optional `properties`, answering with a pending ticket.
""".
-spec add(cowboy_req:req()) ->
    {json, integer(), map(), map()} | {asobi_error, asobi_error:code()}.
add(#{json := Params, auth_data := #{player_id := PlayerId}} = _Req) when
    is_map(Params), is_binary(PlayerId)
->
    Mode = maps:get(~"mode", Params, ~"default"),
    case asobi_matchmaker:known_mode(Mode) of
        false ->
            {asobi_error, ~"matchmaker.unknown_mode"};
        true ->
            MatchParams = #{
                mode => Mode,
                properties => maps:get(~"properties", Params, #{})
            },
            case asobi_matchmaker:add(PlayerId, MatchParams) of
                {ok, TicketId, Meta} ->
                    {json, 200, #{}, Meta#{ticket_id => TicketId, status => ~"pending"}};
                {error, queue_full} ->
                    {asobi_error, ~"matchmaker.queue_full"};
                {error, already_in_match} ->
                    {asobi_error, ~"matchmaker.already_in_match"}
            end
    end.

-doc "`DELETE /api/v1/matchmaker/:ticket_id`: cancel one of the caller's tickets.".
-spec remove(cowboy_req:req()) -> {json, map()} | {asobi_error, asobi_error:code()}.
remove(
    #{bindings := #{~"ticket_id" := TicketId}, auth_data := #{player_id := PlayerId}} = _Req
) when is_binary(PlayerId), is_binary(TicketId) ->
    case asobi_matchmaker:remove(PlayerId, TicketId) of
        ok -> {json, #{success => true}};
        {error, not_owner} -> {asobi_error, ~"forbidden"};
        {error, not_found} -> {asobi_error, ~"matchmaker.ticket_not_found"}
    end.

-doc "`GET /api/v1/matchmaker/:ticket_id`: the state of one of the caller's tickets.".
-spec status(cowboy_req:req()) -> {json, map()} | {asobi_error, asobi_error:code()}.
status(
    #{bindings := #{~"ticket_id" := TicketId}, auth_data := #{player_id := PlayerId}} = _Req
) when is_binary(PlayerId), is_binary(TicketId) ->
    case asobi_matchmaker:get_ticket(PlayerId, TicketId) of
        {ok, Ticket} ->
            %% Project an explicit shape rather than dumping the internal ticket
            %% map, so internal fields (attempts, player_id) never leak to the
            %% client. Keeps the public fields clients already read (`id`).
            {json, #{
                id => maps:get(id, Ticket),
                mode => maps:get(mode, Ticket),
                status => maps:get(status, Ticket),
                properties => maps:get(properties, Ticket, #{}),
                submitted_at => maps:get(submitted_at, Ticket)
            }};
        {error, not_owner} ->
            {asobi_error, ~"forbidden"};
        {error, not_found} ->
            {asobi_error, ~"matchmaker.ticket_not_found"}
    end.
