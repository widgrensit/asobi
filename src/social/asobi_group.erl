-module(asobi_group).
-moduledoc """
The `groups` table: a named group of players with a member cap and an open or
closed join policy.
""".
-behaviour(kura_schema).

-include_lib("kura/include/kura.hrl").

-export([table/0, fields/0, associations/0, generate_id/0]).
-export([changeset/2]).

-doc false.
-spec table() -> binary().
table() -> ~"groups".

-doc false.
-spec fields() -> [#kura_field{}].
fields() ->
    [
        #kura_field{name = id, type = uuid, primary_key = true, nullable = false},
        #kura_field{name = name, type = string, nullable = false},
        #kura_field{name = description, type = string},
        #kura_field{name = max_members, type = integer, default = 50},
        #kura_field{name = open, type = boolean, default = false, nullable = false},
        %% Nullable so `m:asobi_player_erase` can sever the group from its
        %% creator. Deleting the group instead would destroy every other
        %% member's data to free one foreign key. `changeset/2` still requires
        %% it, so a group cannot be created without a creator.
        #kura_field{name = creator_id, type = uuid},
        #kura_field{name = metadata, type = jsonb, default = #{}},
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
            name = creator, type = belongs_to, schema = asobi_player, foreign_key = creator_id
        },
        #kura_assoc{
            name = members, type = has_many, schema = asobi_group_member, foreign_key = group_id
        }
    ].

-doc """
Changeset for a group. Requires `name` (2 to 64) and `creator_id`, caps
`description` at 1024 and bounds the size of `metadata`.
""".
-spec changeset(map(), map()) -> #kura_changeset{}.
changeset(Data, Params) ->
    CS = kura_changeset:cast(?MODULE, Data, Params, [
        name, description, max_members, open, creator_id, metadata
    ]),
    CS1 = kura_changeset:validate_required(CS, [name, creator_id]),
    CS2 = kura_changeset:validate_length(CS1, name, [{min, 2}, {max, 64}]),
    %% F-17: cap description length so an attacker cannot store
    %% megabytes of text in the groups table.
    CS3 = kura_changeset:validate_length(CS2, description, [{max, 1024}]),
    %% asobi#216: metadata is unbounded jsonb. changeset/2 is a public library
    %% entry point (asobi_engine, self-hosters, future controllers) that casts
    %% it - today's create_group/update_group controllers happen to strip
    %% metadata via an explicit allowlist before calling here, but the cap
    %% belongs on the schema, not on that filtering staying in place
    %% (mirrors asobi_player:registration_changeset/2, #169 M3).
    kura_changeset:validate_change(CS3, metadata, fun metadata_within_limit/1).

-spec metadata_within_limit(dynamic()) -> ok | {error, binary()}.
metadata_within_limit(Metadata) ->
    case asobi_jsonb:check(Metadata, asobi_jsonb:default_metadata_bytes()) of
        ok -> ok;
        too_large -> {error, ~"must be 16 KB or less"};
        not_encodable -> {error, ~"is not encodable"}
    end.
