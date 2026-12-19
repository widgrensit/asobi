-module(asobi_lua_api_tests).
-include_lib("eunit/include/eunit.hrl").
-include_lib("kura/include/kura.hrl").

-spec fixture(string()) -> file:filename_all().
fixture(Name) ->
    {ok, LibDir} = safe_lib_dir(),
    filename:absname(
        filename:join([LibDir, "test", "fixtures", "lua", Name])
    ).

-spec safe_lib_dir() -> {ok, string()}.
safe_lib_dir() ->
    case code:lib_dir(asobi) of
        {error, bad_name} -> error(asobi_not_loaded);
        Dir -> {ok, Dir}
    end.

%% --- Tests ---

api_test_() ->
    {setup, fun mock/0, fun unmock/1, {foreach, fun setup/0, cases()}}.

cases() ->
    [
        {"game.id returns binary", fun game_id/0},
        {"game.broadcast forwards to match server", fun game_broadcast/0},
        {"game.broadcast accepts an underscore/hyphen/digit name",
            fun game_broadcast_name_charset_ok/0},
        {"game.broadcast rejects a reserved event name", fun game_broadcast_reserved_name/0},
        {"game.broadcast rejects a dotted event name", fun game_broadcast_dotted_name/0},
        {"game.broadcast rejects an empty event name", fun game_broadcast_empty_name/0},
        {"game.broadcast rejects an over-long event name", fun game_broadcast_long_name/0},
        {"game.broadcast rejects every core-reserved name",
            fun game_broadcast_rejects_all_reserved/0},
        {"game.match.set_joinable closes the match", fun game_match_set_joinable/0},
        {"game.match.set_joinable reopens it", fun game_match_set_joinable_true/0},
        {"game.match.set_joinable rejects a non-boolean", fun game_match_set_joinable_bad_arg/0},
        {"game.bots.add places a bot", fun game_bots_add/0},
        {"game.bots.add rejects an out-of-shape name", fun game_bots_add_bad_name/0},
        {"game.bots.remove removes one", fun game_bots_remove/0},
        {"match.set_joinable is refused in a world VM", fun set_joinable_world_vm/0},
        {"match.set_joinable is refused in a zone VM", fun set_joinable_zone_vm/0},
        {"bots.add is refused in a world VM", fun bots_add_world_vm/0},
        {"bots.remove is refused in a world VM", fun bots_remove_world_vm/0},
        {"game.send forwards to presence", fun game_send/0},
        {"game.send preserves a plain string message", fun game_send_string/0},
        {"game.economy.grant calls engine", fun game_economy_grant/0},
        {"game.economy.debit calls engine", fun game_economy_debit/0},
        {"game.economy.balance returns wallets", fun game_economy_balance/0},
        {"game.economy.purchase returns ok", fun game_economy_purchase/0},
        {"game.leaderboard.submit calls server", fun game_lb_submit/0},
        {"game.leaderboard.top returns entries", fun game_lb_top/0},
        {"game.leaderboard.rank returns rank", fun game_lb_rank/0},
        {"game.leaderboard.around returns entries", fun game_lb_around/0},
        {"game.notify sends notification", fun game_notify/0},
        {"game.notify_many forwards ids", fun game_notify_many/0},
        {"game.notify_many reports only the recipients reached", fun game_notify_many_partial/0},
        {"game.storage.get reads doc", fun game_storage_get/0},
        {"game.storage.set writes doc", fun game_storage_set/0},
        {"game.storage.player_get reads player doc", fun game_storage_player_get/0},
        {"game.storage.player_set writes player doc", fun game_storage_player_set/0},
        {"game.storage.set upserts on a second write (asobi#296)",
            fun game_storage_set_upserts_second_write/0},
        {"game.storage.set scopes global vs player rows independently (asobi#296 follow-up)",
            fun game_storage_isolates_global_and_player_writes/0},
        {"game.chat.send sends message", fun game_chat_send/0},
        {"api installed in match init", fun api_in_match_init/0},
        {"game api callable from lua script", fun game_api_from_script/0},
        {"game.spatial.query_radius returns results", fun spatial_query_radius/0},
        {"game.spatial.query_radius opts filter by type", fun spatial_query_radius_with_opts/0},
        {"game.spatial.nearest returns closest", fun spatial_nearest/0},
        {"game.spatial.nearest forwards the opts it honours", fun spatial_nearest_with_opts/0},
        {"game.spatial.query_radius accepts an empty entities table",
            fun spatial_query_radius_empty_entities/0},
        {"game.spatial.nearest accepts an empty entities table",
            fun spatial_nearest_empty_entities/0},
        {"game.spatial.in_range checks distance", fun spatial_in_range/0},
        {"game.spatial.distance returns distance", fun spatial_distance/0},
        {"game.zone.spawn calls zone", fun zone_spawn/0},
        {"game.zone.spawn with overrides forwards them", fun zone_spawn_with_overrides/0},
        {"game.zone.spawn with a known template_id returns true", fun zone_spawn_known_template/0},
        {"game.zone.spawn with a typo'd template_id returns false, not true",
            fun zone_spawn_unknown_template/0},
        {"game.zone.spawn with overrides and a typo'd template_id returns false",
            fun zone_spawn_unknown_template_with_overrides/0},
        {"game.zone.despawn calls zone", fun zone_despawn/0},
        {"game.zone.park asks the zone to stop", fun zone_park/0},
        {"game.zone.park errors without zone context", fun zone_park_no_zone/0},
        {"game.spatial.query_radius zone-based", fun spatial_zone_query_radius/0},
        {"game.spatial.query_rect zone-based", fun spatial_zone_query_rect/0},
        {"game.spatial.query_rect errors without zone", fun spatial_query_rect_no_zone/0},
        {"game.spatial.neighbours_radius reads the touching zones",
            fun spatial_neighbours_radius/0},
        {"game.spatial.neighbours_radius honours opts", fun spatial_neighbours_radius_opts/0},
        {"game.spatial.neighbours_radius filters a binary-keyed band",
            fun spatial_neighbours_radius_opts_binary_keys/0},
        {"game.spatial.* name the opt they cannot use", fun spatial_opts_are_validated/0},
        {"every opt asobi_spatial honours decodes", fun spatial_honoured_opts_all_decode/0},
        {"game.spatial decodes the opts it honours", fun spatial_opts_are_decoded/0},
        {"game.spatial.in_range answers false, not a truthy table, with no position",
            fun spatial_in_range_no_position/0},
        {"game.spatial.distance names the entity with no position",
            fun spatial_distance_no_position/0},
        {"an unknown opt key is length-bounded in the error",
            fun spatial_unknown_opt_key_is_bounded/0},
        {"an unknown opt key is neutralised in the error",
            fun spatial_unknown_opt_key_is_neutralised/0},
        {"an opts id list is capped", fun spatial_id_set_is_capped/0},
        {"game.spatial.neighbours_rect reads the touching zones", fun spatial_neighbours_rect/0},
        {"game.spatial.neighbours_* error without grid context", fun spatial_neighbours_no_grid/0},
        {"game.zone.apply reaches the owning zone", fun zone_apply_delivers/0},
        {"game.zone.apply refuses an entity no neighbour publishes",
            fun zone_apply_refuses_unseen/0},
        {"game.zone.apply errors without grid context", fun zone_apply_no_grid/0},
        {"game.zone.apply refuses a non-table event", fun zone_apply_bad_event/0},
        {"game.zone.apply refuses an oversized event", fun zone_apply_oversized_event/0},
        {"game.zone.apply is bounded per tick", fun zone_apply_send_budget/0},
        {"game.spatial.neighbours_* reject bad arity", fun spatial_neighbours_bad_args/0},
        {"game.terrain.get_chunk returns data", fun terrain_get_chunk/0},
        {"game.terrain.get_chunk errors without store", fun terrain_get_chunk_no_store/0},
        {"game.terrain.preload forwards coords", fun terrain_preload/0},
        {"to_storage_value preserves scalars", fun to_storage_value_scalars/0},
        {"to_storage_value preserves maps", fun to_storage_value_maps/0},
        {"to_storage_value preserves arrays", fun to_storage_value_arrays/0},
        {"to_storage_value preserves nested structures", fun to_storage_value_nested/0},
        {"player_set forwards a scalar number", fun storage_player_set_scalar/0},
        {"player_set forwards a binary", fun storage_player_set_binary/0},
        {"player_set forwards an array", fun storage_player_set_array/0},
        {"probe ctx: game.economy.grant is inert", fun probe_economy_grant_inert/0},
        {"probe ctx: game.economy.debit is inert", fun probe_economy_debit_inert/0},
        {"probe ctx: game.economy.purchase is inert", fun probe_economy_purchase_inert/0},
        {"probe ctx: game.economy.balance still runs for real", fun probe_economy_balance_live/0},
        {"probe ctx: game.broadcast is inert", fun probe_broadcast_inert/0},
        {"probe ctx: game.send is inert", fun probe_send_inert/0},
        {"probe ctx: game.leaderboard.submit is inert", fun probe_lb_submit_inert/0},
        {"probe ctx: game.leaderboard.top still runs for real", fun probe_lb_top_live/0},
        {"probe ctx: game.notify is inert", fun probe_notify_inert/0},
        {"probe ctx: game.notify_many is inert", fun probe_notify_many_inert/0},
        {"probe ctx: game.storage.set is inert", fun probe_storage_set_inert/0},
        {"probe ctx: game.storage.get still runs for real", fun probe_storage_get_live/0},
        {"probe ctx: game.chat.send is inert", fun probe_chat_send_inert/0},
        {"install creates exactly the reserved namespaces", fun install_creates_reserved/0},
        {"probe install creates the same namespaces", fun probe_install_creates_reserved/0},
        {"storage on by default installs game.storage", fun storage_enabled_installs_namespace/0},
        {"storage off withholds game.storage at install",
            fun storage_disabled_withholds_namespace/0},
        {"storage off withholds game.storage in a probe VM too",
            fun storage_disabled_withholds_namespace_probe/0}
    ].

