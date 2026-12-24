-module(asobi_player_identity).
-moduledoc """
The `player_identities` table: an external sign-in (an OAuth provider, Steam or
a guest device) linked to a player.

`{provider, provider_uid}` is unique, so one external identity belongs to at
most one player.
""".
-behaviour(kura_schema).

-include_lib("kura/include/kura.hrl").

-export([table/0, fields/0, associations/0, indexes/0, generate_id/0]).
-export([changeset/2]).

-doc false.
-spec table() -> binary().
table() -> ~"player_identities".

-doc false.
-spec fields() -> [#kura_field{}].
fields() ->
    [
        #kura_field{name = id, type = uuid, primary_key = true, nullable = false},
        #kura_field{name = player_id, type = uuid, nullable = false},
        #kura_field{name = provider, type = string, nullable = false},
        #kura_field{name = provider_uid, type = string, nullable = false},
        #kura_field{name = provider_email, type = string},
        #kura_field{name = provider_display_name, type = string},
        #kura_field{name = provider_metadata, type = jsonb, default = #{}},
        #kura_field{name = inserted_at, type = utc_datetime, nullable = false},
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
        {[provider, provider_uid], #{unique => true}},
        {[player_id], #{}}
    ].

-doc """
Changeset for an identity. Requires `player_id`, `provider` and `provider_uid`,
and reports a duplicate `{provider, provider_uid}` on `provider_uid`.
""".
-spec changeset(map(), map()) -> #kura_changeset{}.
changeset(Data, Params) ->
    CS = kura_changeset:cast(?MODULE, Data, Params, [
        player_id,
        provider,
        provider_uid,
        provider_email,
        provider_display_name,
        provider_metadata
    ]),
    CS1 = kura_changeset:validate_required(CS, [player_id, provider, provider_uid]),
    %% Without this, a real {provider, provider_uid} race loses on the DB's
    %% composite unique index (see indexes/0), but kura_repo_worker's
    %% constraint_to_field/1 naming heuristic can't derive `provider_uid` from
    %% the multi-word index name player_identities_provider_provider_uid_index
    %% - it splits on "_" and takes the second token ("identities"), not the
    %% field. Declaring the constraint explicitly makes the DB error land on
    %% `provider_uid`, which asobi_auth_error:provider_uid_taken/1 depends on
    %% (asobi#241 code review).
    kura_changeset:unique_constraint(CS1, provider_uid, #{
        name => ~"player_identities_provider_provider_uid_index"
    }).
