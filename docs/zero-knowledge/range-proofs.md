# Range Proofs on Usage — Bounding Claims to Escrow Caps

**Status:** PROPOSED (constructions and costs RESEARCH REQUIRED) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7, §8 · **Decisions:** [ADR-0015](../adr/0015-zk-proof-system.md), [ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Specify how StarsVPN would prove that settled usage lies within [0, escrow cap] without revealing
the exact byte and minute totals: the statement, candidate constructions, where the proof attaches
in the accounting pipeline, the costs framework, and why v1 defers it.

## 2. Scope

Usage-bound statements only. Sum consistency across a batch is
[private-accounting.md](private-accounting.md); the on-chain seam is
[proof-verification.md](proof-verification.md); escrow caps come from
[../contracts/escrow.md](../contracts/escrow.md); the accounting pipeline is
[../contracts/accounting.md](../contracts/accounting.md).

## 3. Background & research

ADR-0016 makes usage range proofs an explicit option: "range proofs over aggregated usage may
compress dispute evidence without exposing per-session records." ADR-0017 requires aggregate-only
on-chain settlement with escrow-cap enforcement as a contract invariant.
[research/zero-knowledge.md](../research/zero-knowledge.md) records the building block and the
labeling rule: established elliptic-curve range-proof systems are **not** post-quantum.

## 4. Design

### 4.1 Statement

For an aggregate usage claim over a batch (bytes `b`, minutes `m`), committed as a salted hash
commitment (construction in [private-accounting.md](private-accounting.md) §4.1), prove:

- `0 ≤ b ≤ B_cap` and `0 ≤ m ≤ M_cap`, where the caps are the session escrow caps (plus the
  candidate escrow buffer per [../contracts/escrow.md](../contracts/escrow.md)) bound to the claim;
- knowledge of the commitment opening (the values and salts).

**Public inputs:** commitment(s), cap(s), batch/settlement identifier. **Private witness:** the
usage values, the salts. What the proof hides: exact per-claim bytes and minutes. What it reveals:
that the claim cannot exceed escrow — the property the v1 contract already enforces in the clear.

### 4.2 Candidate constructions

- **STARK-based (candidate, preferred direction):** the circuit decomposes each committed value
  into bits and proves bounds and commitment consistency via hash checks. Transparent setup;
  PQ-plausible per ADR-0015, which matters here because settlement claims and their dispute
  evidence may need to remain interpretable across the PQ transition.
- **Bulletproofs-style (noted, non-PQ):** trusted-setup-free, well-studied elliptic-curve range
  proofs with small proofs. **They are not post-quantum** — usable only if a feature explicitly
  disclaims PQ, and they must be labeled non-PQ everywhere they appear
  ([proof-systems.md](proof-systems.md) §4.2, [quantum-resistance.md](quantum-resistance.md)).

Both constructions are candidates; neither is selected; no benchmark exists for either in this
corpus. Per ADR-0015, the per-feature cost table (proof system, trusted setup, circuit, public
inputs, witnesses, prover cost, verifier cost, memory, proof size, assumptions, QR status) must be
completed before any activation — today every cell is RESEARCH REQUIRED.

### 4.3 Where range proofs attach in the accounting pipeline

1. Usage is measured per session; providers issue ML-DSA-65 receipts; clients counter-sign
   vouchers ([../contracts/accounting.md](../contracts/accounting.md) §4.1–§4.2).
2. Accounting assembles per-provider settlement claims with aggregate usage and unique settlement
   IDs ([../contracts/accounting.md](../contracts/accounting.md) §4.3). The **cap check** is the
   attachment point: in the v1 default path the contract performs it in the clear over published
   aggregates; in the optional ZK path the provider publishes commitments plus a `RANGE` proof
   instead of raw values.
3. The Settlement contract consumes the proof through the `IZKVerifier` registry (`RANGE`
   statement type, [../contracts/zk-verification.md](../contracts/zk-verification.md) §4.3);
   an unregistered verifier or failed proof is a rejection — never a pass.

The ZK path is a privacy-compression layer over settlement, never a prerequisite for it: v1
settlement works entirely without range proofs.

### 4.4 Costs framework

- **Prover cost:** borne by provider infrastructure (server-class hardware, less constrained than
  clients — clients never generate these proofs). Unmeasured.
- **Verifier cost:** on-chain gas on Subnet-EVM, the activation gate; no ZK precompile exists
  today (ADR-0015). Unmeasured.
- **Proof size:** counts against the `RANGE` statement-type calldata caps
  ([proof-verification.md](proof-verification.md) §4.5). Unmeasured.
- **Aggregation:** proving many claims inside one proof (batched ranges) is a research item; it
  trades larger circuits for fewer on-chain verifications. No design is claimed.

### 4.5 Why v1 defers it

The v1 default path (plain voucher + receipt verification with explicit on-chain cap arithmetic,
[../contracts/accounting.md](../contracts/accounting.md) §4.4) delivers the same economic guarantee
without any circuit; the ZK path's benefit is disclosure reduction, which does not justify unmeasured
gas and unaudited circuits at launch (ADR-0015 activation preconditions).

## 5. Dependencies

[../contracts/escrow.md](../contracts/escrow.md) (caps); [../contracts/accounting.md](../contracts/accounting.md)
(pipeline); [../contracts/settlement.md](../contracts/settlement.md) (consumer);
[proof-verification.md](proof-verification.md); [private-accounting.md](private-accounting.md)
(commitments); ADR-0018 (suite identifiers).

## 6. Security assumptions

Commitment binding and hiding (salt entropy, [private-accounting.md](private-accounting.md) §6);
proof-system soundness for the chosen construction; cap semantics pinned in public inputs so a
proof bound to one claim's caps cannot be replayed against another.

## 7. Limitations

A range proof bounds a claim but does not by itself prove the claim's composition — sum
consistency is a separate statement ([private-accounting.md](private-accounting.md)); the dispute
path may still demand raw receipts as objective evidence
([../contracts/disputes.md](../contracts/disputes.md)), partially re-exposing what the proof hid —
an honest, unresolved tension. No circuit, backend selection, or measured cost exists.

## 8. Test requirements

Values at, above, and below bounds; negative-bound and overflow inputs rejected; commitment-binding
violation rejected; cap-pinning (public input binding) enforced; verification-gas measurement on
the pinned Subnet-EVM release; composition vectors with `ACCOUNTING_BATCH`
([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** — statement and attachment points designed; constructions, circuits, and all costs
are **RESEARCH REQUIRED** (ADR-0015). Nothing is implemented or measured.

## 10. Related documents

- [overview.md](overview.md) · [proof-systems.md](proof-systems.md) ·
  [private-accounting.md](private-accounting.md) · [proof-verification.md](proof-verification.md) ·
  [quantum-resistance.md](quantum-resistance.md)
- [../contracts/accounting.md](../contracts/accounting.md) ·
  [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/escrow.md](../contracts/escrow.md) ·
  [../contracts/zk-verification.md](../contracts/zk-verification.md)
- [../diagrams/zk-accounting.md](../diagrams/zk-accounting.md)
- [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../SPEC.md](../SPEC.md) Part IX §19–§20 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §7, §8

## 11. References

- ZK reference — https://zkproof.org/
- VPN0 paper — https://arxiv.org/abs/1910.00159
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
