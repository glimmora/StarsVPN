# Validator Monitoring — Health, Consensus, Runway, and Upgrade Readiness

**Status:** PROPOSED · **Runbook home:** [../operations/monitoring.md](../operations/monitoring.md)

## 1. Purpose

Define what StarsVPN L1 validators must monitor: node health, consensus participation, AVAX fee
runway, validation uptime, and upgrade readiness; plus the alerting policy and where the runbooks
live. Monitoring exists to keep the validator set healthy and to keep the network from ever stalling
for preventable reasons ([avax-fees.md](avax-fees.md) §4.6).

## 2. Scope

Monitoring of L1 validators. Provider node monitoring is a separate runbook area
([../nodes/monitoring.md](../nodes/monitoring.md)); combined operators keep the two dashboards and
records separated ([overview.md](overview.md) §4.2). Network-wide observability design lives in
[../operations/monitoring.md](../operations/monitoring.md) — that document is the canonical runbook;
this one defines the validator-specific signal set.

## 3. Background & research

AvalancheGo exposes official node health and metrics endpoints, and the ACP-99 manager makes
lifecycle state and uptime observable on-chain. StarsVPN's monitoring therefore reads only
official upstream signals plus on-chain manager state — no bespoke instrumentation that could
contradict the platform ([uptime.md](uptime.md) §4.1). Exact metric names and endpoints are fixed
against the pinned AvalancheGo/Subnet-EVM releases at implementation time and are deliberately not
asserted here.

## 4. Design

### 4.1 Node health

- **System:** CPU load, memory pressure, disk space and I/O (a validator that runs out of disk
  corrupts its own availability), network throughput and errors.
- **Connectivity:** P-Chain connectivity (the node must track the P-Chain to validate Warp messages —
  losing it blocks lifecycle operations, [lifecycle.md](lifecycle.md) §5) and general network
  reachability.
- **Peers:** peer count against the candidate healthy band; a falling peer count is an early
  eclipse/egress problem indicator ([../security/validator-security.md](../security/validator-security.md)).

### 4.2 Consensus participation

- Block building/processing rates, queue depths, and lag behind peers, from official node metrics.
- Validation uptime as officially measured, plus the rolling windows used for visibility
  ([uptime.md](uptime.md) §4.4).
- Alerts on divergence between a healthy-looking host and poor consensus participation — that
  combination indicates networking or configuration faults
  ([../operations/troubleshooting.md](../operations/troubleshooting.md)).

### 4.3 AVAX fee balance runway

The runway computation and threshold policy are defined in [avax-fees.md](avax-fees.md) §4.2–4.3;
monitoring owns the jobs: fresh runtime fee-parameter reads, balance checks, runway and burn-rate
trend computation, and threshold alerts at warning/critical/emergency severity.

### 4.4 Uptime tracking

Official uptime values are ingested and reconciled with the reward-accrual view
([uptime.md](uptime.md)); discrepancies alert as report anomalies. Sustained low uptime alerts
route to the churn/removal decision path and the reward-reduction reconciliation
([rewards.md](rewards.md)).

### 4.5 Upgrade-readiness dashboards

- **Pinned vs latest:** tracked versions of AvalancheGo, Subnet-EVM, and icm-contracts against
  upstream releases, with known-issue and security-advisory annotations.
- **Upgrade window status:** for the operator's own nodes — scheduled maintenance, snapshot/backup
  freshness ([../operations/backup.md](../operations/backup.md)), and rollback plan status
  ([../operations/upgrades.md](../operations/upgrades.md)).
- **Network coordination:** status of network-wide upgrade coordination, since L1 upgrades are a
  coordinated activity ([../blockchain/upgrades.md](../blockchain/upgrades.md)).

### 4.6 Alerting policy

- Severity tiers map to the runway table ([avax-fees.md](avax-fees.md) §4.3) and the health checks
  above; exact thresholds are candidate operations parameters confirmed per operator at deployment.
- Every alert names its runbook entry and owner; unresolved critical alerts escalate on-call.
- Alert noise control: every alert must be actionable; a metric nobody acts on is removed rather
  than muted silently.

## 5. Dependencies

Official AvalancheGo/Subnet-EVM metrics and health endpoints (pinned releases), on-chain
ValidatorManager state, the P-Chain runtime fee reads, and the operations tooling defined by
[../operations/monitoring.md](../operations/monitoring.md).

## 6. Security assumptions

- The monitoring stack reads node metrics through authenticated, non-public endpoints; it never
  receives key material ([key-management.md](key-management.md)).
- Monitoring infrastructure is treated as security-relevant infrastructure; its compromise must not
  expose validator control planes.

## 7. Limitations

- No monitoring stack exists; metric names, endpoints, and threshold values are fixed at
  implementation against pinned releases and confirmed operations policy.
- Monitoring detects problems; it cannot substitute for multi-validator redundancy — a chain with
  too few validators stalls regardless of alert quality ([overview.md](overview.md) §4.3).

## 8. Test requirements

Alert-firing drills for every severity tier (including forced low-runway and P-Chain-disconnection
drills); pipeline end-to-end tests from metric source to on-call; report-anomaly detection tests;
dashboard accuracy checks against simulated events
([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — the signal set and policy
are designed; no monitoring stack, dashboards, or alert routing for StarsVPN validators exist, and
no live validator has ever been monitored.

## 10. Related documents

- [overview.md](overview.md) · [lifecycle.md](lifecycle.md) · [uptime.md](uptime.md) ·
  [avax-fees.md](avax-fees.md) · [key-management.md](key-management.md)
- [../operations/monitoring.md](../operations/monitoring.md) ·
  [../operations/upgrades.md](../operations/upgrades.md) ·
  [../operations/recovery.md](../operations/recovery.md) ·
  [../operations/troubleshooting.md](../operations/troubleshooting.md)
- [../blockchain/upgrades.md](../blockchain/upgrades.md) ·
  [../security/validator-security.md](../security/validator-security.md)
- [ADR-0004](../adr/0004-validator-management.md)

## 11. References

- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
