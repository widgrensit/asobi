-module(asobi_game_modes).
-moduledoc """
Game-mode configuration, and the registry that maps a mode kind to the module
that provides it.

A mode declaring `module => {lua, "game/match.lua"}` needs a scripting runtime
to run it. That runtime lives outside this library (`asobi_lua`), so the
provider module is registered here at boot rather than named in core - core
depends on no bridge module.
""".

-export([
    register_game_mode/2,
    unregister_game_mode/1,
    mode_config/1,
    resolve_game_module/1,
    world_config/1,
    match_start_config/2,
    global_chat_channels/0
]).

-export_type([game_mode_kind/0]).

-doc """
A kind of Lua-scripted mode, each served by a provider module registered with
`register_game_mode/2`.
""".
-type game_mode_kind() :: lua_world | lua_match | lua_match_shared.

%% persistent_term, not an ETS table owned by a supervised process: the table is
%% written once per provider at application start and read on every mode
%% resolution (each matchmaker add, each match/world spawn). persistent_term
%% reads are lock-free and copy-free, and - decisively - the table cannot be lost
%% by a restart. An owner process that dies takes its registrations with it, and
%% nothing would re-register them: the writer is a *different* application that
%% only registers when it starts, so every lua mode would fail permanently after
%% one unrelated crash. The usual persistent_term caveat (a write triggers a
%% global scan) does not bite here because writes only happen at boot.
-define(PROVIDER(Kind), {?MODULE, provider, Kind}).
-define(IS_KIND(K),
    (K =:= lua_world orelse K =:= lua_match orelse K =:= lua_match_shared)
).

-doc """
Register `Module` as the provider for a game-mode kind.

Call this once, at application start - a `persistent_term` write is not a
hot-path operation. `asobi_lua` registers its bridge modules this way; a release
built without a scripting runtime simply leaves the table empty, and every
`{lua, _}` mode then fails with `{error, lua_runtime_unavailable}` rather than
calling a module that is not in the release.
""".
-spec register_game_mode(game_mode_kind(), module()) -> ok.
register_game_mode(Kind, Module) when ?IS_KIND(Kind), is_atom(Module) ->
    persistent_term:put(?PROVIDER(Kind), Module).

-doc "Drop a registration. Mainly for tests; releases register once and keep it.".
-spec unregister_game_mode(game_mode_kind()) -> ok.
unregister_game_mode(Kind) when ?IS_KIND(Kind) ->
    _ = persistent_term:erase(?PROVIDER(Kind)),
    ok.

-doc """
The config of the named mode from the composed registry in
`asobi_game_config:modes/0`.

A mode given as a bare module becomes `#{module => Mod}`; an unknown mode is
`#{}`.
""".
-spec mode_config(binary()) -> map().
mode_config(Mode) ->
    Modes = asobi_game_config:modes(),
    case Modes of
        #{Mode := Config} when is_map(Config) -> Config;
        #{Mode := Mod} when is_atom(Mod) -> #{module => Mod};
        _ -> #{}
    end.

-doc """
Resolve a mode to the module that runs it, plus the extra game config it needs.

`{error, not_found}` means the mode declares no usable module.
`{error, lua_runtime_unavailable}` means it declares a Lua script but no
runtime registered a provider for that kind - a release built without
`asobi_lua`. That case used to be an unenforced convention that failed later
and obscurely; it is now a named error at the point of resolution.
""".
-spec resolve_game_module(binary()) ->
    {ok, module(), map()} | {error, not_found | lua_runtime_unavailable}.
