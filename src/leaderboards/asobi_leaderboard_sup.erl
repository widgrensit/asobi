-module(asobi_leaderboard_sup).
-moduledoc """
Supervisor of the `m:asobi_leaderboard_server` processes, one per board,
restarted only after an abnormal exit.
""".
-behaviour(supervisor).

-export([start_link/0, start_board/1]).
-export([init/1]).

-doc "Start the supervisor, registered locally as `asobi_leaderboard_sup`.".
-spec start_link() -> supervisor:startlink_ret().
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-doc "Start the process for `BoardId`.".
-spec start_board(binary()) -> supervisor:startchild_ret().
start_board(BoardId) ->
    supervisor:start_child(?MODULE, [BoardId]).

-doc false.
-spec init([]) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    SupFlags = #{
        strategy => simple_one_for_one,
        intensity => 5,
        period => 60
    },
    ChildSpec = #{
        id => asobi_leaderboard_server,
        start => {asobi_leaderboard_server, start_link, []},
        restart => transient
    },
    {ok, {SupFlags, [ChildSpec]}}.
