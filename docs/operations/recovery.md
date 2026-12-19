# Recovery Runbook — Operators

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §10 ·
**Key recovery:** [../validators/key-management.md](../validators/key-management.md) §4.6 ·
**Incident policy:** [../security/incident-response.md](../security/incident-response.md)

## 1. Purpose

Define the operator recovery runbook: node crash restore, key recovery paths, circuit failure
handling, escrow refund recovery, corrupt chain-data handling, and the escalation ladder that
ends at governance. Recovery restores **availability and safety** — it never rewrites chain state
or reverses finalized transactions, and no narrative may imply otherwise.

## 2. Scope

Recovery actions for L1 validators and VPN providers, plus the client-side outcomes operators
must understand. Chain-level recovery detail is [../blockchain/recovery.md](../blockchain/recovery.md);
node failure semantics are [../nodes/recovery.md](../nodes/recovery.md); incident severity and
communication are [../security/incident-response.md](../security/incident-response.md).

## 3. Background & research

The VPN data plane is deliberately stateless across restarts: persisting session state would
create a surveillance artifact, so recovery is designed to require nothing persisted
([../nodes/recovery.md](../nodes/recovery.md) §3). The chain is its own source of truth: nodes
re-sync or restore from snapshots ([../blockchain/recovery.md](../blockchain/recovery.md) §4.2).
Escrow is permissionlessly refundable after expiry, so provider non-cooperation cannot strand
funds ([../payments/refunds.md](../payments/refunds.md) §4).

## 4. Design

### 4.1 Node crash restore (VPN provider)

1. Restart the service — the node starts **empty**: no journal replay, no session store; it
   serves new setups immediately ([../nodes/recovery.md](../nodes/recovery.md) §4.1).
2. Clients rebuild circuits on their side; the kill switch blocks traffic meanwhile
   ([../clients/kill-switch.md](../clients/kill-switch.md)).
3. Accounting exposure is bounded to the unsent tail of one receipt interval — never unpaid
   client debt, never an effect on settled batches ([ADR-0017](../adr/0017-escrow-and-settlement.md)).
4. If crashes repeat: treat as an incident ([troubleshooting.md](troubleshooting.md)); corrupt
   config or key store forces fail-closed startup by design.

### 4.2 Key recovery paths

| Loss | Path |
|---|---|
| Validation signing key (validator Active) | owner completes the standard two-phase **removal**, then re-registers a fresh identity ([../validators/key-management.md](../validators/key-management.md) §4.6) — no side-door key swap exists |
| P-Chain owner wallet / L1 owner key | restore from the encrypted offline backup ([backup.md](backup.md) §4.2) |
| Owner key with no backup | only the documented upstream account controls for that wallet type; if none exists, that operator's withdrawal path is blocked — the honest worst case that makes tested backups mandatory |
| VPN identity key store damaged | restore from encrypted backup; if unavailable, rotate identity through the registry (successor key → re-bind → announce → retire) ([../nodes/node-identity.md](../nodes/node-identity.md) §4.3) |
| Fees lapsed while Active | fund the balance, then re-register through the standard two-phase flow; expect an upstream re-registration delay read from the pinned release; file an incident report ([../validators/avax-fees.md](../validators/avax-fees.md) §4.6) |

### 4.3 Circuit failure recovery

Circuit-level failures are **normal operation, not incidents**: the unit of recovery is the
circuit, rebuilt client-side in seconds; the node tears down hop state locally
([../nodes/recovery.md](../nodes/recovery.md) §4.2). Operator response begins only at the node
level (§4.1 above).

### 4.4 Escrow refund recovery (client funds)

| Path | When |
|---|---|
| A — remainder | after the session's claims settle and the dispute window closes, `refund = locked − Σ settled − Σ held`; wallet-executed, no provider cooperation needed |
| B — timeout | no claims ever submitted → the client reclaims the full amount after the lock timeout |
| C — failed circuit | never started → Path B; died mid-session → providers claim measured partial usage, remainder refunds per Path A |

