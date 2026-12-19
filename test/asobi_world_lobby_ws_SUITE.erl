-module(asobi_world_lobby_ws_SUITE).
-moduledoc """
End-to-end WebSocket coverage for `world.find_or_create`.

The in-process suite (`asobi_world_lobby_SUITE`) pins the lobby logic.
This suite drives the actual WebSocket protocol with multiple real
clients to catch bugs that only manifest through the full WS handler
path — auth, session bookkeeping, world join, and the resulting world
identity returned to the client.
""".

-include_lib("nova_test/include/nova_test.hrl").
-include_lib("proctor/include/wait.hrl").

-export([all/0, init_per_suite/1, end_per_suite/1, init_per_testcase/2, end_per_testcase/2]).
-export([
    two_clients_share_hub_world/1,
    sequential_clients_reuse_existing_world/1,
    different_modes_get_different_worlds/1,
    full_world_spawns_a_new_one/1,
    create_reply_reflects_creator_in_player_count/1,
    join_rejects_when_player_already_in_other_world/1,
    observer_sees_movers_input_via_world_tick/1,
    world_tick_diff_is_partial/1,
    move_burst_collapses_to_latest_in_each_broadcast/1,
    find_or_create_is_join_rate_limited/1
]).

-define(MODE_HUB, ~"test_ws_hub").
-define(MODE_ARENA, ~"test_ws_arena").
-define(MODE_SOLO, ~"test_ws_solo").

all() ->
    [
        two_clients_share_hub_world,
        sequential_clients_reuse_existing_world,
        different_modes_get_different_worlds,
        full_world_spawns_a_new_one,
        create_reply_reflects_creator_in_player_count,
        join_rejects_when_player_already_in_other_world,
        observer_sees_movers_input_via_world_tick,
        world_tick_diff_is_partial,
        move_burst_collapses_to_latest_in_each_broadcast,
        find_or_create_is_join_rate_limited
    ].

init_per_suite(Config) ->
    Config1 = asobi_test_helpers:start(Config),
    application:set_env(asobi, game_modes, #{
        ?MODE_HUB => #{
            type => world,
            module => asobi_test_world_game,
            max_players => 4,
            grid_size => 1,
            zone_size => 1000,
            tick_rate => 50,
            %% Hub-style modes need a grace window so the world survives across
            %% brief disconnects (sequential clients reusing the lobby).
            empty_grace_ms => 5000
        },
        ?MODE_ARENA => #{
            type => world,
            module => asobi_test_world_game,
            max_players => 4,
            grid_size => 1,
            zone_size => 1000,
            tick_rate => 50,
            empty_grace_ms => 5000
        },
        ?MODE_SOLO => #{
            type => world,
            module => asobi_test_world_game,
            max_players => 1,
            grid_size => 1,
            zone_size => 1000,
            tick_rate => 50
        }
    }),
    Config1.

end_per_suite(_Config) ->
    application:unset_env(asobi, game_modes),
    ok.

init_per_testcase(_TC, Config) ->
    cleanup_worlds(),
    Config.

end_per_testcase(_TC, _Config) ->
    cleanup_worlds(),
    ok.

%% --- tests ---

two_clients_share_hub_world(Config) ->
    {_P1, Tok1} = register_player(~"a", Config),
    {_P2, Tok2} = register_player(~"b", Config),
    Conn1 = ws_connect_authed(Tok1, Config),
    Conn2 = ws_connect_authed(Tok2, Config),
    World1 = ws_find_or_create(?MODE_HUB, ~"a1", Conn1),
    World2 = ws_find_or_create(?MODE_HUB, ~"b1", Conn2),
    nova_test_ws:close(Conn1),
    nova_test_ws:close(Conn2),
    ?assertEqual(
        World1,
        World2,
        "two WS clients in the same mode must share a single world"
    ),
    Config.

