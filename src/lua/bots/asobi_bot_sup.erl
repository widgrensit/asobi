-module(asobi_bot_sup).
-moduledoc """
Dynamic supervisor for `m:asobi_bot` processes, one per bot in a match. Bots are
temporary: a bot that exits is not restarted.
""".
-behaviour(supervisor).

-export([start_link/0, start_bot/3]).
-export([init/1]).

-doc "Starts the supervisor, registered locally as `asobi_bot_sup`.".
-spec start_link() -> supervisor:startlink_ret().
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-doc "Starts an `m:asobi_bot` under this supervisor. See `asobi_bot:start_link/3`.".
-spec start_bot(pid(), binary(), binary() | undefined) -> supervisor:startchild_ret().
start_bot(MatchPid, BotId, LuaScript) ->
    supervisor:start_child(?MODULE, [MatchPid, BotId, LuaScript]).

-doc false.
-spec init([]) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    SupFlags = #{
        strategy => simple_one_for_one,
        intensity => 10,
        period => 60
    },
    ChildSpec = #{
        id => asobi_bot,
        start => {asobi_bot, start_link, []},
        restart => temporary,
        shutdown => 5000,
        type => worker
    },
    {ok, {SupFlags, [ChildSpec]}}.
