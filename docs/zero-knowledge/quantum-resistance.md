# Quantum Resistance of ZK — Honesty Framework

**Status:** RESEARCH REQUIRED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §8 · **Decision:** [ADR-0015](../adr/0015-zk-proof-system.md)

## 1. Purpose

State, honestly, what is and is not quantum-resistant in the ZK landscape StarsVPN draws from: why
elliptic-curve SNARKs fall to a cryptographically relevant quantum computer (CRQC), why hash-based
STARKs are only *PQ-plausible*, what the lattice research direction offers, and the evidence
standard StarsVPN applies before any quantum-resistance claim. Current status: **RESEARCH
REQUIRED** — nothing in this repository meets that standard.

## 2. Scope

ZK proof systems only. VPN transport PQ (ML-KEM/ML-DSA/SLH-DSA, FIPS 203/204/205) is
[../cryptography/overview.md](../cryptography/overview.md); wallet PQ is
[../quill/overview.md](../quill/overview.md). Proof-system selection criteria are
[proof-systems.md](proof-systems.md).

## 3. Background & research

SPEC-CANON §8 and ADR-0015 fix the vocabulary rule: elliptic-curve SNARKs are **not**
post-quantum and must never be labeled so; STARK-family systems are hash-based and PQ-plausible —
never "PQ-secure". [research/post-quantum.md](../research/post-quantum.md) and the NIST PQC project
provide the standards context (FIPS 203/204/205); note the honest gap: **NIST standardizes PQ
KEM/signatures, not ZK proof systems** — no NIST-standardized general-purpose ZK proof system
exists today.

## 4. Analysis

### 4.1 Why elliptic-curve SNARKs fall to a CRQC

The soundness of Groth16/PLONK-style SNARKs rests on elliptic-curve and pairing assumptions
(discrete-log-type problems). Shor's algorithm solves discrete logarithms in polynomial time on a
sufficiently large quantum computer; a CRQC therefore breaks the underlying hardness and can
**forge proofs** — soundness is gone, not merely weakened. Two consequences for StarsVPN:

- Any QR claim for a curve-based SNARK is false, regardless of implementation quality.
- Trusted-setup systems carry an additional **classical** risk: whoever retains the ceremony's
  toxic waste can forge proofs with no quantum computer at all. This is a second reason the
  no-ceremony v0.1.0 posture (ADR-0015) exists.

### 4.2 Why hash-based STARKs are PQ-plausible (still requiring analysis)

FRI-based STARKs reduce security to the collision resistance of standard hash functions plus
low-degree-proximity properties of the committed codewords. Against quantum attackers, generic
hash search is limited to Grover's quadratic speedup, which parameter sizing can absorb — the same
general argument behind hash-based signatures (FIPS 205 context). But plausibility is not proof:

- concrete security reductions for FRI-style protocols and their exact hash choices remain an
  active cryptanalysis area;
- the Fiat–Shamir transform's security in the quantum setting is itself a research topic;
- parameter choices (field, hash output length, grinding security) must be checked per system.

Therefore the ceiling label for any STARK-family system in this corpus is **"PQ-plausible,
RESEARCH REQUIRED"** until the §5 evidence standard is met.

### 4.3 Lattice-based ZK — research direction

Lattice-based ZK constructions are plausibly PQ with attractive asymptotics (small keys/proofs),
and are the most credible long-term complement or successor to hash-based STARKs. Maturity is
insufficient for v1: ADR-0015 evaluated lattice ZK and rejected it for v0.1.0 while keeping it on
the watch list. StarsVPN tracks it as a **research direction only** — no lattice ZK backend exists
in any StarsVPN design today.

### 4.4 What a CRQC breaks, per ZK component (summary)

| Component | CRQC impact |
|---|---|
| Elliptic-curve SNARK proofs | **Forgeable** (Shor breaks curve assumptions) |
| Hash commitments / Merkle trees | Collision resistance Grover-weakened; mitigable by output-length sizing |
| FRI low-degree testing / Fiat–Shamir | Believed hard; concrete quantum analysis still required |
| Lattice-based ZK | Designed PQ goals; constructions not standardized, maturity low |
| Bulletproofs-style range proofs | **Forgeable** (elliptic-curve based — not PQ) |

### 4.5 The evidence standard before any QR claim

StarsVPN applies all of the following before any ZK component is labeled beyond
"PQ-plausible":

1. **Documented security reduction** for the specific system and parameters, reviewed by someone
   other than the author.
2. **Quantum analysis against known algorithms** (Shor, Grover and search variants), including
   hash output sizing and grinding margins.
3. **Independent review or audit** of the concrete implementation used — papers prove protocols,
   not code.
4. **Measured costs** on target hardware (the ADR-0015 cost table, completed).
5. **Label discipline:** until 1–4 hold, the only permitted labels are "PQ-plausible" or
   "RESEARCH REQUIRED"; "PQ-secure" is never written in this corpus for ZK. Documentation linting
   rejects any non-PQ system labeled PQ (ADR-0015 test requirements).

## 5. Dependencies

ADR-0015 (direction and label rules); ADR-0018 (suite registry — migration path when better
systems mature); [proof-systems.md](proof-systems.md) §4.3 (selection criterion 2); NIST PQC
standardization pace (external).

## 6. Security assumptions

None are claimable for ZK today — that is the point of this document. The assumptions each family
*claims* (curve pairs; hash collision resistance; lattice problems) are listed in
[proof-systems.md](proof-systems.md) §6 and must be re-evaluated at every system selection and every
verifier rotation ([proof-verification.md](proof-verification.md) §4.6).

## 7. Limitations

Future cryptanalysis can move any of these conclusions in either direction; labels are time-bound
and must be re-justified per feature and per backend rotation. This document deliberately claims
nothing beyond the corpus-wide honesty rules.

## 8. Test requirements

Documentation linting that no non-PQ system is labeled PQ anywhere in the corpus; QR-status label
re-check at every verifier registration/rotation event (candidate: rotation events carry an
explicit QR-status declaration); per-circuit cryptanalysis review before activation
([proof-systems.md](proof-systems.md) §8).

## 9. Implementation status

**RESEARCH REQUIRED** — no ZK system has been selected for any StarsVPN feature; no reduction,
quantum analysis, implementation review, or measurement exists. No feature may carry any label
stronger than "PQ-plausible" (SPEC-CANON §0, §8).

## 10. Related documents

- [overview.md](overview.md) · [proof-systems.md](proof-systems.md) ·
  [range-proofs.md](range-proofs.md) · [proof-verification.md](proof-verification.md) ·
  [payment-authorization.md](payment-authorization.md)
- [../research/post-quantum.md](../research/post-quantum.md) ·
  [../research/zero-knowledge.md](../research/zero-knowledge.md)
- [../cryptography/overview.md](../cryptography/overview.md) ·
  [../cryptography/cryptographic-agility.md](../cryptography/cryptographic-agility.md) ·
  [../quill/overview.md](../quill/overview.md)
- [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md) ·
  [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)
- [../SPEC.md](../SPEC.md) Part IX §19 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §8

## 11. References

- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA — hash-based PQ context) — https://csrc.nist.gov/pubs/fips/205/final
- ZK reference — https://zkproof.org/
