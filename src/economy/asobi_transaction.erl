-module(asobi_transaction).
-moduledoc """
The `transactions` table: the ledger of every wallet balance change, with the
balance after it.
""".
-behaviour(kura_schema).

-include_lib("kura/include/kura.hrl").

-export([table/0, fields/0, associations/0, indexes/0, generate_id/0]).

-doc false.
-spec table() -> binary().
table() -> ~"transactions".

-doc false.
-spec fields() -> [#kura_field{}].
fields() ->
    [
        #kura_field{name = id, type = uuid, primary_key = true, nullable = false},
        #kura_field{name = wallet_id, type = uuid, nullable = false},
        #kura_field{name = amount, type = integer, nullable = false},
        #kura_field{name = balance_after, type = integer, nullable = false},
        #kura_field{name = reason, type = string, nullable = false},
        #kura_field{name = reference_type, type = string},
        #kura_field{name = reference_id, type = string},
        #kura_field{name = metadata, type = jsonb, default = #{}},
        #kura_field{name = inserted_at, type = utc_datetime, nullable = false}
    ].

-doc false.
-spec generate_id() -> binary().
generate_id() -> asobi_id:generate().

-doc false.
-spec associations() -> [#kura_assoc{}].
associations() ->
    [
        #kura_assoc{
            name = wallet, type = belongs_to, schema = asobi_wallet, foreign_key = wallet_id
        }
    ].

-doc false.
-spec indexes() -> [{[atom()], map()}].
indexes() ->
    [
        {[wallet_id], #{}}
    ].