sequential_clients_reuse_existing_world(Config) ->
    {_P1, Tok1} = register_player(~"s1", Config),
    Conn1 = ws_connect_authed(Tok1, Config),
    World1 = ws_find_or_create(?MODE_HUB, ~"s1c1", Conn1),
    nova_test_ws:close(Conn1),

    {_P2, Tok2} = register_player(~"s2", Config),
    Conn2 = ws_connect_authed(Tok2, Config),
    World2 = ws_find_or_create(?MODE_HUB, ~"s2c1", Conn2),
    nova_test_ws:close(Conn2),

    ?assertEqual(
        World1,
        World2,
        "a sequential second WS client must reuse the still-running hub world"
    ),
    Config.

different_modes_get_different_worlds(Config) ->
    %% Two clients — a single connected player can no longer be in two
    %% worlds at once (see join_rejects_when_player_already_in_other_world).
    {_P1, Tok1} = register_player(~"dh", Config),
    {_P2, Tok2} = register_player(~"da", Config),
    Conn1 = ws_connect_authed(Tok1, Config),
    Conn2 = ws_connect_authed(Tok2, Config),
    Hub = ws_find_or_create(?MODE_HUB, ~"d1", Conn1),
    Arena = ws_find_or_create(?MODE_ARENA, ~"d2", Conn2),
    nova_test_ws:close(Conn1),
    nova_test_ws:close(Conn2),
    ?assertNotEqual(Hub, Arena),
    Config.

full_world_spawns_a_new_one(Config) ->
    %% Solo mode has max_players = 1; two clients can't share.
    {_P1, Tok1} = register_player(~"f1", Config),
    {_P2, Tok2} = register_player(~"f2", Config),
    Conn1 = ws_connect_authed(Tok1, Config),
    Conn2 = ws_connect_authed(Tok2, Config),
    World1 = ws_find_or_create(?MODE_SOLO, ~"f11", Conn1),
    World2 = ws_find_or_create(?MODE_SOLO, ~"f21", Conn2),
    nova_test_ws:close(Conn1),
    nova_test_ws:close(Conn2),
    ?assertNotEqual(
        World1,
        World2,
        "second client in a full solo world must get a fresh world"
    ),
    Config.

create_reply_reflects_creator_in_player_count(Config) ->
    %% Pre-fix, world.create replied with Info captured BEFORE the implicit
    %% join, so player_count was always 0 even though the creator was about
    %% to be in the world. Lobby UIs rendering "0/N" on freshly-created
    %% worlds is the user-visible symptom.
    {_P, Tok} = register_player(~"crc", Config),
    Conn = ws_connect_authed(Tok, Config),
    {WorldId, PlayerCount} = ws_create(?MODE_HUB, ~"crc1", Conn),
    nova_test_ws:close(Conn),
    ?assert(is_binary(WorldId)),
    ?assertEqual(
        1,
        PlayerCount,
        "world.create reply must report player_count=1 because the creator was joined"
    ),
    Config.

join_rejects_when_player_already_in_other_world(Config) ->
    %% A single player connected via WS must not be able to be in two worlds
    %% at once. world.join into a different world while already in another
    %% must reply with `error` and reason=already_in_world.
    %%
    %% Setup: client A creates HUB, client B creates ARENA. Client A then
    %% tries to join ARENA (already-in-world should reject).
    {_P1, Tok1} = register_player(~"al", Config),
    {_P2, Tok2} = register_player(~"bl", Config),
    Conn1 = ws_connect_authed(Tok1, Config),
    Conn2 = ws_connect_authed(Tok2, Config),
    {WorldHub, _} = ws_create(?MODE_HUB, ~"al1", Conn1),
    {WorldArena, _} = ws_create(?MODE_ARENA, ~"bl1", Conn2),
    %% Sanity: distinct worlds.
    ?assertNotEqual(WorldHub, WorldArena),
    %% Client A (in HUB) attempts to join the arena world.
    Result = ws_join(WorldArena, ~"al2", Conn1),
    nova_test_ws:close(Conn1),
    nova_test_ws:close(Conn2),
    case Result of
        {error, Reason} ->
            ?assertEqual(~"already_in_world", Reason);
        {ok, _} ->
            ct:fail("world.join must reject when player is already in another world")
    end,
    Config.

