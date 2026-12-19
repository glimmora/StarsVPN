# Upgrade Runbook — Upstream Pipeline, Node Software, Rollback, Coordination

**Status:** PROPOSED · **Pipeline authority:** [../SPEC.md](../SPEC.md) §8.1 ·
**Upstream tracking:** [../quill/upstream-compatibility.md](../quill/upstream-compatibility.md) ·
**Chain mechanics:** [../blockchain/upgrades.md](../blockchain/upgrades.md)

## 1. Purpose

Define the operator upgrade runbook: the twenty-step upstream pipeline for AvalancheGo /
Subnet-EVM / icm-contracts releases, the signed-manifest procedure for StarsVPN node software,
rollback planning, the coordinated network-upgrade communication template, and the hard rule that
no consensus-changing upgrade ever activates automatically.

## 2. Scope

Operational execution of upgrades. What is monitored and why is
[../quill/upstream-compatibility.md](../quill/upstream-compatibility.md); genesis-based activation
mechanics and version gating are [../blockchain/upgrades.md](../blockchain/upgrades.md); this
file is the operator-facing procedure and must align with both.

## 3. Background & research

The master spec fixes a twenty-step upstream update pipeline with "no unverified automatic
production deployment" ([../SPEC.md](../SPEC.md) §8.1). Subnet-EVM schedules activations through
genesis-recorded configuration, so an upgrade is a **coordinated event with a pre-announced
timestamp**, and a validator on an unsupported version must never cross an activation boundary.
Node-software upgrades are separate: protocol versions are negotiated in the handshake, so they
are coordinated client/node releases, not chain events ([ADR-0010](../adr/0010-vpn-transport.md)).

## 4. Design

### 4.1 Upstream pipeline (AvalancheGo / Subnet-EVM / icm-contracts) — the 20 steps

Executed for every relevant upstream release; **each step produces an artifact** (report, test
run, plan, approval record), and an upgrade that cannot show every artifact does not proceed:

1. Detect the upstream update.
2. Download source from official repositories.
3. Verify release provenance (official sources, signatures, hashes).
4. Inspect code and dependency changes.
5. Review security advisories.
6. Identify consensus and cryptographic changes.
7. Build reproducible artifacts.
8. Run automated tests.
9. Run local development network tests.
10. Run Fuji tests where applicable.
11. Run StarsVPN staging tests.
12. Compare performance.
13. Generate migration plans.
14. Generate rollback plans.
15. Notify validators.
16. Obtain required approval (governance; timelock on production).
17. Coordinate the network upgrade (announced activation timestamp).
18. Verify all validators upgraded (compliance monitoring before the timestamp).
19. Verify consensus.
20. Verify wallets, contracts, RPC, and VPN settlement.

Steps 1–14 run continuously — a stale pin is a standing vulnerability window. Steps 17–20 are
executed per upgrade window with the countdown and go/no-go decision owned by the upgrade
coordinator ([../blockchain/upgrades.md](../blockchain/upgrades.md) §4.2).

### 4.2 Node software upgrade procedure (signed manifests)

1. **Verify** the release manifest (binary hashes, versions, config-format versions) against the
   project's release signature — ML-DSA-65, optional SLH-DSA long-lived anchor; the node
   **refuses** unsigned or malformed upgrades
   ([../nodes/operations.md](../nodes/operations.md) §4.4).
2. **Schedule** a maintenance window; announce drain.
3. **Drain** the node: stop accepting new setups; active circuits wind down; final receipts are
   emitted ([../nodes/recovery.md](../nodes/recovery.md) §4.3).
4. **Replace** the binary; apply any config-format migration.
5. **Restart** and verify health ([monitoring.md](monitoring.md)).

Handshake-version negotiation keeps client and node releases coordinated without chain
involvement; clients requiring PQ silently refuse classical-only fallbacks
([SPEC-CANON.md](../../SPEC-CANON.md) §5).

### 4.3 Rollback plans

1. **Pre-upgrade snapshots** of representative nodes are mandatory before every activation window
   ([backup.md](backup.md) §4.3).
2. **Pre-activation abort:** if testing or compliance fails before the timestamp, the upgrade is
   delayed or withdrawn and re-coordinated — no on-chain rollback is involved.
