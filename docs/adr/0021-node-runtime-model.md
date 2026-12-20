# ADR-0021: Node Runtime Model — std Thread-per-Role with a Single-Owner Circuit Table

**Status:** PROPOSED
**Date:** 2026-12-20
**Supersedes:** none

## Problem

`stars-node` must run four activities in one process: a UDP data-plane listener that peels one onion
layer per packet and forwards it, a control-plane listener performing hybrid X25519 + ML-KEM-768
handshakes and setup-time authorization, a loopback metrics endpoint, and a signed heartbeat loop to
the directory. `node/crates/stars-node/src/main.rs` defers the concurrency model and signal handling
to this decision; milestone M3 (Phases 8–11) now needs it. Per-packet processing is CPU-bound and
latency-sensitive and must never wait on slow work. Handshakes are rare per circuit but crypto-heavy:
ML-KEM-768 decapsulation and an ML-DSA-65 signature per hop, plus network-I/O authorization reads.
Metrics and heartbeats are slow-cadence I/O. The forces: throughput versus simplicity, auditable
crypto paths, and no hot-path allocation. Deferral makes key erasure and receipt ordering
non-deterministic. Scope: the node binary's threading, ownership, backpressure, and shutdown model
only; client runtimes (ADR-0020) and wire formats (ADR-0011, ADR-0012) are out of scope.

## Requirements

Mandatory constraints:

- std-only runtime: no async runtime or new dependency enters `stars-node` without the
  `SPEC-CANON.md` §5/§10 review and, for a runtime, a superseding ADR.
- Deterministic key ownership: every `HopKeys` record (`node/crates/stars-node/src/circuit.rs`,
  deliberately not `Clone`) has exactly one owning thread; `Circuit::teardown` runs after the
  circuit's last packet and before its receipts leave that thread.
- Exactly-once receipts: one `TeardownReport` per circuit reaches the settlement-side sink once, in
  teardown order (`docs/architecture/data-plane.md` §4.1).
- No per-packet blockchain RPC and no L1 RPC on the forwarding thread (ADR-0019).
- Graceful shutdown on SIGTERM/SIGINT: drain, final receipts, key erasure, closed listeners, exit
  zero (`docs/nodes/recovery.md` §4.3).
- No packet, endpoint, or destination logging (`config.rs` refuses such configurations).

Preferences: no heap allocation per forwarded packet; crypto paths readable as straight-line code on
one thread; bounded memory under handshake floods; the smallest dependency surface that meets the
throughput requirement — qualitatively, the forwarding thread sustains the relay's advertised capacity
(`docs/nodes/capacity.md`) with per-hop latency dominated by the AEAD and socket syscalls. M3 sets the
numeric threshold.

## Research

