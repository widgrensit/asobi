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
    ok = keep_cover(Mod),
    ok = jhn_shadow:hide(Mod, ?MODULE, all),
    true = ets:insert(?TABLE, {{Mod, passthrough}, lists:member(passthrough, Opts)}),
    ok.

-spec expect(module(), atom(), fun()) -> ok.
expect(Mod, Name, Fun) when is_function(Fun) ->
    {arity, Arity} = erlang:fun_info(Fun, arity),
    true = ets:insert(?TABLE, {{Mod, Name, Arity}, {call, Fun}}),
    ok.

-spec expect(module(), atom(), arity(), term()) -> ok.
expect(Mod, Name, Arity, Value) ->
    true = ets:insert(?TABLE, {{Mod, Name, Arity}, {value, Value}}),
    ok.

-spec unload(module()) -> ok.
unload(Mod) ->
    ok = jhn_shadow:reveal(Mod),
    ok = restore_cover(Mod),
    true = ets:match_delete(?TABLE, {{Mod, '_'}, '_'}),
    true = ets:match_delete(?TABLE, {{Mod, '_', '_'}, '_'}),
    true = ets:match_delete(?TABLE, {{history, Mod, '_'}, '_'}),
    ok.

-spec reset(module()) -> ok.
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

matches('_', _Args) ->
    true;
matches(Pattern, Args) when length(Pattern) =:= length(Args) ->
    lists:all(fun({P, A}) -> P =:= '_' orelse P =:= A end, lists:zip(Pattern, Args));
matches(_, _) ->
    false.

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
