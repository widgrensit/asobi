-module(asobi_tournament_sup).
-moduledoc """
Supervisor of the `m:asobi_tournament_server` processes. Tournaments are
temporary and never restarted.
""".
-behaviour(supervisor).

-export([start_link/0, start_tournament/1]).
-export([init/1]).

-doc "Start the supervisor, registered locally as `asobi_tournament_sup`.".
-spec start_link() -> supervisor:startlink_ret().
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-doc "Start the process for a tournament row.".
-spec start_tournament(map()) -> supervisor:startchild_ret().
start_tournament(Tournament) ->
    supervisor:start_child(?MODULE, [Tournament]).

-doc false.
-spec init([]) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    SupFlags = #{
        strategy => simple_one_for_one,
        intensity => 5,
        period => 60
    },
    ChildSpec = #{
        id => asobi_tournament_server,
        start => {asobi_tournament_server, start_link, []},
        restart => temporary
    },
    {ok, {SupFlags, [ChildSpec]}}.
