-module(asobi_player).
-moduledoc """
The `players` table: one row per account, whatever the sign-in method.

`password` is virtual; only its hash is stored, in `hashed_password`.
""".
-behaviour(kura_schema).

-include_lib("kura/include/kura.hrl").

-export([table/0, fields/0, associations/0, indexes/0, generate_id/0]).
-export([registration_changeset/2, update_changeset/2, password_changeset/2]).

-doc false.
-spec table() -> binary().
table() -> ~"players".

-doc false.
-spec fields() -> [#kura_field{}].
fields() ->
    [
        #kura_field{name = id, type = uuid, primary_key = true, nullable = false},
        #kura_field{name = username, type = string, nullable = false},
        #kura_field{name = display_name, type = string},
        #kura_field{name = avatar_url, type = string},
        #kura_field{name = password, type = string, virtual = true},
        #kura_field{name = hashed_password, type = string},
        #kura_field{name = metadata, type = jsonb, default = #{}},
        #kura_field{name = banned_at, type = utc_datetime},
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
            name = stats, type = has_one, schema = asobi_player_stats, foreign_key = player_id
        },
        #kura_assoc{name = wallets, type = has_many, schema = asobi_wallet, foreign_key = player_id}
    ].

-doc false.
-spec indexes() -> [{[atom()], map()}].
indexes() ->
    [
        {[username], #{unique => true}}
    ].

%% Invariant (asobi#158): any caller that mints a new player from this
%% changeset on a public path MUST first consult asobi_registration:check/1 and
%% honour a {deny, _} - the registration-mode gate (open|oauth_only|closed) is
%% enforced at the create call sites, not in the schema, so a direct
%% insert here would bypass a `closed`/`oauth_only` deployment.
-doc """
Changeset for a new account: casts `username`, `display_name`, `avatar_url`,
`metadata` and `password`, validates them and hashes the password when valid.

The registration mode is not checked here: a caller minting a player on a
public path must consult `asobi_registration:check/1` first.
""".
-spec registration_changeset(map(), map()) -> #kura_changeset{}.
registration_changeset(Data, Params) ->
    CS = kura_changeset:cast(?MODULE, Data, Params, [
        username, display_name, avatar_url, metadata, password
    ]),
    CS1 = kura_changeset:validate_required(CS, [username, password]),
    CS2 = kura_changeset:validate_length(CS1, username, [{min, 3}, {max, 32}]),
    CS3 = kura_changeset:validate_format(CS2, username, ~"^[a-zA-Z0-9_-]+$"),
    CS4 = kura_changeset:validate_length(CS3, password, [{min, 8}, {max, 128}]),
    %% M3 (#169): registration casts metadata too. No in-tree caller feeds it,
    %% but registration_changeset is a library entry point (asobi_engine,
    %% self-hosters) on the unauthenticated path, so the cap travels with the
    %% schema rather than the controller. Placed before maybe_hash_password so
    %% an oversized blob fails the changeset and skips the pbkdf2 cost (#157).
    CS5 = kura_changeset:validate_change(CS4, metadata, fun metadata_within_limit/1),
    maybe_hash_password(CS5).

%% Only pay the pbkdf2 cost for a changeset that will actually be inserted -
%% hashing an invalid one is wasted work and an unauthenticated-DoS lever (#157).
maybe_hash_password(#kura_changeset{valid = true} = CS) -> hash_password(CS);
maybe_hash_password(CS) -> CS.

-doc "Changeset that sets a new `password` (8 to 128 bytes) and hashes it when valid.".
-spec password_changeset(map(), map()) -> #kura_changeset{}.
password_changeset(Data, Params) ->
    CS = kura_changeset:cast(?MODULE, Data, Params, [password]),
    CS1 = kura_changeset:validate_required(CS, [password]),
    CS2 = kura_changeset:validate_length(CS1, password, [{min, 8}, {max, 128}]),
    maybe_hash_password(CS2).

-spec hash_password(#kura_changeset{}) -> #kura_changeset{}.
hash_password(CS) ->
    case kura_changeset:get_change(CS, password) of
        undefined ->
            CS;
        Password when is_binary(Password) ->
            Hashed = nova_auth_password:hash(Password),
            kura_changeset:put_change(CS, hashed_password, Hashed)
    end.

-doc """
Changeset for a player's own profile edits: `display_name` (at most 64),
`avatar_url` and a size-capped `metadata`.
""".
-spec update_changeset(map(), map()) -> #kura_changeset{}.
update_changeset(Data, Params) ->
    CS = kura_changeset:cast(?MODULE, Data, Params, [display_name, avatar_url, metadata]),
    CS1 = kura_changeset:validate_length(CS, display_name, [{max, 64}]),
    %% M3: `metadata` is unbounded jsonb - any authenticated player could
    %% PUT a huge blob and persist it. Cap the encoded size. Only runs when
    %% metadata is in the change; the global body cap is 1 MiB, this bounds
    %% the per-row blob well under it.
    kura_changeset:validate_change(CS1, metadata, fun metadata_within_limit/1).

-spec metadata_within_limit(dynamic()) -> ok | {error, binary()}.
metadata_within_limit(Metadata) ->
    case asobi_jsonb:check(Metadata, asobi_jsonb:default_metadata_bytes()) of
        ok -> ok;
        too_large -> {error, ~"must be 16 KB or less"};
        not_encodable -> {error, ~"is not encodable"}
    end.