%% Locks the multi-client visibility contract: when two clients are in the
%% same world, the observer MUST receive a world.tick frame whose `updates`
%% include the mover's player_id with op="u" and the new x/y. Regression
%% guard for the cascade of "client doesn't see the other player move"
%% bugs (zone_pid race, input-order, etc.) — would have caught both.
observer_sees_movers_input_via_world_tick(Config) ->
    {P1, Tok1} = register_player(~"obs_a", Config),
    {_P2, Tok2} = register_player(~"obs_b", Config),
    Conn1 = ws_connect_authed(Tok1, Config),
    Conn2 = ws_connect_authed(Tok2, Config),
    _W1 = ws_find_or_create(?MODE_HUB, ~"o1", Conn1),
    _W2 = ws_find_or_create(?MODE_HUB, ~"o2", Conn2),
    %% Drain the initial snapshot frames so the move's delta is the next thing
    %% Conn2 sees.
    drain_initial_snapshots(Conn2),
    %% Client 1 fires a move; client 2 must observe a world.tick whose updates
    %% contain P1 with the new position.
    ok = nova_test_ws:send_json(
        #{
            ~"type" => ~"world.input",
            ~"payload" => #{~"action" => ~"move", ~"x" => 500, ~"y" => 200}
        },
        Conn1
    ),
    {ok, Tick} = recv_p1_update_with_x(P1, 500, Conn2),
    nova_test_ws:close(Conn1),
    nova_test_ws:close(Conn2),
    ?assertEqual(500, maps:get(~"x", Tick)),
    Config.

%% Locks the partial-diff contract: when only one field changes between
%% broadcasts, the observer's update MUST contain only that field, not
%% the full entity state. Clients must merge — and tests must confirm
%% the server actually emits partial diffs, not full snapshots-as-updates.
world_tick_diff_is_partial(Config) ->
    {P1, Tok1} = register_player(~"par_a", Config),
    {_P2, Tok2} = register_player(~"par_b", Config),
    Conn1 = ws_connect_authed(Tok1, Config),
    Conn2 = ws_connect_authed(Tok2, Config),
    _W1 = ws_find_or_create(?MODE_HUB, ~"p1", Conn1),
    _W2 = ws_find_or_create(?MODE_HUB, ~"p2", Conn2),
    %% Drain initial snapshot frames from Conn2.
    drain_initial_snapshots(Conn2),
    %% First move sets x=300, y=400. Wait for the broadcast actually applying
    %% these values — this also ensures broadcast_entities now matches.
    ok = nova_test_ws:send_json(
        #{
            ~"type" => ~"world.input",
            ~"payload" => #{~"action" => ~"move", ~"x" => 300, ~"y" => 400}
        },
        Conn1
    ),
    {ok, _} = recv_p1_update_with_x(P1, 300, Conn2),
    %% Second move changes ONLY x. Observer must see a partial diff with
    %% just x — no y, no type — proving the server is emitting deltas.
    ok = nova_test_ws:send_json(
        #{
            ~"type" => ~"world.input",
            ~"payload" => #{~"action" => ~"move", ~"x" => 350, ~"y" => 400}
        },
        Conn1
    ),
    {ok, Update} = recv_p1_update_with_x(P1, 350, Conn2),
    nova_test_ws:close(Conn1),
    nova_test_ws:close(Conn2),
    ?assertEqual(350, maps:get(~"x", Update)),
    ?assertNot(maps:is_key(~"y", Update)),
    ?assertNot(maps:is_key(~"type", Update)),
    Config.

%% Locks the input-order contract: when many inputs arrive between two
%% broadcasts, the observer sees the LATEST input's state, not the oldest.
%% Regression for the head-prepend / head-walk queue bug (PR #95).
move_burst_collapses_to_latest_in_each_broadcast(Config) ->
    {P1, Tok1} = register_player(~"bur_a", Config),
    {_P2, Tok2} = register_player(~"bur_b", Config),
    Conn1 = ws_connect_authed(Tok1, Config),
    Conn2 = ws_connect_authed(Tok2, Config),
    _W1 = ws_find_or_create(?MODE_HUB, ~"b1", Conn1),
    _W2 = ws_find_or_create(?MODE_HUB, ~"b2", Conn2),
    %% Fire 5 moves with no delay — they all land in roughly one tick window.
    [
        ok = nova_test_ws:send_json(
            #{
                ~"type" => ~"world.input",
                ~"payload" => #{~"action" => ~"move", ~"x" => X, ~"y" => 100}
            },
            Conn1
        )
     || X <- [10, 20, 30, 40, 50]
    ],
    %% The eventual state observed must converge on x=50 (newest input wins).
    {ok, Update} = recv_p1_update_with_x(P1, 50, Conn2),
    nova_test_ws:close(Conn1),
    nova_test_ws:close(Conn2),
    ?assertEqual(50, maps:get(~"x", Update)),
    Config.

