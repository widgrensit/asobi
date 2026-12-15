-module(asobi_dgram_env_tests).
-include_lib("eunit/include/eunit.hrl").

%% The pose manifest the gateway's env reader produces is one asobi's manifest
%% reader accepts. The reader's own tests live in asobi_dgram_gw; this is the
%% half that needs both packages.

-define(VARS, [
    "ASOBI_ROLE",
    "ASOBI_DGRAM_PORT",
    "ASOBI_DGRAM_LINK_PORT",
    "ASOBI_DGRAM_SHARDS",
    "ASOBI_DGRAM_LINK_SECRET",
    "ASOBI_DGRAM_LINK_SECRET_FILE",
    "ASOBI_DGRAM_GATEWAY",
    "ASOBI_DGRAM_ENDPOINT",
    "ASOBI_DGRAM_POSE_FIELDS",
    "ASOBI_DGRAM_POSE_PERIOD",
    "ASOBI_BINARY_WIRE"
]).

-define(KEYS, [
    role, dgram, dgram_link_secret, dgram_gateway, dgram_endpoint, dgram_pose, binary_wire
]).

env_test_() ->
    {foreach, fun setup/0, fun cleanup/1, [
        {"the pose manifest parses into what the reader accepts", fun pose_parses/0}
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

%% The order is load-bearing: the wire is a fixed layout with no field names in
%% it, so reordering this changes what every field on the wire means.
pose_parses() ->
    os:putenv("ASOBI_DGRAM_POSE_FIELDS", "x:100,y:100,vx:50"),
    os:putenv("ASOBI_DGRAM_POSE_PERIOD", "30"),
    ok = asobi_dgram_env:apply(),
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
