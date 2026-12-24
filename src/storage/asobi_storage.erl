-module(asobi_storage).
-moduledoc """
Kura schema for generic key-value storage, and the switch that turns storage on
and off.

Each record is a JSON `value` under a `collection` and `key`, optionally owned
by a player, with a `version` that increments on every write and `read_perm` and
`write_perm`, each `public` or `owner`. It backs the storage REST routes and the
`game.storage.*` Lua namespace.
""".
-behaviour(kura_schema).

-include_lib("kura/include/kura.hrl").

-export([enabled/0, table/0, fields/0, associations/0, indexes/0, generate_id/0]).

-doc """
Whether storage is on. It is unless the `asobi` application sets `storage` to
`false`.

When off, the storage HTTP routes answer 404 and the `game.storage.*` Lua
namespace is not installed.
""".
-spec enabled() -> boolean().
enabled() ->
    application:get_env(asobi, storage, true) =:= true.

-doc false.
-spec table() -> binary().
table() -> ~"storage".

-doc false.
-spec fields() -> [#kura_field{}].
fields() ->
    [
        #kura_field{name = id, type = uuid, primary_key = true, nullable = false},
        #kura_field{name = collection, type = string, nullable = false},
        #kura_field{name = key, type = string, nullable = false},
        #kura_field{name = player_id, type = uuid},
        #kura_field{name = value, type = jsonb, default = #{}},
        #kura_field{name = version, type = integer, default = 1, nullable = false},
        #kura_field{name = read_perm, type = string, default = ~"owner", nullable = false},
        #kura_field{name = write_perm, type = string, default = ~"owner", nullable = false},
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
        {[collection, key], #{unique => true, where => ~"player_id IS NULL"}},
        {[collection, key, player_id], #{
            unique => true, where => ~"player_id IS NOT NULL"
        }},
        {[player_id], #{}}
    ].
