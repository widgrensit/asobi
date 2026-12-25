-module(asobi_registration).
-moduledoc """
The signup posture: whether a public create path may mint a new player.

The posture has two layers. `registration` is the operator's key from
`sys.config` and wins whenever it is set; `script_registration` is what the
loaded game declared (see `m:asobi_game_config`). A game bundle can therefore
choose a posture for a deployment that states none, and can never widen one
that does. Unset, or an unrecognised value, means `open`.
""".

-include_lib("kernel/include/logger.hrl").

-export([mode/0, check/1, log_mode/0]).

-doc """
A registration mode: `open` allows every signup path, `oauth_only` refuses
password registration, `closed` refuses all of them.
""".
-type mode() :: open | oauth_only | closed.
-doc "A signup path.".
-type kind() :: password | oauth | guest.

-export_type([mode/0, kind/0]).

-doc """
The effective registration mode.

The operator's `registration` key wins when set, then the game's
`script_registration`, then `open`. An unrecognised value reads as `open`
silently; `log_mode/0` reports it once at boot.
""".
-spec mode() -> mode().
mode() ->
    case classify() of
        {ok, Mode} -> Mode;
        {invalid, _} -> open
    end.

-spec classify() -> {ok, mode()} | {invalid, term()}.
classify() ->
    case application:get_env(asobi, registration) of
        undefined -> classify_value(application:get_env(asobi, script_registration, open));
        {ok, Value} -> classify_value(Value)
    end.

-spec classify_value(term()) -> {ok, mode()} | {invalid, term()}.
classify_value(open) -> {ok, open};
classify_value(oauth_only) -> {ok, oauth_only};
classify_value(closed) -> {ok, closed};
classify_value(Other) -> {invalid, Other}.

-doc """
Whether a create path of the given kind may mint a new player under the current
mode.

`closed` denies every public signup path (password, first-time OAuth, first-time
guest) with `registration_closed`; `oauth_only` denies only password
registration, with `password_registration_disabled`, and leaves guest signup to
its own `guest_auth` toggle.
""".
-spec check(kind()) -> ok | {deny, binary()}.
check(Kind) -> check(mode(), Kind).

-spec check(mode(), kind()) -> ok | {deny, binary()}.
check(open, _) -> ok;
check(closed, _) -> {deny, ~"registration_closed"};
check(oauth_only, password) -> {deny, ~"password_registration_disabled"};
check(oauth_only, oauth) -> ok;
check(oauth_only, guest) -> ok.

-doc """
Logs the active mode once at boot.

An unrecognised value is logged at error level, so an operator sees that the
intended posture did not take effect and `open` is in force.
""".
-spec log_mode() -> ok.
log_mode() ->
    case classify() of
        {ok, Mode} ->
            ?LOG_NOTICE(#{event => registration_mode, mode => Mode});
        {invalid, Value} ->
            ?LOG_ERROR(#{event => invalid_registration_mode, value => Value, using => open})
    end,
    ok.