- **WireGuard** (https://www.wireguard.com/): after a one-round-trip handshake the data path is
  symmetric AEAD and forwarding; its implementations process handshakes on separate queues from data
  packets, so key establishment never delays established peers.
- **Tor specifications** (https://spec.torproject.org/): circuits are independent per-circuit state,
  delivered in order and torn down explicitly; the reference relay is single-threaded per process and
  operators scale by running one process per core.
- **FIPS 203** (https://csrc.nist.gov/pubs/fips/203/final) and **FIPS 204**
  (https://csrc.nist.gov/pubs/fips/204/final): ML-KEM-768 keys are 1,184 bytes, ciphertexts 1,088,
  and an ML-DSA-65 signature 3,309 (the size `main.rs` asserts); handshake work is bursty and
  public-key-heavy — an argument for separate threads, not a separate runtime.
- std has threads and `mpsc`, but no signal or socket-readiness API.

### References

- WireGuard — https://www.wireguard.com/
- Tor specifications — https://spec.torproject.org/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final

## Alternatives considered

1. **(A) Single std thread with a readiness loop.** One thread polls the socket, the control listener,
   timers, and a shutdown pipe (a readiness crate) and runs every role inline. Pros: ordering and
   ownership are trivially deterministic; lowest erasure and receipt risk. Cons: one core bounds
   everything, and a handshake or L1 read on the loop stalls every packet, so handshakes must leave
   the loop — making it B or D. Dependency cost: a readiness crate.
2. **(B) std thread-per-role with channels.** One thread per role; the data-plane thread solely owns
   the circuit table and all key material; the control thread hands `HopKeys` to it by move over a
   bounded channel and receives `TeardownReport` values back. Pros: no runtime dependencies;
   forwarding is isolated from handshakes, RPC latency, metrics, and heartbeats; erasure stays
   single-owner and receipts stay in loop order. Cons: one core is the forwarding ceiling; the handoff
   must be a move (the `!Clone` type enforces it); std channels need explicit bounds. Risk to erasure
   and receipts: low. Dependency cost: signal handling only.
3. **(C) tokio multi-threaded runtime with a rayon crypto pool.** Async tasks per listener and circuit,
   `Arc<Mutex<_>>` or per-circuit actors, blocking crypto on rayon. Pros: built-in timers, channels,
   and signals; scales across cores. Cons: the largest dependency and review surface; `Send` futures
   push key material behind locks shared by every worker, so which thread holds a key when it is erased
   becomes a scheduling property; a circuit's lifetime spans many `.await` points, so "after the last
   packet" must be reconstructed explicitly. Risk: medium. Dependency cost: high.
4. **(D) std data-plane core plus a bounded handshake pool.** B, with fixed-size worker threads
   executing handshakes and feeding the data-plane thread. Pros: absorbs handshake bursts without
   touching forwarding; the same ownership rule as B. Cons: more threads transiently hold key material;
   pool sizing adds unmeasured parameters. Risk: low to medium. Dependency cost: as B.

## Decision

**Option B: the node runs on std threads, one per role, with the data-plane thread as the single
owner of every circuit and every key record; no async runtime enters `stars-node`.** It meets the
qualitative throughput requirement with the smallest dependency surface of the four and makes erasure
and receipt ordering properties of ownership, not scheduler behavior.

- **Threads (candidate: four plus `main`).** `data-plane` owns the UDP socket(s), the circuit table
  and all key material, and the expiry and rekey timers, and runs a readiness loop (option A's
  mechanism) over the socket, the control channel, the shutdown pipe, and a timer. `control-plane`
  owns the listener: handshakes, ML-DSA-65 signing, setup-time authorization reads, directory
  snapshots, receipt forwarding. `metrics` serves the loopback endpoint from atomics; `heartbeat`
  signs and sends directory heartbeats on a timer.
- **Key handoff by move.** A `CircuitEstablished` message owns the `HopKeys` values; `HopKeys` stays
  `!Clone`; the control thread drops (zeroizing) its handshake key chain right after the send. Key
  material never sits behind a shared lock and never reaches logs.
- **Bounded channels: backpressure to setup, never to forwarding.** The control-to-data and receipt
  channels are bounded (candidate capacities 256 and 64); when the control-to-data channel is full,
  the control thread refuses new setups.
- **Exactly-once receipts without blocking.** `teardown` runs only on the data-plane thread, in loop
  order, so erasure follows the circuit's last packet deterministically. Reports enter an owned FIFO
  bounded by the circuit-table capacity (one report per circuit) and leave via `try_send`; forwarding
  never waits on the settlement side.
- **Shutdown.** SIGTERM or SIGINT writes to a self-pipe in the data-plane poll set; the node drains —
  no new setups, circuits wound down within a grace window (candidate: tens of seconds, shorter than
  the service manager's stop timeout), pending receipts delivered, keys erased, listeners closed,
  exit zero; receipts unsent at expiry are lost, never duplicated. A panic in any role thread fails
  the node closed.

The decision is provisional: no node benchmark exists; the M3 bench harness gates it. A control-thread
bottleneck adopts option D; a forwarding-thread bottleneck shards the data plane by `SO_REUSEPORT`
socket before any async runtime is reconsidered.

**Open questions** (candidate answers in parentheses):

1. Signal registration: `signal-hook` plus a self-pipe, or raw `libc` `sigaction`? (candidate:
   `signal-hook` if it passes the §5/§10 review; the handler body is one `write`.)
2. Does one control thread absorb handshake bursts? (candidate: yes for v1; the bench harness
   decides; option D otherwise.)
3. How can the data plane use more than one core? (candidate: `SO_REUSEPORT` shards, each owning the
   circuits whose setup it accepted; option C only if sharding is insufficient.)
4. Does `stars_crypto::onion` peeling allocate per packet? (candidate: verify with a counting
   allocator; if so, add a buffer-passing API.)

## Security consequences

Key material has one owner at a time by construction: the `!Clone` key record makes a cross-thread
copy a compile error rather than a review item, and erasure is sequenced against packet processing on
the same thread. Residual risks: zeroization is best-effort (registers, swap, and compiler behavior
are outside the node's control); key bytes exist transiently on the control thread and in the
channel buffer before the handoff; a compromised process can read all of its memory regardless of
threading; the signal handler must stay async-signal-safe. The cryptographic assumptions of ADR-0010 and
ADR-0011 are unchanged.

## Privacy consequences

The node learns nothing new about users: packets are forwarded without logging, metrics stay
aggregate-only (`docs/nodes/monitoring.md`), and channel messages never reach logs or panic output.
Multi-hop VPN still does not guarantee anonymity against a global passive adversary.

## Performance consequences

The forwarding thread is never delayed by handshake CPU, L1 reads, metrics scrapes, or heartbeat
signing; the per-circuit runtime cost is two thread handoffs. The ceiling is one core for forwarding
and one for handshakes — unmeasured. No throughput or latency figure is claimed until the M3 bench
harness runs.

## Economic consequences

Provider hardware is sized around one fast core for forwarding plus mostly idle threads, lowering the
floor for small providers; stake tiers ([ADR-0006](0006-provider-staking.md)) are unaffected.
Exactly-once receipts prevent double billing; a crash or expired grace window loses at most the
unsent tail and never creates unpaid debt (`docs/nodes/recovery.md` §4.1).

## Migration requirements

Nothing is deployed. `main.rs` replaces its stdin-watched `AtomicBool` loop with the role threads and
the drain protocol; `mod circuit` loses its dead-code allowance once the data-plane thread constructs
circuits; CI rejects async-runtime crates in `stars-node` unless this ADR is superseded.

### Test requirements

- Unit: a compile-time assertion that `HopKeys` does not implement `Clone`; `teardown` observes
  `keys_erased()` before returning its `TeardownReport`; a second call fails with `AlreadyClosed`
  (`circuit.rs`).
- Handoff: a handshake completes on the control thread, `CircuitEstablished` moves the key record to
  the data-plane thread, the control-side chain is dropped, and the circuit still peels and seals.
- Teardown ordering: under continuous packet flow, each trigger (client close, expiry, budget signal)
  yields rejected packets afterwards, a receipt counting every accepted byte, keys reading zero, and
  exactly one report per circuit in teardown order.
- Backpressure: a handshake burst beyond the control-channel capacity makes the control thread refuse
  setups while forwarding latency stays within the measured band; the receipt FIFO never exceeds the
  circuit-table capacity.
- Shutdown: SIGTERM under load drains, delivers every pending receipt once, erases keys, exits zero;
  `kill -9` leaves a restarted node with no state (`docs/testing/recovery.md`).
- Hot path: a counting `GlobalAlloc` records zero allocations per forwarded packet; the suite runs
  under ThreadSanitizer in CI.
- Bench harness: forwarding rate, p50/p99 per-hop latency, handshake burst rate.

## Rejected alternatives

- (A) Single readiness-loop thread — deferred as the whole model: one core for all roles and handshakes
  stalling the loop.
- (C) tokio plus rayon — rejected for v0.1.0: the largest dependency and review surface, and shared
  locks around key material weaken deterministic erasure; reopened only if the sharded std data plane
  cannot meet the measured requirement.
- (D) Bounded handshake pool — deferred, not rejected: adopted when the bench harness shows the
  control thread is the bottleneck.

## Related ADRs / documents

- [ADR-0010 — VPN transport](0010-vpn-transport.md) · [ADR-0011 — Onion routing](0011-onion-routing.md)
- [ADR-0019 — Blockchain/VPN separation](0019-blockchain-vpn-separation.md) — no RPC on the forwarding
  thread.
- [ADR-0020 — Client architecture](0020-client-architecture.md) — client runtimes, out of scope.
- [`../architecture/data-plane.md`](../architecture/data-plane.md) §4.1 ·
  [`../nodes/recovery.md`](../nodes/recovery.md) §4.1–§4.3 · [`../nodes/capacity.md`](../nodes/capacity.md)
  · [`../ROADMAP.md`](../ROADMAP.md) M3 · [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §0, §5, §10

## Implementation status

PROPOSED — `stars-node` is still the std-only skeleton in `node/crates/stars-node/src/main.rs` (no
listeners, no signal handling, no threads beyond the stdin watcher), the circuit state machine it will
drive is real but unaudited and attached to no listener, and no runtime benchmark exists, so this
decision is provisional pending M3 measurement.