Refunds are pull-based and permissionless after expiry
([../payments/refunds.md](../payments/refunds.md) §4.1–4.3). The emergency pause can stop new
locks and claims but never blocks a timed-out refund. A shorted refund is disputed within the
window with local voucher evidence ([../payments/disputes.md](../payments/disputes.md)).

### 4.5 Corrupt chain-data handling

- **Local corruption:** discard the corrupted database entirely; restore from the latest
  snapshot or re-sync from peers; never hand-edit chain state
  ([../blockchain/recovery.md](../blockchain/recovery.md) §4.2).
- **Single node lost:** snapshot restore + peer catch-up, or fresh re-sync — both safe under the
  chain's finality.
- **Widespread loss:** rebuild from surviving snapshots; if no validator quorum survives, this is
  a **liveness incident** (re-registration and incident process), not a data-recovery action.

### 4.6 Escalation ladder

```mermaid
flowchart LR
    A["Node-local fault<br/>operator runbook"] --> B["Liveness incident<br/>on-call + incident runbook"]
    B --> C["Key compromise<br/>containment + incident response"]
    C --> D["Contract incident<br/>security team, scoped emergency pause"]
    D --> E["Governance<br/>multisig + timelock"]
```

1. **Node-local:** operator fixes using this runbook and [troubleshooting.md](troubleshooting.md).
2. **Liveness:** on-call engages; incident severity assigned
   ([../security/incident-response.md](../security/incident-response.md) §4.1).
3. **Key compromise:** contain (registry suspension for providers; lifecycle removal for
   validators; wallets under timelock control); never reconnect a suspect host to production.
4. **State intervention needed** (pause, freeze, parameter change): governance escalation —
   multisig authorization plus timelock; the emergency pause halts new quotes, locks and
   settlements only, auto-lapses, and can never move funds
   ([../security/incident-response.md](../security/incident-response.md) §4.4).

## 5. Dependencies

Encrypted key backups and their drills; snapshots; the two-phase lifecycle; the refund and
dispute contracts; the governance timelock; on-call rotation.

## 6. Security assumptions

Suspicious hosts are never reconnected to production; teardown erasure is complete; Warp-gated
lifecycle means a compromised validation key alone cannot move stake.

## 7. Limitations

No drill infrastructure exists; grace windows, checkpoint cadences, and lock timeouts are
candidates; recovery speed for validators is bounded by P-Chain coordination latency.

## 8. Test requirements

Kill -9 under load → restart → clean state and client rebuild; removal + re-registration rotation
drill; backup restore drill; corrupt-database discard/restore drill; refund-path tests
(A/B/C) and pause-refund interaction; suspension containment end-to-end
([../testing/recovery.md](../testing/recovery.md), [../testing/validator-testing.md](../testing/validator-testing.md),
[../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — recovery is design; no
StarsVPN node, validator, or escrow exists to have ever been recovered.

## 10. Related documents

- [backup.md](backup.md) · [monitoring.md](monitoring.md) · [troubleshooting.md](troubleshooting.md) ·
  [validator-installation.md](validator-installation.md) · [provider-installation.md](provider-installation.md) ·
  [upgrades.md](upgrades.md)
- [../blockchain/recovery.md](../blockchain/recovery.md) ·
  [../nodes/recovery.md](../nodes/recovery.md) ·
  [../validators/key-management.md](../validators/key-management.md) ·
  [../validators/avax-fees.md](../validators/avax-fees.md)
- [../payments/refunds.md](../payments/refunds.md) · [../payments/disputes.md](../payments/disputes.md) ·
  [../clients/kill-switch.md](../clients/kill-switch.md)
- [../security/incident-response.md](../security/incident-response.md) ·
  [../tokenomics/governance.md](../tokenomics/governance.md) ·
  [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 11. References

- AvalancheGo — https://github.com/ava-labs/avalanchego
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Tor specifications (circuit teardown semantics) — https://spec.torproject.org/
- WireGuard (stateless restart precedent) — https://www.wireguard.com/
- Sphinx packet format (onion failure context) — https://arxiv.org/abs/2312.08028
