-module(asobi_vote_sup).
-moduledoc "Dynamic supervisor for `asobi_vote_server` processes.".
-behaviour(supervisor).

-export([start_link/0, start_vote/1]).
-export([init/1]).

-doc "Starts the supervisor, registered locally as `asobi_vote_sup`.".
-spec start_link() -> supervisor:startlink_ret().
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-doc """
Starts a temporary `m:asobi_vote_server` under this supervisor with the given
config.
""".
-spec start_vote(map()) -> supervisor:startchild_ret().
start_vote(Config) ->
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
        id => asobi_vote_server,
        start => {asobi_vote_server, start_link, []},
        restart => temporary
    },
    {ok, {SupFlags, [ChildSpec]}}.
