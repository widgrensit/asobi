-module(asobi_match_sup).

-moduledoc """
`simple_one_for_one` supervisor for `m:asobi_match_server` processes, one per
running match. It also owns the node-local `asobi_match_state` ETS table in
which matches keep a snapshot of their state, so a match restarted after a
crash resumes instead of starting empty.
""".
-behaviour(supervisor).

-export([start_link/0, start_match/1]).
-export([init/1]).

-doc """
Creates the `asobi_match_state` table if it does not exist and starts the
supervisor, registered locally as `asobi_match_sup`.
""".
-spec start_link() -> supervisor:startlink_ret().
start_link() ->
    _ =
        case ets:whereis(asobi_match_state) of
            undefined ->
                ets:new(asobi_match_state, [named_table, public, set, {read_concurrency, true}]);
            _ ->
                asobi_match_state
        end,
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-doc "Starts a match server with `Config` (see `asobi_match_server:start_link/1`).".
-spec start_match(map()) -> supervisor:startchild_ret().
start_match(Config) ->
    supervisor:start_child(?MODULE, [Config]).

-doc false.
-spec init([]) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    SupFlags = #{
        strategy => simple_one_for_one,
        intensity => 10,
        period => 60
    },
    ChildSpec = #{
        id => asobi_match_server,
        start => {asobi_match_server, start_link, []},
        restart => transient
    },
    {ok, {SupFlags, [ChildSpec]}}.