%% The mocks live for the whole module. Before each test setup/0 clears their
%% call history and puts the default stubs back, and nothing else: a stub a
%% test body sets on a function setup/0 does not stub stays for every later
%% test. Stub such a function in setup/0 too.
mocks() ->
    [
        {asobi_id, []},
        {asobi_match_server, []},
        %% passthrough: the same module owns validate_bot_name/1, which the
        %% game.bots.add binding calls for real before it casts.
        {asobi_bot_spawner, [passthrough]},
        {asobi_presence, [non_strict]},
        {asobi_economy, []},
        {asobi_leaderboard_server, []},
        {asobi_notify, []},
        {asobi_repo, []},
        {asobi_chat_channel, []},
        {asobi_zone, []},
        {asobi_terrain_store, []}
    ].

mocked() ->
    [Module || {Module, _} <- mocks()].

mock() ->
    _ = [asobi_mock:new(Module, [no_link | Options]) || {Module, Options} <- mocks()],
    ok.

unmock(_) ->
    asobi_mock:unload(mocked()).

setup() ->
    %% Created here rather than in the test body: an ETS table dies with the
    %% process that made it, and a eunit test body is a throwaway process, so a
    %% table made there is already going away by the next test. In production
    %% the owner is the world's instance supervisor.
    case persistent_term:get({?MODULE, border_tab}, undefined) of
        undefined -> persistent_term:put({?MODULE, border_tab}, asobi_zone_border:new());
        Tab when is_reference(Tab); is_atom(Tab) -> ets:delete_all_objects(Tab)
    end,
    asobi_mock:reset(mocked()),
    asobi_mock:expect(asobi_id, generate, fun() -> ~"test-uuid-v7" end),
    asobi_mock:expect(asobi_match_server, broadcast_event, fun(_, _, _) -> ok end),
    asobi_mock:expect(asobi_match_server, set_joinable, fun(_, _) -> ok end),
    asobi_mock:expect(asobi_bot_spawner, add_bot, fun(_, _) -> ok end),
    asobi_mock:expect(asobi_bot_spawner, remove_bot, fun(_, _) -> ok end),
    asobi_mock:expect(asobi_presence, send, fun(_, _) -> ok end),
    asobi_mock:expect(asobi_economy, grant, fun(_, _, _, _) ->
        {ok, #{~"currency" => ~"gold", ~"balance" => 500}}
    end),
    asobi_mock:expect(asobi_economy, debit, fun(_, _, _, _) ->
        {ok, #{~"currency" => ~"gold", ~"balance" => 450}}
    end),
    asobi_mock:expect(asobi_economy, get_wallets, fun(_) ->
        {ok, [#{currency => ~"gold", balance => 500}]}
    end),
    asobi_mock:expect(asobi_economy, purchase, fun(_, _) ->
        {ok, #{~"item" => ~"sword"}}
    end),
    asobi_mock:expect(asobi_leaderboard_server, submit, fun(_, _, _) -> ok end),
    asobi_mock:expect(asobi_leaderboard_server, top, fun(_, _) ->
        [{~"p1", 100, 1}, {~"p2", 80, 2}]
    end),
    asobi_mock:expect(asobi_leaderboard_server, rank, fun(_, _) -> {ok, 3} end),
    asobi_mock:expect(asobi_leaderboard_server, around, fun(_, _, _) ->
        [{~"p1", 100, 1}]
    end),
    asobi_mock:expect(asobi_notify, send, fun(_, _, _, _) -> {ok, #{}} end),
    asobi_mock:expect(asobi_notify, send_many, fun(Ids, _, _, _) -> {ok, Ids, []} end),
    asobi_mock:expect(asobi_repo, all, fun(_) -> {ok, []} end),
    asobi_mock:expect(asobi_repo, insert, fun(_) -> {ok, #{value => #{}}} end),
    asobi_mock:expect(asobi_repo, insert, fun(_, _) -> {ok, #{value => #{}}} end),
    asobi_mock:expect(asobi_repo, update, fun(_) -> {ok, #{value => #{}}} end),
    asobi_mock:expect(asobi_chat_channel, send_message, fun(_, _, _) -> ok end),
    asobi_mock:expect(asobi_zone, spawn_entity, fun(_, _, _) -> ok end),
    asobi_mock:expect(asobi_zone, spawn_entity, fun(_, _, _, _) -> ok end),
    asobi_mock:expect(asobi_zone, despawn_entity, fun(_, _) -> ok end),
    asobi_mock:expect(asobi_zone, park, fun(_) -> ok end),
    asobi_mock:expect(asobi_zone, query_radius, fun(_, _, _) ->
        [{~"e1", {5.0, 5.0}}, {~"e2", {3.0, 4.0}}]
    end),
    asobi_mock:expect(asobi_zone, query_rect, fun(_, _, _) ->
        [{~"e1", {5.0, 5.0}}]
    end),
    asobi_mock:expect(asobi_zone, whereis_zone, fun(_, Coords) -> {ok, spawn_zone_stub(Coords)} end),
    asobi_mock:expect(asobi_zone, apply_effect, fun(_, _, _) -> ok end),
    asobi_mock:expect(asobi_terrain_store, get_chunk, fun(_, _) ->
        {ok, #{~"tiles" => [1, 2, 3]}}
    end),
    asobi_mock:expect(asobi_terrain_store, preload_chunks, fun(_, _) -> ok end),
    ok.

%% --- Test cases ---

game_id() ->
    St = install_api(),
    {ok, [Id | _], _} = asobi_lua_loader:call([~"game", ~"id"], [], St),
    ?assertEqual(~"test-uuid-v7", Id).

game_broadcast() ->
    St = install_api(),
    Code = "return game.broadcast('hello', { msg = 'world' })",
    {ok, [true | _], _} = eval(Code, St),
    %% broadcast uses the live match_pid (self() in the test fixture),
    %% not the match_id binary.
    ?assert(asobi_mock:called(asobi_match_server, broadcast_event, [self(), ~"hello", '_'])).

%% asobi_lua#125: #303 rejects out-of-shape broadcast event names at the
%% socket boundary, so the script author must hear about it here rather than
%% losing the event to a server-side log line.
game_broadcast_name_charset_ok() ->
    St = install_api(),
    Code = "return game.broadcast('round_2-start', { msg = 'world' })",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(
        asobi_mock:called(asobi_match_server, broadcast_event, [self(), ~"round_2-start", '_'])
    ).

game_broadcast_reserved_name() ->
    assert_broadcast_rejected("return game.broadcast('tick', { msg = 'world' }).error").

game_broadcast_dotted_name() ->
    assert_broadcast_rejected("return game.broadcast('my.event', { msg = 'world' }).error").

game_broadcast_empty_name() ->
    assert_broadcast_rejected("return game.broadcast('', { msg = 'world' }).error").

game_broadcast_long_name() ->
    Name = lists:duplicate(65, $a),
    assert_broadcast_rejected("return game.broadcast('" ++ Name ++ "', {}).error").

%% The script-facing guard must stay in step with the wire-facing one: read
%% the reserved list off its owner rather than restating it, so a name added
%% to asobi_ws_handler is covered here without touching this file.
game_broadcast_rejects_all_reserved() ->
    _ = [
        assert_broadcast_rejected(
            "return game.broadcast('" ++ binary_to_list(Name) ++ "', {}).error"
        )
     || Name <- asobi_ws_handler:reserved_event_names()
    ],
    ok.

assert_broadcast_rejected(Code) ->
    St = install_api(),
    {ok, [Error | _], _} = eval(Code, St),
    ?assert(is_binary(Error)),
    ?assertNot(asobi_mock:called(asobi_match_server, broadcast_event, '_')).

game_match_set_joinable() ->
    St = install_api(),
    {ok, [true | _], _} = eval("return game.match.set_joinable(false)", St),
    ?assert(asobi_mock:called(asobi_match_server, set_joinable, [self(), false])).

game_match_set_joinable_true() ->
    St = install_api(),
    {ok, [true | _], _} = eval("return game.match.set_joinable(true)", St),
    ?assert(asobi_mock:called(asobi_match_server, set_joinable, [self(), true])).

game_match_set_joinable_bad_arg() ->
    St = install_api(),
    {ok, [Error | _], _} = eval("return game.match.set_joinable('yes').error", St),
    ?assert(is_binary(Error)),
    ?assertNot(asobi_mock:called(asobi_match_server, set_joinable, '_')).

game_bots_add() ->
    St = install_api(),
    {ok, [true | _], _} = eval("return game.bots.add('Spark')", St),
    ?assert(asobi_mock:called(asobi_bot_spawner, add_bot, [self(), ~"Spark"])).

%% Bounded at the call site so the author sees the problem, rather than
%% discovering a bot named with a space in the roster later.
game_bots_add_bad_name() ->
    St = install_api(),
    {ok, [Error | _], _} = eval("return game.bots.add('has space').error", St),
    ?assert(is_binary(Error)),
    ?assertNot(asobi_mock:called(asobi_bot_spawner, add_bot, '_')).

game_bots_remove() ->
    St = install_api(),
    {ok, [true | _], _} = eval("return game.bots.remove('bot_Spark')", St),
    ?assert(asobi_mock:called(asobi_bot_spawner, remove_bot, [self(), ~"bot_Spark"])).

%% A world and a zone VM bind `match_pid` to the *world* server, so these
%% would otherwise reach asobi_world_server: bots.add would seat a bot in a
%% world (it answers get_info and join with the same shapes), and
%% set_joinable would hit a cast its running/3 has no clause for and take the
%% world down with every player in it.
set_joinable_world_vm() ->
    assert_refused_off_match("return game.match.set_joinable(false).error", install_api_world()),
    ?assertNot(asobi_mock:called(asobi_match_server, set_joinable, '_')).

set_joinable_zone_vm() ->
    assert_refused_off_match(
        "return game.match.set_joinable(false).error", install_api_with_zone()
    ),
    ?assertNot(asobi_mock:called(asobi_match_server, set_joinable, '_')).

bots_add_world_vm() ->
    assert_refused_off_match("return game.bots.add('Spark').error", install_api_world()),
    ?assertNot(asobi_mock:called(asobi_bot_spawner, add_bot, '_')).

bots_remove_world_vm() ->
    assert_refused_off_match("return game.bots.remove('bot_Spark').error", install_api_world()),
    ?assertNot(asobi_mock:called(asobi_bot_spawner, remove_bot, '_')).

assert_refused_off_match(Code, St) ->
    {ok, [Error | _], _} = eval(Code, St),
    ?assert(is_binary(Error)),
    ?assertNotEqual(nomatch, binary:match(Error, ~"only available in a match")).

game_send() ->
    St = install_api(),
    Code = "return game.send('p1', { kind = 'hello' })",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_presence, send, [~"p1", '_'])).

%% A plain string message must reach the player as-is, not silently
%% collapse to an empty map (asobi#233 - game.send's message previously
%% went through to_map/1, which drops anything that isn't a table).
game_send_string() ->
    St = install_api(),
    Code = "return game.send('p1', 'jij bent speler nummer 3')",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(
        asobi_mock:called(asobi_presence, send, [~"p1", {game_message, ~"jij bent speler nummer 3"}])
    ).

game_economy_balance() ->
    St = install_api(),
    Code = "local r = game.economy.balance('p1')\nreturn r.ok ~= nil",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_economy, get_wallets, [~"p1"])).

game_economy_purchase() ->
    St = install_api(),
    Code = "local r = game.economy.purchase('p1', 'sword')\nreturn r.ok ~= nil",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_economy, purchase, [~"p1", ~"sword"])).

game_lb_top() ->
    St = install_api(),
    Code =
        "local r = game.leaderboard.top('kills', 10)\n"
        "return #r.ok",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(2, trunc(Count)),
    ?assert(asobi_mock:called(asobi_leaderboard_server, top, [~"kills", 10])).

game_lb_rank() ->
    St = install_api(),
    Code = "local r = game.leaderboard.rank('kills', 'p1')\nreturn r.ok",
    {ok, [Rank | _], _} = eval(Code, St),
    ?assertEqual(3, trunc(Rank)).

game_lb_around() ->
    St = install_api(),
    Code = "local r = game.leaderboard.around('kills', 'p1', 5)\nreturn #r.ok",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(1, trunc(Count)).

game_notify_many() ->
    St = install_api(),
    Code = "local r = game.notify_many({'p1','p2'}, 'reward', 'gg')\nreturn #r.ok",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(2, trunc(Count)),
    ?assert(asobi_mock:called(asobi_notify, send_many, '_')).

%% The Lua surface still returns the recipients that were reached, so a script
%% comparing that count against the ids it passed can see a partial send.
game_notify_many_partial() ->
    asobi_mock:expect(asobi_notify, send_many, fun([First | _], _, _, _) ->
        {ok, [First], [{~"p2", connection_closed}]}
    end),
    St = install_api(),
    Code = "local r = game.notify_many({'p1','p2'}, 'reward', 'gg')\nreturn #r.ok",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(1, trunc(Count)).

game_storage_get() ->
    St = install_api(),
    Code =
        "local r = game.storage.get('settings', 'theme')\n"
        "return r.error ~= nil",
    %% mocked asobi_repo:all returns {ok, []} which the bridge treats as
    %% not_found; the wrap_result helper turns that into {error, ...}
    {ok, [true | _], _} = eval(Code, St).

game_storage_set() ->
    St = install_api(),
    Code =
        "local r = game.storage.set('settings', 'theme', { value = 'dark' })\nreturn r.ok ~= nil",
    {ok, [true | _], _} = eval(Code, St).

game_storage_player_get() ->
    St = install_api(),
    Code = "local r = game.storage.player_get('p1', 'inventory', 'gold')\nreturn r.error ~= nil",
    {ok, [true | _], _} = eval(Code, St).

game_storage_player_set() ->
    St = install_api(),
    Code =
        "local r = game.storage.player_set('p1', 'inventory', 'gold', { count = 50 })\nreturn r.ok ~= nil",
    {ok, [true | _], _} = eval(Code, St).

%% asobi/#296: a second game.storage.set for the same key used to hand
%% update_all/2 a raw jsonb map, which a real driver rejects with
%% `{error, badarg}` - the row's value never changed after the first
%% write. The fix routes updates through asobi_repo:update/1 on a
%% changeset fetched by identity instead, so the fake update/1 here just
%% round-trips the cast value into the fake row, proving the second
%% write actually lands.
game_storage_set_upserts_second_write() ->
    St = install_api(),
    erase(storage_probe_value),
    asobi_mock:expect(asobi_repo, all, fun(_Q) ->
        case get(storage_probe_value) of
            undefined -> {ok, []};
            V -> {ok, [#{id => ~"row-1", value => V, version => 1}]}
        end
    end),
    asobi_mock:expect(asobi_repo, insert, fun(CS) ->
        Value = kura_changeset:get_change(CS, value),
        put(storage_probe_value, Value),
        {ok, #{value => Value}}
    end),
    asobi_mock:expect(asobi_repo, update, fun(CS) ->
        Value = kura_changeset:get_change(CS, value),
        put(storage_probe_value, Value),
        {ok, #{value => Value}}
    end),
    Code1 = "local a = game.storage.set('t', 'probe', { n = 1 })\nreturn a.ok ~= nil",
    {ok, [true | _], _} = eval(Code1, St),
    Code2 =
        "local b = game.storage.set('t', 'probe', { n = 2 })\n"
        "local c = game.storage.get('t', 'probe')\n"
        "return b.ok ~= nil and c.ok.n == 2",
    {ok, [true | _], _} = eval(Code2, St).

%% widgrensit/asobi#296 follow-up (CRITICAL): storage_update/2 must scope
%% its write to the exact row storage_find/3 resolved by primary key, not
%% a bare collection+key match with no player_id predicate - otherwise a
%% global game.storage.set can overwrite a player's row (or vice versa).
%%
%% The fake asobi_repo:all/1 below derives its lookup key from the
%% *actual* WHERE conditions the query carries (query_scope_key/1 only
%% matches a query with exactly `{player_id, is_nil}` or
%% `{player_id, PlayerId}` as its third condition) - it does not accept
%% any query shape. Against the pre-fix code path (no player_id
%% predicate on the global branch) this crashes with a function_clause
%% instead of silently matching the wrong row, so the test fails loudly
%% without the fix and passes with it.
game_storage_isolates_global_and_player_writes() ->
    St = install_api(),
    erase(storage_probe_rows),
    put(storage_probe_rows, #{}),
    asobi_mock:expect(asobi_repo, all, fun(Q) ->
        Scope = query_scope_key(Q),
        Rows = get_storage_rows(),
        case maps:get(Scope, Rows, undefined) of
            undefined -> {ok, []};
            Row -> {ok, [Row]}
        end
    end),
    asobi_mock:expect(asobi_repo, insert, fun(CS) ->
        Collection = kura_changeset:get_field(CS, collection),
        Key = kura_changeset:get_field(CS, key),
        PlayerId = kura_changeset:get_field(CS, player_id),
        Value = kura_changeset:get_field(CS, value),
        Scope = storage_scope_key(Collection, Key, PlayerId),
        Row = #{id => Scope, value => Value, version => 1},
        put_storage_rows((get_storage_rows())#{Scope => Row}),
        {ok, Row}
    end),
    asobi_mock:expect(asobi_repo, update, fun(CS) ->
        Doc = CS#kura_changeset.data,
        Scope = maps:get(id, Doc),
        Value = kura_changeset:get_field(CS, value),
        Version = kura_changeset:get_field(CS, version),
        Row = Doc#{value => Value, version => Version},
        put_storage_rows((get_storage_rows())#{Scope => Row}),
        {ok, Row}
    end),

    %% Seed a global row and a player-scoped row under the SAME
    %% collection+key. player_id is a `uuid` schema field, so use a
    %% valid 36-char UUID string rather than a bare name.
    Alice = "11111111-1111-1111-1111-111111111111",
    Code1 =
        "local g1 = game.storage.set('save', 'flag', { owner = 'global' })\n"
        "local p1 = game.storage.player_set('" ++ Alice ++
            "', 'save', 'flag', { owner = 'alice' })\n"
            "return g1.ok ~= nil and p1.ok ~= nil",
    {ok, [true | _], _} = eval(Code1, St),

    %% Writing the player's row a second time must not touch the global
    %% row.
    Code2 =
        "local p2 = game.storage.player_set('" ++ Alice ++
            "', 'save', 'flag', { owner = 'alice', n = 2 })\n"
            "local g2 = game.storage.get('save', 'flag')\n"
            "local pg2 = game.storage.player_get('" ++ Alice ++
            "', 'save', 'flag')\n"
            "return p2.ok ~= nil and g2.ok.owner == 'global' and pg2.ok.owner == 'alice' and pg2.ok.n == 2",
    {ok, [true | _], _} = eval(Code2, St),

    %% ...and writing the global row a second time must not touch the
    %% player's row. Both survive independent second writes.
    Code3 =
        "local g3 = game.storage.set('save', 'flag', { owner = 'global', n = 3 })\n"
        "local pg3 = game.storage.player_get('" ++ Alice ++
            "', 'save', 'flag')\n"
            "local g4 = game.storage.get('save', 'flag')\n"
            "return g3.ok ~= nil and pg3.ok.owner == 'alice' and pg3.ok.n == 2"
            " and g4.ok.owner == 'global' and g4.ok.n == 3",
    {ok, [true | _], _} = eval(Code3, St).

%% Collection/Key/PlayerId arrive as `term()` from
%% kura_changeset:get_field/2 and kura_query's untyped wheres list - keep
%% the spec honest rather than asserting a narrower type eqwalizer can't
%% verify.
-spec storage_scope_key(term(), term(), term()) -> term().
storage_scope_key(Collection, Key, undefined) -> {Collection, Key, global};
storage_scope_key(Collection, Key, PlayerId) -> {Collection, Key, PlayerId}.

-spec get_storage_rows() -> #{term() => term()}.
get_storage_rows() ->
    case get(storage_probe_rows) of
        Rows when is_map(Rows) -> Rows;
        _ -> #{}
    end.

-spec put_storage_rows(#{term() => term()}) -> ok.
put_storage_rows(Rows) ->
    put(storage_probe_rows, Rows),
    ok.

-spec query_scope_key(#kura_query{}) -> term().
query_scope_key(#kura_query{wheres = [{collection, Collection}, {key, Key}, {player_id, is_nil}]}) ->
    storage_scope_key(Collection, Key, undefined);
query_scope_key(#kura_query{wheres = [{collection, Collection}, {key, Key}, {player_id, PlayerId}]}) ->
    storage_scope_key(Collection, Key, PlayerId).

game_economy_grant() ->
    St = install_api(),
    %% Call via Lua code to get proper arg encoding
    Code = "return game.economy.grant('p1', 'gold', 100, 'reward')",
    {ok, [Result | _], St1} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_economy, grant, [~"p1", ~"gold", 100, '_'])),
    ?assert(decoded_has_key(luerl:decode(Result, St1), ~"ok")).

game_economy_debit() ->
    St = install_api(),
    Code = "return game.economy.debit('p1', 'gold', 50, 'cost')",
    {ok, [Result | _], St1} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_economy, debit, [~"p1", ~"gold", 50, '_'])),
    ?assert(decoded_has_key(luerl:decode(Result, St1), ~"ok")).

game_lb_submit() ->
    St = install_api(),
    Code = "return game.leaderboard.submit('kills', 'p1', 42)",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_leaderboard_server, submit, [~"kills", ~"p1", 42])).

game_notify() ->
    St = install_api(),
    Code = "return game.notify('p1', 'reward', 'You won!')",
    {ok, [Result | _], St1} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_notify, send, [~"p1", ~"reward", ~"You won!", '_'])),
    ?assert(decoded_has_key(luerl:decode(Result, St1), ~"ok")).

game_chat_send() ->
    St = install_api(),
    Code = "return game.chat.send('match_123', 'p1', 'gg')",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_chat_channel, send_message, [~"match_123", ~"p1", ~"gg"])).

api_in_match_init() ->
    Config = #{lua_script => fixture("test_match.lua"), match_id => ~"test-match-1"},
    {ok, State} = asobi_lua_match:init(Config),
    ?assert(is_map(State)),
    #{lua_state := LuaSt} = State,
    {ok, [Id | _], _} = asobi_lua_loader:call([~"game", ~"id"], [], LuaSt),
    ?assertEqual(~"test-uuid-v7", Id).

game_api_from_script() ->
    St = install_api(),
    %% Test multiple API calls from Lua
    Code =
        "local id = game.id()\n"
        "game.leaderboard.submit('test', 'p1', 99)\n"
        "return id",
    {ok, [Id | _], _} = eval(Code, St),
    ?assertEqual(~"test-uuid-v7", Id),
    ?assert(asobi_mock:called(asobi_leaderboard_server, submit, [~"test", ~"p1", 99])).

spatial_query_radius() ->
    St = install_api(),
    Code =
        "local entities = {\n"
        "  a = { x = 0.0, y = 0.0, type = 'npc' },\n"
        "  b = { x = 3.0, y = 4.0, type = 'npc' },\n"
        "  c = { x = 100.0, y = 100.0, type = 'npc' }\n"
        "}\n"
        "local results = game.spatial.query_radius(entities, 0.0, 0.0, 6.0)\n"
        "local count = 0\n"
        "for _ in pairs(results) do count = count + 1 end\n"
        "return count",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(2, trunc(Count)).

spatial_nearest() ->
    St = install_api(),
    Code =
        "local entities = {\n"
        "  a = { x = 10.0, y = 10.0, type = 'npc' },\n"
        "  b = { x = 1.0, y = 1.0, type = 'npc' }\n"
        "}\n"
        "local results = game.spatial.nearest(entities, 0.0, 0.0, 1)\n"
        "return results[1].id",
    {ok, [Id | _], _} = eval(Code, St),
    ?assertEqual(~"b", Id).

spatial_in_range() ->
    St = install_api(),
    Code =
        "local a = { x = 0.0, y = 0.0 }\n"
        "local b = { x = 3.0, y = 4.0 }\n"
        "return game.spatial.in_range(a, b, 5.0)",
    {ok, [true | _], _} = eval(Code, St).

spatial_distance() ->
    St = install_api(),
    Code =
        "local a = { x = 0.0, y = 0.0 }\n"
        "local b = { x = 3.0, y = 4.0 }\n"
        "return game.spatial.distance(a, b)",
    {ok, [D | _], _} = eval(Code, St),
    ?assert(abs(D - 5.0) < 0.001).

zone_spawn() ->
    St = install_api_with_zone(),
    Code = "return game.zone.spawn('goblin', 10.0, 20.0)",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_zone, spawn_entity, '_')).

zone_despawn() ->
    St = install_api_with_zone(),
    Code = "return game.zone.despawn('entity-123')",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_zone, despawn_entity, '_')).

%% widgrensit/asobi#573. `true` means "asked": this runs inside the zone's own
%% tick, so it is a cast like every other game.zone.* call.
zone_park() ->
    St = install_api_with_zone(),
    {ok, [true | _], _} = eval("return game.zone.park()", St),
    ?assert(asobi_mock:called(asobi_zone, park, '_')).

zone_park_no_zone() ->
    St = install_api_world(),
    {ok, [Result | _], _} = eval("return game.zone.park().error", St),
    ?assert(is_binary(Result)).

%% widgrensit/asobi#544. The caller is zone (1,1) of a 5x5 grid of 100-unit
%% zones; (2,1) touches it and publishes a pirate just past the seam.
install_api_with_grid() ->
    {ok, St0} = asobi_lua_loader:new(fixture("test_match.lua")),
    Ctx = #{
        vm => zone,
        match_id => ~"nb-world",
        match_pid => self(),
        zone_pid => self(),
        world_id => ~"nb-world",
        coords => {1, 1},
        zone_size => 100,
        grid_size => 5,
        border_tab => border_tab()
    },
    asobi_lua_api:install(Ctx, St0).

border_tab() -> persistent_term:get({?MODULE, border_tab}).

publish_pirate() ->
    asobi_zone_border:write_band(border_tab(), {2, 1}, #{
        ~"pirate" => #{type => ~"npc", x => 205.0, y => 150.0},
        ~"rock" => #{type => ~"debris", x => 206.0, y => 150.0}
    }).

spatial_neighbours_radius() ->
    St = install_api_with_grid(),
    publish_pirate(),
    Code =
        "local r = game.spatial.neighbours_radius(195.0, 150.0, 30.0)\n"
        "local ids = {}\n"
        "for _, h in ipairs(r) do ids[#ids + 1] = h.id end\n"
        "table.sort(ids)\n"
        "return #r, ids[1], ids[2]",
    {ok, [N, First, Second | _], _} = eval(Code, St),
    ?assertEqual(2, trunc(N)),
    %% Sorted in Lua: asobi_spatial:query_radius/4 with no `sort` opt returns
    %% maps:fold order, so asserting on r[1] alone would be asserting on a
    %% nondeterminism.
    ?assertEqual(~"pirate", First),
    ?assertEqual(~"rock", Second).

spatial_neighbours_radius_opts() ->
    St = install_api_with_grid(),
    publish_pirate(),
    Code =
        "local r = game.spatial.neighbours_radius(195.0, 150.0, 30.0, { type = 'npc' })\n"
        "return #r, r[1].id",
    {ok, [N, Id | _], _} = eval(Code, St),
    ?assertEqual(1, trunc(N)),
    ?assertEqual(~"pirate", Id).

%% Binds `asobi_spatial:honours_opt/2` to the decoder: a key the query module
%% claims to honour must actually survive decoding. Without this, adding a key
%% to `opt_keys/0` with no matching `decode_spatial_pairs/2` clause is a
%% function_clause inside a Luerl closure, which the loader swallows into an
%% opaque {call_failed, _} and a lost tick.
spatial_honoured_opts_all_decode() ->
    St = install_api_with_grid(),
    publish_pirate(),
    Sample = #{
        type => "'npc'",
        exclude => "'x'",
        max_results => "1",
        sort => "'nearest'"
    },
    [
        begin
            Lua = atom_to_list(Key) ++ " = " ++ maps:get(Key, Sample),
            Code =
                "local r = game.spatial.neighbours_radius(195.0, 150.0, 30.0, { " ++ Lua ++
                    " })\n"
                    "return r.error",
            {ok, [Err | _], _} = eval(Code, St),
            ?assertEqual(nil, Err)
        end
     || Key <- asobi_spatial:opt_keys(), asobi_spatial:honours_opt(radius, Key)
    ].

%% widgrensit/asobi#544. An Erlang game module hands the zone atom-keyed
%% entities and the Lua bridge binary-keyed ones, and only the first shape was
%% covered - so "the filter drops every row" had nowhere to be caught.
spatial_neighbours_radius_opts_binary_keys() ->
    St = install_api_with_grid(),
    asobi_zone_border:write_band(border_tab(), {2, 1}, #{
        ~"pirate" => #{~"type" => ~"npc", ~"x" => 205.0, ~"y" => 150.0},
        ~"rock" => #{~"type" => ~"debris", ~"x" => 206.0, ~"y" => 150.0}
    }),
    Code =
        "local r = game.spatial.neighbours_radius(195.0, 150.0, 30.0, { type = 'npc' })\n"
        "return #r, r[1].id",
    {ok, [N, Id | _], _} = eval(Code, St),
    ?assertEqual(1, trunc(N)),
    ?assertEqual(~"pirate", Id).

%% The regression this pins: `error_result/2` encodes a Lua TABLE, and every
%% Lua table is truthy - so answering a boolean question with an error table
%% made `if game.spatial.in_range(a, b, r) then` take the success branch on an
%% entity that has no position. `{}` is not usable here: an empty Lua table
%% decodes to `[]`, which fails the is_map argument guard before it ever
%% reaches the code under test.
spatial_in_range_no_position() ->
    St = install_api(),
    Code =
        "local a = { id = 'a' }\n"
        "local b = { id = 'b' }\n"
        "if game.spatial.in_range(a, b, 5.0) then return 'IN' else return 'OUT' end",
    {ok, [Branch | _], _} = eval(Code, St),
    ?assertEqual(~"OUT", Branch).

%% distance/2 keeps the error table: there is no safe number to answer with,
%% and arithmetic on a table raises rather than quietly continuing.
spatial_distance_no_position() ->
    St = install_api(),
    Code =
        "local a = { x = 1.0, y = 1.0 }\n"
        "local b = { id = 'b' }\n"
        "return game.spatial.distance(a, b).error",
    {ok, [Err | _], _} = eval(Code, St),
    ?assertEqual(~"entity_b needs numeric x and y", Err).

%% widgrensit/asobi#550 security review: echoing the key whole put a full copy
%% of it in a fresh binary per rejected call - 804 MB from 200 calls with a 4 MB
%% key. The copies are refc binaries, so max_heap_size (which excludes shared
%% binaries by default) never fires and the zone never looks like it needs a GC.
spatial_unknown_opt_key_is_bounded() ->
    St = install_api_with_grid(),
    publish_pirate(),
    Code =
        "local big = string.rep('A', 200000)\n"
        "local o = {}\n"
        "o[big] = 1\n"
        "return game.spatial.neighbours_radius(195.0, 150.0, 30.0, o).error",
    {ok, [Err | _], _} = eval(Code, St),
    ?assert(is_binary(Err)),
    ?assert(byte_size(Err) < 1024),
    ?assertNotEqual(nomatch, binary:match(Err, ~"unknown spatial opt")).

%% Same site: the key is arbitrary bytes, so it is neutralised where it is
%% built rather than trusted to be re-bounded by whatever sink it reaches.
spatial_unknown_opt_key_is_neutralised() ->
    St = install_api_with_grid(),
    publish_pirate(),
    Code =
        "local o = {}\n"
        "o['\\27[31mPWNED\\27[0m\\nlevel=critical'] = 1\n"
        "return game.spatial.neighbours_radius(195.0, 150.0, 30.0, o).error",
    {ok, [Err | _], _} = eval(Code, St),
    ?assertEqual(nomatch, binary:match(Err, ~"\e")),
    ?assertEqual(nomatch, binary:match(Err, ~"\n")),
    %% Invalid UTF-8 must not reach a JSON sink as a hard error.
    Code2 =
        "local o = {}\n"
        "o['\\255\\254bad'] = 1\n"
        "return game.spatial.neighbours_radius(195.0, 150.0, 30.0, o).error",
    {ok, [Err2 | _], _} = eval(Code2, St),
    ?assertMatch(Bin when is_binary(Bin), iolist_to_binary(json:encode(Err2))).

%% A list this long is rebuilt by asobi_spatial with maps:from_keys/2 on every
%% query; at 100k entries one query measured 45 ms.
spatial_id_set_is_capped() ->
    St = install_api_with_grid(),
    publish_pirate(),
    Code =
        "local t = {}\n"
        "for i = 1, 300 do t[i] = 'id' .. i end\n"
        "return game.spatial.neighbours_radius(195.0, 150.0, 30.0, { exclude = t }).error",
    {ok, [Err | _], _} = eval(Code, St),
    ?assertEqual(~"opts.exclude list is capped at 256 entries", Err).

%% The honoured paths, which nothing exercised: `sort` decodes to an atom, and a
%% `type` list is a multi-type filter rather than a filter nothing satisfies.
%% The first case is the projectile recipe guides/world-server.md recommends.
spatial_opts_are_decoded() ->
    St = install_api_with_grid(),
    asobi_zone_border:write_band(border_tab(), {2, 1}, #{
        ~"far" => #{~"type" => ~"npc", ~"x" => 215.0, ~"y" => 150.0},
        ~"near" => #{~"type" => ~"npc", ~"x" => 202.0, ~"y" => 150.0},
        ~"boss" => #{~"type" => ~"boss", ~"x" => 203.0, ~"y" => 150.0}
    }),
    Q = fun(Opts) ->
        Code =
            "local r = game.spatial.neighbours_radius(195.0, 150.0, 40.0, " ++ Opts ++
                ")\n"
                "if r.error then return 'ERR', r.error end\n"
                "return #r, r[1] and r[1].id or ''",
        {ok, [N, Id | _], _} = eval(Code, St),
        {trunc(N), Id}
    end,
    ?assertEqual({1, ~"near"}, Q("{ type = 'npc', sort = 'nearest', max_results = 1 }")),
    ?assertEqual({2, ~"far"}, Q("{ type = 'npc', sort = 'farthest' }")),
    ?assertMatch({3, _}, Q("{ type = {'npc','boss'} }")),
    ?assertMatch({1, _}, Q("{ exclude = {'near','boss'} }")),
    %% luerl passes a trailing nil through, so this is the absent-argument shape.
    ?assertMatch({3, _}, Q("nil")).

%% A malformed opts table used to fail two indistinguishable ways: a dropped
%% filter returned everything, an empty `type` list matched nothing, and both
%% read from Lua as an empty mirror.
spatial_opts_are_validated() ->
    St = install_api_with_grid(),
    publish_pirate(),
    Cases = [
        {"{ types = 'npc' }", ~"unknown spatial opt 'types'"},
        {"{ type = {} }", ~"opts.type list has no strings in it"},
        {"{ type = 42 }", ~"opts.type must be a string or a list of strings"},
        {"{ exclude = 42 }", ~"opts.exclude must be a string or a list of strings"},
        {"{ sort = 'closest' }", ~"opts.sort must be 'nearest' or 'farthest'"},
        {"{ max_results = 'two' }", ~"opts.max_results must be a positive number"},
        {"{ max_results = 0 }", ~"opts.max_results must be a positive number"},
        {"'npc'", ~"opts must be a table of named options"}
    ],
    _ = [
        begin
            Code =
                "return game.spatial.neighbours_radius(195.0, 150.0, 30.0, " ++ Opts ++ ").error",
            {ok, [Err | _], _} = eval(Code, St),
            %% Paired with the input so a failure names which case broke.
            ?assertEqual({Opts, Expected}, {Opts, Err})
        end
     || {Opts, Expected} <- Cases
    ],
    %% An entry point that would not honour the key rejects it rather than
    %% accepting it and quietly doing nothing with it: `nearest` reads neither
    %% `sort` nor `max_results`, and a rect query has no distance to sort by.
    Unsupported = [
        {"return game.spatial.nearest({}, 1.0, 1.0, 3.0, { max_results = 2 }).error",
            ~"opts.max_results does not apply to nearest, whose n argument is the cap"},
        {"return game.spatial.neighbours_rect(0.0, 0.0, 1.0, 1.0, { sort = 'nearest' }).error",
            ~"opts.sort does not apply to a rect query, which has no distance to sort by"}
    ],
    _ = [
        begin
            {ok, [Err | _], _} = eval(Code, St),
            ?assertEqual({Code, Expected}, {Code, Err})
        end
     || {Code, Expected} <- Unsupported
    ],
    {ok, [K | _], _} = eval(
        "return #game.spatial.neighbours_rect(190.0, 140.0, 210.0, 160.0, { max_results = 1 })", St
    ),
    ?assertEqual(1, trunc(K)),
    {ok, [N | _], _} = eval("return #game.spatial.neighbours_radius(195.0, 150.0, 30.0, {})", St),
    ?assertEqual(2, trunc(N)).

spatial_neighbours_rect() ->
    St = install_api_with_grid(),
    publish_pirate(),
    Code = "return #game.spatial.neighbours_rect(190.0, 140.0, 210.0, 160.0)",
    {ok, [N | _], _} = eval(Code, St),
    ?assertEqual(2, trunc(N)).

spatial_neighbours_no_grid() ->
    St = install_api_with_zone(),
    {ok, [Err | _], _} = eval("return game.spatial.neighbours_radius(0.0, 0.0, 1.0).error", St),
    ?assertNotEqual(nomatch, binary:match(Err, ~"zone context")).

%% Stands in for the zone that owns the addressed entity; `whereis_zone` is
%% mecked to hand it back so this test stays about the API rather than about pg.
spawn_zone_stub(_Coords) ->
    spawn(fun() ->
        receive
            _ -> ok
        end
    end).

zone_apply_delivers() ->
    St = install_api_with_grid(),
    publish_pirate(),
    asobi_lua_api:reset_effect_sends(),
    %% Lua numbers are floats: `12` on the Lua side is 12.0 by the time it is a
    %% decoded Erlang term, and asserting on the integer would be asserting on
    %% something the wire cannot produce.
    {ok, [true | _], _} = eval("return game.zone.apply('pirate', { damage = 12.0 })", St),
    ?assert(asobi_mock:called(asobi_zone, whereis_zone, [~"nb-world", {2, 1}])),
    [{_, {_, _, [_, ~"pirate", Event]}, ok} | _] = lists:filter(
        fun
            ({_, {asobi_zone, apply_effect, _}, _}) -> true;
            (_) -> false
        end,
        asobi_mock:history(asobi_zone)
    ),
    ?assertEqual(#{~"damage" => 12.0}, Event).

zone_apply_refuses_unseen() ->
    St = install_api_with_grid(),
    publish_pirate(),
    %% `false`, not an error: "I cannot see that entity from here" is an
    %% ordinary outcome a script branches on, and it is also the authorisation
    %% rule - see asobi_zone_border:owner/4.
    {ok, [Result | _], _} = eval("return game.zone.apply('nobody', {})", St),
    ?assertEqual(false, Result).

zone_apply_bad_event() ->
    St = install_api_with_grid(),
    publish_pirate(),
    {ok, [Err | _], _} = eval("return game.zone.apply('pirate', 7).error", St),
    ?assertNotEqual(nomatch, binary:match(Err, ~"event_table")).

%% A cross-zone event is a verb, not a payload, and the size bound is spent on
%% the caller because past that point the term is already on another process's
%% heap and in its mailbox.
zone_apply_oversized_event() ->
    St = install_api_with_grid(),
    publish_pirate(),
    Code =
        "local big = {}\n"
        "for i = 1, 5000 do big['k' .. i] = i end\n"
        "return game.zone.apply('pirate', big)",
    {ok, [Result | _], _} = eval(Code, St),
    ?assertEqual(false, Result),
    ?assertNot(asobi_mock:called(asobi_zone, apply_effect, '_')).

zone_apply_send_budget() ->
    St = install_api_with_grid(),
    publish_pirate(),
    asobi_lua_api:reset_effect_sends(),
    Code =
        "local sent = 0\n"
        "for _ = 1, 500 do if game.zone.apply('pirate', { d = 1 }) then sent = sent + 1 end end\n"
        "return sent",
    try
        {ok, [Sent | _], _} = eval(Code, St),
        ?assertEqual(64, trunc(Sent))
    after
        asobi_lua_api:reset_effect_sends()
    end.

spatial_neighbours_bad_args() ->
    St = install_api_with_grid(),
    {ok, [E1 | _], _} = eval("return game.spatial.neighbours_radius(1.0).error", St),
    ?assertNotEqual(nomatch, binary:match(E1, ~"x, y, radius")),
    {ok, [E2 | _], _} = eval("return game.spatial.neighbours_rect(1.0, 2.0).error", St),
    ?assertNotEqual(nomatch, binary:match(E2, ~"x1, y1, x2, y2")).

zone_apply_no_grid() ->
    St = install_api_with_zone(),
    {ok, [Err | _], _} = eval("return game.zone.apply('x', {}).error", St),
    ?assertNotEqual(nomatch, binary:match(Err, ~"zone context")).

spatial_zone_query_radius() ->
    St = install_api_with_zone(),
    Code =
        "local results = game.spatial.query_radius(0.0, 0.0, 10.0)\n"
        "local count = 0\n"
        "for _ in pairs(results) do count = count + 1 end\n"
        "return count",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(2, trunc(Count)),
    ?assert(asobi_mock:called(asobi_zone, query_radius, '_')).

spatial_zone_query_rect() ->
    St = install_api_with_zone(),
    Code =
        "local results = game.spatial.query_rect(0.0, 0.0, 10.0, 10.0)\n"
        "local count = 0\n"
        "for _ in pairs(results) do count = count + 1 end\n"
        "return count",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(1, trunc(Count)),
    ?assert(asobi_mock:called(asobi_zone, query_rect, '_')).

spatial_query_rect_no_zone() ->
    St = install_api(),
    Code = "return game.spatial.query_rect(0.0, 0.0, 10.0, 10.0)",
    {ok, [Result | _], St1} = eval(Code, St),
    ?assert(decoded_has_key(luerl:decode(Result, St1), ~"error")).

spatial_query_radius_with_opts() ->
    St = install_api(),
    %% A regression that drops the opts arg would break entity-type
    %% filtering — meck_history confirms the 4-arg variant fires.
    %%
    %% Unloaded in an `after`: asobi_mock:expect/3 on a module nothing called
    %% asobi_mock:new/2 for mecks it implicitly, and mocks/0 does not list it - so
    %% without this the stub outlives this test and answers every later one
    %% that reaches asobi_spatial (it did, for game.spatial.neighbours_radius).
    asobi_mock:expect(asobi_spatial, query_radius, fun(_, _, _, _) ->
        [{~"e1", #{type => ~"npc"}, 4.0}]
    end),
    try
        Code =
            "local entities = { a = { x = 0.0, y = 0.0, type = 'npc' } }\n"
            "local r = game.spatial.query_radius(entities, 0.0, 0.0, 10.0, { type = 'npc' })\n"
            "return #r",
        {ok, [Count | _], _} = eval(Code, St),
        ?assertEqual(1, trunc(Count)),
        ?assert(asobi_mock:called(asobi_spatial, query_radius, '_'))
    after
        asobi_mock:unload(asobi_spatial)
    end.

%% `nearest/4` takes its cap from `n`, not from `max_results`.
spatial_nearest_with_opts() ->
    St = install_api(),
    asobi_mock:expect(asobi_spatial, nearest, fun(_, _, _, _) ->
        [{~"e1", #{type => ~"npc"}, 1.0}]
    end),
    try
        spatial_nearest_with_opts_body(St)
    after
        asobi_mock:unload(asobi_spatial)
    end.

spatial_nearest_with_opts_body(St) ->
    Code =
        "local entities = { a = { x = 0.0, y = 0.0, type = 'npc' } }\n"
        "local r = game.spatial.nearest(entities, 0.0, 0.0, 1, "
        "{ type = 'npc', exclude = 'b' })\n"
        "return #r",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(1, trunc(Count)),
    %% Asserts exactly one nearest/4 call and its opts, where asobi_mock:called/3 would
    %% pass on any number of calls with any arguments.
    Calls = [
        O
     || {_, {asobi_spatial, nearest, [_, _, _, O]}, _} <- asobi_mock:history(asobi_spatial)
    ],
    ?assertEqual([#{type => ~"npc", exclude => ~"b"}], Calls).

%% asobi#108: an empty Lua table `{}` decodes to `[]`, not `#{}` - a zone
%% with no entities yet must not be rejected outright.
spatial_query_radius_empty_entities() ->
    St = install_api(),
    Code = "local r = game.spatial.query_radius({}, 1.0, 1.0, 3.0)\nreturn #r",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(0, trunc(Count)).

spatial_nearest_empty_entities() ->
    St = install_api(),
    Code = "local r = game.spatial.nearest({}, 1.0, 1.0, 3)\nreturn #r",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(0, trunc(Count)).

zone_spawn_with_overrides() ->
    St = install_api_with_zone(),
    Code = "return game.zone.spawn('goblin', 10.0, 20.0, { hp = 50 })",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_zone, spawn_entity, [self(), ~"goblin", '_', '_'])).

%% asobi_lua#110: a live known-template set (as init_zone_state/2 stashes
%% in the process dictionary for a real per-zone VM) still spawns and
%% returns true for a declared template_id.
zone_spawn_known_template() ->
    St = install_api_with_zone_templates(#{~"goblin" => #{type => ~"npc"}}),
    Code = "return game.zone.spawn('goblin', 10.0, 20.0)",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_zone, spawn_entity, '_')).

%% asobi_lua#110: a typo'd template_id must return false synchronously
%% instead of true - and must never reach asobi_zone:spawn_entity at all.
zone_spawn_unknown_template() ->
    St = install_api_with_zone_templates(#{~"goblin" => #{type => ~"npc"}}),
    Code = "return game.zone.spawn('gobiln', 10.0, 20.0)",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_zone, spawn_entity, '_')).

zone_spawn_unknown_template_with_overrides() ->
    St = install_api_with_zone_templates(#{~"goblin" => #{type => ~"npc"}}),
    Code = "return game.zone.spawn('gobiln', 10.0, 20.0, { hp = 50 })",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_zone, spawn_entity, '_')).

terrain_get_chunk() ->
    St = install_api_with_terrain(),
    Code = "local r = game.terrain.get_chunk(0, 0)\nreturn r.ok ~= nil",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_terrain_store, get_chunk, '_')).

