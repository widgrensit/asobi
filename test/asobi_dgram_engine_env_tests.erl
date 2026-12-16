-module(asobi_dgram_engine_env_tests).
-include_lib("eunit/include/eunit.hrl").

%% Folding the engine's datagram keys into the application env. The gateway's
%% keys (role, dgram, dgram_link_secret) are asobi_dgram_gw's and tested there.

-define(VARS, [
    "ASOBI_DGRAM_GATEWAY",
    "ASOBI_DGRAM_ENDPOINT",
    "ASOBI_DGRAM_POSE_FIELDS",
    "ASOBI_DGRAM_POSE_PERIOD",
    "ASOBI_BINARY_WIRE"
]).

-define(KEYS, [dgram_gateway, dgram_endpoint, dgram_pose, binary_wire]).

env_test_() ->
    {foreach, fun setup/0, fun cleanup/1, [
        {"nothing set changes nothing", fun empty_is_a_noop/0},
        {"a configured sys.config always wins", fun app_env_wins/0},
        {"the gateway address parses as host:port", fun gateway_parses/0},
        {"a malformed gateway is refused, not half-applied", fun gateway_malformed/0},
        {"the endpoint folds in as given", fun endpoint_folds_in/0},
        {"the pose manifest parses into what the reader accepts", fun pose_parses/0},
        {"a malformed pose manifest is refused", fun pose_malformed/0},
        {"the binary wire folds in, which is what carries the plane", fun binary_wire_folds_in/0},
        {"a pose manifest without the binary wire is reported, not accepted",
            fun pose_without_binary_wire_is_reported/0}
    ]}.

setup() ->
    Saved = [{K, application:get_env(asobi, K)} || K <- ?KEYS],
    [application:unset_env(asobi, K) || K <- ?KEYS],
    [os:unsetenv(V) || V <- ?VARS],
    Saved.

cleanup(Saved) ->
    [os:unsetenv(V) || V <- ?VARS],
    [application:unset_env(asobi, K) || K <- ?KEYS],
    [
        case V of
            undefined -> ok;
            {ok, Val} -> application:set_env(asobi, K, Val)
        end
     || {K, V} <- Saved
    ],
    ok.

%% --- Tests ---

empty_is_a_noop() ->
    ok = asobi_dgram_engine_env:apply(),
    [?assertEqual(undefined, application:get_env(asobi, K)) || K <- ?KEYS].

