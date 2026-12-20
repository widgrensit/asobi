-module(asobi_mock).

-export([
    new/2,
    expect/3,
    expect/4,
    unload/1,
    reset/1,
    history/1,
    num_calls/3,
    called/3,
    passthrough/1
]).
-export([hide/3]).

-define(TABLE, asobi_mock).

-type pattern() :: '_' | [term()].

-spec new(module(), [atom()]) -> ok.
new(Mod, Opts) ->
    ok = table(),
    true = ets:insert(?TABLE, {{Mod, passthrough}, lists:member(passthrough, Opts)}),
    case code:ensure_loaded(Mod) of
        {module, Mod} ->
            ok = keep_cover(Mod),
            ok = jhn_shadow:hide(Mod, ?MODULE, all),
            original(Mod);
        {error, _} ->
            true = ets:insert(?TABLE, {{Mod, fake}, true}),
            build(Mod, [])
    end.

-spec expect(module(), atom(), fun()) -> ok.
expect(Mod, Name, Fun) when is_function(Fun) ->
    ok = mocked(Mod),
    {arity, Arity} = erlang:fun_info(Fun, arity),
    true = ets:insert(?TABLE, {{Mod, Name, Arity}, {call, Fun}}),
    rebuild(Mod).

-spec expect(module(), atom(), arity(), term()) -> ok.
expect(Mod, Name, Arity, Value) ->
    ok = mocked(Mod),
    true = ets:insert(?TABLE, {{Mod, Name, Arity}, {value, Value}}),
    rebuild(Mod).

-spec unload(module() | [module()]) -> ok.
unload(Mods) when is_list(Mods) ->
    _ = [ok = unload(Mod) || Mod <- Mods],
    ok;
unload(Mod) ->
    ok = restore(Mod),
    true = ets:match_delete(?TABLE, {{Mod, '_'}, '_'}),
    true = ets:match_delete(?TABLE, {{Mod, '_', '_'}, '_'}),
    true = ets:match_delete(?TABLE, {{history, Mod, '_'}, '_'}),
    ok.

-spec reset(module() | [module()]) -> ok.
reset(Mods) when is_list(Mods) ->
    _ = [ok = reset(Mod) || Mod <- Mods],
    ok;
reset(Mod) ->
    true = ets:match_delete(?TABLE, {{history, Mod, '_'}, '_'}),
    ok.

-spec history(module()) -> [dynamic()].
history(Mod) ->
    [Call || {_, Call} <- ets:match_object(?TABLE, {{history, Mod, '_'}, '_'}), is_tuple(Call)].

-spec num_calls(module(), atom(), pattern()) -> non_neg_integer().
num_calls(Mod, Name, Pattern) ->
    length([
        Args
     || Entry <- history(Mod),
        {_, Called, Args} <- [element(2, Entry)],
        Called =:= Name,
        matches(Pattern, Args)
    ]).

-spec called(module(), atom(), pattern()) -> boolean().
called(Mod, Name, Pattern) ->
    num_calls(Mod, Name, Pattern) > 0.

-spec passthrough([term()]) -> term().
passthrough(Args) ->
    case get(asobi_mock_current) of
        {Mod, Name} when is_atom(Mod), is_atom(Name) -> jhn_shadow:passthrough(Mod, Name, Args)
    end.

-spec hide(module(), atom(), [term()]) -> term().
hide(Mod, Name, Args) ->
    Call = {Mod, Name, Args},
    try run(Mod, Name, Args) of
        Result ->
            record(Mod, {self(), Call, Result}),
            Result
    catch
        Class:Reason:Stack ->
            record(Mod, {self(), Call, Class, Reason, Stack}),
            erlang:raise(Class, Reason, Stack)
    end.

run(Mod, Name, Args) ->
    case ets:lookup(?TABLE, {Mod, Name, length(Args)}) of
        [{_, {value, Value}}] ->
            Value;
        [{_, {call, Fun}}] when is_function(Fun) ->
            put(asobi_mock_current, {Mod, Name}),
            apply(Fun, Args);
        [] ->
            case ets:lookup(?TABLE, {Mod, passthrough}) of
                [{_, true}] -> jhn_shadow:passthrough(Mod, Name, Args);
                _ -> erlang:error({not_mocked, Mod, Name, length(Args)})
            end
    end.

record(Mod, Entry) ->
    true = ets:insert(?TABLE, {{history, Mod, erlang:unique_integer([monotonic])}, Entry}).

matches('_', _Value) ->
    true;
matches([P | Ps], [V | Vs]) ->
    matches(P, V) andalso matches(Ps, Vs);
matches(Pattern, Value) when
    is_tuple(Pattern), is_tuple(Value), tuple_size(Pattern) =:= tuple_size(Value)
->
    matches(tuple_to_list(Pattern), tuple_to_list(Value));
matches(Pattern, Value) when
    is_map(Pattern), is_map(Value), map_size(Pattern) =:= map_size(Value)
->
    lists:all(
        fun({Key, P}) -> is_map_key(Key, Value) andalso matches(P, maps:get(Key, Value)) end,
        maps:to_list(Pattern)
    );
