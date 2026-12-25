-module(asobi_store_listing).
-moduledoc "The `store_listings` table: an item definition offered for a price in one currency.".
-behaviour(kura_schema).

-include_lib("kura/include/kura.hrl").

-export([table/0, fields/0, associations/0, generate_id/0]).
-export([changeset/2]).

-doc false.
-spec table() -> binary().
table() -> ~"store_listings".

-doc false.
-spec fields() -> [#kura_field{}].
fields() ->
    [
        #kura_field{name = id, type = uuid, primary_key = true, nullable = false},
        #kura_field{name = item_def_id, type = uuid, nullable = false},
        #kura_field{name = currency, type = string, nullable = false},
        #kura_field{name = price, type = integer, nullable = false},
        #kura_field{name = active, type = boolean, default = true, nullable = false},
        #kura_field{name = valid_from, type = utc_datetime},
        #kura_field{name = valid_until, type = utc_datetime},
        #kura_field{name = metadata, type = jsonb, default = #{}}
    ].

-doc false.
-spec generate_id() -> binary().
generate_id() -> asobi_id:generate().

-doc false.
-spec associations() -> [#kura_assoc{}].
associations() ->
    [
        #kura_assoc{
            name = item_def, type = belongs_to, schema = asobi_item_def, foreign_key = item_def_id
        }
    ].

-doc "Changeset for a listing. Requires `item_def_id`, `currency` and `price`.".
-spec changeset(map(), map()) -> #kura_changeset{}.
changeset(Data, Params) ->
    CS = kura_changeset:cast(?MODULE, Data, Params, [
        item_def_id, currency, price, active, valid_from, valid_until, metadata
    ]),
    kura_changeset:validate_required(CS, [item_def_id, currency, price]).
