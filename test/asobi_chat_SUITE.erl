-module(asobi_chat_SUITE).

-include_lib("stdlib/include/assert.hrl").
-include_lib("proctor/include/wait.hrl").

-export([all/0, init_per_suite/1, end_per_suite/1]).
-export([
    channel_lifecycle/1,
    message_buffer/1,
    message_broadcast/1
]).

all() -> [channel_lifecycle, message_buffer, message_broadcast].

init_per_suite(Config) ->
    asobi_test_helpers:start(Config).

end_per_suite(Config) ->
    Config.

channel_lifecycle(Config) ->
    ChannelId = ~"test_channel_1",
    asobi_chat_channel:join(ChannelId, self()),
    asobi_chat_channel:send_message(ChannelId, ~"sender1", ~"Hello!"),
    receive
        {chat_message, ChannelId, #{content := ~"Hello!"}} -> ok
    after 1000 ->
        error(message_not_received)
    end,
    asobi_chat_channel:leave(ChannelId, self()),
    Config.

message_buffer(Config) ->
    ChannelId = ~"test_channel_2",
    asobi_chat_channel:join(ChannelId, self()),
    lists:foreach(
        fun(I) when is_integer(I) ->
            Content = list_to_binary("msg" ++ integer_to_list(I)),
            asobi_chat_channel:send_message(ChannelId, ~"sender", Content)
        end,
        lists:seq(1, 5)
    ),
    ?wait_until(length(asobi_chat_channel:get_history(ChannelId, 3)) =:= 3),
    History = asobi_chat_channel:get_history(ChannelId, 3),
    ?assertEqual(3, length(History)),
    asobi_chat_channel:leave(ChannelId, self()),
    Config.

message_broadcast(Config) ->
    ChannelId = ~"test_channel_3",
    Self = self(),
    Listener = spawn(fun() ->
        asobi_chat_channel:join(ChannelId, self()),
        receive
            {chat_message, _, #{content := C}} -> Self ! {received, C}
        end
    end),
    ?wait_until(
        lists:member(#{channel_id => ChannelId, members => 1}, asobi_chat_channel:channels())
    ),
    asobi_chat_channel:join(ChannelId, self()),
    asobi_chat_channel:send_message(ChannelId, ~"sender", ~"broadcast_test"),
    receive
        {received, ~"broadcast_test"} -> ok
    after 1000 ->
        error(listener_did_not_receive)
    end,
    _ = Listener,
    Config.
