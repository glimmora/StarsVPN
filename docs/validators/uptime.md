# Validator Uptime — Measurement, Thresholds, and Consequences

**Status:** PROPOSED (measurement semantics: upstream-defined) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose

Define how StarsVPN measures L1 validator uptime, which thresholds are candidate parameters, what
low uptime does (and does not) cause, and which monitoring hooks expose it.

## 2. Scope

Validation uptime of StarsVPN L1 validators only. VPN provider node uptime/availability (health
checks, circuit eligibility) is a separate control-plane concept
([../nodes/operations.md](../nodes/operations.md)); the two must never be conflated in dashboards or
records ([overview.md](overview.md) §4.2).

## 3. Background & research

Under the ACP-99 architecture, a validator's uptime is **validation uptime**: the fraction of its
validation period during which the node was present and correctly participating, measured by the
platform (P-Chain side of the L1 registration) per official Avalanche mechanics, with the L1-side
manager exposing the associated semantics. [ADR-0005](../adr/0005-native-staking-manager.md)
records the candidate rule: **use upstream semantics verbatim**, and verify at pin time whether
upstream uptime accounting meets StarsVPN's honesty bar for any validator-side consequence.
[SPEC-CANON.md](../../SPEC-CANON.md) §7 additionally forbids raw uptime alone from triggering
penalties anywhere in the system.

## 4. Design

### 4.1 How uptime is measured

- **Source of truth:** the platform's validation-uptime measurement for the L1 validator
  registration (P-Chain/L1 per official mechanics), as exposed by the pinned upstream release.
- **What StarsVPN adds:** nothing to the measurement itself. StarsVPN-side tooling reads upstream
  values and displays/alerts on them ([monitoring.md](monitoring.md)); it never computes a private
  uptime score that competes with the official one.
- **Windows:** the upstream validation-period semantics define the measurement window; StarsVPN's
  dashboards additionally show rolling windows (candidate lengths, defined with the monitoring
  stack) for operational visibility only.

### 4.2 Minimum uptime thresholds — candidate parameters

Any minimum-uptime threshold for StarsVPN-side consequences is a **candidate parameter**: no value
is fixed for v0.1.0. Thresholds are to be set only after (a) upstream uptime semantics are verified
at the pinned release and (b) tokenomics simulation and governance decide the reward and admission
policy ([ADR-0005](../adr/0005-native-staking-manager.md)). Primary Network numbers must not be
imported without explicit verification — L1 validators are not Primary Network validators
([overview.md](overview.md) §4.3).

### 4.3 Consequences of low uptime

| Consequence | Mechanism | Status |
|---|---|---|
| Reward reduction | the rewards distributor accrues less to low-uptime validators — rewards are discretionary, this is not a stake penalty ([rewards.md](rewards.md) §4.2) | candidate mechanics, PROPOSED |
| Churn / removal | persistently low-uptime validators are flagged by monitoring and removed by their operator (or the admission policy path) through the standard two-phase removal ([lifecycle.md](lifecycle.md)) | PROPOSED |
| Stake slashing on uptime alone | **never** — penalties require objective evidence plus an appeal process; raw uptime alone is insufficient ([SPEC-CANON.md](../../SPEC-CANON.md) §7) | binding rule |

The distinction matters: reducing *future discretionary rewards* based on measured performance is
honest; seizing *staked STV* on the same basis is not, and any upstream manager whose slashing
semantics exceed this honesty bar must be surfaced to ADR-0005 re-evaluation before pinning.

### 4.4 Monitoring hooks

- Uptime values are exported into the monitoring pipeline with the node-health and consensus
  metrics ([monitoring.md](monitoring.md) §4.2): rolling uptime, current-window uptime, and the
  delta against the candidate threshold.
- Alerts fire on sustained low uptime (candidate severity/policy defined with the monitoring stack)
  and on upstream-report anomalies (for example, a healthy node reporting low uptime — which
  indicates a networking or connectivity fault, feeding
  [../operations/troubleshooting.md](../operations/troubleshooting.md)).
- Uptime events are recorded for the reward-accrual reconciliation checks
  ([../testing/validator-testing.md](../testing/validator-testing.md)).

## 5. Dependencies

Pinned icm-contracts/AvalancheGo releases (uptime semantics), the rewards distributor design
([rewards.md](rewards.md)), and the monitoring stack ([monitoring.md](monitoring.md)).

## 6. Security assumptions

- Upstream uptime measurement is correct and manipulation-resistant to the standard of the official
  Avalanche mechanics; StarsVPN adds no weaker side-channel as an input to consequences.

## 7. Limitations

- Upstream semantics are unverified at any pin; this document cannot yet state exact window or
  reporting rules.
- Uptime rewards honest operators for reliability but does not prove honesty: an up validator can
  still be malicious; validator-set security relies on stake and churn policy, not uptime alone
  ([../security/validator-security.md](../security/validator-security.md)).

## 8. Test requirements

Uptime-value plausibility tests against a P-Chain simulator (down node reports low uptime; healthy
node reports full uptime); reward-accrual reduction follows measured uptime exactly; no code path
slashes stake on uptime alone; monitoring alert firing on low-uptime and on report anomalies
([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** with an `UPSTREAM DEPENDENCY` element (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)) — measurement semantics belong to the official Avalanche
mechanics and the pinned upstream release, not yet verified; thresholds are candidate parameters
pending simulation and governance; no uptime-based system is running anywhere.

## 10. Related documents

- [overview.md](overview.md) · [lifecycle.md](lifecycle.md) · [rewards.md](rewards.md) ·
  [monitoring.md](monitoring.md)
- [../operations/monitoring.md](../operations/monitoring.md) ·
  [../security/validator-security.md](../security/validator-security.md)
- [ADR-0005](../adr/0005-native-staking-manager.md)

## 11. References

- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- AvalancheGo — https://github.com/ava-labs/avalanchego
