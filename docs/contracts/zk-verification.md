# ZK Verification — Verifier Interface, Registry, Bounded Gas Policy

**Status:** PROPOSED (proof-system selection partly RESEARCH REQUIRED) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §8 · **Decisions:** [ADR-0015](../adr/0015-zk-proof-system.md), [ADR-0014](../adr/0014-vpn0-zk-authorization.md)

## 1. Purpose

Specify the zero-knowledge verification seam of the contract system: the `IZKVerifier` interface,
the registry contract that binds statement types to verifier contracts, the verification-only
discipline, and the bounded gas policy — and to state plainly that v1 ships the verifier interface
and the registry *interface* only (no implementing registry contract).

## 2. Scope

The on-chain verification seam only. Which features consume it:
[accounting.md](accounting.md) §4.4, [settlement.md](settlement.md), [provider-registry.md](provider-registry.md);
proof-system direction and cost-table framework: ADR-0015; circuit designs:
[../zero-knowledge/](../zero-knowledge/overview.md).

## 3. Background & research

SPEC-CANON §8 fixes the policy: ZK is used selectively (provider eligibility/membership proofs,
range proofs on usage, private accounting commitments, optional VPN0-inspired authorization);
every feature must document system, trusted setup, circuit, public inputs, witnesses, costs,
assumptions, and quantum-resistance status; unimplemented features are PROPOSED. ADR-0015 prefers
STARK-family systems where PQ plausibility matters, permits elliptic-curve SNARKs only where PQ is
explicitly not claimed, forbids trusted-setup ceremonies in v0.1.0, and makes measured cost tables
a precondition of any activation.

## 4. Design

### 4.1 What v1 ships — and does not

**v1 ships the interface and the registry *interface* only.** `contracts/src/interfaces/IZKVerifier.sol`
declares `StatementType`, the `STATEMENT_TYPE_*` identifiers, `IZKVerifier`, and
`IZKVerifierRegistry`; **no implementing registry contract exists**, no circuits exist, no verifiers
are registered at mainnet launch, and no gas numbers are published. Registering a first live
verifier requires the ADR-0015 cost table completed for its statement type plus governance approval
through the timelock ([governance.md](governance.md)).

### 4.2 The verification-only seam

