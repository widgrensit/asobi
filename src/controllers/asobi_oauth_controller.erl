-module(asobi_oauth_controller).
-moduledoc """
Sign-in and account linking with an external identity provider: an OIDC provider
configured in `m:asobi_oidc_config`, or Steam (`m:asobi_steam`).

A provider identity is a row in `m:asobi_player_identity`. See the
authentication guide.
""".

-include_lib("kernel/include/logger.hrl").
-include_lib("kura/include/kura.hrl").

-export([authenticate/1, link/1, unlink/1]).

-ifdef(TEST).
-export([create_player_with_identity/2, validate_oidc_token/2, refresh_provider_metadata/2]).
-endif.

-define(MAX_USERNAME_ATTEMPTS, 3).

-doc "What an action returns to Nova.".
-type response() ::
    {json, integer(), map(), map()}
    | {asobi_error, asobi_error:code()}
    | {asobi_error, asobi_error:code(), asobi_error:details()}.

%% POST /api/v1/auth/oauth
%% Body: {"provider": "google", "token": "<id_token>"}
-doc """
`POST /api/v1/auth/oauth`: sign in with a provider `token`, creating the player
on first sign-in.
""".
-spec authenticate(cowboy_req:req()) -> response().
authenticate(#{json := #{~"provider" := Provider, ~"token" := Token}} = _Req) when
    is_binary(Provider), is_binary(Token)
->
    case validate_provider_token(Provider, Token) of
        {ok, Claims} ->
            ProviderUid = maps:get(provider_uid, Claims),
            case find_identity(Provider, ProviderUid) of
                {ok, Identity} ->
                    login_existing_player(refresh_provider_metadata(Identity, Claims));
                {error, not_found} ->
                    case asobi_registration:check(oauth) of
                        {deny, Reason} -> asobi_auth_error:registration_denied(Reason);
                        ok -> create_player_with_identity(Provider, Claims)
                    end
            end;
        {error, Reason} ->
            provider_rejected(Reason)
    end;
authenticate(_Req) ->
    {asobi_error, ~"missing_field"}.

%% POST /api/v1/auth/link
%% Body: {"provider": "discord", "token": "<id_token>"}
-doc """
`POST /api/v1/auth/link`: attach a provider identity to the caller's account. An
identity already linked to any player answers `auth.provider_already_linked`.
""".
-spec link(cowboy_req:req()) -> response().
link(
    #{json := #{~"provider" := Provider, ~"token" := Token}, auth_data := #{player_id := PlayerId}} =
        _Req
) when is_binary(Provider), is_binary(Token), is_binary(PlayerId) ->
    case validate_provider_token(Provider, Token) of
        {ok, Claims} ->
            ProviderUid = maps:get(provider_uid, Claims),
            case find_identity(Provider, ProviderUid) of
                {ok, _} ->
                    {asobi_error, ~"auth.provider_already_linked"};
                {error, not_found} ->
                    create_identity(PlayerId, Provider, Claims)
            end;
        {error, Reason} ->
            provider_rejected(Reason)
    end;
link(_Req) ->
    {asobi_error, ~"missing_field"}.

%% DELETE /api/v1/auth/unlink?provider=discord
-doc """
`DELETE /api/v1/auth/unlink?provider=...`: detach a provider identity from the
caller, refused when it is the caller's last way to sign in.
""".
-spec unlink(cowboy_req:req()) -> response().
unlink(
    #{parsed_qs := #{~"provider" := Provider}, auth_data := #{player_id := PlayerId}} = _Req
) when is_binary(Provider), is_binary(PlayerId) ->
    case find_player_identity(PlayerId, Provider) of
        {ok, Identity} ->
            case has_other_auth(PlayerId, Provider) of
                true ->
                    _ = asobi_repo:delete(asobi_player_identity, Identity),
                    {json, 200, #{}, #{success => true}};
                false ->
                    {asobi_error, ~"auth.last_auth_method"}
            end;
        {error, not_found} ->
            {asobi_error, ~"auth.identity_not_found"}
    end;
unlink(_Req) ->
    {asobi_error, ~"missing_field"}.

%% --- Internal ---

%% `Reason` here is not ours to publish as a code: for Steam it is lifted
%% straight out of the provider's own error response, so a third party would
%% be minting asobi codes. It goes in `details` under one code the client can
%% branch on, and `unsupported_provider` keeps its own code because that one
%% is a deployment-configuration answer, not the provider talking.
-spec provider_rejected(binary()) -> {asobi_error, asobi_error:code(), asobi_error:details()}.
provider_rejected(~"unsupported_provider") ->
    {asobi_error, ~"auth.unsupported_provider", #{}};
provider_rejected(Reason) when is_binary(Reason) ->
    {asobi_error, ~"auth.provider_rejected", #{reason => Reason}}.

-spec validate_provider_token(binary(), binary()) -> {ok, map()} | {error, binary()}.
validate_provider_token(~"steam", Ticket) ->
    asobi_steam:validate_ticket(Ticket);
validate_provider_token(Provider, Token) ->
    case provider_to_atom(Provider) of
        unknown ->
            {error, ~"unsupported_provider"};
        ProviderAtom ->
            case validate_oidc_token(ProviderAtom, Token) of
                {ok, Actor} when is_map(Actor) ->
                    ActorClaims = maps:get(claims, Actor, Actor),
                    case ActorClaims of
                        Claims when is_map(Claims) -> {ok, normalize_claims(Provider, Claims)};
                        _ -> {error, ~"invalid_claims"}
                    end;
                {error, _Reason} ->
                    {error, ~"invalid_token"}
            end
    end.

-spec validate_oidc_token(atom(), binary()) -> {ok, map()} | {error, term()}.
validate_oidc_token(ProviderAtom, Token) ->
    %% This route is unauthenticated (POST /api/v1/auth/oauth, security
    %% => false), so a dependency crash on a malformed or malicious token
    %% must never reach cowboy uncaught - that would be an unbounded
    %% 500/log-write generator with no rate limit on this route. Only
    %% class/reason are logged, never the stacktrace: its arg list can
    %% include the raw token, which - unlike an opaque session token -
    %% embeds the signing input an attacker (or a curious operator
    %% reading logs) could use to reconstruct a still-valid credential.
    %% The case lives INSIDE the try's protected body, not in a `try ... of`
    %% clause list: a value that matches none of the `of` clauses raises
    %% try_clause OUTSIDE the scope the accompanying catch covers (verified -
    %% it is not caught by the same try/catch), which would silently
    %% reopen exactly the crash-to-cowboy gap this fix exists to close.
    %% Inside the body, nova_auth_oidc_jwt:validate_token/3 returning
    %% anything outside its own declared {ok, actor()} | {error, term()}
    %% contract raises case_clause, which the catch below does cover -
    %% no explicit catch-all needed (dialyzer proves the dependency's
    %% current behavior never produces one; a future contract-breaking
    %% change would still be a safe catch, not a crash).
    try
        case nova_auth_oidc_jwt:validate_token(asobi_oidc_config, ProviderAtom, Token) of
            {ok, Result} when is_map(Result) -> {ok, Result};
            {error, _} = Err -> Err
        end
    catch
        Class:Reason ->
            ?LOG_ERROR(#{
                msg => ~"oidc token validation crashed",
                provider => ProviderAtom,
                class => Class,
                reason => Reason
            }),
            {error, validation_failed}
    end.

-spec normalize_claims(binary(), map()) -> map().
normalize_claims(_Provider, Claims) ->
    #{
        provider_uid => maps:get(provider_uid, Claims, maps:get(~"sub", Claims, undefined)),
        provider_email => maps:get(provider_email, Claims, maps:get(~"email", Claims, undefined)),
        provider_display_name =>
            maps:get(
                provider_display_name, Claims, maps:get(~"name", Claims, undefined)
            )
    }.

-spec find_identity(binary(), binary()) -> {ok, map()} | {error, not_found}.
find_identity(Provider, ProviderUid) ->
    Q = kura_query:where(
        kura_query:where(kura_query:from(asobi_player_identity), {provider, Provider}),
        {provider_uid, ProviderUid}
    ),
    case asobi_repo:all(Q) of
        {ok, [Identity]} -> {ok, Identity};
        _ -> {error, not_found}
    end.

-spec find_player_identity(binary(), binary()) -> {ok, map()} | {error, not_found}.
find_player_identity(PlayerId, Provider) ->
    Q = kura_query:where(
        kura_query:where(kura_query:from(asobi_player_identity), {player_id, PlayerId}),
        {provider, Provider}
    ),
    case asobi_repo:all(Q) of
        {ok, [Identity]} -> {ok, Identity};
        _ -> {error, not_found}
    end.

%% A provider's claims about a player are not constant. Steam's `vac_banned` is
%% the case that matters: written once at signup it would be a snapshot of the
%% day the account was created, and a stale `false` reads as "this player is
%% clean" rather than "nobody has looked since". So the identity is refreshed on
%% every login, from the claims the provider just returned.
%%
%% Best-effort on purpose. A failed refresh must not fail a login that the
%% provider has already accepted - the same call the guest controller makes about
%% its own metadata write. The caller gets the row it will actually use either
%% way, refreshed if the write landed and unchanged if it did not.
-spec refresh_provider_metadata(map(), map()) -> map().
refresh_provider_metadata(Identity, Claims) ->
    case maps:get(provider_metadata, Claims, #{}) of
        Fresh when is_map(Fresh), map_size(Fresh) > 0 ->
            case maps:get(provider_metadata, Identity, #{}) of
                Fresh ->
                    Identity;
                _Stale ->
                    write_provider_metadata(Identity, Fresh)
            end;
        _NothingToSay ->
            Identity
    end.

-spec write_provider_metadata(map(), map()) -> map().
write_provider_metadata(Identity, Fresh) ->
    CS = asobi_player_identity:changeset(Identity, #{provider_metadata => Fresh}),
    case asobi_repo:update(CS) of
        {ok, Updated} ->
            Updated;
        {error, Reason} ->
            ?LOG_WARNING(#{
                event => provider_metadata_refresh_failed,
                provider => maps:get(provider, Identity, undefined),
                reason => Reason
            }),
            Identity
    end.

-spec login_existing_player(map()) -> response().
login_existing_player(Identity) ->
    PlayerId = maps:get(player_id, Identity),
    case asobi_repo:get(asobi_player, PlayerId) of
        {ok, Player} ->
            asobi_auth_tokens:issue(Player, 200, #{username => maps:get(username, Player)});
        {error, _} ->
            %% The identity outlived its player row: an internal inconsistency,
            %% not something the caller can act on.
            {asobi_error, ~"internal"}
    end.

-spec create_player_with_identity(binary(), map()) -> response().
create_player_with_identity(Provider, Claims) ->
    create_player_with_identity(Provider, Claims, 1).

-spec create_player_with_identity(binary(), map(), pos_integer()) -> response().
create_player_with_identity(Provider, Claims, Attempt) ->
    ProviderUid = maps:get(provider_uid, Claims),
    DisplayName = maps:get(provider_display_name, Claims, undefined),
    Username = generate_username(Provider, ProviderUid),
    PlayerParams = #{
        username => Username,
        display_name => maybe_value(DisplayName, Username)
    },
    CS = kura_changeset:cast(asobi_player, #{}, PlayerParams, [username, display_name]),
    CS1 = kura_changeset:validate_required(CS, [username]),
    %% Player insert and identity insert happen in one transaction: on
    %% identity-insert failure (concurrent first-sign-in for the same
    %% {provider, provider_uid} won the race), the DB itself rolls the player
    %% row back instead of a separate compensating delete that could fail
    %% silently and leave exactly the orphan this is closing (found in
    %% security review of the delete-based version).
    Result =
        try
            asobi_repo:transaction(fun() ->
                case asobi_repo:insert(CS1) of
                    {ok, Player} ->
                        PlayerId = maps:get(id, Player),
                        case insert_identity(PlayerId, Provider, Claims) of
                            {ok, _Identity} ->
                                _ = asobi_player_stats:init(PlayerId),
                                {ok, Player};
                            {error, _} = IErr ->
                                throw({rollback, identity, IErr})
                        end;
                    {error, _} = PErr ->
                        throw({rollback, player, PErr})
                end
            end)
        catch
            throw:{rollback, identity, CaughtIErr} -> {error, identity, CaughtIErr};
            throw:{rollback, player, CaughtPErr} -> {error, player, CaughtPErr}
        end,
    case Result of
        {ok, Player} when is_map(Player) ->
            asobi_auth_tokens:issue(Player, 200, #{username => Username, created => true});
        {error, identity, {error, #kura_changeset{errors = IErrors}}} ->
            case asobi_auth_error:provider_uid_taken(IErrors) of
                true ->
                    {asobi_error, ~"auth.already_registering"};
                false ->
                    %% A real failure (e.g. a provider claim over a column
                    %% limit), not the identity race - do not log Claims,
                    %% which can carry provider_email.
                    ?LOG_ERROR(#{
                        event => oauth_identity_insert_failed,
                        provider => Provider,
                        errors => IErrors
                    }),
                    {asobi_error, ~"auth.registration_failed"}
            end;
        {error, identity, IErr} ->
            ?LOG_ERROR(#{
                event => oauth_identity_insert_failed, provider => Provider, reason => IErr
            }),
            {asobi_error, ~"auth.registration_failed"};
        {error, player, {error, #kura_changeset{errors = Errors}}} when
            Attempt < ?MAX_USERNAME_ATTEMPTS
        ->
            case asobi_auth_error:username_taken(Errors) of
                true ->
                    ?LOG_WARNING(#{
                        event => oauth_username_collision, provider => Provider, attempt => Attempt
                    }),
                    create_player_with_identity(Provider, Claims, Attempt + 1);
                false ->
                    {asobi_error, ~"auth.registration_failed"}
            end;
        {error, player, _} ->
            {asobi_error, ~"auth.registration_failed"}
    end.

-spec create_identity(binary(), binary(), map()) -> response().
create_identity(PlayerId, Provider, Claims) ->
    case insert_identity(PlayerId, Provider, Claims) of
        {ok, Identity} ->
            {json, 200, #{}, #{
                provider => Provider,
                provider_uid => maps:get(provider_uid, Identity),
                linked => true
            }};
        {error, _} ->
            {asobi_error, ~"auth.link_failed"}
    end.

-spec insert_identity(binary(), binary(), map()) -> {ok, map()} | {error, term()}.
insert_identity(PlayerId, Provider, Claims) ->
    Params = #{
        player_id => PlayerId,
        provider => Provider,
        provider_uid => maps:get(provider_uid, Claims),
        provider_email => maps:get(provider_email, Claims, undefined),
        provider_display_name => maps:get(provider_display_name, Claims, undefined),
        %% Whatever the provider considers its own. Steam puts the VAC verdict
        %% and the Family Sharing owner here; a provider that supplies nothing
        %% gets the column default and nothing changes for it (asobi#520).
        provider_metadata => maps:get(provider_metadata, Claims, #{})
    },
    CS = asobi_player_identity:changeset(#{}, Params),
    asobi_repo:insert(CS).

-spec has_other_auth(binary(), binary()) -> boolean().
has_other_auth(PlayerId, ExcludeProvider) ->
    HasPassword =
        case asobi_repo:get(asobi_player, PlayerId) of
            {ok, Player} -> maps:get(hashed_password, Player, undefined) =/= undefined;
            _ -> false
        end,
    Q = kura_query:where(kura_query:from(asobi_player_identity), {player_id, PlayerId}),
    OtherProviders =
        case asobi_repo:all(Q) of
            {ok, Identities} ->
                [I || I <- Identities, maps:get(provider, I) =/= ExcludeProvider];
            _ ->
                []
        end,
    HasPassword orelse length(OtherProviders) > 0.

-spec generate_username(binary(), binary()) -> binary().
generate_username(Provider, ProviderUid) ->
    %% NOT rand:uniform/1: non-crypto and only ~13 bits of entropy.
    Short = binary:part(ProviderUid, 0, min(8, byte_size(ProviderUid))),
    Rand = asobi_id:rand_suffix(4),
    <<Provider/binary, "_", Short/binary, "_", Rand/binary>>.

-spec maybe_value(term(), term()) -> term().
maybe_value(undefined, Default) -> Default;
maybe_value(Value, _Default) -> Value.

-spec provider_to_atom(binary()) -> atom().
provider_to_atom(~"google") -> google;
provider_to_atom(~"apple") -> apple;
provider_to_atom(~"microsoft") -> microsoft;
provider_to_atom(~"discord") -> discord;
provider_to_atom(_) -> unknown.
