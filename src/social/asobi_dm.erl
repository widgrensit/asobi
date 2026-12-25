-module(asobi_dm).
-moduledoc """
Direct messages between two players, built on `m:asobi_chat_channel`.

A conversation's channel id is deterministic: `dm:` followed by the two player
ids sorted and joined with a colon, so both players reach the same channel
whoever wrote first.
""".

-export([send/3, history/3, channel_id/2]).

-define(MAX_DM_CONTENT_BYTES, 2000).

-doc """
Send a direct message and push it to the recipient as `dm_message`. Fails with
`blocked`, `content_empty` or `content_too_large` (over 2000 bytes).
""".
-spec send(binary(), binary(), binary()) -> ok | {error, term()}.
send(SenderId, RecipientId, Content) when
    is_binary(SenderId), is_binary(RecipientId), is_binary(Content)
->
    case validate_content(Content) of
        ok ->
            case is_blocked(SenderId, RecipientId) of
                true ->
                    {error, blocked};
                false ->
                    ChannelId = channel_id(SenderId, RecipientId),
                    asobi_chat_channel:send_message(ChannelId, SenderId, Content),
                    asobi_presence:send(
                        RecipientId,
                        {dm_message, #{
                            sender_id => SenderId,
                            content => Content,
                            channel_id => ChannelId,
                            sent_at => erlang:system_time(millisecond)
                        }}
                    ),
                    ok
            end;
        {error, _} = Err ->
            Err
    end;
send(_SenderId, _RecipientId, _Content) ->
    {error, invalid_input}.

-spec validate_content(binary()) -> ok | {error, content_empty | content_too_large}.
validate_content(<<>>) ->
    {error, content_empty};
validate_content(Content) when byte_size(Content) > ?MAX_DM_CONTENT_BYTES ->
    {error, content_too_large};
validate_content(_) ->
    ok.

-doc "Up to `Limit` recent messages between two players.".
-spec history(binary(), binary(), pos_integer()) -> [map()].
history(PlayerId, OtherPlayerId, Limit) ->
    ChannelId = channel_id(PlayerId, OtherPlayerId),
    asobi_chat_channel:get_history(ChannelId, Limit).

-doc """
The channel id of the conversation between two players, the same whichever order
they are given in.
""".
-spec channel_id(binary(), binary()) -> binary().
channel_id(A, B) when A =< B ->
    iolist_to_binary([~"dm:", A, ~":", B]);
channel_id(A, B) ->
    iolist_to_binary([~"dm:", B, ~":", A]).

%% --- Internal ---

-spec is_blocked(binary(), binary()) -> boolean().
is_blocked(SenderId, RecipientId) ->
    Q = kura_query:where(
        kura_query:where(
            kura_query:where(kura_query:from(asobi_friendship), {player_id, RecipientId}),
            {friend_id, SenderId}
        ),
        {status, ~"blocked"}
    ),
    case asobi_repo:all(Q) of
        {ok, [_ | _]} -> true;
        _ -> false
    end.