%% --- helpers ---

register_player(Suffix, Config) ->
    Username = unique_name(Suffix),
    {ok, Resp} = nova_test:post(
        "/api/v1/auth/register",
        #{json => #{~"username" => Username, ~"password" => ~"testpass123"}},
        Config
    ),
    #{~"player_id" := PlayerId, ~"access_token" := Token} = nova_test:json(Resp),
    {PlayerId, Token}.

%% asobi#357 again: `erlang:unique_integer/1` is unique within one runtime
%% instance, and each run is a new one - it restarts from a low value while the
%% `players` table persists across runs, so a later run re-mints a username an
%% earlier one already registered and the insert fails the unique index.
%% Observed as `sequential_clients_reuse_existing_world` failing with "That
%% username already belongs to another player" on a database that had seen a
%% few runs.
%%
%% `lob_` rather than the old `wsprobe_`, which `asobi_ws_SUITE` also minted -
%% two suites drawing from one namespace only made the collision likelier. The
%% whole name has to stay inside the 32-character username limit, so this is a
%% short tag plus 8 hex rather than `asobi_test_helpers:unique_id/1`.
unique_name(Suffix) ->
    <<"lob_", Suffix/binary, "_", (asobi_id:rand_suffix(4))/binary>>.

ws_connect_authed(Token, Config) ->
    {ok, Conn} = nova_test_ws:connect("/ws", Config),
    ok = nova_test_ws:send_json(
        #{
            ~"type" => ~"session.connect",
            ~"cid" => ~"sess",
            ~"payload" => #{~"token" => Token}
        },
        Conn
    ),
    {ok, _} = recv_until(
        fun(M) -> maps:get(~"type", M, undefined) =:= ~"session.connected" end,
        Conn
    ),
    Conn.

ws_find_or_create(Mode, Cid, Conn) ->
    ok = nova_test_ws:send_json(
        #{
            ~"type" => ~"world.find_or_create",
            ~"cid" => Cid,
            ~"payload" => #{~"mode" => Mode}
        },
        Conn
    ),
    {ok, Joined} = recv_until(
        fun(M) ->
            maps:get(~"type", M, undefined) =:= ~"world.joined" andalso
                maps:get(~"cid", M, undefined) =:= Cid
        end,
        Conn
    ),
    Payload = maps:get(~"payload", Joined),
    maps:get(~"world_id", Payload).

ws_create(Mode, Cid, Conn) ->
    ok = nova_test_ws:send_json(
        #{
            ~"type" => ~"world.create",
            ~"cid" => Cid,
            ~"payload" => #{~"mode" => Mode}
        },
        Conn
    ),
    {ok, Joined} = recv_until(
        fun(M) ->
            maps:get(~"type", M, undefined) =:= ~"world.joined" andalso
                maps:get(~"cid", M, undefined) =:= Cid
        end,
        Conn
    ),
    Payload = maps:get(~"payload", Joined),
    {maps:get(~"world_id", Payload), maps:get(~"player_count", Payload, undefined)}.

ws_join(WorldId, Cid, Conn) ->
    ok = nova_test_ws:send_json(
        #{
            ~"type" => ~"world.join",
            ~"cid" => Cid,
            ~"payload" => #{~"world_id" => WorldId}
        },
        Conn
    ),
    {ok, Reply} = recv_until(
        fun(M) ->
            maps:get(~"cid", M, undefined) =:= Cid
        end,
        Conn
    ),
    case maps:get(~"type", Reply) of
        ~"world.joined" -> {ok, maps:get(~"payload", Reply)};
        ~"error" -> {error, maps:get(~"reason", maps:get(~"payload", Reply))}
    end.

