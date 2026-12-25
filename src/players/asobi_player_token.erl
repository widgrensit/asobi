-module(asobi_player_token).
-moduledoc """
The `player_tokens` table, where `nova_auth` keeps refresh tokens and their
families for `asobi_auth`.
""".
-behaviour(kura_schema).

-include_lib("kura/include/kura.hrl").

-export([table/0, fields/0, associations/0, indexes/0, generate_id/0]).

-doc false.
-spec table() -> binary().
table() -> ~"player_tokens".

-doc false.
-spec fields() -> [#kura_field{}].
fields() ->
    [
        #kura_field{name = id, type = uuid, primary_key = true, nullable = false},
        #kura_field{name = user_id, type = uuid, nullable = false},
        #kura_field{name = token, type = string, nullable = false},
        #kura_field{name = context, type = string, nullable = false},
        #kura_field{name = family_id, type = string},
        #kura_field{name = used_at, type = utc_datetime},
        #kura_field{name = inserted_at, type = utc_datetime, nullable = false}
    ].

-doc false.
-spec generate_id() -> binary().
generate_id() -> asobi_id:generate().

-doc false.
-spec associations() -> [#kura_assoc{}].
associations() ->
    [
        #kura_assoc{name = player, type = belongs_to, schema = asobi_player, foreign_key = user_id}
    ].

-doc false.
-spec indexes() -> [{[atom()], map()}].
indexes() ->
    [
        {[token, context], #{}},
        {[user_id], #{}},
        {[family_id], #{}}
    ].
