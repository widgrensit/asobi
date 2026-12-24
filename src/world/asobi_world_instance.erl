-module(asobi_world_instance).

-moduledoc """
Supervisor for a single world instance: its zone supervisor, zone manager,
world ticker and world server, under `one_for_all`, so a crash in any of them
restarts the whole world. It also owns the world's border mirror table (see
`m:asobi_zone_border`), which therefore lives exactly as long as the world.
""".

-behaviour(supervisor).

-export([start_link/1]).
-export([init/1]).
-export([get_child/2]).

-doc """
Starts a world instance from a world config. Reads `grid_size`, `zone_size`,
`tick_rate`, `cold_tick_divisor`, `zone_idle_timeout`, `max_active_zones` and
`zone_manager_config` to configure its children, and passes the whole config
to `asobi_world_server:start_link/1`.
""".
-spec start_link(map()) -> supervisor:startlink_ret().
start_link(Config) ->
    supervisor:start_link(?MODULE, Config).

-doc """
The pid of the child with id `ChildId` (such as `asobi_world_ticker`), or
`undefined` if it is not running.
""".
-spec get_child(pid(), atom()) -> pid() | undefined.
get_child(SupPid, ChildId) ->
    Children = supervisor:which_children(SupPid),
    case lists:keyfind(ChildId, 1, Children) of
        {_, Pid, _, _} when is_pid(Pid) -> Pid;
        _ -> undefined
    end.

-doc false.
-spec init(map()) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init(Config) ->
    SupFlags = #{
        strategy => one_for_all,
        intensity => 5,
        period => 60
    },
    GridSize = maps:get(grid_size, Config, 10),
    ZoneSize = maps:get(zone_size, Config, 200),
    %% Owned by this supervisor so it dies exactly when the world does. No asobi
    %% process traps exits, so nothing's terminate/2 runs on a supervisor
    %% shutdown - hanging the mirror's cleanup off one would strand a whole grid
    %% of rows on every world teardown. See asobi_zone_border.
    BorderTab = asobi_zone_border:new(),
    ZoneManagerConfig = #{
        world_id => maps:get(world_id, Config, undefined),
        instance_sup => self(),
        grid_size => GridSize,
        zone_size => ZoneSize,
        zone_config => maps:get(zone_manager_config, Config, #{}),
        idle_timeout => maps:get(zone_idle_timeout, Config, 30_000),
        max_active_zones => maps:get(max_active_zones, Config, 10_000)
    },
    TickerConfig = #{
        tick_rate => maps:get(tick_rate, Config, 50),
        %% Was never threaded through, so a world declaring `cold_tick_divisor`
        %% silently got the ticker's own default (widgrensit/asobi#543).
        cold_tick_divisor => maps:get(cold_tick_divisor, Config, 10),
        world_id => maps:get(world_id, Config, undefined),
        world_pid => self()
    },
    WorldConfig = Config#{
        instance_sup => self(),
        border_tab => BorderTab
    },
    Children = [
        #{
            id => asobi_zone_sup,
            start => {asobi_zone_sup, start_link, []},
            type => supervisor
        },
        #{
            id => asobi_zone_manager,
            start => {asobi_zone_manager, start_link, [ZoneManagerConfig]},
            restart => transient
        },
        #{
            id => asobi_world_ticker,
            start => {asobi_world_ticker, start_link, [TickerConfig]},
            restart => transient
        },
        #{
            id => asobi_world_server,
            start => {asobi_world_server, start_link, [WorldConfig]},
            restart => transient
        }
    ],
    {ok, {SupFlags, Children}}.
