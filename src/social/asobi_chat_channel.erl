-module(asobi_chat_channel).
-moduledoc """
One process per chat channel: fans each message out to the channel's members,
persists it as an `m:asobi_chat_message` and keeps the last 100 in memory.

A channel starts on first use and stops after 60 seconds idle with no members.
Who may join is decided by `m:asobi_chat_acl`, not here.
""".
-behaviour(gen_server).

-export([start_link/2, join/2, leave/2, send_message/3, get_history/2, channels/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-define(MAX_BUFFER, 100).
-define(REGISTRY, asobi_chat_registry).
-define(PG_SCOPE, nova_scope).
%% F-16: stop channels with no live members after this many ms so an
%% attacker who joins-then-disconnects cannot leak channel processes.
-define(IDLE_TIMEOUT_MS, 60000).
-define(MAX_CHANNELS, 1000).

-doc "Start a channel process. Called by `m:asobi_chat_sup`.".
-spec start_link(binary(), binary()) -> gen_server:start_ret().
start_link(ChannelId, ChannelType) ->
    gen_server:start_link(?MODULE, {ChannelId, ChannelType}, []).

-doc """
Subscribe `Pid` to a channel, starting the channel if needed. Members receive
`{chat_message, ChannelId, Message}`.
""".
-spec join(binary(), pid()) -> ok.
join(ChannelId, Pid) ->
    ensure_channel(ChannelId),
    pg:join(?PG_SCOPE, {chat, ChannelId}, Pid),
    ok.

-doc "Unsubscribe `Pid` from a channel.".
-spec leave(binary(), pid()) -> ok.
leave(ChannelId, Pid) ->
    pg:leave(?PG_SCOPE, {chat, ChannelId}, Pid),
    ok.

-doc "Send `Content` from `SenderId` to a channel, starting the channel if needed.".
-spec send_message(binary(), binary(), binary()) -> ok.
send_message(ChannelId, SenderId, Content) ->
    asobi_telemetry:chat_message_sent(ChannelId, SenderId),
    ensure_channel(ChannelId),
    case lookup(ChannelId) of
        {ok, Pid} ->
            gen_server:cast(Pid, {message, SenderId, Content});
        error ->
            ok
    end,
    ok.

-doc """
Up to `Limit` of the channel's most recent in-memory messages, oldest first.
Empty when the channel is not running.
""".
-spec get_history(binary(), pos_integer()) -> [map()].
get_history(ChannelId, Limit) when is_integer(Limit) ->
    case lookup(ChannelId) of
        {ok, Pid} ->
            case gen_server:call(Pid, {history, Limit}) of
                History when is_list(History) -> [M || M <- History, is_map(M)];
                _ -> []
            end;
        error ->
            []
    end.

-doc """
Every chat channel running on this node, with its current member count.

Two ETS reads and one `pg` lookup per channel: no channel process is called,
so an operator listing channels cannot block behind one that is busy.

The registry is the source rather than `pg:which_groups/1`, which the console
this replaces used. `pg` drops a group when its last member leaves, so a
running channel nobody is currently joined to is simply absent there - and
the console asked the wrong scope besides, so its channel list was always
empty.

Capped at 1000 channels, the same ceiling `asobi_leaderboards:boards/0`
enumerates under, so the in-memory sort behind this stays bounded. `[]`
before the chat supervisor has started, and `members => 0` for every channel
when `pg` has not.
""".
-spec channels() -> [#{channel_id := binary(), members := non_neg_integer()}].
channels() ->
    case ets:whereis(?REGISTRY) of
        undefined -> [];
        _ -> live_channels(ets:whereis(?PG_SCOPE))
    end.

-spec live_channels(ets:table() | undefined) -> [map()].
live_channels(Scope) ->
    case ets:match_object(?REGISTRY, {'_', '_'}, ?MAX_CHANNELS) of
        {Rows, _Continuation} ->
            [
                #{channel_id => ChannelId, members => members(Scope, ChannelId)}
             || {ChannelId, Pid} <- Rows,
                is_binary(ChannelId),
                is_pid(Pid),
                is_process_alive(Pid)
            ];
        '$end_of_table' ->
            []
    end.

-spec members(ets:table() | undefined, binary()) -> non_neg_integer().
members(undefined, _ChannelId) -> 0;
members(_Scope, ChannelId) -> length(pg:get_members(?PG_SCOPE, {chat, ChannelId})).

-doc false.
-spec init({binary(), binary()}) -> {ok, map(), pos_integer()}.
init({ChannelId, ChannelType}) ->
    ets:insert(?REGISTRY, {ChannelId, self()}),
    process_flag(trap_exit, true),
    {ok,
        #{
            channel_id => ChannelId,
            channel_type => ChannelType,
            buffer => [],
            buffer_size => 0
        },
        ?IDLE_TIMEOUT_MS}.

-doc false.
-spec handle_call(term(), gen_server:from(), map()) -> {reply, term(), map(), pos_integer()}.
handle_call({history, Limit}, _From, #{buffer := Buffer} = State) when is_integer(Limit) ->
    History = lists:sublist(Buffer, Limit),
    {reply, lists:reverse(History), State, ?IDLE_TIMEOUT_MS};
handle_call(_Request, _From, State) ->
    {reply, ok, State, ?IDLE_TIMEOUT_MS}.

-doc false.
-spec handle_cast(term(), map()) -> {noreply, map(), pos_integer()}.
handle_cast(
    {message, SenderId, Content},
    #{
        channel_id := ChannelId,
        channel_type := ChannelType,
        buffer := Buffer,
        buffer_size := Size
    } = State
) when is_binary(SenderId), is_binary(Content) ->
    Msg = #{
        sender_id => SenderId,
        content => Content,
        sent_at => erlang:system_time(millisecond)
    },
    Members = pg:get_members(?PG_SCOPE, {chat, ChannelId}),
    lists:foreach(
        fun(Pid) when is_pid(Pid) -> Pid ! {chat_message, ChannelId, Msg} end,
        Members
    ),
    persist_message(ChannelType, ChannelId, SenderId, Content),
    Buffer1 =
        case Size >= ?MAX_BUFFER of
            true -> [Msg | lists:droplast(Buffer)];
            false -> [Msg | Buffer]
        end,
    {noreply, State#{buffer => Buffer1, buffer_size => min(Size + 1, ?MAX_BUFFER)},
        ?IDLE_TIMEOUT_MS};
handle_cast(_Msg, State) ->
    {noreply, State, ?IDLE_TIMEOUT_MS}.

-doc false.
-spec handle_info(term(), map()) -> {noreply, map(), pos_integer()} | {stop, normal, map()}.
handle_info(timeout, #{channel_id := ChannelId} = State) ->
    %% F-16: stop only if there are zero live joiners; otherwise keep
    %% running so persistent broadcasts (e.g. world chat) don't churn.
    case pg:get_members(?PG_SCOPE, {chat, ChannelId}) of
        [] -> {stop, normal, State};
        _ -> {noreply, State, ?IDLE_TIMEOUT_MS}
    end;
handle_info(_Info, State) ->
    {noreply, State, ?IDLE_TIMEOUT_MS}.

-doc false.
-spec terminate(term(), map()) -> ok.
terminate(_Reason, #{channel_id := ChannelId}) ->
    try
        ets:delete(?REGISTRY, ChannelId)
    catch
        _:_ -> ok
    end,
    ok;
terminate(_Reason, _State) ->
    ok.

%% --- Channel lifecycle ---

ensure_channel(ChannelId) ->
    case lookup(ChannelId) of
        {ok, Pid} when is_pid(Pid) ->
            case is_process_alive(Pid) of
                true ->
                    ok;
                false ->
                    try
                        ets:delete(?REGISTRY, ChannelId)
                    catch
                        _:_ -> ok
                    end,
                    start_new_channel(ChannelId)
            end;
        error ->
            start_new_channel(ChannelId)
    end.

start_new_channel(ChannelId) ->
    case asobi_chat_sup:start_channel(ChannelId) of
        {ok, _Pid} -> ok;
        {error, _} -> ok
    end.

lookup(ChannelId) ->
    case ets:lookup(?REGISTRY, ChannelId) of
        [{_, Pid}] -> {ok, Pid};
        [] -> error
    end.

%% --- Persistence ---

-spec persist_message(binary(), binary(), binary(), binary()) -> ok.
persist_message(ChannelType, ChannelId, SenderId, Content) ->
    CS = kura_changeset:cast(
        asobi_chat_message,
        #{},
        #{
            channel_type => ChannelType,
            channel_id => ChannelId,
            sender_id => SenderId,
            content => Content,
            sent_at => calendar:universal_time()
        },
        [channel_type, channel_id, sender_id, content, sent_at]
    ),
    _ = asobi_repo:insert(CS),
    ok.
