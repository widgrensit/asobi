-module(asobi_matchmaker_SUITE).

-include_lib("stdlib/include/assert.hrl").
-include_lib("proctor/include/wait.hrl").

-export([all/0, init_per_suite/1, end_per_suite/1]).
-export([
    add_ticket/1,
    remove_ticket/1,
    get_ticket/1,
    ticket_not_found/1,
    ticket_defaults/1,
    ticket_expiry/1,
    add_idempotent_same_player_mode/1,
    add_distinct_modes_new_ticket/1,
    add_distinct_players_new_ticket/1,
    min_players_above_match_size_spawns_a_waiting_match/1,
    waiting_timeout_reaches_a_matchmade_match/1,
    add_default_mode_idempotent/1,
    remove_then_readd_new_ticket/1,
    selfmatch_group_rejected/1,
    add_reply_reports_players_needed/1,
    add_reply_reports_already_queued/1,
    dedup_emits_telemetry/1,
    expiry_emits_removed_telemetry/1,
    spawn_retry_bounded_then_gives_up/1,
    queue_snapshot_reports_waiting_by_mode/1,
    queue_snapshot_never_waits_on_the_matchmaker/1,
    seated_players_do_not_pile_up_matches/1,
    held_ticket_is_dropped_at_spawn/1,
    one_seat_across_modes_in_one_pass/1,
    offline_ticket_is_dropped_at_spawn/1,
    deferred_presence_is_seated/1,
    matchmaker_waits_at_match_max/1
]).

all() ->
    [
        add_ticket,
        remove_ticket,
        get_ticket,
        ticket_not_found,
        ticket_defaults,
        ticket_expiry,
        add_idempotent_same_player_mode,
        add_distinct_modes_new_ticket,
        add_distinct_players_new_ticket,
        add_default_mode_idempotent,
        remove_then_readd_new_ticket,
        selfmatch_group_rejected,
        add_reply_reports_players_needed,
        add_reply_reports_already_queued,
        dedup_emits_telemetry,
        expiry_emits_removed_telemetry,
        spawn_retry_bounded_then_gives_up,
        queue_snapshot_reports_waiting_by_mode,
        queue_snapshot_never_waits_on_the_matchmaker,
        min_players_above_match_size_spawns_a_waiting_match,
        waiting_timeout_reaches_a_matchmade_match,
        seated_players_do_not_pile_up_matches,
        held_ticket_is_dropped_at_spawn,
        one_seat_across_modes_in_one_pass,
        offline_ticket_is_dropped_at_spawn,
        deferred_presence_is_seated,
        matchmaker_waits_at_match_max
    ].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(asobi),

    Config.

end_per_suite(Config) ->
    Config.

