# Proof Systems — Landscape, Candidate Families, Selection Criteria

**Status:** PROPOSED (selection RESEARCH REQUIRED) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §8 · **Decision:** [ADR-0015](../adr/0015-zk-proof-system.md)

## 1. Purpose

Fix the proof-system vocabulary for all StarsVPN ZK features: the SNARK/STARK landscape, why the
STARK family is the preferred direction where post-quantum plausibility matters, the backend
families to evaluate, and the selection criteria and honesty rules that govern any per-feature
choice. No backend is selected here.

## 2. Scope

Proof-system families and evaluation criteria only. Per-feature statements, circuits, and
attachment points live in the sibling documents; on-chain verification economics live in
[proof-verification.md](proof-verification.md).

## 3. Background & research

ADR-0015 sets the direction: STARK-family systems wherever the quantum-resistance claim matters to
the feature's purpose; elliptic-curve SNARKs permitted only where PQ is explicitly not claimed; no
trusted-setup ceremonies in v0.1.0; measured cost tables as a precondition of any activation.
[research/zero-knowledge.md](../research/zero-knowledge.md) carries the fundamentals under the
zkproof.org framing (taxonomy, setup, assumptions, evaluation criteria).

## 4. SNARK versus STARK — comparison

| Property | Elliptic-curve SNARK (Groth16/PLONK-style) | STARK-family (FRI-based, transparent) |
|---|---|---|
| Trusted setup | Yes — per-circuit (Groth16) or universal/updatable (PLONK) | **No** — transparent; public randomness only |
| Security basis | Elliptic-curve / pairing assumptions | Collision-resistant hashing (FRI-style low-degree proximity testing) |
| Proof size | Very small — well under 1 KB (estimate) | Larger — tens of KB (estimate) |
| Prover cost | Lower per constraint, in general (estimate) | Higher; dominated by hash computations (estimate) |
| Verifier cost | Cheap pairing checks where an EVM pairing precompile covers the curve | Higher; **no ZK-specific precompile exists on Subnet-EVM today** |
| Quantum resistance | **No** — Shor's algorithm breaks the curve assumptions; never label PQ | **PQ-plausible** — never to be labeled "PQ-secure" |

All size and cost figures are labeled estimates pending measurement (ADR-0015 cost tables); none is
a benchmark, and none may be quoted as one.

### 4.1 Why STARK-family is the preferred direction

- **Transparency** removes trusted-setup failure and coercion risk entirely — compatible with the
  no-ceremony v0.1.0 posture (ADR-0015).
- **Hash-based assumptions** are the only widely reviewed route to PQ plausibility in today's ZK
  landscape; the StarsVPN VPN suite is already PQ (FIPS 203/204/205, SPEC-CANON §5), so a
  hash-based proof direction is consistent with the product's security story
  ([quantum-resistance.md](quantum-resistance.md)).
- **Agility:** statement types carry proof-system identifiers (ADR-0018), so a STARK direction is a
  default, not a lock-in.

The trade-off, stated honestly: STARK proofs are larger and costlier to verify than pairing SNARKs,
and on Subnet-EVM verification gas is a first-class activation constraint
([proof-verification.md](proof-verification.md) §4.5).

### 4.2 Candidate backend families to evaluate

Families described generically; no vendor, library, or benchmark is endorsed, and none may be
inferred from this list:

1. **FRI-based STARKs** — hash-committed execution traces with FRI low-degree testing and
   Fiat–Shamir non-interactivity. Transparent; PQ-plausible direction. Evaluate: proof size against
   calldata caps, prover throughput on provider hardware, field and hash choices, implementation
   maturity and audit status.
2. **STARK wrapped in a pairing SNARK (composition)** — prove transparently, then compress the
   verification with a small SNARK over the STARK verifier for cheap on-chain checks. The wrapper
   re-introduces curve assumptions, so the composed proof is **non-PQ end-to-end** and must be
   labeled so wherever used.
