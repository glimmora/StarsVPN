# Network Upgrades — Genesis-Based Configuration and Coordinated Process

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2 ·
**Pipeline authority:** [../SPEC.md](../SPEC.md) §8.1

## 1. Purpose

Define how the StarsVPN L1 upgrades: the genesis-based upgrade configuration of Subnet-EVM, the
coordinated upgrade process (version gating, validator compliance monitoring), the upstream
AvalancheGo/Subnet-EVM release-tracking pipeline, the hard rule against automatic
consensus-changing upgrades, and rollback planning.

## 2. Scope

Chain-level network upgrades (consensus/VM/AvalancheGo-level changes) and the release-tracking
process that feeds them. Precompile enablement policy is [subnet-evm.md](subnet-evm.md);
deployment procedure is [l1-deployment.md](l1-deployment.md); operator instructions live in
[../operations/upgrades.md](../operations/upgrades.md).

## 3. Background & research

Subnet-EVM schedules network upgrades through genesis-recorded configuration: fork/upgrade
activations are keyed to block timestamps fixed in the chain's configuration at creation, so every
validator deterministically knows when each activation turns on. Upstream AvalancheGo and
Subnet-EVM releases carry the code that executes those activations; the official L1 tooling records
the upgrade configuration with the chain. Two consequences drive this document: (1) an upgrade is
a **coordinated event with a pre-announced timestamp**, not a per-node choice; (2) a validator
running an incompatible version at activation time is a consensus-failure hazard, hence the version
gating and compliance monitoring below. The master-spec upstream update pipeline
([../SPEC.md](../SPEC.md) §8.1) is the authoritative procedure; this file specializes it to the L1.

## 4. Design

### 4.1 Genesis-based upgrade configuration

- All scheduled activations (hardfork-style timestamp activations, precompile enablements,
  fee-configuration changes where the release supports scheduled activation) are recorded in the
  chain's genesis-time upgrade configuration, committed to the reproducible artifacts.
- A future upgrade = a new pinned AvalancheGo+Subnet-EVM release pair **plus** an extension of the
  upgrade schedule recorded through the official mechanism of the pinned tooling. The exact
  configuration keys and the update transaction flow are properties of the pinned release and are
  read from it — never invented here.
- Unchanged rule: consensus-affecting changes ship **only** through this recorded-schedule path;
  there are no ad-hoc binary swaps that alter consensus behavior.

### 4.2 Coordinated upgrade process

```mermaid
flowchart TD
    D["Detect upstream release"] --> P["Verify provenance, review advisories and consensus impact"]
    P --> T["Build reproducibly, run automated tests, local network, Fuji where applicable, staging rehearsal"]
    T --> N["Notify all validators: release, activation timestamp, instructions"]
    N --> G["Governance approval via timelock"]
    G --> U["All validators upgrade before the activation timestamp"]
    U --> M["Monitor compliance until activation"]
    M --> V["Post-activation verification: consensus, wallets, contracts, RPC, settlement"]
```

Key properties:

1. **Version gating:** validators run a release that supports the scheduled activations; nodes
   running unsupported versions must not cross an activation boundary — the pinned releases' own
   gating behavior is verified in staging drills, and compliance is enforced operationally, not
   assumed.
2. **All validators must upgrade.** An upgrade is complete when compliance monitoring shows every
   active validator on the required version before the activation timestamp; otherwise the
   activation is delayed through the same coordinated process rather than risked.
3. **Compliance monitoring:** node-version and peer-health telemetry on the operations dashboard
   ([../validators/monitoring.md](../validators/monitoring.md)); the upgrade coordinator owns the
   countdown and the go/no-go decision.
4. **Authorization:** upgrades of a live production network are governance actions (multisig +
   timelock launch posture, `SPEC-CANON.md` §10); emergency security-driven upgrades still run the
   same coordination, compressed in time but never skipped.

### 4.3 Upstream release tracking pipeline (summary)

For every relevant AvalancheGo/Subnet-EVM/icm-contracts release: detect → download from official
repositories → verify release provenance → inspect changes and security advisories → identify
consensus and cryptographic changes → build reproducibly → automated tests → local network → Fuji
where applicable → StarsVPN staging → performance comparison → migration and rollback plans →
notify validators → obtain approval → coordinate the upgrade → verify every validator upgraded →
verify consensus, wallets, contracts, RPC, and VPN settlement ([../SPEC.md](../SPEC.md) §8.1).
The pipeline runs continuously — a stale pin is a standing vulnerability window
([subnet-evm.md](subnet-evm.md)).

### 4.4 No automatic consensus-changing upgrades

- CI may rebuild, test, and re-pin **candidates**, but no automated process activates a
  consensus-changing upgrade on any network with real validators or value.
- Every activation is a deliberate, announced, governance-approved event.
- Security patches follow the same rule: the coordination is compressed, not bypassed.

### 4.5 Rollback planning

1. **Pre-upgrade snapshot:** full node-state snapshots of representative nodes immediately before
   the activation window ([recovery.md](recovery.md)).
2. **Pre-activation abort:** if testing or compliance fails before the timestamp, the upgrade is
   delayed/withdrawn and the schedule is re-coordinated — no on-chain rollback is involved.
3. **Post-activation incident:** once an activation has executed, rolling back chain history is a
   last-resort, chain-halting emergency measure with severe availability and trust costs; the
   first response is a forward fix through the emergency upgrade path. Documentation must state
   this plainly instead of implying rollbacks are routine.
4. **Staging rehearsal:** every upgrade is rehearsed end-to-end on the staging network (and local
   networks in CI) before the production timestamp; the rehearsal record is part of the governance
   approval package.

## 5. Dependencies

Pinned upstream releases and their upgrade-configuration mechanisms; official L1 tooling;
governance timelock; validator notification channels; monitoring stack.

## 6. Security assumptions

- Upstream release provenance is verified (signed releases, official repositories only).
- The governance timelock cannot be bypassed for activation scheduling on production.

## 7. Limitations

- No upgrade has ever been executed on a StarsVPN network; this process is unvalidated until the
  first staging rehearsal.
- Exact upgrade-configuration keys and update transactions are pinned-release properties and are
  intentionally not enumerated here.
- Emergency-response speed is bounded by the honest need to coordinate every active validator.

## 8. Test requirements

Upgrade rehearsal on staging with the real release pair (pre-activation abort + completion paths);
version-gating drills (nodes on old binaries must not cross activation); compliance-monitoring
tests (detecting a non-upgraded validator before the timestamp); post-activation verification
checklist execution (consensus, wallets, contracts, RPC, settlement batch verification); rollback
snapshot/restore drill on a disposable environment.

## 9. Implementation status

**PROPOSED** — the upgrade framework is designed; no StarsVPN network exists to upgrade, no
release has been pinned for deployment, and no rehearsal has been performed.

## 10. Related documents

- [overview.md](overview.md) · [subnet-evm.md](subnet-evm.md) · [l1-deployment.md](l1-deployment.md) ·
  [recovery.md](recovery.md) · [rpc.md](rpc.md)
- [../operations/upgrades.md](../operations/upgrades.md) · [../validators/monitoring.md](../validators/monitoring.md)
- [../testing/blockchain-testing.md](../testing/blockchain-testing.md)
- [ADR-0002 — Subnet-EVM selection](../adr/0002-subnet-evm-selection.md) ·
  [ADR-0018 — Cryptographic agility](../adr/0018-cryptographic-agility.md)
- [../SPEC.md](../SPEC.md) §8.1, Part XXIII · [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §10

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
