-module(asobi_dgram_engine_env).
-moduledoc """
Folds the engine's datagram-plane environment variables into the application env.

The engine half of what `asobi_dgram_env` does for the gateway. That module, in
`asobi_dgram_gw`, reads only what both roles need - `role`, `dgram` and
`dgram_link_secret` - and this one reads the keys only the engine uses:

- `ASOBI_DGRAM_GATEWAY` (`host:port`) -> `dgram_gateway`, the engine's opt-in;
- `ASOBI_DGRAM_ENDPOINT` -> `dgram_endpoint`, the address clients are told;
- `ASOBI_BINARY_WIRE` -> `binary_wire`;
- `ASOBI_DGRAM_POSE_FIELDS` and `ASOBI_DGRAM_POSE_PERIOD` -> `dgram_pose`.

Same rules as every other env module here: a value already in the application
env wins, and a malformed value is logged and left unset rather than half
applied.
""".

-include_lib("kernel/include/logger.hrl").

-export([apply/0, check_pose_carrier/0]).

-doc "Reads the environment into the application env. Idempotent.".
-spec apply() -> ok.
apply() ->
    set_engine_link(),
    set_endpoint(),
    set_binary_wire(),
    set_pose(),
    ok.

%% A pose manifest with the binary wire off configures a plane that can never
%% deliver anything (`asobi_dgram_pose:manifest/0` has the why). Said once at boot
%% rather than left to be found from a game that looks like it has no other
%% players (asobi#509). Called from the engine's start only: the gateway carries
%% the same manifest and never encodes a frame, so the rule is not its business.
-doc "Reports a pose manifest configured without the binary wire that carries it.".
-spec check_pose_carrier() -> ok | {error, no_binary_wire}.
check_pose_carrier() ->
    case {application:get_env(asobi, dgram_pose), application:get_env(asobi, binary_wire, false)} of
        {{ok, _Manifest}, true} ->
            ok;
        {{ok, _Manifest}, _Off} ->
            ?LOG_ERROR(#{
                msg => ~"dgram_pose_without_binary_wire",
                detail => ~"the pose plane needs asobi.binary_wire (ASOBI_BINARY_WIRE=1)"
            }),
            {error, no_binary_wire};
        _ ->
            ok
    end.

%% --- Internal ---

%% `host:port`, which is what a compose file has to hand. Configuring this is the
%% engine's opt-in: without it nothing is dialled and no client can mint.
set_engine_link() ->
    case {application:get_env(asobi, dgram_gateway), os:getenv("ASOBI_DGRAM_GATEWAY")} of
        {undefined, Value} when is_list(Value), Value =/= "" ->
            case host_port(Value) of
                {ok, Host, Port} ->
                    application:set_env(asobi, dgram_gateway, #{host => Host, port => Port});
                error ->
                    ?LOG_ERROR(#{
                        msg => ~"dgram_gateway_malformed",
                        detail => ~"expected host:port",
                        value => list_to_binary(Value)
                    })
            end;
        _ ->
            ok
    end.

set_endpoint() ->
    case application:get_env(asobi, dgram_endpoint) of
        {ok, _} -> ok;
        undefined -> set_binary(dgram_endpoint, "ASOBI_DGRAM_ENDPOINT")
    end.

%% Not a datagram variable, and here anyway: the datagram plane cannot work
%% without it, and until this existed there was no way to turn the binary wire on
%% from the published image at all - which made the whole plane unreachable for
%% exactly the audience that configures asobi with environment variables.
set_binary_wire() ->
    case {application:get_env(asobi, binary_wire), os:getenv("ASOBI_BINARY_WIRE")} of
        {undefined, Value} when Value =:= "1"; Value =:= "true" ->
            application:set_env(asobi, binary_wire, true);
        {undefined, Value} when Value =:= "0"; Value =:= "false" ->
            application:set_env(asobi, binary_wire, false);
        {undefined, Value} when is_list(Value), Value =/= "" ->
            %% Said rather than swallowed, like every other malformed value in
            %% this module. `ASOBI_BINARY_WIRE=yes` otherwise leaves the wire off
            %% and the operator is then told to set the variable they did set.
            ?LOG_ERROR(#{
                msg => ~"binary_wire_malformed",
                detail => ~"expected 1, true, 0 or false",
                value => list_to_binary(Value)
            });
        _ ->
            ok
    end.

