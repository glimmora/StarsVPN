# EVM Layer Diagram — Contract Inventory and Relationships

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose and scope

The Subnet-EVM contract inventory of the StarsVPN L1 and how the contracts relate: the
registry → staking → marketplace → escrow → vouchers → settlement → rewards → treasury chain,
governance and timelock above it, and the two pluggable seams (ERC-1271 adapter, ZK verifier
interface) plus the ACP-99 validator manager integration.

## 2. Contract inventory and relationships

```mermaid
flowchart LR
    GOV["Governance plus Timelock - multisig, parameter control, emergency pause"]
    REG["ProviderRegistry - identity, roles, eligibility"]
    STK["ProviderStaking - stake tiers, evidence-gated penalties"]
    MKT["Marketplace - quotes, exit policies"]
    ESC["Escrow - STV lock, budgets, refunds"]
    VCH["Vouchers - incremental client counters"]
    SET["Settlement - idempotent batches, fee split"]
    RW["ProviderRewards - provider, validator, reserve, ecosystem shares"]
    TRES["Treasury - parameter-controlled releases"]
    ADP["ERC-1271 adapter, Quill-ready"]
    ZKV["ZK verifier interface"]
    VMR["ValidatorManager integration, ACP-99"]

    REG -->|"eligibility data"| STK
    STK -->|"staked providers qualify"| MKT
    MKT -->|"route quote"| ESC
    ESC -->|"budget cap"| VCH
    VCH -->|"countersigned usage"| SET
    ESC -->|"release within cap"| SET
    SET -->|"payout split, candidate"| RW
    RW -->|"treasury and ecosystem shares"| TRES
    GOV -.->|"parameters, pause"| MKT
    GOV -.->|"parameters"| SET
    GOV -.->|"parameters"| STK
    ADP -.->|"smart-account signatures"| ESC
    ADP -.->|"smart-account signatures"| SET
    ZKV -.->|"membership proofs"| REG
    ZKV -.->|"range proofs, usage commitments"| SET
    VMR -.->|"validator set state"| GOV
```

## 3. Signature verification paths

```mermaid
flowchart LR
    AUTH["Payment or settlement authorization"]
    EOAS["EOA signature, ECDSA"]
    SAS["Smart-account signature"]
    ECR["ecrecover inside Escrow and Settlement"]
    ADP["ERC-1271 adapter"]
    QV["Quill Verifier path, once upstream ships"]
    RES["Verified result gates the on-chain action"]

    AUTH -->|"EOA path"| EOAS
    AUTH -->|"smart-account path"| SAS
    EOAS --> ECR
    SAS --> ADP
    ADP -.->|"ML-DSA precompile, upstream gated"| QV
    ECR --> RES
    ADP --> RES
```

## 4. What the diagrams show

The first diagram is the settlement-plane contract chain. `ProviderRegistry` anchors provider identity,
roles, and eligibility; `ProviderStaking` enforces stake tiers (candidate: Starter 100 / Verified 500 /
Professional 2,500 / Enterprise 10,000 STV, role-based minimums with exit highest) and evidence-gated
penalties with an appeal process. `Marketplace` turns eligibility into quotes and exit-selection policy
inputs; `Escrow` locks native STV session budgets; `Vouchers` defines the verification standard for
incrementally signed, strictly monotonic client counters; `Settlement` verifies batches idempotently
and applies the candidate split (providers 85% with role sub-split entry 20 / middle 25 / exit 55 of
the provider share, treasury 7%, validator rewards 3%, security reserve 3%, ecosystem 2%);
`ProviderRewards` and `Treasury` distribute the shares; Governance plus Timelock (launch posture:
multisig + timelock) controls parameters and holds the documented emergency pause. All contracts are
immutable-first with documented authorization for every administrative operation. The ValidatorManager
integration is the official ACP-99 contract pair used unmodified, fronted only by wrapper policy
contracts.

The second diagram shows how a payment or settlement authorization is actually verified. Classical
EOAs verify via `ecrecover` — quantum-vulnerable and always labeled CLASSICAL. Smart accounts verify
through the ERC-1271 adapter, which forwards to the account's validation logic; for Quill-compatible
accounts that path reaches the Quill Verifier and, once an official Subnet-EVM/libevm release ships
the ML-DSA precompile, post-quantum ML-DSA verification. The adapter is upgrade-ready so activation is
a configuration switch, not a redesign. The ZK verifier interface is the second seam: pluggable
verifiers for membership, range, and accounting-commitment proofs (proof-system direction
STARK-family preferred; elliptic-curve SNARKs are never labeled post-quantum).

## 5. Related documents

- [../architecture/evm.md](../architecture/evm.md) — authoritative execution-model decisions
- [../contracts/overview.md](../contracts/overview.md) · [../contracts/escrow.md](../contracts/escrow.md) · [../contracts/settlement.md](../contracts/settlement.md) · [../contracts/micropayments.md](../contracts/micropayments.md) · [../contracts/rewards.md](../contracts/rewards.md) · [../contracts/governance.md](../contracts/governance.md) · [../contracts/zk-verification.md](../contracts/zk-verification.md) · [../contracts/quill-integration.md](../contracts/quill-integration.md)
- [../quill/erc1271.md](../quill/erc1271.md) · [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)
- [../adr/0002-subnet-evm-selection.md](../adr/0002-subnet-evm-selection.md) · [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0016-micropayments.md](../adr/0016-micropayments.md) · [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- Companion packs: [quill.md](quill.md) · [settlement.md](settlement.md) · [zk-accounting.md](zk-accounting.md) · [payment-flow.md](payment-flow.md)

## 6. Test requirements

Foundry unit, fuzz, and invariant suites: settlement idempotency, duplicate-claim rejection, refund
correctness, split arithmetic, authorization verification per wallet tier, and adapter conformance
once the upstream precompile ships ([../testing/contract-testing.md](../testing/contract-testing.md),
[../testing/payment-testing.md](../testing/payment-testing.md)).

## 7. Implementation status

**PROPOSED** — the contract set is designed; `contracts/` contains a Foundry scaffold only. ERC-1271
adapter activation: **UPSTREAM DEPENDENCY** (Quill ML-DSA precompile). ZK verification: **PROPOSED**,
final proof-system selection **RESEARCH REQUIRED** in part. Nothing deployed, audited, or benchmarked.

## 8. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Quill — https://www.avalanche.com/quill
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- ZK reference — https://zkproof.org/
