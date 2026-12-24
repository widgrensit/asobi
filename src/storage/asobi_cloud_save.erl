-module(asobi_cloud_save).
-moduledoc """
Kura schema for per-player cloud saves.

Each record is one named save slot of one player: its JSON `data` and a
`version` that increments on every write; a write naming a stale version is
refused.
""".
-behaviour(kura_schema).

-include_lib("kura/include/kura.hrl").

-export([table/0, fields/0, associations/0, indexes/0, generate_id/0]).

-doc false.
-spec table() -> binary().
table() -> ~"cloud_saves".

-doc false.
-spec fields() -> [#kura_field{}].
fields() ->
    [
        #kura_field{name = id, type = uuid, primary_key = true, nullable = false},
        #kura_field{name = player_id, type = uuid, nullable = false},
        #kura_field{name = slot, type = string, nullable = false},
        #kura_field{name = data, type = jsonb, default = #{}},
        #kura_field{name = version, type = integer, default = 1, nullable = false},
        #kura_field{name = updated_at, type = utc_datetime, nullable = false}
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
        {[player_id, slot], #{unique => true}}
    ].
