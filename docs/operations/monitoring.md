# Monitoring Runbook — Operators

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §10 ·
**Signal sets:** [../validators/monitoring.md](../validators/monitoring.md),
[../nodes/monitoring.md](../nodes/monitoring.md)

## 1. Purpose

Define the canonical StarsVPN monitoring runbook: what each operator role watches, candidate
tooling, alert routing, the privacy-preserving telemetry defaults that keep monitoring from
becoming surveillance, and the dashboards plan. Role-specific signal definitions live in the
validators and nodes documents; this file owns the cross-operator policy.

## 2. Scope

Operator-side monitoring for L1 validators and VPN providers (combined operators run both stacks
**separated**). Client-side diagnostics are [troubleshooting.md](troubleshooting.md); network
health scoring is [../nodes/capacity.md](../nodes/capacity.md).

## 3. Background & research

Two rules shape everything here. First, upstream signals only for validators — official
AvalancheGo health and metrics endpoints plus on-chain manager state; no bespoke consensus
instrumentation that could contradict the platform
([../validators/monitoring.md](../validators/monitoring.md) §3). Second, master spec §42: security
and accounting must work **without creating a browsing-history database** — telemetry is
aggregates, never payload data ([../nodes/monitoring.md](../nodes/monitoring.md) §3).

## 4. Design

### 4.1 What each operator watches

**L1 validators** ([../validators/monitoring.md](../validators/monitoring.md)):

| Signal | Watch for |
|---|---|
| Peers | peer count against the candidate healthy band; falling counts are eclipse/egress indicators |
| AVAX runway | balance ÷ runtime fee rate; thresholds ≤ 90/30/7 days = warning/critical/emergency ([../validators/avax-fees.md](../validators/avax-fees.md) §4.3) |
| Uptime | official uptime values reconciled with reward accrual; discrepancies alert |
| Version compliance | running release vs pinned release; **no validator may cross an upgrade activation on an unsupported version** |
| Consensus & host | block processing, lag, queues, disk, P-Chain connectivity |

**VPN providers** ([../nodes/monitoring.md](../nodes/monitoring.md)):

| Signal | Watch for |
|---|---|
| Throughput | aggregate bytes/packets per interval, in/out per role |
| Sessions | active circuits; setup attempts vs successes (aggregate) |
| Errors | auth failures, replay rejections, parse errors (counts) |
| On-chain stake/escrow | registry events for own entries (suspension pages immediately); batch settlements; wallet gas |
| Service & capacity | heartbeat delivery, announcement expiry, sessions vs profile ceiling, disk/CPU |

### 4.2 Tooling candidates

- **Validators:** official AvalancheGo health/metrics endpoints of the pinned release; on-chain
  `ValidatorManager` state reads; a runway job that performs fresh runtime fee reads
  ([../validators/avax-fees.md](../validators/avax-fees.md) §4.2).
- **Providers:** the node's built-in metrics exposition, **localhost-bound by default** — remote
  scraping is an explicit authenticated opt-in; a registry-event watcher as a separate process
  holding no identity keys.
- **Stack:** an industry-standard pull-scrape + time-series + alerting stack (e.g.
  Prometheus-style scrapers and Grafana-style dashboards) — candidates, not selections; exact
  metric names are fixed against pinned releases at implementation time.

### 4.3 Alert routing

- Severity tiers map to the runway table and the node health rules; every alert **names its
  runbook entry and owner**; unresolved critical alerts escalate to on-call.
- Emergency tier (e.g. runway ≤ 7 days) pages immediately with a top-up-or-remove decision
  required ([../validators/avax-fees.md](../validators/avax-fees.md) §4.3).
- Noise control: every alert must be actionable; a metric nobody acts on is removed, never
  silently muted ([../validators/monitoring.md](../validators/monitoring.md) §4.6).

### 4.4 Privacy-preserving telemetry defaults

1. **No payload data, ever:** no browsing data, DNS activity, client endpoints, destinations, or
   per-circuit records in any metric, log, or heartbeat.
2. **Local-first:** metrics never leave the host by default; remote export is opt-in and
   authenticated.
3. **Heartbeats carry load aggregates only**, signed with the identity key.
4. **Monitoring never receives key material**; it reads authenticated, non-public endpoints
   ([../validators/key-management.md](../validators/key-management.md) §6).

### 4.5 Dashboards plan

- **Fleet overview:** per-node health, alert state, versions (validator + node software).
- **Runway:** balance, burn rate, trend, next threshold per validator.
- **Upgrade readiness:** pinned vs latest upstream, maintenance windows, snapshot freshness,
  compliance countdown ([upgrades.md](upgrades.md)).
- **Provider operations:** capacity vs declared headroom, setup success ratios, settlement
  credits. Combined operators keep validator and provider dashboards **separated**
  ([../validators/overview.md](../validators/overview.md) §4.2).

## 5. Dependencies

Pinned upstream releases' official metrics endpoints; the node's exposition and registry watcher;
operator alerting infrastructure; on-call rotation.

## 6. Security assumptions

The monitoring stack is security-relevant infrastructure; its compromise must not expose validator
or node control planes. The localhost-only export default is enforced in code, not operator
diligence ([../nodes/monitoring.md](../nodes/monitoring.md) §6).

## 7. Limitations

No monitoring stack exists; all thresholds are candidate operations parameters confirmed per
operator at deployment. Monitoring cannot substitute for multi-validator redundancy — too few
validators stall the chain regardless of alert quality.

## 8. Test requirements

Alert-firing drills at every severity (forced low-runway, P-Chain disconnection); end-to-end
pipeline tests metric → alert → on-call; assert-by-default tests that no exported metric or log
line contains endpoints/destinations/payloads under synthetic traffic
([../testing/validator-testing.md](../testing/validator-testing.md),
[../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — the policy is designed;
no stack, dashboards, or alert routing exist, and no live validator or provider has ever been
monitored.

## 10. Related documents

- [installation.md](installation.md) · [validator-installation.md](validator-installation.md) ·
  [provider-installation.md](provider-installation.md) · [configuration.md](configuration.md) ·
  [backup.md](backup.md) · [recovery.md](recovery.md) · [upgrades.md](upgrades.md) ·
  [troubleshooting.md](troubleshooting.md)
- [../validators/monitoring.md](../validators/monitoring.md) ·
  [../validators/avax-fees.md](../validators/avax-fees.md) ·
  [../validators/uptime.md](../validators/uptime.md)
- [../nodes/monitoring.md](../nodes/monitoring.md) · [../nodes/capacity.md](../nodes/capacity.md)
- [../blockchain/upgrades.md](../blockchain/upgrades.md)

## 11. References

- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Tor specifications (relay health metrics practice) — https://spec.torproject.org/
- WireGuard (minimal telemetry precedent) — https://www.wireguard.com/
