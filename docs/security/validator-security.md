# Validator Operational Security — Key Isolation, Fee Runway, Detection, Incident Paths

**Status:** PROPOSED (no validator fleet exists) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §4, §10 · **Spec:** [../SPEC.md](../SPEC.md) §38

## 1. Purpose

Define the operational security of StarsVPN L1 validators: which keys exist and how they are
isolated from application keys, how the continuous AVAX fee runway is defended against sabotage,
how misbehavior is detected through monitoring, what the slashable-offense scope actually is under
the chosen upstream manager, and how operators respond to incidents.

## 2. Scope

The validator operator's security posture. Chain-level risks (censorship, collusion, Warp) are
[blockchain-security.md](blockchain-security.md); the lifecycle design is
[../validators/lifecycle.md](../validators/lifecycle.md); key inventory details are
[../validators/key-management.md](../validators/key-management.md).

## 3. Background & research

Under ACP-99, a validator has a consensus identity (node ID/BLS key registered on the P-Chain),
a P-Chain owner wallet that signs lifecycle transactions and holds the AVAX fee balance, and an
L1 owner address for stake and rewards ([ADR-0004](../adr/0004-validator-management.md)).
VPN provider identity (ML-DSA-65) is a **separate key population**
([../nodes/node-identity.md](../nodes/node-identity.md)) — combined operators must isolate
processes, keys, permissions, interfaces, and records, with no automatic cross-privileges
([SPEC-CANON.md](../../SPEC-CANON.md) §4).

## 4. Design

### 4.1 Key isolation — validation keys vs application keys

| Key class | Compromise consequence | Storage rule |
|---|---|---|
| Validation signing key (node ID/BLS) | Attacker impersonates the node to consensus; **cannot move stake or fees** | Validator host only; encrypted disk; restricted staking directory; never in app processes, RPC, or repos |
| P-Chain owner wallet | Attacker removes the validator, drains the AVAX fee balance, redirects lifecycle calls | Hardware wallet/HSM where possible — strongest storage in the fleet |
| L1 owner address | Attacker withdraws stake/rewards, performs lifecycle calls | Operator-controlled, hardware-backed where possible |
| VPN node identity (ML-DSA-65) | Relay impersonation — a **provider** compromise, never a validation compromise | VPN node host; never shared with validator infrastructure |

Isolation is testable: validator keys must be unreadable by marketplace/RPC/VPN-node processes and
vice versa ([../validators/key-management.md](../validators/key-management.md) §8). Rotation has
**no side doors**: a new validation identity means remove + re-register through the two-phase
lifecycle ([ADR-0004](../adr/0004-validator-management.md)).

### 4.2 AVAX fee runway sabotage

The continuous P-Chain fee model means a validator dies of fee exhaustion, not of stake loss.
Sabotage paths: owner-wallet compromise draining the fee balance; operational neglect (the honest
failure); coordinated multi-validator drains to stall the chain. Defenses
([../validators/avax-fees.md](../validators/avax-fees.md)): runway recomputed from **runtime reads**
(never cached rates or hardcoded amounts), candidate alert thresholds (≤90/30/7 days →
warning/critical/emergency), top-up procedure, and safe removal while fees are still covered —
lapse handling is strictly worse (validation pauses; recovery needs re-registration).
Residual: a determined drain-and-lapse griefing campaign against small operators remains possible;
upstream lapse mechanics are unverified at pin time.

### 4.3 Monitoring-based detection

Validators cannot rely on adversaries announcing themselves; detection is monitoring discipline
([../validators/monitoring.md](../validators/monitoring.md)): uptime and liveness telemetry,
lifecycle-event surveillance (unexpected registrations/removals/weight changes), runway and
fee-rate trends, peer/anomaly indicators, and — settlement-side — inclusion-delay and censorship
watching. Detection feeds the incident paths below and the evidence standard of §4.4: raw uptime
numbers alone never trigger penalties ([SPEC-CANON.md](../../SPEC-CANON.md) §7).

### 4.4 Slashable-offense scope under the chosen upstream manager — honest statement