add_ticket(Config) ->
    {ok, TicketId, _} = asobi_matchmaker:add(~"player1", #{mode => ~"ranked"}),
    ?assert(is_binary(TicketId)),
    Config.

remove_ticket(Config) ->
    {ok, TicketId, _} = asobi_matchmaker:add(~"player1", #{mode => ~"casual"}),
    ok = asobi_matchmaker:remove(~"player1", TicketId),
    ?assertMatch({error, not_found}, asobi_matchmaker:get_ticket(TicketId)),
    Config.

get_ticket(Config) ->
    {ok, TicketId, _} = asobi_matchmaker:add(~"player1", #{
        mode => ~"ranked", properties => #{skill => 1200}
    }),
    {ok, Ticket} = asobi_matchmaker:get_ticket(TicketId),
    ?assertMatch(#{id := TicketId, player_id := ~"player1", mode := ~"ranked"}, Ticket),
    %% Clean up
    asobi_matchmaker:remove(~"player1", TicketId),
    Config.

ticket_not_found(Config) ->
    ?assertMatch({error, not_found}, asobi_matchmaker:get_ticket(~"nonexistent_id")),
    Config.

ticket_defaults(Config) ->
    {ok, TicketId, _} = asobi_matchmaker:add(~"player_defaults", #{}),
    {ok, Ticket} = asobi_matchmaker:get_ticket(TicketId),
    ?assertMatch(#{mode := ~"default", properties := #{}, status := pending}, Ticket),
    asobi_matchmaker:remove(~"player_defaults", TicketId),
    Config.

ticket_expiry(_Config) ->
    %% Tickets submitted with max_wait=0 should be expired on next tick
    %% We can't easily test this without modifying the matchmaker config,
    %% but we can verify the ticket has submitted_at set
    {ok, TicketId, _} = asobi_matchmaker:add(~"player_expiry", #{mode => ~"casual"}),
    {ok, Ticket} = asobi_matchmaker:get_ticket(TicketId),
    ?assert(is_integer(maps:get(submitted_at, Ticket))),
    asobi_matchmaker:remove(~"player_expiry", TicketId).

%% Re-adding while already queued for the same mode is idempotent: same ticket
%% id, no second ticket. This is the self-match guard (asobi#230) - two tickets
%% for one player would otherwise fill each other into a match.
add_idempotent_same_player_mode(Config) ->
    {ok, #{total := Before}} = asobi_matchmaker:get_queue_stats(),
    {ok, T1, _} = asobi_matchmaker:add(~"player_idem", #{mode => ~"ranked"}),
    {ok, T2, _} = asobi_matchmaker:add(~"player_idem", #{mode => ~"ranked"}),
    ?assertEqual(T1, T2),
    {ok, #{total := After}} = asobi_matchmaker:get_queue_stats(),
    ?assertEqual(Before + 1, After),
    asobi_matchmaker:remove(~"player_idem", T1),
    ?assertMatch({error, not_found}, asobi_matchmaker:get_ticket(T1)),
    Config.

%% The guard is per (player, mode): the same player in a different mode gets a
%% distinct ticket.
add_distinct_modes_new_ticket(Config) ->
    {ok, T1, _} = asobi_matchmaker:add(~"player_modes", #{mode => ~"ranked"}),
    {ok, T2, _} = asobi_matchmaker:add(~"player_modes", #{mode => ~"casual"}),
    ?assertNotEqual(T1, T2),
    asobi_matchmaker:remove(~"player_modes", T1),
    asobi_matchmaker:remove(~"player_modes", T2),
    Config.

%% Different players in the same mode each get their own ticket (the guard must
%% not collapse distinct players).
add_distinct_players_new_ticket(Config) ->
    {ok, T1, _} = asobi_matchmaker:add(~"player_a", #{mode => ~"ranked"}),
    {ok, T2, _} = asobi_matchmaker:add(~"player_b", #{mode => ~"ranked"}),
    ?assertNotEqual(T1, T2),
    asobi_matchmaker:remove(~"player_a", T1),
    asobi_matchmaker:remove(~"player_b", T2),
    Config.

%% The guard covers the no-mode default too: two mode-less adds are idempotent.
add_default_mode_idempotent(Config) ->
    {ok, T1, _} = asobi_matchmaker:add(~"player_defmode", #{}),
    {ok, T2, _} = asobi_matchmaker:add(~"player_defmode", #{}),
    ?assertEqual(T1, T2),
    asobi_matchmaker:remove(~"player_defmode", T1),
    Config.

%% After removing, a re-add mints a fresh working ticket (the guard un-sticks).
remove_then_readd_new_ticket(Config) ->
    {ok, T1, _} = asobi_matchmaker:add(~"player_readd", #{mode => ~"ranked"}),
    ok = asobi_matchmaker:remove(~"player_readd", T1),
    {ok, T2, _} = asobi_matchmaker:add(~"player_readd", #{mode => ~"ranked"}),
    ?assertNotEqual(T1, T2),
    asobi_matchmaker:remove(~"player_readd", T2),
    Config.

%% The reject seam, exercised through the real tick with a strategy that forces a
%% self-match group. With the seam the ticket is re-queued (still present); a
%% spawned self-match would instead consume it (get_ticket -> not_found).
selfmatch_group_rejected(Config) ->
    Prev = application:get_env(asobi, game_modes),
    application:set_env(asobi, game_modes, #{~"dupmode" => #{strategy => asobi_dup_strategy}}),
    {ok, T, _} = asobi_matchmaker:add(~"player_dup", #{mode => ~"dupmode"}),
    %% try/after so a failed assertion still restores game_modes and removes the
    %% ticket, rather than clobbering shared state into later suite cases.
    try
        _ = queued(~"dupmode", 1, 0),
        ?assertMatch({ok, _}, asobi_matchmaker:get_ticket(T))
    after
        asobi_matchmaker:remove(~"player_dup", T),
        case Prev of
            {ok, V} -> application:set_env(asobi, game_modes, V);
            undefined -> application:unset_env(asobi, game_modes)
        end
    end,
    Config.

%% A reconnecting client resubmits, and must be able to tell that its resubmit
%% was absorbed into the wait already running rather than starting a new one.
add_reply_reports_already_queued(Config) ->
    {ok, T1, Meta1} = asobi_matchmaker:add(~"player_dedup_meta", #{mode => ~"ranked"}),
    ?assertEqual(false, maps:get(already_queued, Meta1)),
    {ok, T2, Meta2} = asobi_matchmaker:add(~"player_dedup_meta", #{mode => ~"ranked"}),
    ?assertEqual(T1, T2),
    ?assertEqual(true, maps:get(already_queued, Meta2)),
    %% A different player in the same mode is a fresh ticket, not a dedupe.
    {ok, T3, Meta3} = asobi_matchmaker:add(~"player_dedup_other", #{mode => ~"ranked"}),
    ?assertEqual(false, maps:get(already_queued, Meta3)),
    asobi_matchmaker:remove(~"player_dedup_meta", T1),
    asobi_matchmaker:remove(~"player_dedup_other", T3),
    Config.

%% The dedupe branch used to emit nothing at all, so "players are queueing and
%% nothing is pairing" produced no signal anywhere on the node.
dedup_emits_telemetry(Config) ->
    Self = self(),
    Ref = make_ref(),
    Handler = {?MODULE, Ref},
    ok = telemetry:attach(
        Handler,
        [asobi, matchmaker, deduped],
        fun(_Event, Measurements, Meta, _) -> Self ! {Ref, Measurements, Meta} end,
        undefined
    ),
    try
        {ok, T1, _} = asobi_matchmaker:add(~"player_dedup_tel", #{mode => ~"ranked"}),
        %% A fresh enqueue must NOT emit it.
        receive
            {Ref, _, #{player_id := ~"player_dedup_tel"}} ->
                ct:fail(dedup_emitted_for_fresh_ticket)
        after 200 -> ok
        end,
        {ok, T1, _} = asobi_matchmaker:add(~"player_dedup_tel", #{mode => ~"ranked"}),
        receive
            {Ref, Measurements, #{player_id := ~"player_dedup_tel"} = Meta} ->
                ?assertEqual(1, maps:get(count, Measurements)),
                ?assertEqual(~"ranked", maps:get(mode, Meta))
        after 2000 -> ct:fail(no_dedup_telemetry)
        end,
        asobi_matchmaker:remove(~"player_dedup_tel", T1)
    after
        telemetry:detach(Handler)
    end,
    Config.

%% Expiry used to notify only the player. `removed' therefore reported
%% `cancelled' alone, so an operator's removal rate looked complete while
%% silently omitting every timeout - and "everyone waited the full max_wait and
%% got nothing" is the one unambiguous symptom of a matchmaker that is not
%% pairing.
expiry_emits_removed_telemetry(Config) ->
    Self = self(),
    Ref = make_ref(),
    Handler = {?MODULE, Ref},
    ok = telemetry:attach(
        Handler,
        [asobi, matchmaker, removed],
        fun(_Event, _Measurements, Meta, _) -> Self ! {Ref, Meta} end,
        undefined
    ),
    try
        asobi_matchmaker:notify_expired([
            #{player_id => ~"player_expiry_tel", id => ~"ticket-expired"}
        ]),
        receive
            {Ref, #{player_id := ~"player_expiry_tel"} = Meta} ->
                ?assertEqual(expired, maps:get(reason, Meta))
        after 2000 -> ct:fail(no_expiry_telemetry)
        end
    after
        telemetry:detach(Handler)
    end,
    Config.

%% The queued reply reports players_needed (the mode's match_size), so a client
%% can show "waiting for N" instead of silence. A mode with no match_size -> null.
add_reply_reports_players_needed(Config) ->
    Prev = application:get_env(asobi, game_modes),
    application:set_env(asobi, game_modes, #{~"needmode" => #{match_size => 3}}),
    try
        {ok, T1, Meta1} = asobi_matchmaker:add(~"player_need1", #{mode => ~"needmode"}),
        ?assertEqual(3, maps:get(players_needed, Meta1)),
        asobi_matchmaker:remove(~"player_need1", T1),

        {ok, T2, Meta2} = asobi_matchmaker:add(~"player_need2", #{mode => ~"unknownmode"}),
        ?assertEqual(null, maps:get(players_needed, Meta2)),
        asobi_matchmaker:remove(~"player_need2", T2)
    after
        case Prev of
            {ok, V} -> application:set_env(asobi, game_modes, V);
            undefined -> application:unset_env(asobi, game_modes)
        end
    end,
    Config.

%% Bounded spawn retry: attempts 0->1->2 re-queue, the 3rd (?MAX_SPAWN_ATTEMPTS)
%% gives up. The group's max attempt count drives the decision.
spawn_retry_bounded_then_gives_up(Config) ->
    ?assertEqual(
        {retry, 1}, asobi_matchmaker:next_spawn_attempt([#{attempts => 0}, #{attempts => 0}])
    ),
    ?assertEqual({retry, 2}, asobi_matchmaker:next_spawn_attempt([#{attempts => 1}])),
    ?assertEqual(give_up, asobi_matchmaker:next_spawn_attempt([#{attempts => 2}])),
    ?assertEqual(
        give_up, asobi_matchmaker:next_spawn_attempt([#{attempts => 0}, #{attempts => 2}])
    ),
    %% a missing/garbage attempts field defaults to 0
    ?assertEqual({retry, 1}, asobi_matchmaker:next_spawn_attempt([#{}])),
    Config.

%% The ops read, end to end through a real tick: a queued ticket shows up as a
%% waiting count against its mode, with a wait that is at least as old as the
%% ticket. A mode of its own so the shared queue in this suite cannot flatter
%% or spoil the count.
queue_snapshot_reports_waiting_by_mode(Config) ->
    {ok, TicketId, _} = asobi_matchmaker:add(~"player_snap", #{mode => ~"snapmode"}),
    try
        Row = await_mode(~"snapmode", 20),
        ?assertEqual(1, maps:get(waiting, Row)),
        ?assert(maps:get(oldest_wait_ms, Row) >= 0),
        ?assertEqual(maps:get(oldest_wait_ms, Row), maps:get(average_wait_ms, Row)),
        #{sampled_at := SampledAt, age_ms := AgeMs, waiting := Waiting} =
            asobi_matchmaker:snapshot(),
        ?assert(is_integer(SampledAt)),
        ?assert(is_integer(AgeMs)),
        ?assert(Waiting >= 1)
    after
        asobi_matchmaker:remove(~"player_snap", TicketId)
    end,
    Config.

%% The reason the snapshot is an ETS read and not a call. With the matchmaker
%% suspended - which is what a deep queue mid-tick looks like to a caller - the
%% read still answers immediately. A `gen_server:call` here would block until
%% the default 5s timeout and then exit.
queue_snapshot_never_waits_on_the_matchmaker(Config) ->
    ok = sys:suspend(asobi_matchmaker),
    {Elapsed, Snapshot} =
        try
            timer:tc(fun() -> asobi_matchmaker:snapshot() end)
        after
            ok = sys:resume(asobi_matchmaker)
        end,
    ?assert(is_map(Snapshot)),
    ?assert(Elapsed < 1000000),
    Config.

await_mode(Mode, Attempts) ->
    [Row] = ?wait_match([_], mode_rows(Mode), Attempts * 200),
    Row.

mode_rows(Mode) ->
    #{modes := Modes} = asobi_matchmaker:snapshot(),
    [Row || #{mode := M} = Row <- Modes, M =:= Mode].

%% Only a tick publishes the snapshot, and it publishes the queue the tick left
%% behind, so a row for `Mode` sampled after `After` means a tick has been over
%% those tickets and kept them. Returns when that tick sampled.
queued(Mode, Waiting, After) ->
    {At, Waiting} = ?wait_match(
        {At0, Waiting} when is_integer(At0) andalso At0 > After, mode_waiting(Mode), 3000
    ),
    At.

mode_waiting(Mode) ->
    #{sampled_at := At} = asobi_matchmaker:snapshot(),
    {At, lists:sum([W || #{waiting := W} <- mode_rows(Mode)])}.

%% asobi#481: the matchmaker hardcoded min_players => MatchSize, so a mode
%% declaring a higher one was silently ignored and the match started the moment
%% the group landed. With it plumbed, a mode can spawn on a group of two and
%% genuinely wait for backfill to reach four before the loop runs. This drives
%% the real matchmaker tick rather than calling start_match directly, because
%% the overwrite was in the matchmaker and start_match always honoured it.
min_players_above_match_size_spawns_a_waiting_match(Config) ->
    Prev = application:get_env(asobi, game_modes),
    application:set_env(asobi, game_modes, #{
        ~"waitmode" => #{
            module => asobi_test_game,
            match_size => 2,
            min_players => 4,
            max_players => 8,
            listed => true
        }
    }),
    Sessions = online([~"wp1", ~"wp2"]),
    try
        {ok, _, _} = asobi_matchmaker:add(~"wp1", #{mode => ~"waitmode"}),
        {ok, _, _} = asobi_matchmaker:add(~"wp2", #{mode => ~"waitmode"}),
        Match = wait_for_listed_match(~"waitmode", 40),
        %% Two players landed but min_players is 4, so the loop must NOT be
        %% running. Before the fix the matchmaker overwrote min_players with
        %% match_size and this read `running`.
        ?assertMatch(#{status := waiting, player_count := 2}, Match),
        {ok, Pid} = asobi_match_server:whereis(maps:get(match_id, Match)),
        ok = asobi_match_server:join(Pid, ~"wp3"),
        ?assertMatch(#{status := waiting, player_count := 3}, asobi_match_server:get_info(Pid)),
        %% The fourth clears the threshold.
        ok = asobi_match_server:join(Pid, ~"wp4"),
        ?assertMatch(#{status := running, player_count := 4}, asobi_match_server:get_info(Pid))
    after
        offline(Sessions),
        case Prev of
            {ok, P} -> application:set_env(asobi, game_modes, P);
            undefined -> application:unset_env(asobi, game_modes)
        end
    end,
    Config.

%% Driven through the real matchmaker tick for the same reason as above: the
%% matchmaker builds the start config from named keys, so a key it does not
%% forward is silently inert on this route.
waiting_timeout_reaches_a_matchmade_match(Config) ->
    Prev = application:get_env(asobi, game_modes),
    application:set_env(asobi, game_modes, #{
        ~"shortwait" => #{
            module => asobi_test_game,
            match_size => 2,
            min_players => 4,
            max_players => 8,
            waiting_timeout => 1500,
            listed => true
        }
    }),
    Sessions = online([~"sw1", ~"sw2"]),
    try
        {ok, _, _} = asobi_matchmaker:add(~"sw1", #{mode => ~"shortwait"}),
        {ok, _, _} = asobi_matchmaker:add(~"sw2", #{mode => ~"shortwait"}),
        Match = wait_for_listed_match(~"shortwait", 40),
        {ok, Pid} = asobi_match_server:whereis(maps:get(match_id, Match)),
        Ref = monitor(process, Pid),
        receive
            {'DOWN', Ref, process, Pid, Reason} -> ?assertEqual({shutdown, timeout}, Reason)
        after 5000 ->
            ct:fail("the match did not give up at the mode's waiting_timeout")
        end
    after
        offline(Sessions),
        case Prev of
            {ok, P} -> application:set_env(asobi, game_modes, P);
            undefined -> application:unset_env(asobi, game_modes)
        end
    end,
    Config.

%% A group the matchmaker seated in a match that is still waiting queues again.
%% Every round used to spawn one more waiting match: four after three rounds.
%% Leaving the match is what lets a player queue again.
seated_players_do_not_pile_up_matches(Config) ->
    Prev = backfill_mode(~"pile"),
    Sessions = online([~"pile1", ~"pile2"]),
    try
        {ok, _, _} = asobi_matchmaker:add(~"pile1", #{mode => ~"pile"}),
        {ok, _, _} = asobi_matchmaker:add(~"pile2", #{mode => ~"pile"}),
        #{match_id := MatchId} = wait_for_seated(~"pile", 2, 40),
        ?assertEqual({error, already_in_match}, asobi_matchmaker:add(~"pile1", #{mode => ~"pile"})),
        ?assertEqual({error, already_in_match}, asobi_matchmaker:add(~"pile2", #{mode => ~"pile"})),
        {ok, Pid} = asobi_match_server:whereis(MatchId),
        asobi_match_server:leave(Pid, ~"pile1"),
        _ = asobi_match_server:get_info(Pid),
        {ok, TicketId, _} = asobi_matchmaker:add(~"pile1", #{mode => ~"pile"}),
        ok = asobi_matchmaker:remove(~"pile1", TicketId)
    after
        offline(Sessions),
        restore_modes(Prev)
    end,
    Config.

%% `add` cannot see a seat taken after it handed out the ticket, so the check
%% is made again when the group forms. Without it a client that queues in the
%% moment between a match spawning and its join landing still piles matches up.
held_ticket_is_dropped_at_spawn(Config) ->
    Prev = backfill_mode(~"held"),
    Waiting = waiting_match(),
    Held = asobi_test_helpers:fake_session(~"held1", self()),
    Sessions = online([~"held2"]),
    try
        {ok, HeldTicket, _} = asobi_matchmaker:add(~"held1", #{mode => ~"held"}),
        ok = asobi_match_server:join(Waiting, ~"held1"),
        {ok, FreeTicket, _} = asobi_matchmaker:add(~"held2", #{mode => ~"held"}),
        receive
            {~"held1", {asobi_message, {match_event, matchmaker_failed, #{reason := Reason}}}} ->
                ?assertEqual(~"already_in_match", Reason)
        after 5000 ->
            ct:fail("the held player was never told their ticket was dropped")
        end,
        ?assertEqual({error, not_found}, asobi_matchmaker:get_ticket(HeldTicket)),
        ?assertMatch({ok, #{status := pending}}, asobi_matchmaker:get_ticket(FreeTicket)),
        ?assertEqual([], asobi_match_lobby:list_matches(#{mode => ~"held"})),
        ok = asobi_matchmaker:remove(~"held2", FreeTicket)
    after
        asobi_match_server:cancel(Waiting),
        asobi_test_helpers:release_session(~"held1", Held),
        offline(Sessions),
        restore_modes(Prev)
    end,
    Config.

%% Two players queue in two backfill modes at once, so one pass forms a group
%% per mode. The seat the first group gives is not visible yet when the second
%% is screened, and each player used to end up held by a match in each mode.
one_seat_across_modes_in_one_pass(Config) ->
    Prev = application:get_env(asobi, game_modes),
    Mode = #{
        module => asobi_test_game,
        match_size => 2,
        min_players => 4,
        max_players => 4,
        listed => true
    },
    application:set_env(asobi, game_modes, #{~"burst_a" => Mode, ~"burst_b" => Mode}),
    PlayerIds = [~"burst1", ~"burst2"],
    Sessions = [{Id, asobi_test_helpers:fake_session(Id, self())} || Id <- PlayerIds],
    try
        _ = [
            {ok, _, _} = asobi_matchmaker:add(PlayerId, #{mode => M})
         || M <- [~"burst_a", ~"burst_b"], PlayerId <- PlayerIds
        ],
        %% The push is what says the second group went back in the queue and
        %% met the screen, and was not just thrown away.
        _ = [
            receive
                {PlayerId,
                    {asobi_message,
                        {match_event, matchmaker_failed, #{reason := ~"already_in_match"}}}} ->
                    ok
            after 8000 ->
                ct:fail({second_ticket_never_screened, PlayerId})
            end
         || PlayerId <- PlayerIds
        ],
        Matches = [
            Match
         || M <- [~"burst_a", ~"burst_b"], Match <- asobi_match_lobby:list_matches(#{mode => M})
        ],
        ?assertMatch([#{player_count := 2}], Matches)
    after
        offline(Sessions),
        restore_modes(Prev)
    end,
    Config.

%% A player with no live session when the group forms would be seated with
%% nothing monitoring them. That seat ends only with the match, and a client
%% that queues without ever connecting got one more waiting match per ticket.
offline_ticket_is_dropped_at_spawn(Config) ->
    Prev = backfill_mode(~"away"),
    Sessions = online([~"away2"]),
    try
        {ok, Gone, _} = asobi_matchmaker:add(~"away1", #{mode => ~"away"}),
        {ok, Here, _} = asobi_matchmaker:add(~"away2", #{mode => ~"away"}),
        ok = await_dropped(Gone, 50),
        ?assertMatch({ok, #{status := pending}}, asobi_matchmaker:get_ticket(Here)),
        ?assertEqual([], asobi_match_lobby:list_matches(#{mode => ~"away"})),
        ok = asobi_matchmaker:remove(~"away2", Here)
    after
        offline(Sessions),
        restore_modes(Prev)
    end,
    Config.

%% A queued bot has no process until its match exists, so the spawner marks its
%% ticket. An unmarked one would be dropped as a player who went away.
deferred_presence_is_seated(Config) ->
    Prev = backfill_mode(~"deferred"),
    Sessions = online([~"deferred1"]),
    try
        {ok, _, _} = asobi_matchmaker:add(~"deferred1", #{mode => ~"deferred"}),
        {ok, _, _} = asobi_matchmaker:add(~"bot_deferred", #{
            mode => ~"deferred", presence => deferred
        }),
        #{match_id := MatchId} = wait_for_seated(~"deferred", 2, 40),
        %% The deferred seat has no session to release, so nothing would empty
        %% this match.
        {ok, Pid} = asobi_match_server:whereis(MatchId),
        asobi_match_server:cancel(Pid)
    after
        offline(Sessions),
        restore_modes(Prev)
    end,
    Config.

%% `match_max` used to bound `match.find_or_create` only: the matchmaker spawned
%% past it. At the cap a formed group now keeps its tickets and waits for a slot.
matchmaker_waits_at_match_max(Config) ->
    Prev = application:get_env(asobi, game_modes),
    PrevMax = application:get_env(asobi, match_max),
    application:set_env(asobi, game_modes, #{
        ~"capped" => #{module => asobi_test_game, match_size => 2, listed => true}
    }),
    Sessions = online([~"cap1", ~"cap2"]),
    %% Zero, not the live count: a match left by another case can stop inside
    %% the wait below and free a slot.
    application:set_env(asobi, match_max, 0),
    try
        {ok, T1, _} = asobi_matchmaker:add(~"cap1", #{mode => ~"capped"}),
        {ok, T2, _} = asobi_matchmaker:add(~"cap2", #{mode => ~"capped"}),
        _ = queued(~"capped", 2, queued(~"capped", 2, 0)),
        ?assertEqual([], asobi_match_lobby:list_matches(#{mode => ~"capped"})),
        ?assertMatch({ok, #{status := pending, attempts := 0}}, asobi_matchmaker:get_ticket(T1)),
        ?assertMatch({ok, #{status := pending, attempts := 0}}, asobi_matchmaker:get_ticket(T2)),
        application:set_env(asobi, match_max, asobi_match_lobby:live_match_count() + 1),
        _ = wait_for_listed_match(~"capped", 40)
    after
        case PrevMax of
            {ok, Max} -> application:set_env(asobi, match_max, Max);
            undefined -> application:unset_env(asobi, match_max)
        end,
        offline(Sessions),
        restore_modes(Prev)
    end,
    Config.

%% Releasing a session takes its player out of the match it is in, and a match
%% nobody with a session is left in stops.
-spec online([binary()]) -> [{binary(), pid()}].
online(PlayerIds) ->
    [{PlayerId, asobi_test_helpers:fake_session(PlayerId)} || PlayerId <- PlayerIds].

-spec offline([{binary(), pid()}]) -> ok.
offline(Sessions) ->
    _ = [asobi_test_helpers:release_session(PlayerId, Pid) || {PlayerId, Pid} <- Sessions],
    ok.

await_dropped(TicketId, N) ->
    _ = ?wait_match({error, not_found}, asobi_matchmaker:get_ticket(TicketId), N * 100),
    ok.

wait_for_seated(Mode, Count, N) ->
    [M | _] = ?wait_match([_ | _], seated(Mode, Count), N * 100),
    M.

seated(Mode, Count) ->
    [M || #{player_count := C} = M <- asobi_match_lobby:list_matches(#{mode => Mode}), C =:= Count].

waiting_match() ->
    Started = asobi_match_sup:start_match(#{
        game_module => asobi_test_game, min_players => 4, max_players => 4
    }),
    case Started of
        {ok, Pid} when is_pid(Pid) -> Pid
    end.

backfill_mode(Mode) ->
    Prev = application:get_env(asobi, game_modes),
    application:set_env(asobi, game_modes, #{
        Mode => #{
            module => asobi_test_game,
            match_size => 2,
            min_players => 4,
            max_players => 4,
            listed => true
        }
    }),
    Prev.

restore_modes({ok, Modes}) -> application:set_env(asobi, game_modes, Modes);
restore_modes(undefined) -> application:unset_env(asobi, game_modes).

wait_for_listed_match(Mode, N) ->
    [M | _] = ?wait_match([_ | _], listed(Mode), N * 100),
    M.

listed(Mode) ->
    [M || M <- asobi_match_lobby:list_matches(#{mode => Mode}), is_map(M)].
