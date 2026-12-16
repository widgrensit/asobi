# ADR 0023: asobi adds the extensions' workers to shigoto's `workers`

Date: 2026-12-07

## Status

**Accepted.** Ships with the move to shigoto 2.0 (and with it minato 2.0,
kura_postgres 2.1 and kura 2.33).

Recorded because asobi now writes another library's setting at boot, and
because it changes what an extension's `shigoto_worker` module means: it runs
because it is installed.

## Context

shigoto 2.0 runs a job only when its worker module is listed in
`{shigoto, [{workers, List}]}`. Before, any loaded module exporting
`perform/1` could be named by a job row and run. The list is checked when the
shigoto application starts: unset is refused, and so is `[]` while a queue is
configured. At run time it is read again for every job, and a job whose worker
is not listed is put back, then after about twenty tries charged attempts until
it is discarded.

asobi has one core worker, `asobi_broadcast_worker`. Extensions are OTP
applications that asobi finds at boot among the loaded applications
(`asobi_extensions:resolve/0`), and an extension may ship `shigoto_worker`
modules: `asobi_quests` does.

shigoto is in asobi's `applications`, so it starts, and checks its list,
before any asobi code runs. The extension set is not known at that point.

## Decision

1. Every shipped configuration lists the core worker:
   `{workers, [asobi_broadcast_worker]}`. shigoto refuses to start without a
   list, so this cannot be derived.
2. First thing when the engine role starts, `asobi_shigoto_env:apply/0`
   resolves the extensions and adds the workers of core and of every installed
   extension to the configured list. It never removes what the host listed.
3. A worker is a module declaring `-behaviour(shigoto_worker)`
   (`asobi_extension_reserved:workers/1`). Not one exporting `perform/1`,
   which is what the list exists to stop trusting, and not one exporting
   `queue/0`, which is optional.
4. A worker's queue that is configured as neither a queue nor a fanout queue
   is logged as `shigoto_queue_not_configured`. Queues are started when
   shigoto starts, so asobi cannot add them; a node of a split deployment may
   leave a queue to the others, so this is a warning and not a refusal.

The installed extensions are the trust boundary already: asobi starts their
supervisors and serves their routes and RPC. Running their workers adds
nothing an installed extension could not already do.

## Alternatives

- **Only static configuration.** Every host repeats a list asobi can derive,
  and an extension worker that is forgotten has its jobs put back and then
  discarded with no error at boot.
- **asobi starts shigoto itself**, after setting the list. It works against
  OTP's start order, changes what a release contains and when shigoto's
  migration runs, and stops working when a host lists shigoto in its own
  `applications`.

## Consequences

- A node starting on shigoto 2.0 without `workers` in its configuration does
  not boot: `{shigoto_config, {invalid, workers, undefined}}`. asobi_engine and
  asobi_bundle carry their own configuration and must add it in the same
  release.
- An extension's job claimed between shigoto starting and `apply/0` is put
  back as an unknown worker, and shigoto then refuses that worker name for 30
  seconds, so its jobs can wait that long after boot. Each logs
  `shigoto_job_unknown_worker`; with `unrunnable_snooze_limit` at 0 it uses an
  attempt. A fanout job claimed in that window is not put back and is lost on
  that node. Closing the window needs shigoto to accept workers at run time
  and forget its negative cache, which it does not offer.
- The `broadcast` fanout queue is in every shipped configuration. A
  configuration without it, as asobi_engine has had, never runs
  `asobi_broadcast_worker`, and `asobi_presence:revoke_session/2` does not
  disconnect sessions; it is now logged at boot.