3. **Post-activation incident:** once an activation has executed, chain-history rollback is a
   last-resort, chain-halting emergency measure with severe availability and trust costs; the
   first response is a **forward fix** through the emergency upgrade path — compressed
   coordination, never skipped steps ([../blockchain/upgrades.md](../blockchain/upgrades.md) §4.5).
4. **Node-software rollback:** reinstall the previous signed binary; session state is disposable,
   so nothing else needs restoring.

### 4.4 Coordinated network upgrade — communication template

| Field | Content |
|---|---|
| Release | component, pinned version, hashes, provenance pointer |
| Why | driver (advisory, feature, activation), links to pipeline artifacts 1–14 |
| Activation timestamp | the coordinated time, as recorded in the chain's upgrade configuration |
| Instructions | operator steps per role ([validator-installation.md](validator-installation.md), [provider-installation.md](provider-installation.md)) and deadline to complete |
| Compliance | where compliance is tracked; go/no-go criteria (all active validators on the required version, else the activation is delayed) |
| Verification | the post-activation checklist (steps 19–20) and where results will be published |
| Contacts | upgrade coordinator and status channel |

### 4.5 No automatic consensus-changing upgrades

CI may rebuild, test, and re-pin **candidates**, but no automated process activates a
consensus-changing upgrade on any network with real validators or value. Every activation is a
deliberate, announced, governance-approved event; security patches follow the same rule with
compressed timing ([../blockchain/upgrades.md](../blockchain/upgrades.md) §4.4,
[SPEC-CANON.md](../../SPEC-CANON.md) §10).

## 5. Dependencies

Upstream repositories and their release processes; reproducible CI; the governance timelock;
validator notification channels; the monitoring stack; signed release infrastructure.

## 6. Security assumptions

Release-provenance verification is effective; the timelock cannot be bypassed for production
activation scheduling; diff review — not release notes alone — is the defense against silent
behavior changes ([../quill/upstream-compatibility.md](../quill/upstream-compatibility.md) §6).

## 7. Limitations

No StarsVPN network exists to upgrade; no release has been pinned for deployment; the pipeline
has never executed end-to-end. Emergency-response speed is bounded by the honest need to
coordinate every active validator.

## 8. Test requirements

Staging upgrade rehearsal per activation (abort + completion paths); version-gating drills (old
binaries must not cross activation); compliance-monitoring detection of a non-upgraded validator
before the timestamp; manifest refusal tests; rollback snapshot/restore drill on a disposable
environment ([../testing/blockchain-testing.md](../testing/blockchain-testing.md),
[../testing/recovery.md](../testing/recovery.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)), with an
**UPSTREAM DEPENDENCY** element — the pipeline consumes official upstream releases that must exist
before it can run; nothing has been upgraded.

## 10. Related documents

- [monitoring.md](monitoring.md) · [backup.md](backup.md) · [recovery.md](recovery.md) ·
  [troubleshooting.md](troubleshooting.md) · [l1-deployment.md](l1-deployment.md) ·
  [validator-installation.md](validator-installation.md) · [provider-installation.md](provider-installation.md)
- [../blockchain/upgrades.md](../blockchain/upgrades.md) ·
  [../blockchain/subnet-evm.md](../blockchain/subnet-evm.md) ·
  [../quill/upstream-compatibility.md](../quill/upstream-compatibility.md) ·
  [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)
- [../validators/monitoring.md](../validators/monitoring.md) · [../nodes/operations.md](../nodes/operations.md)
- [ADR-0002](../adr/0002-subnet-evm-selection.md) ·
  [ADR-0007](../adr/0007-quill-integration.md) ·
  [ADR-0010](../adr/0010-vpn-transport.md) ·
  [ADR-0018](../adr/0018-cryptographic-agility.md)
- [../diagrams/upgrade-process.md](../diagrams/upgrade-process.md)

## 11. References

- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- ACPs repository — https://github.com/avalanche-foundation/ACPs
- FIPS 204 (ML-DSA release manifests) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA long-lived anchors) — https://csrc.nist.gov/pubs/fips/205/final