%% `x:100,y:100,vx:100,vy:100` - name and scale, in canonical order. Terse
%% because it is a compose file, and order-bearing because the wire is a fixed
%% layout: reordering this changes what every field on the wire means.
set_pose() ->
    case {application:get_env(asobi, dgram_pose), os:getenv("ASOBI_DGRAM_POSE_FIELDS")} of
        {undefined, Value} when is_list(Value), Value =/= "" ->
            case parse_fields(binary:split(list_to_binary(Value), ~",", [global]), []) of
                {ok, Fields} ->
                    Pose = #{fields => Fields},
                    application:set_env(asobi, dgram_pose, with_period(Pose));
                error ->
                    ?LOG_ERROR(#{
                        msg => ~"dgram_pose_fields_malformed",
                        detail => ~"expected name:scale,name:scale",
                        value => list_to_binary(Value)
                    })
            end;
        _ ->
            ok
    end.

with_period(Pose) ->
    case int_env("ASOBI_DGRAM_POSE_PERIOD") of
        {ok, P} -> Pose#{period_ticks => P};
        error -> Pose
    end.

%% Parsed in binaries rather than through the `string` module, whose every
%% function types as chardata() even when handed a plain string. Binaries keep
%% the types honest end to end and are what these values are stored as anyway.
parse_fields([], Acc) ->
    {ok, Acc};
parse_fields([Spec | Rest], Acc) ->
    case binary:split(trim(Spec), ~":", [global]) of
        [Name, ScaleBin] when Name =/= ~"" ->
            case to_int(ScaleBin) of
                {ok, Scale} when Scale > 0 ->
                    %% Appended rather than consed-and-reversed: the list is
                    %% capped at eight fields, and lists:reverse/1's overlay
                    %% erases the element type.
                    parse_fields(Rest, Acc ++ [#{name => Name, scale => Scale}]);
                _ ->
                    error
            end;
        _ ->
            error
    end.

%% Splits on the LAST colon, so an address is read the way a reader would.
host_port(Value) ->
    Bin = trim(list_to_binary(Value)),
    case binary:matches(Bin, ~":") of
        [] ->
            error;
        Matches ->
            At = last_match(Matches),
            Host = binary:part(Bin, 0, At),
            Port = binary:part(Bin, At + 1, byte_size(Bin) - At - 1),
            case {Host, to_int(Port)} of
                {~"", _} -> error;
                {_, {ok, N}} when N > 0, N =< 65535 -> {ok, binary_to_list(Host), N};
                _ -> error
            end
    end.

%% Written out rather than via lists:last/1, whose overlay erases the element
%% type and leaves the offset untypeable.
-spec last_match([{non_neg_integer(), non_neg_integer()}]) -> non_neg_integer().
last_match([{At, _}]) -> At;
last_match([_ | Rest]) -> last_match(Rest).

int_env(Var) ->
    case os:getenv(Var) of
        False when False =:= false; False =:= "" -> error;
        Value -> to_int(list_to_binary(Value))
    end.

-spec to_int(binary()) -> {ok, integer()} | error.
to_int(Bin) ->
    try
        {ok, binary_to_integer(trim(Bin))}
    catch
        _:_ -> error
    end.

%% Leading and trailing ASCII whitespace, written out because `string:trim/1`
%% types as chardata() and a compose file's values are worth being forgiving of.
-spec trim(binary()) -> binary().
trim(Bin) -> trim_trailing(trim_leading(Bin)).

trim_leading(<<C:8, Rest/binary>>) when C =:= $\s; C =:= $\t; C =:= $\n; C =:= $\r ->
    trim_leading(Rest);
trim_leading(Bin) ->
    Bin.

trim_trailing(<<>>) ->
    <<>>;
trim_trailing(Bin) ->
    case binary:last(Bin) of
        C when C =:= $\s; C =:= $\t; C =:= $\n; C =:= $\r ->
            trim_trailing(binary:part(Bin, 0, byte_size(Bin) - 1));
        _ ->
            Bin
    end.

set_binary(Key, Var) ->
    case os:getenv(Var) of
        False when False =:= false; False =:= "" -> ok;
        Value -> application:set_env(asobi, Key, list_to_binary(Value))
    end.