drain_initial_snapshots(Conn) ->
    drain_initial_snapshots(Conn, 10).

drain_initial_snapshots(_Conn, 0) ->
    ok;
drain_initial_snapshots(Conn, N) ->
    case nova_test_ws:recv_json(Conn, 200) of
        {ok, _} -> drain_initial_snapshots(Conn, N - 1);
        {error, timeout} -> ok
    end.

recv_p1_update_with_x(PlayerId, X, Conn) ->
    case
        recv_until(
            fun(M) ->
                maps:get(~"type", M, undefined) =:= ~"world.tick" andalso
                    lists:any(
                        fun
                            (U) when is_map(U) ->
                                maps:get(~"id", U, undefined) =:= PlayerId andalso
                                    maps:get(~"x", U, undefined) =:= X;
                            (_) ->
                                false
                        end,
                        maps:get(~"updates", maps:get(~"payload", M), [])
                    )
            end,
            Conn,
            200
        )
    of
        {ok, M} ->
            Updates = maps:get(~"updates", maps:get(~"payload", M)),
            [Update] = [
                U
             || U <- Updates,
                maps:get(~"id", U, undefined) =:= PlayerId,
                maps:get(~"x", U, undefined) =:= X
            ],
            {ok, Update};
        Err ->
            Err
    end.

recv_until(Pred, Conn) ->
    recv_until(Pred, Conn, 50).

recv_until(_Pred, _Conn, 0) ->
    {error, predicate_not_matched};
recv_until(Pred, Conn, N) ->
    case nova_test_ws:recv_json(Conn) of
        {ok, Msg} ->
            case Pred(Msg) of
                true -> {ok, Msg};
                false -> recv_until(Pred, Conn, N - 1)
            end;
        {error, _} = Err ->
            Err
    end.

cleanup_worlds() ->
    case erlang:whereis(asobi_world_instance_sup) of
        undefined ->
            ok;
        _ ->
            Children = supervisor:which_children(asobi_world_instance_sup),
            Pids = [Pid || {_, Pid, _, _} <- Children, is_pid(Pid)],
            [supervisor:terminate_child(asobi_world_instance_sup, Pid) || Pid <- Pids],
            ?wait_until([] =:= [Pid || Pid <- pg_members(), lists:member(Pid, Pids)])
    end.

%% pg drops a dead member asynchronously, after terminate_child has returned.
pg_members() ->
    lists:append([pg:get_members(nova_scope, Group) || Group <- pg:which_groups(nova_scope)]).

%% asobi#480: world.create and world.find_or_create were the only instance-entry
%% frames not behind the join limiter, even though world.join and match.join
%% both are. The pg caps do not cover it: the FIND branch returns an existing
%% world and consumes no cap at all, so nothing bounded how often one connection
%% could drive a gen_server:call into the single lobby server, each fanning an
%% uncached get_info out to every live world.
%%
%% The default bucket is 10 per 60s (asobi_sup). The 11th call must be refused.
find_or_create_is_join_rate_limited(Config) ->
    {_P, Tok} = register_player(~"rl1", Config),
    Conn = ws_connect_authed(Tok, Config),
    %% Ten reuse the same world and consume the bucket.
    _ = [
        ws_find_or_create(?MODE_HUB, integer_to_binary(N), Conn)
     || N <- lists:seq(1, 10)
    ],
    ok = nova_test_ws:send_json(
        #{
            ~"type" => ~"world.find_or_create",
            ~"cid" => ~"rl-over",
            ~"payload" => #{~"mode" => ?MODE_HUB}
        },
        Conn
    ),
    {ok, Err} = recv_until(
        fun(M) -> maps:get(~"cid", M, undefined) =:= ~"rl-over" end,
        Conn
    ),
    nova_test_ws:close(Conn),
    ?assertEqual(
        ~"error",
        maps:get(~"type", Err, undefined),
        "an unrated find_or_create lets one connection saturate the lobby server"
    ),
    ?assertEqual(
        ~"join_rate_limited", maps:get(~"reason", maps:get(~"payload", Err, #{}), undefined)
    ).