terrain_get_chunk_no_store() ->
    St = install_api(),
    Code = "local r = game.terrain.get_chunk(0, 0)\nreturn r.error ~= nil",
    {ok, [true | _], _} = eval(Code, St).

terrain_preload() ->
    St = install_api_with_terrain(),
    Code = "return game.terrain.preload({ { cx = 0, cy = 0 }, { cx = 1, cy = 0 } })",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_terrain_store, preload_chunks, '_')).

%% --- to_storage_value coercion ---

to_storage_value_scalars() ->
    ?assertEqual(5, asobi_lua_api:to_storage_value(5)),
    ?assertEqual(3.14, asobi_lua_api:to_storage_value(3.14)),
    ?assertEqual(~"hello", asobi_lua_api:to_storage_value(~"hello")),
    ?assertEqual(true, asobi_lua_api:to_storage_value(true)),
    ?assertEqual(false, asobi_lua_api:to_storage_value(false)),
    ?assertEqual(nil, asobi_lua_api:to_storage_value(nil)).

to_storage_value_maps() ->
    ?assertEqual(
        #{~"k" => ~"v", ~"n" => 5},
        asobi_lua_api:to_storage_value(#{~"k" => ~"v", ~"n" => 5})
    ),
    %% Luerl decodes maps to string-keyed proplists. The coercer must
    %% turn that into an Erlang map so kura's jsonb encoder can serialise.
    ?assertEqual(
        #{~"k" => ~"v"},
        asobi_lua_api:to_storage_value([{~"k", ~"v"}])
    ).

to_storage_value_arrays() ->
    %% Luerl decodes Lua arrays to integer-keyed proplists.
    ?assertEqual(
        [~"a", ~"b", ~"c"],
        asobi_lua_api:to_storage_value([{1, ~"a"}, {2, ~"b"}, {3, ~"c"}])
    ),
    %% Out-of-order pairs still produce a stable ordering by key.
    ?assertEqual(
        [~"a", ~"b", ~"c"],
        asobi_lua_api:to_storage_value([{3, ~"c"}, {1, ~"a"}, {2, ~"b"}])
    ).

to_storage_value_nested() ->
    %% { position = { x = 1, y = 2 }, tags = { "rare", "shiny" } }
    Input = [
        {~"position", [{~"x", 1}, {~"y", 2}]},
        {~"tags", [{1, ~"rare"}, {2, ~"shiny"}]}
    ],
    Expected = #{
        ~"position" => #{~"x" => 1, ~"y" => 2},
        ~"tags" => [~"rare", ~"shiny"]
    },
    ?assertEqual(Expected, asobi_lua_api:to_storage_value(Input)).

