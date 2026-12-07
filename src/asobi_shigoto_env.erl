-module(asobi_shigoto_env).
-moduledoc """
Adds the shigoto workers this node can run to shigoto's `workers` list.

shigoto 2.0 runs a job only when its worker is in `{shigoto, [{workers, List}]}`.
The host's `sys.config` lists core's `asobi_broadcast_worker`, because shigoto
does not start without `workers`, and refuses `[]` while it has queues. An
installed extension's workers are only known once asobi has resolved the
extensions, which is after shigoto has started, so they are added here, first
thing in the engine's start. shigoto reads the list again for every job, so a
worker added now runs.

A job of an extension's worker that shigoto claims before this runs is put back
as an unknown worker, and shigoto remembers that name as unknown for 30 seconds,
so the extension's jobs can wait up to that long after boot. A fanout job
claimed in that window is not put back, and is lost on this node.

The configured list is kept: a host that lists workers of its own keeps them.

Queues cannot be added this way, since shigoto starts its queues when it
starts. A worker whose queue is in neither `queues` nor `fanout_queues` is
logged as `shigoto_queue_not_configured`; its jobs wait until a node that has
the queue claims them. That is a warning and not a refusal, because a node of a
split deployment may leave a queue to the others.
""".

-include_lib("kernel/include/logger.hrl").

-export([apply/0, workers/0]).

-doc "Add the derived workers to shigoto's `workers` and report unconfigured queues.".
-spec apply() -> ok.
apply() ->
    Derived = workers(),
    Configured = shigoto_config:workers(),
    case Derived -- Configured of
        [] ->
            ok;
        Added ->
            ok = application:set_env(shigoto, workers, lists:usort(Configured ++ Added)),
            ?LOG_NOTICE(#{msg => ~"shigoto_workers_extended", workers => Added})
    end,
    Queues =
        [Name || {Name, _Concurrency} <- shigoto_config:queues()] ++
            [Name || {Name, _Concurrency, _Opts} <- shigoto_config:fanout_queues()],
    _ = [
        ?LOG_WARNING(#{msg => ~"shigoto_queue_not_configured", queue => Queue, worker => Worker})
     || Worker <- Derived,
        Queue <- [queue(Worker)],
        not lists:member(Queue, Queues)
    ],
    ok.

-doc """
Every shigoto worker this node can run: core's, and each installed
extension's, as `asobi_extension_reserved:workers/1` finds them.
""".
-spec workers() -> [module()].
workers() ->
    Extensions = [
        Worker
     || #{app := App} <- asobi_extensions:resolve(),
        {ok, [_ | _] = Modules} <- [application:get_key(App, modules)],
        Worker <- asobi_extension_reserved:workers(Modules)
    ],
    ordsets:from_list(asobi_extension_reserved:core_workers() ++ Extensions).

-spec queue(module()) -> binary().
queue(Worker) ->
    {module, Worker} = code:ensure_loaded(Worker),
    case erlang:function_exported(Worker, queue, 0) of
        true -> Worker:queue();
        false -> ~"default"
    end.
