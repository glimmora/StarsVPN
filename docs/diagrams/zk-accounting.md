# ZK Accounting Diagram — Commitments, Optional Proofs, Verifier Registry

**Status:** PROPOSED (proof-system direction partly RESEARCH REQUIRED) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §8

## 1. Purpose and scope

Selective zero-knowledge usage for privacy-preserving accounting: usage commitments, optional range and
membership proofs, and the pluggable verifier registry — with the honest limits stated in the diagram
itself (payment-graph correlation is reduced, not eliminated).

## 2. Commitment and proof flow

```mermaid
flowchart LR
    US["Measured usage per session - bytes and minutes, off-chain"]
    CM["Usage commitment - aggregate commitment, no per-session rows on-chain"]
    RP["Optional range proof - claimed usage within bounds"]
    MP["Optional membership proof - provider eligibility set"]
    VR["Verifier registry - pluggable verifier contracts"]
    SC["Settlement and registry contracts consume verified results"]
    LIM["Residual - payment-graph correlation is reduced, not eliminated"]

    US -->|"commit"| CM
    CM -.->|"optional"| RP
    CM -.->|"optional"| MP
    RP -->|"verify"| VR
    MP -->|"verify"| VR
    VR -->|"pass or reject"| SC
    SC -.->|"honest limit"| LIM
```

## 3. Optional proofs in dispute compression

```mermaid
flowchart TB
    DD["Dispute over a settlement batch"]
    EV["Objective evidence - receipts, escrow cap, duplicate claims"]
    ZC["Optional ZK compression - prove batch consistency without per-session disclosure"]
    RC["Range proof bounds the claimed usage"]
    DA["Dispute path verifies via the verifier registry"]
    OUT["Outcome - payout stands, adjusts, or penalizes with appeal"]

    DD -->|"requires"| EV
    EV -->|"optional path"| ZC
    ZC --> RC
    ZC -->|"proof plus public inputs"| DA
    EV -->|"direct path"| DA
    DA --> OUT
```

## 4. What the diagrams show

ZK is used selectively, never as a blanket replacement for the escrow flow: usage appears on-chain only
as signature-verified aggregates, and commitments let parties bind themselves to measured usage without
publishing per-session rows. Optional **range proofs** bound claimed usage (preventing inflated
claims); optional **membership proofs** demonstrate provider eligibility without revealing the full
eligibility set. VPN0-inspired access authorization is tracked as an option — never a universal domain
whitelist. The **verifier registry** is the pluggable seam: concrete verifiers register behind a stable
interface and are swapped only through timelocked governance, matching the cryptographic-agility ADR.
Direction: STARK-family proof systems (hash-based, transparent setup) are preferred where
post-quantum plausibility matters; elliptic-curve SNARKs are **not** post-quantum and are never labeled
so. Every ZK feature must document system, trusted setup (or transparency), circuit, public inputs,
witnesses, costs, assumptions, and quantum-resistance status — none of that exists yet, so final
proof-system selection is partly RESEARCH REQUIRED. The `LIM` node is the honest limit, kept visible in
the diagram: the escrow-lock transaction links a wallet to an amount and a time; settlement and refunds
link wallets to providers. A determined observer correlating chain activity with observed traffic
timing and volume learns more than the design claims to hide. Commitments, batching, and optional
relayer patterns reduce but do not eliminate this correlation, and ZK does not anonymize the base
escrow/refund flow.

## 5. Related documents

- [../zero-knowledge/overview.md](../zero-knowledge/overview.md) · [../zero-knowledge/private-accounting.md](../zero-knowledge/private-accounting.md) · [../zero-knowledge/range-proofs.md](../zero-knowledge/range-proofs.md) · [../zero-knowledge/membership-proofs.md](../zero-knowledge/membership-proofs.md) · [../zero-knowledge/proof-verification.md](../zero-knowledge/proof-verification.md) · [../zero-knowledge/quantum-resistance.md](../zero-knowledge/quantum-resistance.md)
- [../contracts/zk-verification.md](../contracts/zk-verification.md)
- [../adr/0014-vpn0-zk-authorization.md](../adr/0014-vpn0-zk-authorization.md) · [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) — §4.3 privacy limits
- Companion packs: [settlement.md](settlement.md) · [evm.md](evm.md) · [payment-flow.md](payment-flow.md)

## 6. Test requirements

Verifier-registry swap under timelock; proof acceptance and rejection vectors per proof type;
commitment binding and hiding properties; no path may let an unverified proof influence a payout
([../testing/contract-testing.md](../testing/contract-testing.md)).

## 7. Implementation status

**PROPOSED** — no circuits, commitments, or verifiers exist; nothing is benchmarked. Proof-system
finalization is **RESEARCH REQUIRED** in part (STARK-family direction preferred) per
[SPEC-CANON.md](../../SPEC-CANON.md) §8.

## 8. References

- ZK reference — https://zkproof.org/
- VPN0 (access authorization context) — https://arxiv.org/abs/1910.00159
- FIPS 203 (post-quantum context) — https://csrc.nist.gov/pubs/fips/203/final
- Subnet-EVM (execution environment) — https://github.com/ava-labs/subnet-evm