%% --- Storage round-trip: scalar values must reach the changeset ---

storage_player_set_scalar() ->
    storage_player_set_roundtrip("5", 5).

storage_player_set_binary() ->
    storage_player_set_roundtrip("\"dark\"", ~"dark").

storage_player_set_array() ->
    storage_player_set_roundtrip("{1, 2, 3}", [1, 2, 3]).

-spec storage_player_set_roundtrip(string(), term()) -> ok.
storage_player_set_roundtrip(LuaValueExpr, Expected) ->
    St = install_api(),
    asobi_mock:reset(asobi_repo),
    asobi_mock:expect(asobi_repo, all, fun(_) -> {ok, []} end),
    Code =
        "local r = game.storage.player_set('p1', 'inv', 'k', " ++
            LuaValueExpr ++
            ")\nreturn r.ok ~= nil",
    {ok, [true | _], _} = eval(Code, St),
    %% kura_changeset:cast/4 receives the params map; asobi_mock:history captures
    %% every call to asobi_repo:insert/1. Pull the most recent insert and
    %% verify the value field round-trips intact.
    History = asobi_mock:history(asobi_repo),
    [{_, {asobi_repo, insert, [Changeset]}, _} | _] =
        lists:reverse([H || H <- History, element(2, element(2, H)) =:= insert]),
    ?assertEqual(Expected, changeset_param(Changeset, value)).