StarsVPN uses the official icm-contracts staking manager **unmodified**
([ADR-0005](../adr/0005-native-staking-manager.md): `NativeTokenStakingManager` preferred
candidate). Therefore:

- **The slashable-offense catalog is upstream-owned.** What counts as a punishable offense, how
  weight/uptime accounting drives consequences, and what appeal mechanisms exist are properties of
  the **pinned icm-contracts release** and must be documented verbatim at pin time. StarsVPN adds
  no home-rolled validator slashing.
- **Provider penalties are a different system.** VPN-provider stake (ADR-0006) is governed by
  evidence-based disputes — objective evidence plus appeal — and is never triggered by allegations
  or raw uptime alone. The two ledgers never commingle.
- **Open question (candidate handling):** until the pinned release is verified, the validator-side
  consequence scope is listed as "upstream semantics, documented at pin time"; inventing offenses
  now would violate the no-invented-interfaces rule ([ADR-0005](../adr/0005-native-staking-manager.md)).

### 4.5 Incident paths

| Incident | Immediate action | Recovery |
|---|---|---|
| Validation-key compromise suspected | Treat host as hostile; initiate two-phase removal | Re-register with a fresh identity; incident report ([incident-response.md](incident-response.md)) |
| Owner wallet compromise | Emergency controls on the wallet type (hardware wallet procedures); treat fee balance and stake as at risk | Restore from encrypted backup after rotation; review every lifecycle call made during exposure |
| Fee runway emergency (≤7 days candidate) | Top up **or** initiate safe removal now | Re-registration after lapse is possible but slower; file incident report ([../validators/avax-fees.md](../validators/avax-fees.md) §4.6) |
| Unexpected lifecycle/state change | Freeze operator actions; verify on-chain and against monitoring | Escalate per [incident-response.md](incident-response.md) severity ladder |
| Monitoring detects censorship/liveness anomalies | Cross-check with other operators/governance | Staging drill findings feed [blockchain-security.md](blockchain-security.md) §4.1 mitigations |

## 5. Dependencies

Official AvalancheGo and wallet tooling; hardware wallet/HSM availability; monitoring stack;
two-phase lifecycle; encrypted backup drills ([../operations/backup.md](../operations/backup.md)).

## 6. Security assumptions

Consensus-key compromise is recoverable without fund loss (owner keys hold the money, validation
keys do not); host compromise is assumed possible; backups exist and are tested.

## 7. Limitations

No validator keys have been generated for any StarsVPN network; upstream recovery/rotation mechanics
are policy until verified at pin time; hardware-back availability varies by operator and
compensating controls must be documented per deployment.

## 8. Test requirements

Key-permission isolation tests; rotation drill (remove + re-register) on a P-Chain simulator;
backup-restore drill; runway alert firing at each threshold; lapse drill with recovery; combined-
operator separation tests (validator keys unreachable from VPN-node processes and vice versa)
([../testing/validator-testing.md](../testing/validator-testing.md),
[../testing/blockchain-testing.md](../testing/blockchain-testing.md)).

## 9. Implementation status

**PROPOSED** — binding design rules for a fleet that does not exist; no validator key, monitoring
job, or runway alert has ever been exercised (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)).
Slashable-offense scope: UPSTREAM DEPENDENCY on the pinned icm-contracts release.

## 10. Related documents

- [blockchain-security.md](blockchain-security.md) · [node-security.md](node-security.md) ·
  [incident-response.md](incident-response.md) · [threat-model.md](threat-model.md)
- [../validators/key-management.md](../validators/key-management.md) ·
  [../validators/avax-fees.md](../validators/avax-fees.md) ·
  [../validators/monitoring.md](../validators/monitoring.md) · [../validators/staking.md](../validators/staking.md)
- [../nodes/node-identity.md](../nodes/node-identity.md) ·
  [../operations/backup.md](../operations/backup.md) · [../operations/recovery.md](../operations/recovery.md)
- [../adr/0004-validator-management.md](../adr/0004-validator-management.md) ·
  [../adr/0005-native-staking-manager.md](../adr/0005-native-staking-manager.md)

## 11. References

- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