The seam is deliberately minimal: a verifier receives a proof plus public inputs and returns a
boolean. No payout logic, no statement interpretation, and no privileged state live inside a
verifier — consumers bind the boolean to a specific on-chain meaning (for example, "this batch's
usage commitments are internally consistent"). Statements committed on-chain carry the
proof-system identifier so historical claims remain interpretable after any rotation (ADR-0015).

### 4.3 Interface and registry (implemented interface shape)

The interfaces below are declared verbatim in `contracts/src/interfaces/IZKVerifier.sol`
(statement type is an explicit first argument so one verifier can serve several statement types;
public inputs are `bytes32` commitments):

```solidity
interface IZKVerifier {
    /// @dev verification only: statement type + proof + public inputs -> bool. No business logic.
    function verify(
        bytes32 statementType,
        bytes calldata proof,
        bytes32[] calldata publicInputs
    ) external view returns (bool);
}

interface IZKVerifierRegistry {
    /// @notice Registers (or rotates) the verifier for a statement type.
    /// @dev Governance + timelock only in the real system; the candidate events
    ///      VerifierRegistered / VerifierRotated are NOT IMPLEMENTED (no registry contract).
    function registerVerifier(bytes32 statementType, address verifier) external;

    /// @notice Verifier bound to a statement type (address(0) if none).
    function verifierFor(bytes32 statementType) external view returns (address);

    /// @notice Fail-closed: false when no verifier is registered for the statement type.
    function verify(
        bytes32 statementType,
        bytes calldata proof,
        bytes32[] calldata publicInputs
    ) external view returns (bool);
}
```

Statement types reserved in v1 (enum `StatementType` plus `keccak256`-derived `STATEMENT_TYPE_*`
identifiers):

| Statement type | Meaning | Future consumer |
|---|---|---|
| `MEMBERSHIP` | provider eligibility / stake-threshold set membership | [provider-registry.md](provider-registry.md), [../zero-knowledge/membership-proofs.md](../zero-knowledge/membership-proofs.md) |
| `RANGE` | claimed usage lies within proved bounds | [settlement.md](settlement.md), [../zero-knowledge/range-proofs.md](../zero-knowledge/range-proofs.md) |
| `ACCOUNTING_BATCH` | aggregate usage commitment consistency for a batch | [accounting.md](accounting.md) §4.4, [../zero-knowledge/private-accounting.md](../zero-knowledge/private-accounting.md) |

A statement type with no registered verifier always resolves to **unverified**, and every consumer
must treat unverified as reject — a missing verifier can never make a proof pass by absence.

### 4.4 Registration and rotation governance

Registration and rotation are governance actions behind the timelock only
([governance.md](governance.md)); each rotation records the statement type, proof-system
identifier, verifier address, and activation block in events (candidate `VerifierRegistered` /
`VerifierRotated` — **NOT IMPLEMENTED**, since no registry contract exists to emit them).
Statement-type identifiers are part of the cryptographic suite registry (ADR-0018): swapping a proof
system behind a statement type is a registry rotation, not a protocol change.

### 4.5 Gas policy (bounded)

- **Calldata caps per statement type** (candidate values, set before any registration): proof and
  public-input sizes are capped so a batch cannot be inflated into an unbounded gas sink.
- **Measured before activated:** verification gas is measured on the pinned Subnet-EVM release and
  recorded in the ADR-0015 cost table before any verifier is registered for live use; no number is
  published as a measurement before it is one.
- **Bounded computation:** registered verifiers must complete within a recorded gas bound; no
  unbounded loops; the registry stores the bound with the registration so consumers can pre-check.
- **PQ honesty:** STARK-family verification is larger and costlier than pairing-SNARK verification
  (estimates, to be measured); elliptic-curve SNARKs are permitted only where PQ is explicitly not
  claimed and must be labeled non-PQ everywhere (ADR-0015).

### 4.6 Future circuits per SPEC-CANON §8

Eligibility/membership proofs, usage range proofs, and private accounting commitments are the
designed consumers ([../zero-knowledge/](../zero-knowledge/overview.md)); VPN0-inspired access
authorization remains optional, off by default, and deferred to Phase 9 — never a universal
domain whitelist (ADR-0014). All of these are **PROPOSED**; none has a circuit, and costs are
unmeasured.

## 5. Dependencies

Proof-system selection (ADR-0015, partly RESEARCH REQUIRED); governance timelock
([governance.md](governance.md)); suite identifiers (ADR-0018); Subnet-EVM gas model
([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)).

## 6. Security assumptions

Verifier soundness is a property of the proof system and circuit, reviewed before registration;
the registry adds no trust beyond governance integrity; no unverified proof can influence any
payout path.

## 7. Limitations

No circuit, verifier, cost table, or registration exists; proof-system finalization is partly
RESEARCH REQUIRED. ZK reduces per-session disclosure but does not anonymize the base
escrow/settlement graph ([../architecture/settlement-plane.md](../architecture/settlement-plane.md)
§4.3).

## 8. Test requirements

Registry acceptance and rejection vectors; unregistered-statement-type default rejection;
calldata-cap enforcement; rotation under timelock; gas-bound recording; negative tests proving no
payout path accepts an unverified proof
([../testing/contract-testing.md](../testing/contract-testing.md),
[../diagrams/zk-accounting.md](../diagrams/zk-accounting.md) §6).

## 9. Implementation status

**PROPOSED (interface only)** — `IZKVerifier` and `IZKVerifierRegistry` are declared in
`contracts/src/interfaces/IZKVerifier.sol`; no contract implements the registry, so `VerifierRegistered`/
`VerifierRotated` and `registerVerifier` are **NOT IMPLEMENTED**, and no application contract calls a
verifier. No circuits or verifiers exist; nothing is registered, benchmarked, audited, or deployed.
Final proof-system selection is **RESEARCH REQUIRED** in part (STARK-family direction preferred,
ADR-0015).

## 10. Related documents

- [accounting.md](accounting.md) · [settlement.md](settlement.md) · [disputes.md](disputes.md) ·
  [governance.md](governance.md) · [security.md](security.md)
- [../zero-knowledge/overview.md](../zero-knowledge/overview.md) ·
  [../zero-knowledge/proof-verification.md](../zero-knowledge/proof-verification.md) ·
  [../zero-knowledge/membership-proofs.md](../zero-knowledge/membership-proofs.md) ·
  [../zero-knowledge/range-proofs.md](../zero-knowledge/range-proofs.md) ·
  [../zero-knowledge/private-accounting.md](../zero-knowledge/private-accounting.md)
- [../diagrams/zk-accounting.md](../diagrams/zk-accounting.md)
- [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0014-vpn0-zk-authorization.md](../adr/0014-vpn0-zk-authorization.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 11. References

- ZK reference — https://zkproof.org/
- VPN0 paper — https://arxiv.org/abs/1910.00159
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