%% Pull a named field out of a kura_changeset record. Position 5 holds
%% the (normalised) params map per kura.hrl.
%% A decoded Lua table is a proplist of Lua values, so lists:keymember/3 cannot
%% see the [tuple()] it wants. See docs/eqwalizer-idioms.md.
-spec decoded_has_key(term(), binary()) -> boolean().
decoded_has_key(Decoded, Key) when is_list(Decoded) ->
    [] =/= [K || {K, _} <- Decoded, K =:= Key];
decoded_has_key(_Decoded, _Key) ->
    false.

-spec changeset_param(term(), atom()) -> term().
changeset_param(CS, Field) when is_tuple(CS) ->
    case element(5, CS) of
        Params when is_map(Params) -> maps:get(Field, Params)
    end.

%% --- Probe ctx: effectful functions must be inert (widgrensit/asobi_lua#109/#117) ---
%%
%% A probe VM (Ctx carrying `probe => true`) exists only to ask a script a
%% question by re-running its whole top-level body - see
%% asobi_lua_match:boot_throwaway_lua_state/2 and
%% asobi_lua_world:boot_throwaway_lua_state/2. Every game.* function that
%% mutates persistent state, broadcasts an event, or grants/deducts a
%% resource must therefore be stubbed out (install_pure/2 + inert/1) instead
%% of hitting the real engine a second time. Read-only/query functions still
%% run for real - calling them twice is safe.

probe_economy_grant_inert() ->
    St = install_api_probe(),
    Code = "return game.economy.grant('p1', 'gold', 100, 'reward')",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_economy, grant, '_')).

