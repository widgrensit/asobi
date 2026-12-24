-module(asobi_broadcast_worker).

-moduledoc """
The shigoto worker behind cluster-wide fan-out. Jobs go on the `broadcast`
fanout queue, which every node consumes, and each node applies them to its own
local processes: `session_revoked` disconnects a player's sessions,
`notification` is sent to a player's sessions, and `chat` is posted to a chat
channel. Any other type is logged and dropped.

List it in shigoto's `workers` (see the Configuration guide).
""".
-behaviour(shigoto_worker).

-export([perform/1, queue/0, priority/0, max_attempts/1]).
-export([enqueue/2]).

-doc false.
-spec queue() -> binary().
queue() -> ~"broadcast".

-doc false.
-spec priority() -> integer().
priority() -> 100.

-doc false.
-spec max_attempts(map()) -> pos_integer().
max_attempts(_Args) -> 1.

-doc """
Enqueues a broadcast job of `Type` (`session_revoked`, `notification` or
`chat`) carrying `Payload`.
""".
-spec enqueue(binary(), map()) -> {ok, term()} | {error, term()}.
enqueue(Type, Payload) ->
    shigoto:insert(#{
        worker => ?MODULE,
        args => Payload#{type => Type}
    }).

-doc """
Runs one broadcast job against this node's local processes. shigoto calls it
on every node that consumes the `broadcast` queue. `session_revoked`
disconnects the player's sessions, `notification` sends the payload to them,
and `chat` posts to the channel. An unknown type is logged
and returns `ok`.
""".
-spec perform(map()) -> ok.
perform(#{type := ~"session_revoked", player_id := PlayerId, reason := Reason}) ->
    asobi_presence:disconnect(PlayerId, Reason);
perform(#{type := ~"notification", player_id := PlayerId} = Payload) ->
    Notif = maps:without([type, player_id], Payload),
    asobi_presence:send(PlayerId, {notification, Notif});
perform(#{type := ~"chat", channel_id := ChannelId, sender_id := SenderId, content := Content}) ->
    asobi_chat_channel:send_message(ChannelId, SenderId, Content);
perform(#{type := Type}) ->
    logger:warning(#{msg => ~"unknown_broadcast_type", type => Type}),
    ok.