3. **Bulletproofs-style inner-product range proofs** — trusted-setup-free, well-studied range
   proofs over elliptic curves. **Not post-quantum**; usable only where PQ is explicitly not
   claimed, and labeled non-PQ everywhere it appears
   ([range-proofs.md](range-proofs.md) §4.2).
4. **Lattice-based ZK** — plausibly PQ with attractive asymptotics; research-stage maturity; a
   watch-list item, not a v1 candidate ([quantum-resistance.md](quantum-resistance.md) §4).

### 4.3 Selection criteria (applied per feature)

1. Transparency — no ceremony for v0.1.0.
2. Honest PQ labeling — the system's actual assumptions, plus the evidence standard
   ([quantum-resistance.md](quantum-resistance.md) §5).
3. Verification cost on Subnet-EVM (gas) or at exits (CPU latency), measured before activation.
4. Prover cost on the prover the feature actually uses — provider server for accounting/eligibility
   proofs, client device for authorization proofs.
5. Proof size against statement-type calldata caps and bandwidth budgets.
6. Implementation maturity, review, and audit status of the candidate toolchain.
7. Circuit expressiveness for the feature's statement.
8. Suite-registry compatibility (ADR-0018): rotation without protocol redesign.

### 4.4 Mandatory per-feature cost table

Every feature must complete this table before activation; missing values mean RESEARCH REQUIRED
(ADR-0015):

| Field | Status |
|---|---|
| Proof system / trusted setup (or transparency) | RESEARCH REQUIRED per feature |
| Circuit / public inputs / private witnesses | defined per sibling document; RESEARCH REQUIRED |
| Prover cost / verifier cost / memory / proof size | RESEARCH REQUIRED — no benchmarks exist |
| Security assumptions / quantum-resistance status | per feature; PQ-plausible at best, evidence required |

## 5. Dependencies

ADR-0015 (direction, cost-table framework); ADR-0018 (suite identifiers);
[../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md) (STV gas model);
[../blockchain/subnet-evm.md](../blockchain/subnet-evm.md) (execution environment).

## 6. Security assumptions

Soundness of any chosen system rests on its documented assumptions — pairing/discrete-log for
curve SNARKs, collision resistance plus Fiat–Shamir for FRI-based STARKs; zero-knowledge depends on
circuit-level witness handling, so each circuit needs independent review. PQ status is a property of
the assumptions, never of a product label.

## 7. Limitations

No backend is selected for any feature; no benchmark, integration, or audit exists; the estimates
above are order-of-magnitude priors, not measurements. The rule stands: **no PQ claims without
evidence**.

## 8. Test requirements

Per-circuit soundness and completeness; prover timing on low-end client hardware where clients
prove; verifier gas measurement on the pinned Subnet-EVM release; tampered-witness rejection;
proof-size measurement against bandwidth budgets; documentation linting that no non-PQ system is
labeled PQ.

## 9. Implementation status

**PROPOSED** (direction and criteria) / **RESEARCH REQUIRED** (selection and all costs). Nothing is
selected, measured, implemented, or audited (SPEC-CANON §0).

## 10. Related documents

- [overview.md](overview.md) · [quantum-resistance.md](quantum-resistance.md) ·
  [proof-verification.md](proof-verification.md) · [range-proofs.md](range-proofs.md) ·
  [membership-proofs.md](membership-proofs.md) · [anonymous-credentials.md](anonymous-credentials.md) ·
  [private-accounting.md](private-accounting.md) · [payment-authorization.md](payment-authorization.md)
- [../research/zero-knowledge.md](../research/zero-knowledge.md) ·
  [../research/post-quantum.md](../research/post-quantum.md)
- [../contracts/zk-verification.md](../contracts/zk-verification.md)
- [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)
- [../SPEC.md](../SPEC.md) Part IX §19 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §8

## 11. References

- ZK reference — https://zkproof.org/
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- FIPS 205 (SLH-DSA — hash-based PQ context) — https://csrc.nist.gov/pubs/fips/205/final
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- VPN0 paper — https://arxiv.org/abs/1910.00159
