# Failure Recovery — Teardown, Rebuild, Timeouts, Kill Switch, Reputation

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §9

## 1. Purpose

Specify how the routing subsystem behaves when things break mid-session: node-failure detection,
circuit teardown and rebuild, route fallback policy, timeout policy, kill-switch interplay
(fail closed), client reconnect semantics, and provider reputation signaling on failure.

## 2. Scope

Runtime failure semantics of circuits. The failure-class table is defined in
[../architecture/data-plane.md](../architecture/data-plane.md) §4.5; this file expands the routing
behavior. Node operations detail: [../nodes/operations.md](../nodes/operations.md).

## 3. Background & research

Low-latency onion circuits have no per-hop retransmission: reliability comes from the client's
inner transport, so a dead relay must be detected and routed around **quickly and safely**, with
the mandatory client kill switch (SPEC-CANON §9) guaranteeing that nothing leaks while the client
is between circuits. Tor's circuit-failure handling is the deployed precedent; WireGuard shows
long-lived tunnels with keepalive-style liveness detection.

## 4. Design

### 4.1 Failure classes and responses (aligned with data-plane §4.5)

| Failure | Behavior |
|---|---|
| Relay dies / stops responding | teardown + rebuild on a fresh route; kill switch blocks meanwhile |
| Excess packet loss | no onion retransmission; inner transport copes; persistent loss lowers health score |
| Authentication/replay failure | drop packet; persistent violations counted as protocol violations |
| Exit cannot reach destination | standard internet error surfaces through the tunnel |
| Client crash | nodes tear down on circuit-expiry timeout; kill switch prevents leaks on restart |
| Escrow budget exhausted | settlement signals stop; graceful teardown; refunds settle later |

### 4.2 Node failure mid-session

Detection: adjacent-hop transport timeouts on liveness/forwarding (candidate constants; since the
onion layer does not retransmit, detection rides on transport keepalives and idle expiry). On
detection, the affected circuit tears down — **per-hop keys and session state are erased at every
relay**; usage counters emit signed receipts exactly once per circuit to the settlement plane. The
client then builds a **fresh circuit** (new route, new circuit nonce, new keys); there is no
partial reuse of a failed circuit.

### 4.3 Route fallback policy

- Re-selection runs the same policies and diversity guards as any fresh selection
  ([route-selection.md](route-selection.md)), **excluding the failed node** from the eligible pool
  via a client-local cooldown list (candidate duration, with backoff on repeated failures).
- **Pinned/fixed/exact-IP policies never substitute silently**: if the failed node was the user's
  pinned exit, the client surfaces the failure and waits for a user decision (or retries the same
  node after cooldown — candidate UX policy), because silent replacement would violate the user's
  explicit selection ([exit-selection.md](exit-selection.md) §4.3).
- Rotating-exit sessions simply advance rotation on rebuild.

### 4.4 Timeout policy

Candidate constants (transport idle timeout, adjacent-hop liveness timeout, circuit expiry) are
frozen with the client protocol after benchmarks — **no numbers are claimed here**. Timeouts must
be short enough that a dead hop is detected within interactive tolerances and long enough that
normal jitter never tears down healthy circuits: a measured trade-off, not an assumed one.

### 4.5 Kill-switch interplay — fail closed

From failure detection until a new circuit reaches **Active**, the client blocks all device egress:
**fail closed**. No traffic leaves outside a live circuit — no DNS fallback, no IPv4/IPv6 leak
(mandatory kill switch, SPEC-CANON §9). Reconnection follows the same rule; a restart after a crash
begins with the kill switch engaged until the first circuit is up.

### 4.6 Client reconnect semantics

- A rebuilt circuit is a **new circuit**: new nonce, new keys, possibly a changed route.
  Applications experience a tunnel interruption (connection resets), surfaced honestly by the
  client UI rather than hidden.
- Session-pinned exits are re-selected where the policy allows and the exit is still eligible;
  exact-IP sessions fail closed if the IP is gone ([exit-selection.md](exit-selection.md) §4.3).
- Partial-session usage settles through the normal signed-receipt flow; escrow refunds for unused
  budget follow the settlement plane's rules
  ([../architecture/settlement-plane.md](../architecture/settlement-plane.md)).

### 4.7 Provider reputation signaling on failure

- Failures feed **node health scores** (drops, teardowns, timeout contributions) used by selection
  weighting ([route-selection.md](route-selection.md) §4.5).
- **Penalties require objective evidence plus an appeal process — never allegations, and never raw
  downtime alone** (SPEC-CANON §7): a provider can be down for honest reasons. Health scoring
  steers traffic away immediately; slashing-grade consequences wait for evidence.
- Protocol violations (persistent authentication failures, replay injection) are counted as a
  distinct, stronger signal than benign unavailability.

```mermaid
flowchart LR
    A["Circuit active"] -->|"relay timeout or teardown trigger"| B["Failure detected"]
    B --> C["Teardown: keys erased, receipts emitted once"]
    C --> D["Kill switch blocks all egress - fail closed"]
    D --> E["Rebuild: fresh route, failed node on cooldown"]
    E -->|"setup handshakes succeed"| A
```

## 5. Dependencies

Client kill switch (mandatory on all platforms — SPEC-CANON §9); control-plane health checks;
settlement receipts; off-chain health scoring with evidence-gated penalties
([ADR-0006](../adr/0006-provider-staking.md)).

## 6. Security assumptions

Teardown actually erases keys (verified by test); the kill switch cannot be bypassed by
applications on each supported platform; receipts are signed by the emitting node's identity.

## 7. Limitations

All timeout constants are candidates; detection latency is bounded by keepalive cadence (a slow
failure is detected slowly — an honest consequence); fail-closed deliberately sacrifices
availability for leak-safety during rebuild. These semantics protect leak-safety, not anonymity:
**multi-hop VPN does not guarantee anonymity against a global passive adversary**
([SPEC-CANON.md §6](../../SPEC-CANON.md)).

## 8. Test requirements

Teardown on each failure class; key-erasure verification; kill-switch blocking during rebuild on
all platforms; cooldown-list behavior; pinned-exit fail-closed (no silent substitution); receipt
settlement of partial sessions; repeated-failure backoff; crash-recovery leak tests.

## 9. Implementation status

**PROPOSED** — failure semantics designed and consistent with the data-plane failure table; no
implementation exists; all constants are candidates pending benchmarks.

## 10. Related documents

- [overview.md](overview.md) · [route-selection.md](route-selection.md) ·
  [exit-selection.md](exit-selection.md)
- [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [ADR-0011](../adr/0011-onion-routing.md) ·
  [ADR-0019](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
