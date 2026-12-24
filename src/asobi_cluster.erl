-module(asobi_cluster).
-moduledoc """
Node discovery for a clustered deployment.

A `gen_server` that periodically resolves its peers, by DNS (`strategy => dns`,
for a Kubernetes headless service) or from a static host list (`strategy =>
epmd`), and connects to any node it is not already connected to. Peer names
reuse the current node's base name. It never disconnects a node. See the
[Clustering](clustering.md) guide.
""".
-behaviour(gen_server).

-export([start_link/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-define(DEFAULT_POLL_INTERVAL, 10000).

-doc """
Starts the discovery server, registered locally as `asobi_cluster`.

Returns `ignore` when the `asobi` application has no `cluster` key, so the node
runs standalone.
""".
-spec start_link() -> gen_server:start_ret() | ignore.
start_link() ->
    case application:get_env(asobi, cluster) of
        {ok, _Config} ->
            gen_server:start_link({local, ?MODULE}, ?MODULE, [], []);
        undefined ->
            ignore
    end.

-doc false.
-spec init([]) -> {ok, map()}.
init([]) ->
    {ok, Config0} = application:get_env(asobi, cluster),
    Config = ensure_map(Config0),
    Interval = maps:get(poll_interval, Config, ?DEFAULT_POLL_INTERVAL),
    self() ! discover,
    {ok, #{config => Config, poll_interval => Interval}}.

-doc false.
-spec handle_call(term(), gen_server:from(), map()) -> {reply, ok, map()}.
handle_call(_Request, _From, State) ->
    {reply, ok, State}.

-doc false.
-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast(_Msg, State) ->
    {noreply, State}.

-doc false.
-spec handle_info(term(), map()) -> {noreply, map()}.
handle_info(discover, #{config := Config, poll_interval := Interval} = State) ->
    Strategy = maps:get(strategy, Config, dns),
    case Strategy of
        dns ->
            Hostname = maps:get(dns_name, Config, ~""),
            discover_dns(Hostname);
        epmd ->
            Hosts = maps:get(hosts, Config, []),
            discover_epmd(Hosts)
    end,
    erlang:send_after(Interval, self(), discover),
    {noreply, State};
handle_info(_Info, State) ->
    {noreply, State}.

%% --- Internal ---

-spec discover_dns(binary()) -> ok.
discover_dns(<<>>) ->
    ok;
discover_dns(Hostname) ->
    case inet:getaddrs(binary_to_list(Hostname), inet) of
        {ok, IPs} ->
            BaseName = node_basename(),
            _ = [connect_ip(BaseName, IP) || IP <- IPs],
            ok;
        {error, _} ->
            ok
    end.

-spec connect_ip(string(), inet:ip_address()) -> ok.
connect_ip(BaseName, IP) ->
    case inet:ntoa(IP) of
        Addr when is_list(Addr) ->
            % elp:ignore W0023 — bounded by k8s pod count
            Node = list_to_atom(BaseName ++ "@" ++ Addr),
            maybe_connect(Node);
        {error, _} ->
            ok
    end.

-spec discover_epmd([atom()]) -> ok.
discover_epmd(Hosts) ->
    BaseName = node_basename(),
    lists:foreach(
        fun(Host) when is_atom(Host) ->
            % elp:ignore W0023 — bounded by config hosts list
            Node = list_to_atom(BaseName ++ "@" ++ atom_to_list(Host)),
            maybe_connect(Node)
        end,
        Hosts
    ).

-spec maybe_connect(node()) -> ok.
maybe_connect(Node) when Node =:= node() ->
    ok;
maybe_connect(Node) ->
    case lists:member(Node, nodes()) of
        true ->
            ok;
        false ->
            case net_adm:ping(Node) of
                pong ->
                    logger:info(#{msg => ~"cluster node connected", node => Node});
                pang ->
                    ok
            end
    end.

-spec node_basename() -> string().
node_basename() ->
    FullName = atom_to_list(node()),
    case string:str(FullName, "@") of
        0 -> FullName;
        Pos -> string:substr(FullName, 1, Pos - 1)
    end.

-spec ensure_map(term()) -> #{term() => term()}.
ensure_map(M) when is_map(M) -> M;
ensure_map(_) -> #{}.
