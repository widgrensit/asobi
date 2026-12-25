-module(asobi_lua_validate).
-moduledoc """
Validates a Lua file against the asobi_lua loader without starting the
runtime — load it through `asobi_lua_loader:new/1` so syntax errors,
sandbox violations, and `require/1` traversal attempts surface as a
non-zero exit. Designed for CI use.

## Usage

In a CI step running against the release image:

```bash
docker run --rm -v "$PWD/lua:/g" ghcr.io/widgrensit/asobi sh -c \
  'erts-*/bin/erl -noshell -boot no_dot_erlang -pa lib/*/ebin \
     -eval "asobi_lua_validate:cli([\"/g/match.lua\"])."'
```

A throwaway VM inside the image, not `bin/asobi eval`: `cli/1` ends in
`halt/1`, so running it on a live node would stop the server.

Exits 0 if the script loads clean, 1 with the loader's error reason
on stderr otherwise. Multiple paths can be passed; they are validated
sequentially and the script exits on the first failure.
""".

-export([validate/1, cli/1]).

-doc """
Loads the Lua script at `Path` through the sandboxed loader and returns `ok`, or
the loader's error.
""".
-spec validate(file:filename_all()) -> ok | {error, term()}.
validate(Path) ->
    case asobi_lua_loader:new(Path) of
        {ok, _LuaSt} -> ok;
        {error, _} = Err -> Err
    end.

-doc """
Validates each path in turn, printing `ok` or `fail` per file, and halts the VM:
0 if every script loads, 1 on the first failure, 2 with no paths. Never call it
on a live node.
""".
-spec cli([string() | binary()]) -> no_return().
cli([]) ->
    io:format(standard_error, "usage: asobi_lua_validate:cli([\"file.lua\", ...]).~n", []),
    halt(2);
cli(Paths) when is_list(Paths) ->
    cli_loop(Paths).

cli_loop([]) ->
    halt(0);
cli_loop([Path | Rest]) ->
    case validate(Path) of
        ok ->
            io:format("ok ~ts~n", [to_iolist(Path)]),
            cli_loop(Rest);
        {error, Reason} ->
            io:format(
                standard_error,
                "fail ~ts ~p~n",
                [to_iolist(Path), Reason]
            ),
            halt(1)
    end.

to_iolist(P) when is_binary(P) -> P;
to_iolist(P) when is_list(P) -> P.
