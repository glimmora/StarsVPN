# Proof Verification — On-Chain Seam, Verifier Registry, Gas Bounds, Upgrades

**Status:** PROPOSED (interface and registry only — no circuits) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §8, §10 · **Decisions:** [ADR-0015](../adr/0015-zk-proof-system.md), [ADR-0018](../adr/0018-cryptographic-agility.md) · Contract-side canonical text: [../contracts/zk-verification.md](../contracts/zk-verification.md)

## 1. Purpose

Specify the on-chain verification design from the ZK side: the `IZKVerifier` registry, the
verification-only seam, the gas-bounds policy, the verifier upgrade path, and exactly what v1 ships
(interface and verifier registry only; no circuits).

## 2. Scope

The ZK-directory view of the seam. The contract-side canonical specification is
[../contracts/zk-verification.md](../contracts/zk-verification.md); this document carries the same
interface and adds the proof-consumer perspective of the sibling documents. Off-chain verification
(exits, clients) is out of scope for the registry but is noted where it applies.

## 3. Background & research

ADR-0015 makes on-chain verification a first-class constraint: no feature may activate before its
verification cost on Subnet-EVM is measured, no ZK-specific precompile exists today, and a
dedicated verifier precompile would be an upstream/canonical-protocol change requiring its own ADR.
Proof-system identifiers belong to the cryptographic suite registry (ADR-0018), so verifier
rotation is a registry update, not a protocol change. Governance operates behind a timelock
(SPEC-CANON §10).

## 4. Design

### 4.1 What v1 ships — and does not

**v1 ships the `IZKVerifier` interface and the registry design only.** No circuit exists, no
verifier is registered at launch, and no gas number is published. Registering a first live verifier
for any statement type requires: the completed ADR-0015 cost table for that statement type
(proof system, trusted setup or transparency, circuit, public inputs, witnesses, prover cost,
verifier cost, memory, proof size, assumptions, quantum-resistance status), plus governance
approval through the timelock ([../contracts/governance.md](../contracts/governance.md)).

### 4.2 The verification-only seam

