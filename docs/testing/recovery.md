# Recovery Testing — Crashes, Circuit Rebuilds, Refunds, Keys, Snapshots, Pause, Chaos

**Status:** PROPOSED (no recovery drill has been executed) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §10 · **Spec:** [../SPEC.md](../SPEC.md) §48 (state recovery), §50 (node failure, route recovery)

## 1. Purpose

Define the recovery test program: node crash recovery, circuit rebuild continuity, escrow refunds
under failure, validator key recovery, state restore from snapshots, contract emergency-pause
behavior and resumption, and a chaos-style failure-injection plan. Recovery tests verify the
system's promise that failures lose availability, never funds, keys, or data
([../blockchain/recovery.md](../blockchain/recovery.md), [../nodes/recovery.md](../nodes/recovery.md)).

## 2. Scope

Failure and restoration behavior across nodes, clients, chain infrastructure, and the contract
system. Lifecycle failure cases are [validator-testing.md](validator-testing.md) §4.2; the
runbooks themselves live in [../nodes/recovery.md](../nodes/recovery.md) and
[../blockchain/recovery.md](../blockchain/recovery.md); incident policy is
[../security/incident-response.md](../security/incident-response.md).

## 3. Background & research

Three design facts drive the program: the chain is the source of truth (a lost node is an
availability problem, not a data problem); the assets at risk are keys (snapshots cannot undo
compromise); and the emergency pause is scoped to new flows only — permissionless refunds and
claims always keep working ([../contracts/security.md](../contracts/security.md) §4.5). Nothing
has been drilled; this is the plan.

## 4. Design

### 4.1 Node crash recovery

Kill node processes ungracefully (SIGKILL, power-loss simulation) per role; restart; verify local
state rebuild from disk, control-plane re-registration, forwarding resumption within the candidate
window, and **no stale replay-window acceptance** ([../nodes/recovery.md](../nodes/recovery.md)).
Client-visible effect: teardown and rebuild — never silent plaintext fallback
([vpn-testing.md](vpn-testing.md) §4.2).

### 4.2 Circuit rebuild continuity

Inject hop failure mid-session; assert the client engages the kill switch, tears down cleanly
(fail-closed per [../routing/failure-recovery.md](../routing/failure-recovery.md) §4.5), builds a
new circuit, and resumes — with per-session escrow accounting carried to the rebuilt session
([../nodes/recovery.md](../nodes/recovery.md)).

### 4.3 Escrow refund under failure

Sessions that die mid-flight (node crash, client loss, dispute of a dead session) still allow the
permissionless refund of unused escrow after the window expires — including when the provider is
offline and non-cooperative ([../payments/refunds.md](../payments/refunds.md),
[payment-testing.md](payment-testing.md) §4.1). Asserted with the provider process down.

### 4.4 Validator key recovery

Drill the four-key-class model of [../blockchain/recovery.md](../blockchain/recovery.md) §4.3:
one class's compromise grants nothing toward another (cross-privilege attempts fail); a
compromised validation key is contained by removal + re-registration with fresh keys
([validator-testing.md](validator-testing.md) §4.5); fee and stake wallets recover per their own
procedures. Key backup-restore follows the documented secure procedure — never against production
keys.

### 4.5 State restore from snapshot

Restore nodes from checksummed snapshots and catch up from peers; restore archival nodes and verify
against chain checkpoints; simulate corrupt local state (discard + restore/re-sync; hand-edited
state must be detected and rejected) ([../blockchain/recovery.md](../blockchain/recovery.md)
§4.1–§4.2). Candidate cadence: monthly restore drill, every snapshot restore-tested.

### 4.6 Contract emergency pause and resumption

Exercise the scoped pause of [../contracts/governance.md](../contracts/governance.md) §4.5:
pausing halts new quotes, new escrow locks, and new batch submission/finalization; permissionless
refunds after expiry, claims of booked balances, and settled marks **keep working**; the pause
auto-lapses; unpause resumes exactly the halted flows. Negative assertions: the pause moves no
funds, changes no parameters, and never blocks the refund path (INV-2 holds throughout —
[invariant-testing.md](invariant-testing.md)).

### 4.7 Chaos-style failure injection plan

Scheduled, scripted fault injection on the staging network (never production), one class per run,
with runbook-driven observation and a post-run report:

| Class | Injection | Pass criterion |
|---|---|---|
| Process | random node kills, restarts during load | no fund/identity loss; recovery within window |
| Network | partitions between hops, RPC outage, packet loss | fail-closed behavior; no plaintext fallback |
| Chain | L1 unavailable during sessions; P-Chain outage during lifecycle ops | forwarding continues only within authorization TTL; lifecycle ops wait, never corrupt |
| Storage | disk exhaustion, corrupt DB, stale snapshots | refuse + restore path taken; no silent degradation |
| Time | clock skew across nodes | replay/rekey logic fails safe |
| Load | overload beyond capacity claims | refuse-new-circuits; existing circuits unaffected |

Every chaos run ends with: incident classification per
[../security/incident-response.md](../security/incident-response.md), root cause or runbook gap,
and a regression test where a gap was found.

## 5. Dependencies

Staging/lab networks; node, client, and chain release candidates; snapshot tooling of the pinned
AvalancheGo release; monitoring stack ([../validators/monitoring.md](../validators/monitoring.md),
[../nodes/monitoring.md](../nodes/monitoring.md)).

## 6. Security assumptions

Drills run with test-only keys on isolated networks; fault-injection tooling cannot touch
production; recovery procedures assume honest snapshots (checksummed, restore-tested).

## 7. Limitations

Chaos coverage enumerates known failure classes only; authorization-TTL bounded continuity during
L1 outage is by design and must not be reported as an offline guarantee
([../security/overview.md](../security/overview.md) §4.1). Production-scale drills occur only at M5
staging ([../ROADMAP.md](../ROADMAP.md) M5). No drill has run; every pass criterion above is
unverified design.

## 8. Test requirements

Self-referential: §4.1–§4.7 is the requirement matrix; results feed the M5 mainnet-readiness
review ([../ROADMAP.md](../ROADMAP.md) M5).

## 9. Implementation status

**PROPOSED** — the recovery program is defined; zero drills, kills, restores, or pause exercises
have been executed.

## 10. Related documents

- [vpn-testing.md](vpn-testing.md) · [blockchain-testing.md](blockchain-testing.md) · [validator-testing.md](validator-testing.md) · [payment-testing.md](payment-testing.md) · [invariant-testing.md](invariant-testing.md)
- [../nodes/recovery.md](../nodes/recovery.md) · [../nodes/monitoring.md](../nodes/monitoring.md) · [../nodes/operations.md](../nodes/operations.md)
- [../blockchain/recovery.md](../blockchain/recovery.md) · [../blockchain/upgrades.md](../blockchain/upgrades.md) · [../validators/key-management.md](../validators/key-management.md)
- [../contracts/governance.md](../contracts/governance.md) · [../contracts/security.md](../contracts/security.md) · [../payments/refunds.md](../payments/refunds.md) · [../routing/failure-recovery.md](../routing/failure-recovery.md)
- [../security/incident-response.md](../security/incident-response.md) · [../diagrams/recovery.md](../diagrams/recovery.md)

## 11. References

- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Tor specifications (fail-closed reference practice) — https://spec.torproject.org/