probe_economy_debit_inert() ->
    St = install_api_probe(),
    Code = "return game.economy.debit('p1', 'gold', 50, 'cost')",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_economy, debit, '_')).

probe_economy_purchase_inert() ->
    St = install_api_probe(),
    Code = "return game.economy.purchase('p1', 'sword')",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_economy, purchase, '_')).

probe_economy_balance_live() ->
    St = install_api_probe(),
    Code = "local r = game.economy.balance('p1')\nreturn r.ok ~= nil",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_economy, get_wallets, [~"p1"])).

probe_broadcast_inert() ->
    St = install_api_probe(),
    Code = "return game.broadcast('hello', { msg = 'world' })",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_match_server, broadcast_event, '_')).

probe_send_inert() ->
    St = install_api_probe(),
    Code = "return game.send('p1', { kind = 'hello' })",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_presence, send, '_')).

probe_lb_submit_inert() ->
    St = install_api_probe(),
    Code = "return game.leaderboard.submit('kills', 'p1', 42)",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_leaderboard_server, submit, '_')).

probe_lb_top_live() ->
    St = install_api_probe(),
    Code = "local r = game.leaderboard.top('kills', 10)\nreturn #r.ok",
    {ok, [Count | _], _} = eval(Code, St),
    ?assertEqual(2, trunc(Count)),
    ?assert(asobi_mock:called(asobi_leaderboard_server, top, [~"kills", 10])).