A verifier receives a proof plus public inputs and returns a boolean. No payout logic, no statement
interpretation, and no privileged state live inside a verifier — consumers bind the boolean to a
specific on-chain meaning (for example, "this batch's usage commitments are internally
consistent"). A statement type with no registered verifier resolves to **unverified**, and every
consumer must treat unverified as reject: a missing verifier can never make a proof pass by
absence.

### 4.3 Interface and registry (candidate shape)

```solidity
interface IZKVerifier {
    /// @dev verification only: proof + public inputs -> bool. No business logic.
    function verify(bytes calldata proof, bytes calldata publicInputs)
        external view returns (bool);
}

interface IZKVerifierRegistry {
    function verifierFor(bytes32 statementType) external view returns (address);
    /// @dev governance + timelock only; emits VerifierRegistered / VerifierRotated.
    function register(bytes32 statementType, address verifier) external;
}
```

### 4.4 Statement types reserved in v1

| Statement type | Meaning | Future consumer |
|---|---|---|
| `MEMBERSHIP` | provider eligibility / stake-threshold set membership | [membership-proofs.md](membership-proofs.md), [anonymous-credentials.md](anonymous-credentials.md) |
| `RANGE` | claimed usage lies within proved bounds | [range-proofs.md](range-proofs.md), [../contracts/settlement.md](../contracts/settlement.md) |
| `ACCOUNTING_BATCH` | aggregate usage commitment consistency for a batch | [private-accounting.md](private-accounting.md), [../contracts/accounting.md](../contracts/accounting.md) §4.4 |

No statement type is registered for VPN0-style authorization in v1: that proof verifies at exits,
never on-chain ([payment-authorization.md](payment-authorization.md) §4.2).

### 4.5 Gas bounds policy

- **Calldata caps per statement type** (candidate values, set before any registration): proof and
  public-input sizes are capped so a batch cannot be inflated into an unbounded gas sink.
- **Measured before activated:** verification gas is measured on the pinned Subnet-EVM release and
  recorded in the ADR-0015 cost table before any verifier is registered for live use; no number is
  published as a measurement before it is one.
- **Bounded computation:** registered verifiers must complete within a recorded gas bound — no
  unbounded loops; the registry stores the bound with the registration so consumers can pre-check.
- **PQ honesty at the seam:** STARK-family verification is larger and costlier than pairing-SNARK
  verification (estimates; to be measured); elliptic-curve SNARK verifiers are permitted only where
  PQ is explicitly not claimed and must be labeled non-PQ everywhere
  ([proof-systems.md](proof-systems.md), [quantum-resistance.md](quantum-resistance.md)).

### 4.6 Verifier upgrade path

Registration and rotation are governance actions behind the timelock only; each rotation records
the statement type, proof-system identifier, verifier address, and activation block in
`VerifierRegistered` / `VerifierRotated` events. Swapping a proof system behind a statement type is
a registry rotation (ADR-0018), not a protocol redesign; statements committed on-chain carry the
proof-system version so historical claims remain interpretable after rotation.

```mermaid
flowchart LR
  GOV["Governance plus timelock"] -->|"register or rotate"| REG["ZKVerifierRegistry - statement type to verifier, with gas bound"]
  C1["Settlement - ACCOUNTING_BATCH, RANGE"] -->|"verify"| REG
  C2["Registry consumers - MEMBERSHIP"] -->|"verify"| REG
  REG -->|"bool"| C1
  REG -->|"bool - unverified means reject"| C2
```

## 5. Dependencies

[../contracts/zk-verification.md](../contracts/zk-verification.md) (canonical contract text);
[../contracts/governance.md](../contracts/governance.md) (timelock);
[../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md) (gas model); ADR-0018 (suite
identifiers); [proof-systems.md](proof-systems.md) (cost-table framework).

## 6. Security assumptions

Verifier soundness is a property of the proof system and circuit, reviewed before registration;
the registry adds no trust beyond governance integrity; no unverified proof can influence any payout
path; rotation events are complete audit history.

## 7. Limitations

No circuit, verifier, cost table, or registration exists; no ZK-specific precompile exists on
Subnet-EVM today, so STARK-family verification gas is the dominant activation risk; off-chain
verification at exits follows different economics (CPU latency, not gas) and is specified per
feature.

## 8. Test requirements

Registry acceptance and rejection vectors; unregistered-statement-type default rejection;
calldata-cap enforcement; rotation under timelock; gas-bound recording and pre-check;
negative tests proving no payout path accepts an unverified proof
([../testing/contract-testing.md](../testing/contract-testing.md),
[../diagrams/zk-accounting.md](../diagrams/zk-accounting.md) §6).

## 9. Implementation status

**PROPOSED** — interface and registry are designs; no circuits or verifiers exist, nothing is
registered, benchmarked, audited, or deployed. Final proof-system selection is **RESEARCH REQUIRED**
in part (STARK-family direction preferred, ADR-0015; SPEC-CANON §0).

## 10. Related documents

- [overview.md](overview.md) · [proof-systems.md](proof-systems.md) ·
  [membership-proofs.md](membership-proofs.md) · [range-proofs.md](range-proofs.md) ·
  [private-accounting.md](private-accounting.md) · [payment-authorization.md](payment-authorization.md) ·
  [quantum-resistance.md](quantum-resistance.md)
- [../contracts/zk-verification.md](../contracts/zk-verification.md) ·
  [../contracts/governance.md](../contracts/governance.md) ·
  [../contracts/accounting.md](../contracts/accounting.md) ·
  [../contracts/settlement.md](../contracts/settlement.md)
- [../blockchain/subnet-evm.md](../blockchain/subnet-evm.md) ·
  [../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md) ·
  [../diagrams/zk-accounting.md](../diagrams/zk-accounting.md)
- [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §8, §10

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ZK reference — https://zkproof.org/
- VPN0 paper — https://arxiv.org/abs/1910.00159
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
