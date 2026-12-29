# ADR-0015: Zero-Knowledge Proof-System Direction

- **Status:** Accepted, canonical for v0.1.0
- **Date:** 2026-12-19
- **Purpose / Scope:** Sets the proof-system direction for all StarsVPN ZK features (provider
  eligibility/membership proofs, range proofs on usage, private accounting commitments, optional
  VPN0-inspired authorization — SPEC-CANON §8), the mandatory per-feature documentation framework,
  and the honesty rules for quantum-resistance labels. Per master spec Part IX §19 and §20.

## Problem

StarsVPN has several planned ZK features with different cost/privacy/security needs. Proof
systems differ radically in trusted setup, proof size, prover/verifier cost, and — decisively for
this project — quantum-resistance assumptions. A wrong or dishonestly-labeled choice would either
fake a "post-quantum" claim (elliptic-curve SNARKs are *not* PQ) or lock the network into a
trusted-setup ceremony incompatible with its governance posture.

## Requirements

- ZK is used selectively; every feature must document: proof system, trusted setup, circuit,
  public inputs, private witnesses, prover cost, verifier cost, memory usage, proof size,
  security assumptions, quantum-resistance status (master spec Part IX §19).
- Where a "post-quantum plausible" claim matters, the system must rest on hash-based/transparent
  assumptions; elliptic-curve SNARKs must never be labeled PQ.
- No claim of quantum resistance without evidence; unimplemented features are `PROPOSED`.
- Verification must be feasible on Subnet-EVM (no ZK-specific precompile exists today) or at exits
  within latency budgets; costs must be measured before activation.

## Research

- **zkproof.org** (https://zkproof.org/): community reference for proof-system taxonomy,
  security-assumption discipline, and evaluation criteria.
- **STARK-family (transparency and hash-based security):** transparent setup (no trusted
  ceremony), security reducible to collision-resistant hash function assumptions (FRI-style
  proximity testing), plausibly post-quantum because no elliptic-curve discrete-log assumption
  is used; trade-offs: larger proofs and higher verification cost than pairing SNARKs.
- **Groth16/PLONK-style elliptic-curve SNARKs:** very small proofs and cheap verification
  (pairings), but their security rests on elliptic-curve assumptions broken by a
  quantum-capable adversary (Shor); Groth16 additionally requires a per-circuit trusted setup,
  PLONK a universal one. **These systems are not post-quantum and must never be labeled as such.**
- ZK use cases enumerated in the corpus: anonymous provider eligibility, membership and
  stake-threshold proofs, range proofs on usage, private accounting/settlement commitments,
  optional VPN0-style authorization (ADR-0014), private payment authorization.

## Alternatives considered

1. One pairing-based SNARK everywhere — smallest proofs/cheapest verification, but PQ-dishonest
   for a project that markets PQ defenses, and requires trusted setups.
2. One STARK-family system everywhere — transparent and PQ-plausible, but large proofs and
   on-chain verification cost may make small frequent proofs (per-batch usage ranges) expensive
   without a verifier precompile.
3. No ZK at all — dropped §8 features (private accounting, eligibility proofs); rejected.
4. Lattice-based ZK schemes — plausibly PQ with small keys; rejected for v0.1.0 as
   research-stage, to be watched.

## Decision

- **Direction, not a single pick:** STARK-family systems are preferred wherever the
  quantum-resistance claim matters to the feature's purpose — long-lived commitments,
  VPN0-style authorization, any proof whose security horizon spans the PQ transition.
- **Curve-based SNARKs (Groth16/PLONK-style) are permitted only where PQ is explicitly not
  claimed** and their strengths dominate — e.g., short-lived usage range proofs inside a
  settlement batch — and must be labeled non-PQ in every user- and developer-facing document.
- **Per-feature cost-table framework is mandatory.** Every ZK feature ships a table with the
  SPEC-CANON §8 fields (system, trusted setup, circuit, public inputs, witnesses, prover cost,
  verifier cost, memory, proof size, assumptions, QR status) before activation; empty tables are
  not acceptable — missing values mean `RESEARCH REQUIRED`.
- **On-chain verification is a first-class constraint:** no feature may be activated until its
  verification cost on Subnet-EVM (gas, or exit CPU latency) is measured; a dedicated verifier
  precompile would be an upstream/canonical-protocol change requiring its own ADR.
- **No trusted-setup ceremonies for v0.1.0.** If a ceremony-based system is ever justified, it
  requires governance approval and a documented ceremony procedure.

## Security consequences

Transparency removes trusted-setup failure and coercion risk from the STARK path. Hash-based
assumptions rest on standard, well-studied hash functions; that plausibility is not a proof of
quantum safety and must be stated as "PQ-plausible", never "PQ-secure". Circuit-level witness
leakage remains possible regardless of system — each circuit needs review.

## Privacy consequences

Proof systems do not create privacy by themselves: circuits must minimize public inputs and be
audited against witness leakage. STARK verification metadata (e.g., statement digests) must not
embed per-session identifiers that could correlate users on-chain.

## Performance consequences

STARK proofs are larger and costlier to verify than pairing SNARKs (estimate: tens of kilobytes
vs under a kilobyte; to be measured, not claimed); prover cost on mobile clients is the primary
open risk for client-generated proofs (ADR-0014). Batch verification and aggregation are
research items.

## Economic consequences

On-chain verification gas is a real recurring cost; features must price it in before activation.
Mixing systems raises engineering overhead (two toolchains); the per-feature cost table makes the
trade-off explicit per feature instead of paying one-size-fits-all.

## Migration requirements

Proof-system identifiers are part of the cryptographic suite registry (ADR-0018); swapping a
feature's system is a registry update plus new cost tables, not a protocol redesign. Statements
committed on-chain must include the proof-system version so historical claims remain interpretable.

## Rejected alternatives

- Pairing-SNARK-only stack (PQ-dishonest labels; trusted setups).
- STARK-only mandate without cost measurement (verification economics unproven).
- Lattice ZK for v0.1.0 (insufficient maturity).
- Claiming any SNARK is quantum-resistant (forbidden by SPEC-CANON §8).

## Test requirements

Proof soundness and completeness per circuit; verifier gas measurement on Subnet-EVM; prover
time on low-end client hardware; tampered-witness rejection; proof-size measurement against
bandwidth budgets; QR-status label checks in documentation linting (no non-PQ system labeled PQ).

## Related ADRs/documents

- [ADR-0014 — VPN0 ZK authorization](0014-vpn0-zk-authorization.md) — first candidate consumer.
- [ADR-0016 — Micropayments](0016-micropayments.md) and
  [ADR-0017 — Escrow and settlement](0017-escrow-and-settlement.md) — private accounting consumers.
- [ADR-0018 — Cryptographic agility](0018-cryptographic-agility.md) — registry integration.
- [../SPEC.md](../SPEC.md) Part IX §19–§20; [../../SPEC-CANON.md](../../SPEC-CANON.md) §8.

## Implementation status

**RESEARCH REQUIRED** — direction and documentation framework are canonical for v0.1.0, but no
system has been selected per feature, no circuit exists, no costs have been measured. All ZK
features remain `PROPOSED` or `RESEARCH REQUIRED` per SPEC-CANON §0.

## References

- zkproof.org — https://zkproof.org/
- VPN0 paper — https://arxiv.org/abs/1910.00159
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- FIPS 205 (SLH-DSA, for hash-based defense-in-depth context) — https://csrc.nist.gov/pubs/fips/205/final
