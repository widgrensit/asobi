-module(asobi_auth_error).
-moduledoc """
Shared normalisation of a registration or guest-upgrade changeset failure into
the stable auth error contract, so the register and guest-upgrade paths don't
each string-match kura changeset internals.

A duplicate username is a 409 conflict with a stable code; anything else is a
422 validation failure with per-field detail for form UIs.
""".

-export([from_changeset_fields/1, username_taken/1, provider_uid_taken/1]).
-export([validation_failed/1, registration_denied/1]).

%% kura's default message for a unique-index violation.
-define(UNIQUE_MSG, ~"has already been taken").

-doc """
Maps the field errors of a failed registration changeset to a response.

A username uniqueness violation becomes the `auth.username_taken` error code;
anything else is a `validation_failed/1` response.
""".
-spec from_changeset_fields(map()) ->
    {json, integer(), map(), map()} | {asobi_error, asobi_error:code()}.
from_changeset_fields(#{username := Msgs} = Fields) when is_list(Msgs) ->
    case lists:member(?UNIQUE_MSG, Msgs) of
        true -> {asobi_error, ~"auth.username_taken"};
        false -> validation_failed(Fields)
    end;
from_changeset_fields(Fields) ->
    validation_failed(Fields).

-doc """
Maps a deny reason from `asobi_registration:check/1` to an error code.

`password_registration_disabled` becomes `auth.password_registration_disabled`;
every other reason becomes `auth.registration_closed`, so a reworded or new
reason still lands on a defined code.
""".
-spec registration_denied(binary()) -> {asobi_error, asobi_error:code()}.
registration_denied(~"password_registration_disabled") ->
    {asobi_error, ~"auth.password_registration_disabled"};
registration_denied(_Reason) ->
    {asobi_error, ~"auth.registration_closed"}.

-doc """
Whether a raw kura changeset `errors` list is specifically a username
uniqueness conflict.

The generated-username retry loops in the guest and OAuth paths use this to
tell a collision apart from any other error on the same field before
consuming a retry.
""".
-spec username_taken([{atom(), binary()}]) -> boolean().
username_taken(Errors) ->
    lists:keyfind(username, 1, Errors) =:= {username, ?UNIQUE_MSG}.

-doc """
Whether a raw kura changeset `errors` list is specifically the unique
`{provider, provider_uid}` conflict, meaning a concurrent first sign-in won.

Only that case should read as a retryable "already registering"; any other
insert failure is a real error.
""".
-spec provider_uid_taken([{atom(), binary()}]) -> boolean().
provider_uid_taken(Errors) ->
    lists:keyfind(provider_uid, 1, Errors) =:= {provider_uid, ?UNIQUE_MSG}.

-doc """
Builds the 422 `validation_failed` response for the given per-field errors.

`fields` stays a top-level key (form UIs read it) and is also the error
object's `details`.
""".
-spec validation_failed(map()) -> {json, pos_integer(), map(), map()}.
validation_failed(Fields) ->
    asobi_error:legacy(~"validation_failed", #{fields => Fields}).
