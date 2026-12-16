# ADR 0024: The datagram gateway is its own repository and Hex package

Date: 2026-12-15

## Status

**Accepted.** Amends where ADR 0012 decision 14 and ADR 0013 decision 3 put
the gateway's source. What the gateway is, what it depends on, and how it is
released and deployed do not change.

## Context

asobi#514 made the gateway its own OTP application, `asobi_dgram_gw`, under
`apps/`, so that it could ship as a release without nova, kura or shigoto.
asobi lists it in its `applications` and takes from it:

- the wire codec both roles share (`asobi_dgram`, `asobi_dgram_link`);
- the role predicate `asobi_dgram_gw_sup:enabled/0`, read in `asobi_app`;
- the environment folding of `asobi_dgram_env:apply/0`, run first in `asobi_app`;
- the `[asobi, dgram, *]` telemetry events, which `asobi_telemetry` appends from
  `asobi_dgram_telemetry:events/0`, including events the engine emits
  (`input_*`, `pose_saturated`, `link_*`).

The gateway never depends on asobi.

That works inside the repository and breaks the asobi Hex package. rebar3_hex
publishes the root application only. The package therefore named an
application it neither contained nor declared as a dependency: asobi 0.103.4,
the first version published after asobi#514, fails at
`application:ensure_all_started(asobi)` with
`{asobi_dgram_gw, {"no such file or directory", "asobi_dgram_gw.app"}}`.

Declaring `{asobi_dgram_gw, "~> X"}` in asobi's `deps` while the application
stays under `apps/` does not help: rebar3 resolves the name to the local
application and rebar3_hex leaves it out of the package's requirements.

## Decision

1. The gateway moves to widgrensit/asobi_dgram_gw, with its history, and is
   published to Hex as `asobi_dgram_gw`.
2. asobi takes it from Hex like any other dependency. `.app.src` is unchanged:
   it still lists `asobi_dgram_gw`, which now resolves.
3. The gateway's own tests move with it, including its dependency allowlist,
   its role gating (asobi#530) and its binding table. Tests that need both
   packages stay in asobi: the role split in `asobi_sup`, that asobi depends on
   the gateway and not the reverse, the link end to end, telemetry, and that
   the env reader's pose manifest is one asobi's reader accepts.
4. The gateway release (`asobi_dgram` in relx), its configuration and its
   container image stay in asobi, built from the dependency.
5. The configuration keys stay in the `asobi` application environment, so one
   configuration still serves both roles.
6. Any change to the byte layout of `asobi_dgram` or `asobi_dgram_link` is a
   breaking (`!`) release of the gateway. asobi's `~> 0.x` requirement admits
   every feat and fix release, and the link carries no protocol version.
7. The engine image and the gateway image run the same `asobi_dgram_gw`
   version.

## Consequences

- Once the first asobi release with this change is on Hex, the asobi package
  installs and starts for anyone depending on it from Hex.
- The codec, the role predicate, the env folding and the dgram telemetry
  events are versioned by the gateway package. A change to any of them is two
  releases: the gateway first, then asobi bumping its requirement.
- Changes to the gateway are reviewed and released in its repository, which
  carries its own CI, release and Hex publishing.
- Engine and gateway images can now carry different gateway versions, for
  example when the engine image is built from a bundle that pins an older
  asobi. A mismatched link shows up only as `link_error` telemetry. Two
  follow-ups would make it fail loudly: a protocol version in the link's auth
  exchange, refused on mismatch, and a check that both images carry the same
  version. (Done in asobi_dgram_gw 1.0; see the amendment below.)
- `asobi_dgram_env` still parses keys only the engine reads (`dgram_gateway`,
  `dgram_endpoint`, `binary_wire`, `dgram_pose`, and the pose carrier check).
  Moving those setters into asobi, beside `asobi_console_env`, would leave the
  gateway parsing only `role`, `dgram` and `dgram_link_secret`. Both can run
  during the move, because a configured key always wins. (Done in
  asobi_dgram_gw 1.0; see the amendment below.)

## Amendment: asobi_dgram_gw 1.0 (2026-12-15)

Both follow-ups above, released together as asobi_dgram_gw 1.0.0 because each
breaks 0.1 on its own.

1. **The link handshake carries a protocol version.** The gateway greets with
   `Version:16, Nonce`; the engine always answers with its own `Version:16` and
   an HMAC over that version and the nonce, then compares the two versions and
   refuses the link if they differ. The gateway checks the tag over the
   version the engine claims before comparing, so only a peer holding the
   secret can make it report a mismatch. Both ends count `link_error` with
   `reason = version_mismatch` and log `dgram_link_version_mismatch` with both
   versions, the gateway at most once a minute. The envelope itself, an
   18-byte greeting and a 34-byte answer each led by the version, never
   changes, which is what lets two versions name each other.
   `asobi_dgram_link:version/0` covers the byte layout of both
   `asobi_dgram_link` and `asobi_dgram`; golden-byte tests in the gateway fail
   on any change to either, and a change is a `!` release that bumps it. This
   replaces decision 6's "the link carries no protocol version". What is
   enforced is the same link version; decision 7's same package version stays
   the recommendation, and the simplest way to meet it is to deploy both
   images from the same asobi release tag.
2. **The engine's env keys are asobi's.** `asobi_dgram_engine_env` folds in
   `dgram_gateway`, `dgram_endpoint`, `binary_wire` and `dgram_pose`, and holds
   the pose carrier check, which `asobi_app` runs in the engine role only.
   `asobi_dgram_env` keeps `role`, `dgram` and `dgram_link_secret`, the keys the
   gateway reads. The variable names and keys are unchanged. The test that the
   env reader's pose manifest is one asobi's reader accepts (decision 3) is now
   within asobi alone.

A 0.1 gateway and a 1.0 engine, or the reverse, do not connect, and 0.1 has no
version to report: a 1.0 engine against a 0.1 gateway times out and logs the
link as unreachable, and a 0.1 engine against a 1.0 gateway shows as
`short_auth`. Upgrade both images together, as decision 7 already requires.
