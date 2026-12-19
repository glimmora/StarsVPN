# Tunnel Management — Session Lifecycle, Reconnection, and Rotation Across Platforms

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §6–§7, §9 · **Decision:** [ADR-0020](../adr/0020-client-architecture.md)

## 1. Purpose

Specify the client session/tunnel lifecycle once, for all four platforms: circuit request →
setup handshake → active (rekey) → teardown/rebuild, reconnect policies, profile-driven
behavior (`LOW_LATENCY` / `BALANCED_PRIVACY` / `HIGH_ANONYMITY`), route rotation UX, and error
surfacing. Platform files instantiate this state machine; they do not redefine it.

## 2. Scope

Client session behavior only. Wire mechanics are [client-protocol.md](client-protocol.md);
failure semantics are [../routing/failure-recovery.md](../routing/failure-recovery.md) (aligned
here); leak/kill-switch enforcement is [dns-protection.md](dns-protection.md) /
[kill-switch.md](kill-switch.md); payment stages are
[../architecture/settlement-plane.md](../architecture/settlement-plane.md).

## 3. Background & research

The data plane defines circuit lifecycle (Construct → Active → Teardown) with per-hop keys
established at setup and periodic rekeying
([../architecture/data-plane.md](../architecture/data-plane.md) §4.1); failure recovery defines
fail-closed behavior between circuits
([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.5). What is missing — and
specified here — is the **client-side session state machine** that binds those mechanics to
payment stages, privacy profiles, and honest user-visible behavior, identical on Android,
Windows, Linux, and iOS (one shared protocol implies one shared session policy).

## 4. Design

### 4.1 Session lifecycle

```mermaid
stateDiagram-v2
    IDLE --> SELECTING : user connect / on-demand trigger
    SELECTING --> AUTHORIZING : route chosen, quote fetched
    AUTHORIZING --> ESTABLISHING : wallet authorizes, escrow locked
    AUTHORIZING --> SELECTING : quote expired or refused
    ESTABLISHING --> ACTIVE : all per-hop handshakes and session binding accepted
    ESTABLISHING --> SELECTING : setup failure, node on cooldown
    ACTIVE --> ACTIVE : rekey epoch, heartbeat, rotation event
    ACTIVE --> TEARDOWN : user stop, expiry, budget exhausted, failure
    TEARDOWN --> REBUILD : auto-reconnect policy
    TEARDOWN --> IDLE : user stop or no rebuild
    REBUILD --> SELECTING : fresh circuit, no partial reuse
```

State rules (each maps to [client-protocol.md](client-protocol.md) message exchanges):

1. **SELECTING:** fetch/verify the signed directory snapshot, select a route (default 3-hop;
   2-hop only where policy permits) under diversity and exit-selection policies
   ([../routing/route-selection.md](../routing/route-selection.md),
   [../routing/exit-selection.md](../routing/exit-selection.md)).
2. **AUTHORIZING:** obtain the per-GB/per-minute quote for the selected route; the wallet
   authorizes the STV escrow lock by tier ([wallet-integration.md](wallet-integration.md) §4.4).
3. **ESTABLISHING:** per-hop hybrid X25519 + ML-KEM-768 handshakes, each binding the
   **session authorization (quote hash + escrow id)** into the transcript
   ([client-protocol.md](client-protocol.md) §4.5); kill switch engaged throughout
   ([kill-switch.md](kill-switch.md) §4.2).
4. **ACTIVE:** data-plane transfer; rekey epochs on the v1 schedule (candidate constant);
   heartbeats per the shared cadence; no per-packet RPC anywhere
   ([../architecture/data-plane.md](../architecture/data-plane.md) §4.7).
5. **TEARDOWN/REBUILD:** keys erased, receipts emitted exactly once; a rebuilt circuit is a
   **new** circuit — new nonce, new keys, possibly a changed route; never partial reuse
   ([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.2).

### 4.2 Reconnect policies

- **Automatic rebuild** for relay death, rekey failure, network change, and crash-restart —
  with the failed node on a client-local cooldown list (candidate duration, backoff on
  repeat failures). Kill switch blocks all egress until Active again (fail-closed).
- **User-decision failures:** pinned/fixed/exact-IP exits are **never silently substituted**
  — the client surfaces the failure and waits for the user or retries the same node after
  cooldown ([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.3);
  session-pinned exits re-select where policy allows and the exit is still eligible.
- **Budget exhaustion:** graceful teardown, honest notification; unused escrow refunds later
  ([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.1).
- Reconnects are **surfaced honestly** — application traffic experiences a tunnel
  interruption; the UI never hides a rebuild as seamless continuity
  ([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.6).

### 4.3 Profile-driven behavior

| Profile | Padding | Route/rotation posture | Cost posture |
|---|---|---|---|
| `LOW_LATENCY` | minimal | fastest eligible routes; 2-hop only where policy permits; shortest rebuild timeouts (candidates) | throughput first |
| `BALANCED_PRIVACY` | standard | default 3-hop, standard rotation cadence | default |
| `HIGH_ANONYMITY` | quantized size buckets | default 3-hop; optional Loopix-inspired cover traffic (**off by default**, [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)) | privacy first |

Profiles set padding, timeout candidates, and cover-traffic option; they never weaken the
mandatory baseline (PQ negotiation, leak protection, kill switch). All profile effects are
candidate until benchmarked ([../architecture/data-plane.md](../architecture/data-plane.md) §4.4).
Honesty: no profile implies an anonymity guarantee
([SPEC-CANON.md](../../SPEC-CANON.md) §6).

### 4.4 Route rotation UX

- Rotating-exit sessions advance rotation on rebuild and on schedule; each rotation is a
  user-visible event (exit role/country label changes), never a silent identity change.
- Exit labels are honest: country/city labels follow egress-IP geolocation, which is itself
  imperfect ([../routing/exit-selection.md](../routing/exit-selection.md) §4.2).
- The user can trigger rotation manually (`rotate` in the CLI; equivalent controls in GUIs);
  a rotation is a circuit rebuild with all its semantics (§4.2).

### 4.5 Error surfacing

All session errors surface from the **shared error-code registry**
([client-protocol.md](client-protocol.md) §4.7): identical error for an identical condition on
every platform (release-gated parity per
[ADR-0020](../adr/0020-client-architecture.md)). UI copy requirements: the kill-switch state is
always visible; teardown reasons distinguish user-initiated stop from failure; downgrade
attempts surface `POLICY_FLOOR_REFUSED` (client refused a below-floor offer — silently on the
wire, transparently in the UI log).

## 5. Dependencies

Control-plane discovery and setup handshake; settlement escrow for budgets; client kill-switch
primitives per platform; the shared protocol constants (candidate until interoperability freeze).

## 6. Security assumptions

The kill switch engages before ESTABLISHING and persists through REBUILD (tested per platform);
teardown erases keys (verified); pinned-exit semantics cannot be bypassed by automatic
fallback; heartbeat detection bounds failure discovery latency (slow failures are detected
slowly — accepted honestly).

## 7. Limitations

All timing constants (heartbeats, cooldowns, rekey intervals, rotation cadences) are candidates
pending benchmarks; cover traffic remains optional and off by default; this state machine is
design-only, instantiated by clients that do not exist yet.

## 8. Test requirements

State-machine transition tests per platform (including AUTHORIZING failure and pinned-exit
fail-closed paths); kill-switch-blocked rebuild windows; rekey continuity without circuit
interruption; teardown key-erasure verification; error-code parity across platforms;
crash-restart beginning with the kill switch engaged
([../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** — the shared session state machine is design-canonical for the four clients; no
client implements it yet (milestone M4, [../ROADMAP.md](../ROADMAP.md)).

## 10. Related documents

- [overview.md](overview.md) · [client-protocol.md](client-protocol.md) · [kill-switch.md](kill-switch.md) ·
  [dns-protection.md](dns-protection.md) · [android.md](android.md) · [windows.md](windows.md) ·
  [linux.md](linux.md) · [ios.md](ios.md)
- [../routing/failure-recovery.md](../routing/failure-recovery.md) ·
  [../routing/exit-selection.md](../routing/exit-selection.md) ·
  [../routing/route-selection.md](../routing/route-selection.md)
- [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0013-loopix-high-anonymity-mode.md](../adr/0013-loopix-high-anonymity-mode.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Tor specifications (circuit lifecycle and rotation precedent) — https://spec.torproject.org/
- WireGuard (long-lived tunnel liveness precedent) — https://www.wireguard.com/
- Loopix (profile-inspired cover traffic, optional) — https://arxiv.org/abs/1703.00536
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