resolve_game_module(Mode) ->
    case mode_config(Mode) of
        #{type := world, module := {lua, Script}} ->
            lua_provider(lua_world, Script);
        #{module := {lua, Script}, state_strategy := shared} ->
            lua_provider(lua_match_shared, Script);
        #{module := {lua, Script}} ->
            lua_provider(lua_match, Script);
        #{module := Mod} when is_atom(Mod) ->
            {ok, Mod, #{}};
        _ ->
            {error, not_found}
    end.

-spec lua_provider(game_mode_kind(), term()) ->
    {ok, module(), map()} | {error, lua_runtime_unavailable}.
lua_provider(Kind, Script) ->
    case persistent_term:get(?PROVIDER(Kind), undefined) of
        Module when is_atom(Module), Module =/= undefined ->
            {ok, Module, #{lua_script => Script}};
        _ ->
            {error, lua_runtime_unavailable}
    end.

-doc """
A match start config: the keys the caller resolved, plus the optional keys of
the mode that a match takes as they are.

Both places that start a match, the matchmaker and the match lobby, build
their config here. A key wired into one and not the other is read on one
route into a match and silently ignored on the other. A key the caller
resolved always wins over the same key in the mode.
""".
-spec match_start_config(map(), map()) -> map().
match_start_config(ModeConfig, Resolved) ->
    maps:merge(maps:with([waiting_timeout], ModeConfig), Resolved).

-doc """
Build a world server config map from a mode's game_modes config.

`{error, wrong_mode_type}` means the mode exists but is a match mode. Only
`resolve_game_module/1`'s first clause dispatches on `type`, so without this
guard a match mode resolves to `asobi_lua_match` and a world is built around
it - six processes come up and then the first join or tick raises `undef`,
because `asobi_lua_match` exports neither `spawn_position/2` nor `post_tick/2`.
A mode with no `type` is a match, which is the default, so the common way to
hit this is forgetting `game_type = "world"` in a Lua config.
""".
-spec world_config(binary()) ->
    {ok, map()} | {error, not_found | wrong_mode_type | lua_runtime_unavailable}.
world_config(Mode) ->
    ModeConfig = mode_config(Mode),
    case maps:get(type, ModeConfig, match) of
        world -> world_config_1(Mode, ModeConfig);
        _ when map_size(ModeConfig) =:= 0 -> {error, not_found};
        _ -> {error, wrong_mode_type}
    end.

-spec world_config_1(binary(), map()) ->
    {ok, map()} | {error, not_found | lua_runtime_unavailable}.
world_config_1(Mode, ModeConfig) ->
    case resolve_game_module(Mode) of
        {ok, GameMod, ExtraConfig} ->
            Base = #{
                mode => Mode,
                game_module => GameMod,
                game_config => ExtraConfig,
                max_players => maps:get(max_players, ModeConfig, 500),
                grid_size => maps:get(grid_size, ModeConfig, 10),
                zone_size => maps:get(zone_size, ModeConfig, 200),
                tick_rate => maps:get(tick_rate, ModeConfig, 50),
                view_radius => maps:get(view_radius, ModeConfig, 1),
                persistent => maps:get(persistent, ModeConfig, false),
                listed => maps:get(listed, ModeConfig, true),
                quick_play => maps:get(quick_play, ModeConfig, true)
            },
            {ok,
                forward_optional(
                    ModeConfig,
                    [
                        empty_grace_ms,
                        player_ttl_ms,
                        chat,
                        broadcast_interval,
                        %% widgrensit/asobi#543: every one of these is read
                        %% downstream and documented as a game-config global,
                        %% and none of them was forwarded - so a world
                        %% declaring `lazy_zones = true` pre-spawned its whole
                        %% grid anyway, and `cold_tick_divisor` never reached
                        %% the ticker that reads it. They fail silently: the
                        %% world starts and plays, it just ignores what the
                        %% script asked for.
                        lazy_zones,
                        zone_idle_timeout,
                        zone_park_on_idle,
                        max_active_zones,
                        spatial_grid_cell_size,
                        cold_tick_divisor,
                        rehome_margin,
                        border_band
                    ],
                    Base
                )};
        {error, _} = Err ->
            Err
    end.

-doc """
Every game-wide chat channel name declared by any configured game mode.

#299: `global:<Name>` is the one channel scheme that outlives a single world,
so the set of legal names cannot come from the joining client. It is the union
of the `chat => #{global => [...]}` declarations across `game_modes`, which is
what `asobi_chat_acl` authorises against.
""".
-spec global_chat_channels() -> [binary()].
global_chat_channels() ->
    Modes = asobi_game_config:modes(),
    %% lists:usort/1 widens to [term()]; re-narrowed rather than replaced.
    %% See docs/eqwalizer-idioms.md.
    Names = [
        Name
     || Config <- maps:values(Modes),
        is_map(Config),
        Name <- asobi_world_chat:global_channels(maps:get(chat, Config, #{}))
    ],
    [N || N <- lists:usort(Names), is_binary(N)].

-spec forward_optional(map(), [atom()], map()) -> map().
forward_optional(_Src, [], Acc) ->
    Acc;
forward_optional(Src, [Key | Rest], Acc) ->
    case Src of
        #{Key := Val} -> forward_optional(Src, Rest, Acc#{Key => Val});
        _ -> forward_optional(Src, Rest, Acc)
    end.