probe_notify_inert() ->
    St = install_api_probe(),
    Code = "return game.notify('p1', 'reward', 'You won!')",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_notify, send, '_')).

probe_notify_many_inert() ->
    St = install_api_probe(),
    Code = "return game.notify_many({'p1','p2'}, 'reward', 'gg')",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_notify, send_many, '_')).

probe_storage_set_inert() ->
    St = install_api_probe(),
    Code = "return game.storage.set('settings', 'theme', { value = 'dark' })",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_repo, insert, '_')),
    ?assertNot(asobi_mock:called(asobi_repo, update, '_')).

probe_storage_get_live() ->
    St = install_api_probe(),
    Code = "local r = game.storage.get('settings', 'theme')\nreturn r.error ~= nil",
    {ok, [true | _], _} = eval(Code, St),
    ?assert(asobi_mock:called(asobi_repo, all, '_')).

probe_chat_send_inert() ->
    St = install_api_probe(),
    Code = "return game.chat.send('match_123', 'p1', 'gg')",
    {ok, [false | _], _} = eval(Code, St),
    ?assertNot(asobi_mock:called(asobi_chat_channel, send_message, '_')).

%% --- Reserved namespaces (asobi_lua_surface) ---
%%
%% asobi_lua_surface:reserved_namespaces/0 is the single source of truth for
%% the `game.*` tables the library owns - the list a later game-declared
%% namespace gets validated against. Both assertions read an installed VM
%% back rather than trusting the list: the tables install/2 created, and the
%% namespaces its function surface actually wired something into. A namespace
%% added to the list but populated by nothing, or a function installed under
%% a namespace the list never declared, breaks the second one.