%% Nothing may have two sources of truth at once. A deployment that configures
%% asobi in Erlang keeps doing so, whatever the container image sets.
app_env_wins() ->
    application:set_env(asobi, dgram_gateway, #{host => "engine-config", port => 1}),
    application:set_env(asobi, dgram_endpoint, ~"from-sys-config"),
    os:putenv("ASOBI_DGRAM_GATEWAY", "gateway:7778"),
    os:putenv("ASOBI_DGRAM_ENDPOINT", "from-the-variable"),
    ok = asobi_dgram_engine_env:apply(),
    ?assertEqual(
        {ok, #{host => "engine-config", port => 1}}, application:get_env(asobi, dgram_gateway)
    ),
    ?assertEqual({ok, ~"from-sys-config"}, application:get_env(asobi, dgram_endpoint)).

gateway_parses() ->
    os:putenv("ASOBI_DGRAM_GATEWAY", "gateway:7778"),
    ok = asobi_dgram_engine_env:apply(),
    ?assertEqual(
        {ok, #{host => "gateway", port => 7778}}, application:get_env(asobi, dgram_gateway)
    ).

%% Refused rather than half-applied. Configuring this is the engine's opt-in, so
%% a half-parsed value would be an engine that dials somewhere unintended.
gateway_malformed() ->
    [
        begin
            os:putenv("ASOBI_DGRAM_GATEWAY", Bad),
            application:unset_env(asobi, dgram_gateway),
            ok = asobi_dgram_engine_env:apply(),
            ?assertEqual(undefined, application:get_env(asobi, dgram_gateway), Bad)
        end
     || Bad <- ["gateway", "gateway:", ":7778", "gateway:notaport", "gateway:99999"]
    ].

endpoint_folds_in() ->
    os:putenv("ASOBI_DGRAM_ENDPOINT", "udp.example.com:7777"),
    ok = asobi_dgram_engine_env:apply(),
    ?assertEqual({ok, ~"udp.example.com:7777"}, application:get_env(asobi, dgram_endpoint)).

%% The order is load-bearing: the wire is a fixed layout with no field names in
%% it, so reordering this changes what every field on the wire means.
pose_parses() ->
    os:putenv("ASOBI_DGRAM_POSE_FIELDS", "x:100,y:100,vx:50"),
    os:putenv("ASOBI_DGRAM_POSE_PERIOD", "30"),
    ok = asobi_dgram_engine_env:apply(),
    ?assertEqual(
        {ok, #{
            fields => [
                #{name => ~"x", scale => 100},
                #{name => ~"y", scale => 100},
                #{name => ~"vx", scale => 50}
            ],
            period_ticks => 30
        }},
        application:get_env(asobi, dgram_pose)
    ),
    %% ...and it is the shape the manifest reader accepts, not merely a map. The
    %% reader also holds the plane's carrier rule, so the wire has to be on for it
    %% to answer at all.
    application:set_env(asobi, binary_wire, true),
    ?assertMatch({ok, #{fields := [_, _, _]}}, asobi_dgram_pose:manifest()).

pose_malformed() ->
    [
        begin
            os:putenv("ASOBI_DGRAM_POSE_FIELDS", Bad),
            application:unset_env(asobi, dgram_pose),
            ok = asobi_dgram_engine_env:apply(),
            ?assertEqual(undefined, application:get_env(asobi, dgram_pose), Bad)
        end
     || Bad <- ["x", "x:", ":100", "x:0", "x:-1", "x:100,y", "x:abc"]
    ].

%% asobi#509. The plane cannot work without the binary wire - a pose names a slot
%% and only an `add` on that wire binds one - and until this existed the wire
%% could not be turned on from the published image at all, so the whole plane was
%% unreachable for the audience it was built for.
binary_wire_folds_in() ->
    os:putenv("ASOBI_BINARY_WIRE", "1"),
    asobi_dgram_engine_env:apply(),
    ?assertEqual({ok, true}, application:get_env(asobi, binary_wire)),

    application:unset_env(asobi, binary_wire),
    os:putenv("ASOBI_BINARY_WIRE", "false"),
    asobi_dgram_engine_env:apply(),
    ?assertEqual({ok, false}, application:get_env(asobi, binary_wire)),

    %% A configured sys.config wins, the same as every other key here.
    application:set_env(asobi, binary_wire, true),
    os:putenv("ASOBI_BINARY_WIRE", "0"),
    asobi_dgram_engine_env:apply(),
    ?assertEqual({ok, true}, application:get_env(asobi, binary_wire)).

%% asobi#509. Configuring the manifest and leaving the wire off looks like a
%% working plane and is not one: every pose names a slot no client can resolve,
%% because the frame that binds slots is the one the server refuses to send.
pose_without_binary_wire_is_reported() ->
    os:putenv("ASOBI_DGRAM_POSE_FIELDS", "x:100,y:100"),
    asobi_dgram_engine_env:apply(),
    ?assertMatch({ok, #{fields := [_ | _]}}, application:get_env(asobi, dgram_pose)),
    ?assertEqual({error, no_binary_wire}, asobi_dgram_engine_env:check_pose_carrier()),

    application:set_env(asobi, binary_wire, true),
    ?assertEqual(ok, asobi_dgram_engine_env:check_pose_carrier()),

    %% No manifest is not a misconfiguration: the plane is simply off.
    application:unset_env(asobi, dgram_pose),
    application:unset_env(asobi, binary_wire),
    ?assertEqual(ok, asobi_dgram_engine_env:check_pose_carrier()).
