-module(asobi_notification).
-moduledoc """
Kura schema for player notifications.

Each record is one notification sent to a player: its `type`, `subject`, JSON
`content`, whether it has been `read`, and when it was sent. Written by
`m:asobi_notify`.
""".
-behaviour(kura_schema).

-include_lib("kura/include/kura.hrl").

-export([table/0, fields/0, associations/0, indexes/0, generate_id/0]).

-doc false.
-spec table() -> binary().
table() -> ~"notifications".

-doc false.
-spec fields() -> [#kura_field{}].
fields() ->
    [
        #kura_field{name = id, type = uuid, primary_key = true, nullable = false},
        #kura_field{name = player_id, type = uuid, nullable = false},
        #kura_field{name = type, type = string, nullable = false},
        #kura_field{name = subject, type = string, nullable = false},
        #kura_field{name = content, type = jsonb, default = #{}},
        #kura_field{name = read, type = boolean, default = false, nullable = false},
        #kura_field{name = sent_at, type = utc_datetime, nullable = false}
    ].

-doc false.
-spec generate_id() -> binary().
generate_id() -> asobi_id:generate().

-doc false.
-spec associations() -> [#kura_assoc{}].
associations() ->
    [
        #kura_assoc{
            name = player, type = belongs_to, schema = asobi_player, foreign_key = player_id
        }
    ].

-doc false.
-spec indexes() -> [{[atom()], map()}].
indexes() ->
    [
        {[player_id], #{}},
        {[sent_at], #{}}
    ].
