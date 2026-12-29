# Zero-Knowledge Proofs — Research Summary

**Status:** RESEARCH REQUIRED · **Feeds:** [ADR-0015](../adr/0015-zk-proof-system.md), [ADR-0014](../adr/0014-vpn0-zk-authorization.md) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §8

## Purpose and scope

Zero-knowledge fundamentals following the [zkproof.org](https://zkproof.org/) framing: SNARKs
versus STARKs, trusted setup, prover/verifier costs, membership and range proofs, and private
payments/accounting. States what StarsVPN may use ZK for and the quantum-resistance honesty rules.
VPN0's authorization pattern is detailed in [vpn0.md](vpn0.md) and ADR-0014.

## What it is

A zero-knowledge proof lets a prover convince a verifier that a statement is true while revealing
nothing beyond that fact. The three defining properties are **completeness** (true statements
prove), **soundness** (false statements cannot be proven, except with negligible probability), and
**zero-knowledge** (the verifier learns only the truth of the statement). Non-interactive
constructions typically apply the Fiat–Shamir transform.

## SNARKs versus STARKs

| Property | zk-SNARK (Groth16/PLONK-style) | zk-STARK |
|---|---|---|
| Trusted setup | Yes — per-circuit (Groth16) or universal/updatable (PLONK) | No — transparent (public randomness) |
| Proof size / verify cost | Very small proofs (well under 1 KB) and fast verification (approximate) | Larger proofs (tens of KB, estimate) and costlier verification |
| Security basis | Elliptic-curve / pairing assumptions | Collision-resistant hashing (FRI-style proximity testing) |
| Quantum resistance | **No** — Shor's algorithm breaks the curve assumptions | **Plausible** — hash-based; never to be labeled "PQ-secure" |

**Explicit rule (SPEC-CANON §8, ADR-0015): elliptic-curve SNARKs are not quantum-resistant and
must never be labeled so; STARKs are hash-based and PQ-plausible.**

## Core building blocks

- **Membership proofs:** commit a set into a Merkle root; the prover shows in zero knowledge that
  a hidden witness belongs to the set. Foundation for privacy-preserving whitelists and
  eligibility checks.
- **Range proofs:** prove a committed value lies within bounds (for example, 0 ≤ usage ≤ cap)
  without revealing the value. Established elliptic-curve range-proof systems exist; they are not
  PQ and inherit the labeling rule above.
- **Private payments/accounting:** hiding commitments plus nullifiers plus consistency proofs let
  a system demonstrate that balances and rules are respected without publishing per-session
  volumes — the pattern behind private-payment designs.

## What StarsVPN may use ZK for (ADR-0015; all PROPOSED)

- **Provider eligibility/membership proofs** — prove registry membership and stake thresholds
  without leaking more than the eligibility decision.
- **Range proofs on usage** — batch-settlement claims whose byte/minute totals stay within escrow
  bounds without exposing per-session volumes (ADR-0016/ADR-0017 consumers).
- **Private accounting commitments** — settlement state commitments verifiable on-chain without
  publishing activity.
- **Optional VPN0-inspired access authorization** ([ADR-0014](../adr/0014-vpn0-zk-authorization.md),
  deferred to Phase 9): prove a destination is inside an authorized set, revealing only the
  allow/deny decision. **Never a universal domain whitelist** — opt-in per deployment, off by
  default.

Every feature must document system, trusted setup, circuit, public inputs, witnesses, costs,
assumptions, and quantum-resistance status before activation (SPEC-CANON §8); missing values
mean **RESEARCH REQUIRED**.

## What StarsVPN rejects

A ZK-everywhere architecture; trusted-setup ceremonies for v0.1.0; SNARKs labeled
post-quantum; universal domain whitelists; activating any feature before measuring on-chain
verification cost on Subnet-EVM (no ZK precompile exists today).

## Open questions

Per-feature proof-system selection (STARK-family where PQ plausibility matters; curve SNARKs
only where PQ is explicitly not claimed); verification gas on Subnet-EVM without a precompile;
prover cost on mobile clients; circuit-level witness-leakage review; maturity of lattice-based
ZK.

## Implementation status

**RESEARCH REQUIRED** — the direction and documentation framework are canonical (ADR-0015), but
no system is selected per feature, no circuit exists, and no costs are measured. All ZK features
remain `PROPOSED` per SPEC-CANON §0.

## Related documents

- [vpn0.md](vpn0.md) · [post-quantum.md](post-quantum.md) · [comparative-analysis.md](comparative-analysis.md) ·
  [research-gaps.md](research-gaps.md)
- [ADR-0014 — VPN0 ZK authorization](../adr/0014-vpn0-zk-authorization.md) ·
  [ADR-0015 — ZK proof system](../adr/0015-zk-proof-system.md) ·
  [ADR-0016 — Micropayments](../adr/0016-micropayments.md) ·
  [ADR-0017 — Escrow and settlement](../adr/0017-escrow-and-settlement.md)
- [ZK verification](../contracts/zk-verification.md) (corpus plan)
- [SPEC-CANON.md](../../SPEC-CANON.md) §8

## References

- zkproof.org — https://zkproof.org/
- VPN0 paper — https://arxiv.org/abs/1910.00159
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
