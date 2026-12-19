# Node Recovery

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4

## 1. Purpose

Specify how a StarsVPN node behaves around failure: crash recovery (why no session persistence
is required), circuit failure handling, safe shutdown, corrupt-state handling, and the
provider-side incident runbook outline.

## 2. Scope

Node-side failure semantics. Chain-level recovery is
[../blockchain/recovery.md](../blockchain/recovery.md); client-side kill-switch behavior is
[../clients/kill-switch.md](../clients/kill-switch.md) (design corpus); data-plane failure
classes are tabulated in [data-plane.md](../architecture/data-plane.md) §4.5.

## 3. Background & research

The onion data plane is deliberately **stateless across restarts**: per-circuit state (hop keys,
replay windows, counters) exists to serve live circuits and nothing else, and clients rebuild
circuits on failure ([ADR-0011](../adr/0011-onion-routing.md)). This is the opposite of
database-style recovery — persistence would create a surveillance artifact, so recovery is
designed to *require nothing persisted* (master spec §42). WireGuard's crash-and-resume
simplicity and Tor's circuit-teardown semantics are the precedents.

## 4. Design

### 4.1 Crash recovery — no session persistence required

1. **At restart the node holds nothing about old circuits**: memory-resident state died with
   the process; no journal replay, no session store. The node starts empty and serves new
   setups immediately.
2. **Clients rebuild circuits:** existing circuits time out client-side; the kill switch
   blocks traffic meanwhile and the client constructs a fresh route
   ([data-plane.md](../architecture/data-plane.md) §4.5).
3. **Accounting exposure is bounded by design:** usage counters are only claimable against
   client vouchers within escrow ([ADR-0016](../adr/0016-micropayments.md)); a crash loses at
   most the unsent tail of a receipt interval (candidate checkpoint cadence), never creates
   unpaid debt, and never affects already-settled batches
   ([settlement-plane.md](../architecture/settlement-plane.md)).

### 4.2 Circuit failure handling

| Event | Node behavior |
|---|---|
| Adjacent relay unreachable | Tear the circuit down locally; erase hop state |
| Persistent auth/replay violations | Drop, count, and let health scoring observe ([capacity.md](capacity.md)) |
| Client vanishes | Circuit-expiry timeout tears the circuit down |
| Escrow budget exhausted | Graceful teardown; receipts emitted exactly once |

Circuit-level failures are normal operation, not incidents: the unit of recovery is the
*circuit*, rebuilt in seconds; the unit of operator response is the *node* (§4.5).

### 4.3 Safe shutdown

1. Enter **drain**: stop accepting new setups; announce drain to the directory.
2. Let active circuits wind down within a candidate grace window; emit final signed receipts
   for usage not yet checkpointed.
3. Erase session keys and circuit state, close listeners, exit zero.
   `systemctl stop` maps to this sequence ([operations.md](operations.md) §4.1); operators use
   drain before upgrades and planned maintenance.

### 4.4 Corrupt state handling

- **Fail closed:** corrupt config, corrupt identity key store, or a failed self-check prevents
  startup — a node never serves with state it cannot trust. The error is logged (event class,
  not contents) and the alert fires ([monitoring.md](monitoring.md) §4.2).
- **Identity key store damaged:** restore from the encrypted offline backup
   ([operations.md](operations.md) §4.7); if unavailable, rotate identity via the registry
   ([node-identity.md](node-identity.md) §4.3).
- **Local accounting tail damaged:** bounded loss — receipts already delivered govern
   settlement; nothing on-chain depends on the local copy ([ADR-0017](../adr/0017-escrow-and-settlement.md)).

### 4.5 Provider-side incident runbook (outline)

```mermaid
flowchart LR
    D["Detect - monitoring alerts or third-party report"] --> A["Assess - node-only or key compromise?"]
    A --> C["Contain - isolate host; if identity or wallet is suspect, request registry suspension"]
    C --> R["Recover - fresh host, restore or rotate keys, re-announce"]
    R --> P["Post-incident - evidence review, appeal if penalized, rotate credentials"]
```

- **Detect:** monitoring rules from [monitoring.md](monitoring.md) §4.2; abuse reports routed
  per [exit.md](exit.md) §4.4 are operational input, not penalty evidence.
- **Contain:** take the node out of rotation (drain or suspend); for suspected key compromise,
  use the registry's emergency suspension procedure — documented authorization, evidence
  standard preserved ([provider-staking.md](provider-staking.md) §4.4).
- **Communicate honestly:** by design the operator holds no per-user data to disclose or lose —
  incident reports describe node state, not user activity.
- **Recover:** provision fresh, restore config, restore or rotate identity, re-announce, verify
  health, return to service.
- **Post-incident:** rotate credentials, review logs (aggregates only), file or answer dispute
  evidence as applicable.

## 5. Dependencies

Client kill switch and circuit rebuild (the recovery counterpart on the client side); registry
suspension for containment; encrypted key backups for restore; receipt checkpointing cadence
(candidate) bounding crash losses.

## 6. Security assumptions

Teardown erasure is complete (no key material survives in memory or on disk); receipts are
emitted exactly once per circuit, so recovery cannot double-count usage; suspension propagates
within one authorization TTL ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)).

## 7. Limitations

A crash during a receipt checkpoint loses at most one interval of unsettled usage revenue —
honest cost of not persisting session state. The runbook is an outline; operator-specific
incident procedures must fill in infrastructure details. Candidate grace and checkpoint
windows are unresolved until benchmarks.

## 8. Test requirements

Kill -9 under load → restart → clean empty state, clients rebuild, no stale-circuit acceptance;
drain sequencing with receipt emission; corrupt-config startup refusal (fail closed);
suspension containment drill end-to-end; receipt-idempotency across restart
([../testing/recovery.md](../testing/recovery.md), [../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — failure semantics are
design; no node software exists to crash, and no recovery tests have run.

## 10. Related documents

- [overview.md](overview.md) · [operations.md](operations.md) · [monitoring.md](monitoring.md) ·
  [node-identity.md](node-identity.md) · [exit.md](exit.md) §4.4
- [../architecture/data-plane.md](../architecture/data-plane.md) §4.5
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Tor specifications (circuit teardown semantics) — https://spec.torproject.org/
- WireGuard (stateless-restart precedent) — https://www.wireguard.com/
- Sphinx packet format (onion failure context) — https://arxiv.org/abs/2312.08028
- Avalanche L1s (registry suspension context) — https://build.avax.network/docs/avalanche-l1s
