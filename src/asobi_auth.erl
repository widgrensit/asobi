-module(asobi_auth).
-moduledoc """
The `nova_auth` configuration asobi authenticates players with: `asobi_repo`,
`asobi_player` as the user schema, `asobi_player_token` for tokens, username and
password identity, and pbkdf2-sha256 hashing.
""".
-behaviour(nova_auth).

-export([config/0]).

-doc """
The `nova_auth` callback: `asobi_repo` with `asobi_player` and
`asobi_player_token`, username and `hashed_password` identity, 30-day sessions,
pbkdf2-sha256 hashing and 32-byte tokens. Access and refresh token lifetimes
are nova_auth's defaults.
""".
-spec config() -> map().
config() ->
    #{
        repo => asobi_repo,
        user_schema => asobi_player,
        token_schema => asobi_player_token,
        user_identity_field => username,
        user_password_field => hashed_password,
        session_validity_days => 30,
        %% Access/refresh TTLs use nova_auth defaults (60 min / 30 days).
        hash_algorithm => pbkdf2_sha256,
        token_bytes => 32
    }.