matches(Pattern, Value) ->
    Pattern =:= Value.

restore(Mod) ->
    case {flag(Mod, fake), flag(Mod, extended)} of
        {true, _} ->
            ok = jhn_shadow:unload_mod(Mod);
        {false, true} ->
            {Mod, Binary, File} = code:get_object_code(Mod),
            {module, Mod} = code:load_binary(Mod, File, Binary),
            ok = jhn_shadow:unload_mod(hidden(Mod)),
            restore_cover(Mod);
        {false, false} ->
            ok = jhn_shadow:reveal(Mod),
            restore_cover(Mod)
    end.

rebuild(Mod) ->
    case flag(Mod, fake) of
        true -> build(Mod, []);
        false -> extend(Mod)
    end.

extend(Mod) ->
    Missing = [
        Function
     || {Name, Arity} = Function <- expected(Mod),
        not erlang:function_exported(Mod, Name, Arity)
    ],
    case Missing of
        [] ->
            ok;
        [_ | _] ->
            true = ets:insert(?TABLE, {{Mod, extended}, true}),
            Originals = [
                {Name, Arity}
             || {Name, Arity} <- (hidden(Mod)):module_info(exports), Name =/= module_info
            ],
            build(Mod, Originals)
    end.

mocked(Mod) ->
    ok = table(),
    case ets:member(?TABLE, {Mod, passthrough}) of
        true -> ok;
        false -> new(Mod, [passthrough])
    end.

original(Mod) ->
    Hidden = hidden(Mod),
    Binary =
        case ets:lookup(?TABLE, {compiled, Mod}) of
            [{_, Cached}] when is_binary(Cached) ->
                Cached;
            [] ->
                Compiled = compiled(Mod, Hidden),
                true = ets:insert(?TABLE, {{compiled, Mod}, Compiled}),
                Compiled
        end,
    {module, Hidden} = code:load_binary(Hidden, "jhn_shadow hidden module", Binary),
    ok.

compiled(Mod, Hidden) ->
    {Mod, Beam, _File} = code:get_object_code(Mod),
    {ok, {Mod, [{abstract_code, {raw_abstract_v1, Forms}}]}} =
        beam_lib:chunks(Beam, [abstract_code]),
    Renamed = [renamed(Form, Hidden) || Form <- Forms],
    {ok, Hidden, Binary} = compile:forms(Renamed, [binary, return_errors]),
    Binary.

renamed({attribute, Anno, module, _}, Hidden) -> {attribute, Anno, module, Hidden};
renamed(Form, _Hidden) -> Form.

flag(Mod, Key) ->
    ets:lookup(?TABLE, {Mod, Key}) =:= [{{Mod, Key}, true}].

hidden(Mod) ->
    binary_to_atom(<<"hidden_", (atom_to_binary(Mod))/binary>>).

expected(Mod) ->
    [
        {Name, Arity}
     || {{_, Name, Arity}, _} <- ets:match_object(?TABLE, {{Mod, '_', '_'}, '_'}),
        is_atom(Name),
        is_integer(Arity)
    ].

build(Mod, Originals) ->
    Functions = [
        lists:flatten(
            io_lib:format("~p(~ts) -> asobi_mock:hide(~p, ~p, [~ts]).", [
                Name, Args, Mod, Name, Args
            ])
        )
     || {Name, Arity} <- lists:usort(Originals ++ expected(Mod)),
        is_atom(Name),
        is_integer(Arity),
        Args <- [lists:join(", ", [[$A | integer_to_list(N)] || N <- lists:seq(1, Arity)])]
    ],
    ok = jhn_shadow:load_mod(Mod, Functions).

keep_cover(Mod) ->
    case is_pid(whereis(cover_server)) andalso lists:member(Mod, covered()) of
        true ->
            ok = filelib:ensure_dir(cover_file(Mod)),
            ok = cover:export(cover_file(Mod), Mod),
            true = ets:insert(?TABLE, {{Mod, covered}, true}),
            ok;
        false ->
            ok
    end.

restore_cover(Mod) ->
    case ets:lookup(?TABLE, {Mod, covered}) of
        [{_, true}] ->
            {ok, Mod} = cover:compile_beam(Mod),
            ok = cover:import(cover_file(Mod)),
            ok = file:delete(cover_file(Mod));
        [] ->
            ok
    end.

covered() ->
    case cover:modules() of
        Modules when is_list(Modules) -> Modules;
        {error, _} -> []
    end.

cover_file(Mod) ->
    filename:join(filename:basedir(user_cache, "asobi_mock"), atom_to_list(Mod) ++ ".coverdata").

table() ->
    case ets:whereis(?TABLE) of
        undefined ->
            Self = self(),
            _ = spawn(fun() ->
                _ = ets:new(?TABLE, [named_table, public, ordered_set]),
                Self ! ready,
                receive
                    stop -> ok
                end
            end),
            receive
                ready -> ok
            end;
        _ ->
            ok
    end.
