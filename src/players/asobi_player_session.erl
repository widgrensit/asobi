-module(asobi_player_session).
-moduledoc """
One process per connected WebSocket: tracks the player in `m:asobi_presence`,
remembers the match, world and zone they are in, and relays their messages to
the socket.

Started under `asobi_player_session_sup` and stopped when the socket process
exits.
""".
-behaviour(gen_server).

-export([start_link/2, stop/1]).
-export([get_state/1, update_presence/2, set_zone/3]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-doc "Start a session for `PlayerId`, monitoring the WebSocket process `WsPid`.".
-spec start_link(binary(), pid()) -> gen_server:start_ret().
start_link(PlayerId, WsPid) ->
    gen_server:start_link(?MODULE, #{player_id => PlayerId, ws_pid => WsPid}, []).

-doc "Stop a session normally.".
-spec stop(pid()) -> ok.
stop(Pid) ->
    gen_server:stop(Pid, normal, 5000).

-doc "The session's state map.".
-spec get_state(pid()) -> map().
get_state(Pid) ->
    case gen_server:call(Pid, get_state) of
        S when is_map(S) -> S;
        _ -> #{}
    end.

-doc "Set the player's presence status and publish it through `m:asobi_presence`.".
-spec update_presence(pid(), map()) -> ok.
update_presence(Pid, Status) ->
    gen_server:cast(Pid, {update_presence, Status}).

%% Synchronously bind world_pid + zone_pid into the session before the WS handler
%% replies world.joined, so an immediately-following world.input is routed to the
%% right zone instead of being silently dropped while the async {world_joined,...}
%% message is still in flight.
-doc """
Bind the world and zone the player has joined, synchronously, so input sent
straight after the join reaches the right zone.
""".
-spec set_zone(pid(), pid(), pid() | undefined) -> ok.
set_zone(Pid, WorldPid, ZonePid) ->
    ok = gen_server:call(Pid, {set_zone, WorldPid, ZonePid}).

-doc false.
-spec init(map()) -> {ok, map()}.
init(#{player_id := PlayerId, ws_pid := WsPid}) ->
    process_flag(trap_exit, true),
    monitor(process, WsPid),
    asobi_presence:track(PlayerId, self()),
    {ok, #{
        player_id => PlayerId,
        ws_pid => WsPid,
        match_pid => undefined,
        last_ack_seq => -1,
        channels => [],
        presence => #{status => ~"online"},
        connected_at => erlang:system_time(millisecond)
    }}.

-doc false.
-spec handle_call(term(), gen_server:from(), map()) -> {reply, term(), map()}.
handle_call(get_state, _From, State) ->
    {reply, State, State};
handle_call({set_zone, WorldPid, ZonePid}, _From, State) ->
    {reply, ok, State#{world_pid => WorldPid, zone_pid => ZonePid}};
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_request}, State}.

-doc false.
-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast({update_presence, Status}, #{player_id := PlayerId} = State) when is_map(Status) ->
    asobi_presence:update(PlayerId, Status),
    {noreply, State#{presence => Status}};
handle_cast({reconnect_world, WorldPid}, #{player_id := PlayerId} = State) when
    is_pid(WorldPid)
->
    %% F-28: world reconnects used to spawn an unsupervised helper from
    %% the WS handler. Running them inside the supervised session
    %% process means they're cleaned up with the session and a stuck
    %% reconnect cannot leak a pid.
    try asobi_world_server:reconnect(WorldPid, PlayerId) of
        _ -> ok
    catch
        Class:Reason ->
            logger:debug(#{
                msg => ~"world_reconnect_failed",
                player_id => PlayerId,
                class => Class,
                reason => Reason
            })
    end,
    {noreply, State};
handle_cast(_Msg, State) ->
    {noreply, State}.

-doc false.
-spec handle_info(term(), map()) -> {noreply, map()} | {stop, term(), map()}.
handle_info({'DOWN', _Ref, process, WsPid, _Reason}, #{ws_pid := WsPid} = State) ->
    {stop, normal, State};
handle_info({session_revoked, Reason}, #{ws_pid := WsPid} = State) ->
    WsPid ! {session_revoked, Reason},
    {stop, {shutdown, session_revoked}, State};
handle_info({asobi_message, {match_joined, MatchPid}}, State) ->
    {noreply, State#{match_pid => MatchPid}};
%% Guarded on the pid: a leave from a match this session already moved on
%% from would otherwise clear the match it is actually in.
handle_info({asobi_message, {match_left, MatchPid}}, #{match_pid := MatchPid} = State) ->
    {noreply, State#{match_pid => undefined}};
handle_info({asobi_message, {match_left, _MatchPid}}, State) ->
    {noreply, State};
handle_info({asobi_message, {world_joined, WorldPid, ZonePid}}, State) ->
    {noreply, State#{world_pid => WorldPid, zone_pid => ZonePid}};
handle_info({asobi_message, {world_zone_changed, ZonePid}}, State) ->
    {noreply, State#{zone_pid => ZonePid}};
%% asobi#477: make world.ack monotonic per connection.
%%
%% The seq is the client's own counter, but the high-water mark is recorded per
%% zone, and a player is subscribed to their whole interest ring - at the default
%% view_radius of 1 a one-step crossing leaves them subscribed to the zone behind
%% them. That zone keeps acking its own mark, and input still routed to it during
%% the crossing re-arms the entry, so the client would see seq go backwards and a
%% prune-and-replay reconciler would re-apply input the server had consumed.
%%
%% The session is per WebSocket and dies with it, so last_ack_seq resets exactly
%% when the client's counter does. Dropping any ack that does not advance the mark
%% makes the guarantee hold whichever zone emits the frame, and independently of
%% cast ordering during a crossing.
handle_info({asobi_message, {world_ack, _Tick, Seq}}, #{last_ack_seq := Last} = State) when
    is_integer(Seq), Seq =< Last
->
    {noreply, State};
handle_info(
    {asobi_message, {world_ack, _Tick, Seq}} = Msg, #{ws_pid := WsPid} = State
) when is_integer(Seq) ->
    WsPid ! Msg,
    {noreply, State#{last_ack_seq => Seq}};
handle_info({asobi_message, _} = Msg, #{ws_pid := WsPid} = State) ->
    WsPid ! Msg,
    {noreply, State};
handle_info(_Info, State) ->
    {noreply, State}.

-doc false.
-spec terminate(term(), map()) -> ok.
terminate(_Reason, #{player_id := PlayerId, channels := Channels}) ->
    asobi_presence:untrack(PlayerId),
    lists:foreach(fun(Ch) when is_binary(Ch) -> asobi_chat_channel:leave(Ch, self()) end, Channels),
    ok.
