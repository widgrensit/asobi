-module(asobi_fixture_perform_only).
-moduledoc "Exports what a shigoto worker exports without declaring the behaviour.".

-export([queue/0, perform/1]).

-spec queue() -> binary().
queue() ->
    ~"quests".

-spec perform(map()) -> ok.
perform(_Args) ->
    ok.
