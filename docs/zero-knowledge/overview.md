# Zero-Knowledge Overview — Selective Use, Honesty Policy, Directory Index

**Status:** PROPOSED (proof-system selection partly RESEARCH REQUIRED) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §8 · **Decisions:** [ADR-0014](../adr/0014-vpn0-zk-authorization.md), [ADR-0015](../adr/0015-zk-proof-system.md)

## 1. Purpose

State where zero-knowledge proofs (ZK) are used in StarsVPN, where they are explicitly **not**
used, the honesty policy that governs every ZK claim, and index the nine documents of this
directory.

## 2. Scope

Policy and navigation only. Per-feature designs live in the sibling documents; the on-chain
verification seam is specified in [../contracts/zk-verification.md](../contracts/zk-verification.md)
and mirrored from the ZK side in [proof-verification.md](proof-verification.md).

## 3. Background & research

A zero-knowledge proof convinces a verifier that a statement is true while revealing nothing beyond
that truth (completeness, soundness, zero-knowledge).
[research/zero-knowledge.md](../research/zero-knowledge.md) summarizes the fundamentals;
[ADR-0015](../adr/0015-zk-proof-system.md) fixes the proof-system direction (STARK-family preferred
where post-quantum plausibility matters) and the mandatory per-feature documentation framework.
On the contracts side, v1 ships the `IZKVerifier` interface and verifier-registry design only — no
circuits exist (SPEC-CANON §8).

## 4. Design — where ZK helps

Three consumer areas, each an optional layer over a non-ZK baseline that functions without it:

1. **Private provider eligibility** — prove "registered, staked at or above a tier, not suspended"
   without revealing which registry account:
   [anonymous-credentials.md](anonymous-credentials.md) (credential sketch) on the Merkle
   foundation of [membership-proofs.md](membership-proofs.md).
2. **Privacy-preserving accounting** — commit to measured usage and prove bounds and batch
   consistency without per-session disclosure: [range-proofs.md](range-proofs.md) and
   [private-accounting.md](private-accounting.md), consumed by batch settlement
   ([../contracts/accounting.md](../contracts/accounting.md) §4.4).
3. **Optional access authorization** — VPN0-inspired, Phase 9 candidate, off by default:
   [payment-authorization.md](payment-authorization.md).

```mermaid
flowchart LR
  REG["ProviderRegistry - eligibility set"] --> MP["Membership proofs"]
  MP --> AC["Anonymous credentials"]
  USG["Measured usage - off-chain"] --> CM["Salted usage commitments"]
  CM --> RP["Range proofs"]
  CM --> BP["Batch consistency proofs"]
  AC --> VR["IZKVerifier registry - on-chain seam"]
  RP --> VR
  BP --> VR
  AUTH["Authorization proof - optional, Phase 9"] --> EX["Exit verifies at session setup - never on-chain"]
```

## 5. Where ZK is not used

- **VPN data plane crypto.** Circuit encryption is symmetric onion layering over PQ key
  establishment (SPEC-CANON §5); no proof system runs on the packet path, and none is needed there.
- **Consensus.** StarsVPN L1 consensus is Snowman-family consensus via Subnet-EVM — not a
  validity-rollup or proof-carrying system, and none is planned
  ([../blockchain/consensus.md](../blockchain/consensus.md)).
- **Universal domain whitelisting.** Forbidden by SPEC-CANON §8 and ADR-0014: authorization is
  opt-in per deployment, off by default, and never an on-chain domain list.
- **Per-packet or per-session on-chain activity.** Proof verification attaches at most to batched
  settlement claims or session setup (ADR-0019,
  [../architecture/data-plane.md](../architecture/data-plane.md)).

## 6. Honesty policy

Every ZK feature must document, before activation: proof system, trusted setup (or transparency),
circuit, public inputs, private witnesses, prover cost, verifier cost, memory usage, proof size,
security assumptions, quantum-resistance status (SPEC-CANON §8). Three hard rules:

- **No post-quantum claim without evidence.** Elliptic-curve SNARKs are not post-quantum and are
  never labeled so; hash-based STARK-family systems are "PQ-plausible" until the evidence standard
  of [quantum-resistance.md](quantum-resistance.md) §5 is met.
- **No activation before measurement.** Verification gas on Subnet-EVM (no ZK-specific precompile
  exists today) or exit CPU latency must be measured first (ADR-0015); missing values mean
  RESEARCH REQUIRED, never silence.
- **ZK is not anonymity.** Multi-hop VPN does not guarantee anonymity against a global passive
  adversary (SPEC-CANON §6). ZK reduces per-session disclosure; it does not anonymize the escrow
  and settlement graph ([private-accounting.md](private-accounting.md) §7).

## 7. Limitations

Nothing in this directory is implemented: no circuit, prover, registered verifier, benchmark, or
audit exists. v1 ships the `IZKVerifier` interface and registry design only
([proof-verification.md](proof-verification.md) §4.1).

## 8. Test requirements

Per-feature test requirements live in each sibling document. Corpus-wide: documentation linting
that rejects any non-PQ system labeled post-quantum (ADR-0015), and registry tests proving no
payout path accepts an unverified proof
([../contracts/zk-verification.md](../contracts/zk-verification.md) §8).

## 9. Directory index

| Document | Content |
|---|---|
| [proof-systems.md](proof-systems.md) | SNARK vs STARK landscape, candidate families, selection criteria, no-PQ-claims rule |
| [anonymous-credentials.md](anonymous-credentials.md) | Anonymous provider eligibility credentials — design sketch, issuance/revocation, v1 deferral |
| [membership-proofs.md](membership-proofs.md) | Merkle commitment over the provider registry, root management, proof flow, gas, cadence |
| [range-proofs.md](range-proofs.md) | Usage bounds within [0, escrow cap], candidate constructions, pipeline attachment |
| [private-accounting.md](private-accounting.md) | Usage commitments, batch consistency proofs, nullifiers, residual correlation risks |
| [payment-authorization.md](payment-authorization.md) | VPN0-inspired optional authorization — Phase 9 candidate, never a universal whitelist |
| [proof-verification.md](proof-verification.md) | `IZKVerifier` registry, verification-only seam, gas bounds, upgrade path |
| [quantum-resistance.md](quantum-resistance.md) | QR honesty: why EC SNARKs fall, why STARKs are PQ-plausible, evidence standard |

## 10. Implementation status

**PROPOSED** — designs only; proof-system selection and all costs are **RESEARCH REQUIRED**
(ADR-0015). Nothing is implemented, benchmarked, audited, or deployed (SPEC-CANON §0).

## 11. Related documents

- All eight sibling documents (index in §9)
- [../contracts/zk-verification.md](../contracts/zk-verification.md) ·
  [../contracts/accounting.md](../contracts/accounting.md) ·
  [../contracts/provider-registry.md](../contracts/provider-registry.md)
- [../diagrams/zk-accounting.md](../diagrams/zk-accounting.md)
- [../research/zero-knowledge.md](../research/zero-knowledge.md) ·
  [../research/post-quantum.md](../research/post-quantum.md) ·
  [../research/vpn0.md](../research/vpn0.md)
- [../adr/0014-vpn0-zk-authorization.md](../adr/0014-vpn0-zk-authorization.md) ·
  [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)
- [../SPEC.md](../SPEC.md) Part IX §18–§20 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §0, §8

## 12. References

- ZK reference — https://zkproof.org/
- VPN0 paper — https://arxiv.org/abs/1910.00159
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
