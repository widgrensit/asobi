-module(asobi_iap_controller_tests).
-include_lib("eunit/include/eunit.hrl").

%% verify_apple/1 and verify_google/1 only read json/auth_data, so a bare map
%% is fine at runtime - this just tells eqwalizer to trust it as a
%% cowboy_req:req() for the duration of the test (mirrors asobi_body_cap_plugin_tests).
-spec fake_req(map()) -> dynamic().
fake_req(M) -> M.

iap_test_() ->
    {foreach, fun setup/0, fun cleanup/1, [
        fun first_purchase_recorded/0,
        fun duplicate_same_player_idempotent/0,
        fun cross_account_replay_rejected/0,
        fun unauthenticated_rejected/0,
        fun verify_failure_surfaced/0,
        fun google_uses_order_id/0
    ]}.

setup() ->
    asobi_mock:new(asobi_iap, [no_link]),
    asobi_mock:new(asobi_repo, [no_link]),
    ok.

cleanup(_) ->
    asobi_mock:unload(asobi_iap),
    asobi_mock:unload(asobi_repo),
    ok.

first_purchase_recorded() ->
    stub_apple(#{transaction_id => ~"t1", product_id => ~"coins", original_transaction_id => ~"t1"}),
    no_existing(),
    asobi_mock:expect(asobi_repo, insert, fun(_CS) -> {ok, #{}} end),
    {json, 200, _, Body} = asobi_iap_controller:verify_apple(apple_req(~"p1")),
    ?assertEqual(false, maps:get(duplicate, Body)),
    ?assert(asobi_mock:called(asobi_repo, insert, '_')).

duplicate_same_player_idempotent() ->
    stub_apple(#{transaction_id => ~"t1", product_id => ~"coins"}),
    asobi_mock:expect(asobi_repo, all, fun(_Q) -> {ok, [#{player_id => ~"p1"}]} end),
    {json, 200, _, Body} = asobi_iap_controller:verify_apple(apple_req(~"p1")),
    ?assertEqual(true, maps:get(duplicate, Body)),
    ?assertNot(asobi_mock:called(asobi_repo, insert, '_')).

cross_account_replay_rejected() ->
    stub_apple(#{transaction_id => ~"t1", product_id => ~"coins"}),
    asobi_mock:expect(asobi_repo, all, fun(_Q) -> {ok, [#{player_id => ~"someone-else"}]} end),
    ?assertMatch(
        {asobi_error, ~"iap.transaction_already_claimed"},
        asobi_iap_controller:verify_apple(apple_req(~"p1"))
    ).

unauthenticated_rejected() ->
    Req = fake_req(#{json => #{~"signed_transaction" => ~"jws"}}),
    ?assertMatch({asobi_error, ~"missing_field"}, asobi_iap_controller:verify_apple(Req)).

verify_failure_surfaced() ->
    asobi_mock:expect(asobi_iap, verify_apple, fun(_) -> {error, ~"bundle_id_mismatch"} end),
    %% The verifier's own string is a diagnostic, so it lands in `details`
    %% rather than becoming a code a client could branch on.
    ?assertMatch(
        {asobi_error, ~"iap.verification_failed", #{reason := ~"bundle_id_mismatch"}},
        asobi_iap_controller:verify_apple(apple_req(~"p1"))
    ).

google_uses_order_id() ->
    asobi_mock:expect(asobi_iap, verify_google, fun(_) ->
        {ok, #{order_id => ~"GPA.1", product_id => ~"coins"}}
    end),
    no_existing(),
    asobi_mock:expect(asobi_repo, insert, fun(_CS) -> {ok, #{}} end),
    Req = fake_req(#{
        json => #{~"product_id" => ~"coins", ~"purchase_token" => ~"tok"},
        auth_data => #{player_id => ~"p1"}
    }),
    {json, 200, _, Body} = asobi_iap_controller:verify_google(Req),
    ?assertEqual(false, maps:get(duplicate, Body)).

%% Helpers

apple_req(PlayerId) ->
    #{json => #{~"signed_transaction" => ~"jws"}, auth_data => #{player_id => PlayerId}}.

stub_apple(Result) ->
    asobi_mock:expect(asobi_iap, verify_apple, fun(_) -> {ok, Result} end).

no_existing() ->
    asobi_mock:expect(asobi_repo, all, fun(_Q) -> {ok, []} end).
