-module(asobi_dgram_gw_tests).
-include_lib("eunit/include/eunit.hrl").

%% The role split as asobi sees it. The gateway's own gating, its dependency
%% boundary and its table owner are tested in asobi_dgram_gw.

role_test_() ->
    {foreach, fun setup/0, fun cleanup/1, [
        {"engine is the default, and it is the whole tree", fun engine_is_the_default/0},
        {"the gateway role starts none of the engine", fun gw_role_starts_no_engine/0},
        {"the engine depends on the gateway, never the reverse", fun engine_depends_on_gateway/0}
    ]}.

setup() -> application:get_env(asobi, role).
cleanup(undefined) -> application:unset_env(asobi, role);
cleanup({ok, V}) -> application:set_env(asobi, role, V).

%% --- Role gating ---

%% A deployment that has never heard of the gateway must get exactly what it had.
engine_is_the_default() ->
    application:unset_env(asobi, role),
    ?assertNot(asobi_dgram_gw_sup:enabled()),
    {ok, {_Flags, Children}} = asobi_sup:init([]),
    Ids = [Id || #{id := Id} <- Children],
    ?assert(lists:member(asobi_world_sup, Ids)),
    ?assert(lists:member(asobi_lua_sup, Ids)),
    ?assertNot(lists:member(asobi_dgram_gw_sup, Ids)).

%% Half of the isolation the two-role split exists for: an engine booted into the
%% gateway role starts no zone, no Lua VM and no match. The gateway's own tree is
%% not here either - it belongs to `asobi_dgram_gw_app`, which is what lets it
%% start in a release that has no `asobi` in it at all (asobi#513).
gw_role_starts_no_engine() ->
    application:set_env(asobi, role, dgram_gw),
    ?assert(asobi_dgram_gw_sup:enabled()),
    {ok, {_Flags, Children}} = asobi_sup:init([]),
    ?assertEqual([], Children).

%% The direction that makes the codec shared without making the gateway carry
%% the engine.
engine_depends_on_gateway() ->
    _ = application:load(asobi),
    _ = application:load(asobi_dgram_gw),
    ?assert(lists:member(asobi_dgram_gw, app_applications(asobi))),
    ?assertNot(lists:member(asobi, app_applications(asobi_dgram_gw))).

%% application:get_key/2 answers {ok, term()}. See docs/eqwalizer-idioms.md.
-spec app_applications(atom()) -> [atom()].
app_applications(App) ->
    {ok, Value} = application:get_key(App, applications),
    case Value of
        List when is_list(List) -> [A || A <- List, is_atom(A)]
    end.