install_creates_reserved() ->
    St = install_api_with_terrain(),
    Reserved = lists:sort(asobi_lua_surface:reserved_namespaces()),
    ?assertEqual(Reserved, lists:sort(namespace_tables(St))),
    ?assertEqual(Reserved, lists:sort(populated_namespaces(St))).

probe_install_creates_reserved() ->
    St = install_api_probe(),
    Reserved = lists:sort(asobi_lua_surface:reserved_namespaces()),
    ?assertEqual(Reserved, lists:sort(namespace_tables(St))),
    ?assertEqual(Reserved, lists:sort(populated_namespaces(St))).

%% --- Storage off switch (asobi_storage:enabled/0) ---
%%
%% When storage is disabled at the release level the `game.storage` table is
%% not pre-created and its four bindings are not installed, so a script that
%% indexes `game.storage` gets a nil-index error. Both install/2 and
%% install_pure/2 honour the switch. The name stays reserved either way.

storage_enabled_installs_namespace() ->
    with_storage(true, fun() ->
        St = install_api(),
        ?assert(lists:member([~"game", ~"storage"], namespace_tables(St))),
        ?assert(lists:member([~"game", ~"storage"], populated_namespaces(St))),
        Code = "local r = game.storage.get('c', 'k')\nreturn r.error ~= nil",
        {ok, [true | _], _} = eval(Code, St)
    end).

storage_disabled_withholds_namespace() ->
    with_storage(false, fun() ->
        St = install_api(),
        ?assertNot(lists:member([~"game", ~"storage"], namespace_tables(St))),
        ?assertNot(lists:member([~"game", ~"storage"], populated_namespaces(St))),
        %% The rest of the surface is untouched.
        ?assert(lists:member([~"game", ~"economy"], namespace_tables(St)))
    end).

storage_disabled_withholds_namespace_probe() ->
    with_storage(false, fun() ->
        St = install_api_probe(),
        ?assertNot(lists:member([~"game", ~"storage"], namespace_tables(St))),
        ?assertNot(lists:member([~"game", ~"storage"], populated_namespaces(St)))
    end).

-spec with_storage(boolean(), fun(() -> term())) -> term().
with_storage(Value, Fun) ->
    Was = application:get_env(asobi, storage),
    try
        application:set_env(asobi, storage, Value),
        Fun()
    after
        case Was of
            {ok, Prev} -> application:set_env(asobi, storage, Prev);
            undefined -> application:unset_env(asobi, storage)
        end
    end.

%% `game` itself plus every table-valued field on it.
namespace_tables(St) ->
    Code =
        "local names = {}\n"
        "for k, v in pairs(game) do\n"
        "  if type(v) == 'table' then names[#names + 1] = k end\n"
        "end\n"
        "return names",
    [[~"game"] | [[~"game", Name] || Name <- lua_strings(Code, St)]].

%% Every namespace holding at least one installed function, named the way
%% Lua sees it (`game`, `game.economy`, ...).
populated_namespaces(St) ->
    Code =
        "local seen = {}\n"
        "for k, v in pairs(game) do\n"
        "  if type(v) == 'function' then\n"
        "    seen['game'] = true\n"
        "  elseif type(v) == 'table' then\n"
        "    for _, nested in pairs(v) do\n"
        "      if type(nested) == 'function' then seen['game.' .. k] = true end\n"
        "    end\n"
        "  end\n"
        "end\n"
        "local names = {}\n"
        "for name in pairs(seen) do names[#names + 1] = name end\n"
        "return names",
    [binary:split(Name, ~".", [global]) || Name <- lua_strings(Code, St)].

-spec lua_strings(string(), dynamic()) -> [binary()].
lua_strings(Code, St) ->
    {ok, [Table | _], St1} = eval(Code, St),
    case luerl:decode(Table, St1) of
        Decoded when is_list(Decoded) ->
            [Value || {_Index, Value} <- Decoded, is_binary(Value)]
    end.

%% --- Helpers ---

install_api_probe() ->
    {ok, St0} = asobi_lua_loader:new(fixture("test_match.lua")),
    Ctx = #{match_id => ~"test-match", match_pid => self(), probe => true},
    asobi_lua_api:install(Ctx, St0).

install_api() ->
    {ok, St0} = asobi_lua_loader:new(fixture("test_match.lua")),
    Ctx = #{match_id => ~"test-match", match_pid => self()},
    asobi_lua_api:install(Ctx, St0).

install_api_with_zone() ->
    {ok, St0} = asobi_lua_loader:new(fixture("test_match.lua")),
    Ctx = #{match_id => ~"test-match", match_pid => self(), zone_pid => self()},
    asobi_lua_api:install(Ctx, St0).

%% The shape asobi_lua_world:make_ctx/1 builds: `vm => world`, and `match_pid`
%% pointing at the world server rather than a match.
install_api_world() ->
    {ok, St0} = asobi_lua_loader:new(fixture("test_match.lua")),
    Ctx = #{vm => world, match_id => ~"test-world", match_pid => self()},
    asobi_lua_api:install(Ctx, St0).

%% asobi_lua#110 + asobi#253: known_template/2 reads the live template set
%% from a `templates_tab` ETS table reference in Ctx (see
%% asobi_lua_world:zone_ctx/2 and its ?TEMPLATES_KEY), not a map value
%% snapshotted directly into Ctx - mirror that shape here.
install_api_with_zone_templates(Templates) ->
    {ok, St0} = asobi_lua_loader:new(fixture("test_match.lua")),
    Tab = ets:new(test_templates, [set, protected]),
    ets:insert(Tab, {known, Templates}),
    Ctx = #{
        match_id => ~"test-match",
        match_pid => self(),
        zone_pid => self(),
        templates_tab => Tab
    },
    asobi_lua_api:install(Ctx, St0).

install_api_with_terrain() ->
    {ok, St0} = asobi_lua_loader:new(fixture("test_match.lua")),
    Ctx = #{
        match_id => ~"test-match",
        match_pid => self(),
        zone_pid => self(),
        terrain_store_pid => self()
    },
    asobi_lua_api:install(Ctx, St0).

%% `[dynamic()]`, not `[term()]`: these are Lua return values, so they have no
%% static type on our side - a boundary, not a missing narrowing. See
%% docs/eqwalizer-idioms.md. This one spec takes the module from 49 errors to a
%% handful, because every `trunc(N)` downstream of it inherits the type.
-spec eval(string(), dynamic()) -> {ok, [dynamic()], dynamic()} | {error, term()}.
eval(Code, St) ->
    case luerl:do(Code, St) of
        {ok, Results, St1} -> {ok, Results, St1};
        {error, Reason, _} -> {error, Reason}
    end.
