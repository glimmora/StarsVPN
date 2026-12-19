# Upgrade Process Diagram — Upstream Release to Post-Upgrade Verification

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §10

## 1. Purpose and scope

The pipeline for adopting upstream releases (AvalancheGo, Subnet-EVM, icm-contracts, libevm/Quill):
detection → provenance verification → change inspection → test matrix → staging → governance approval →
coordinated network upgrade → post-upgrade verification. The same pipeline governs a future ML-DSA
precompile activation.

## 2. Upgrade pipeline

```mermaid
flowchart TB
    DET["Upstream release detected - AvalancheGo, Subnet-EVM, icm-contracts, libevm"]
    PRV["Verify provenance - official tags, signatures, checksums, release notes"]
    INS["Inspect changes - consensus, precompiles, gas, RPC surface"]
    TST["Run the test matrix - unit, fuzz, invariant, contract, blockchain, PQC interop"]
    STG["Staging deployment - isolated devnet with P-Chain simulator"]
    GOV["Governance approval - multisig plus timelock"]
    UPG["Coordinated network upgrade - all validators move together on pinned versions"]
    VER["Post-upgrade verification - chain ID, supply invariant, Warp path, RPC matrix"]
    DONE["Upgrade complete - compatibility matrix and CHANGELOG updated"]
    BLK["Upgrade blocked - stay on the pinned release, report findings"]

    DET --> PRV
    PRV -->|"provenance fails"| BLK
    PRV --> INS
    INS -->|"breaking change"| BLK
    INS --> TST
    TST -->|"any failure"| BLK
    TST -->|"pass"| STG
    STG -->|"regression found"| BLK
    STG -->|"clean"| GOV
    GOV -->|"rejected"| BLK
    GOV -->|"approved"| UPG
    UPG --> VER
    VER -->|"verified"| DONE
    VER -->|"regression"| BLK
```

## 3. What the diagram shows

Version discipline anchors the whole flow: the Subnet-EVM and AvalancheGo versions, the chain ID
(candidate 42661), and the fee configuration are pinned together as one reproducible genesis plus
deployment artifact set, and an upgrade moves all validators in a coordinated step — consensus requires
identical versions, so a partial upgrade forks the chain. Provenance verification uses official tags,
signatures, and checksums from signed release manifests; unaudited forks of consensus-relevant code are
never deployed (this is also the gate the future Quill ML-DSA precompile must pass: exact precompile
address, gas cost, and input formats are read from the official release notes at activation time, not
assumed in advance). The test matrix runs before staging: unit, fuzz, invariant suites — including the
mandatory STV supply invariant (21,000,000) — contract suites, blockchain tests (genesis validation,
Warp acceptance/rejection), and PQC interoperability. Staging on an isolated devnet with a P-Chain
simulator exercises the two-phase validator lifecycle end to end. Governance approval follows the launch
posture (multisig + timelock; emergency pause documented separately). Post-upgrade verification re-runs
the supply invariant, chain-ID, Warp, and RPC compatibility checks, and updates the recorded
compatibility matrix — no compatibility claim may rest on documentation alone, only on executed runs.
Any failure at any stage lands in the blocked state: stay on the pinned release, report, revisit on the
next upstream release. Honest limit: once blocks finalize, rollback of a consensus upgrade is limited;
recovery follows the documented runbook, which makes this preventive pipeline the primary control.

## 4. Related documents

- [../blockchain/upgrades.md](../blockchain/upgrades.md) — authoritative upstream-tracking policy
- [../blockchain/subnet-evm.md](../blockchain/subnet-evm.md) · [../blockchain/genesis.md](../blockchain/genesis.md)
- [../operations/upgrades.md](../operations/upgrades.md) · [../operations/l1-deployment.md](../operations/l1-deployment.md) · [../operations/recovery.md](../operations/recovery.md)
- [../quill/upstream-compatibility.md](../quill/upstream-compatibility.md) · [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)
- [../testing/blockchain-testing.md](../testing/blockchain-testing.md) · [../testing/contract-testing.md](../testing/contract-testing.md) · [../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)
- [../adr/0002-subnet-evm-selection.md](../adr/0002-subnet-evm-selection.md) · [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)
- Companion packs: [recovery.md](recovery.md) · [avalanche-l1.md](avalanche-l1.md) · [quill.md](quill.md)

## 5. Test requirements

The pipeline itself is exercised on every adopted upstream release: full test matrix, staging run with
a P-Chain simulator, and post-upgrade verification; rollback drills per the recovery runbook
([../testing/recovery.md](../testing/recovery.md)).

## 6. Implementation status

**PROPOSED** — no upgrade has ever been executed (no network exists); the ML-DSA precompile has not
shipped upstream, so no activation path has run ([SPEC-CANON.md](../../SPEC-CANON.md) §2, §3, §10).

## 7. References

- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
