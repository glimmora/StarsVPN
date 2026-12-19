# Quill in StarsVPN — Overview

**Status:** UPSTREAM DEPENDENCY · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §3 · **Decision:** [ADR-0007](../adr/0007-quill-integration.md)

## 1. Purpose

This is the entry point to `docs/quill/`. It defines what Quill is in the StarsVPN context, why StarsVPN adopts Avalanche's official post-quantum smart-account architecture instead of inventing a competing one, what is honestly true today (design only; nothing active, deployed, or audited), and where each part of the design is documented.

## 2. Scope

Blockchain **account authorization** on the StarsVPN L1 only: how users, treasuries, and administrative roles sign, and how signatures are verified on-chain. VPN transport cryptography (per-hop keys, handshakes, AEAD) is independent of Quill and lives in [../cryptography/overview.md](../cryptography/overview.md); see [ADR-0019](../adr/0019-blockchain-vpn-separation.md) and [ADR-0010](../adr/0010-vpn-transport.md).

## 3. Background & research

Avalanche introduced **Quill** as its post-quantum smart-account architecture. It has five parts: (1) a **Quill Key** — an ML-DSA (FIPS 204) key pair; (2) an **ML-DSA EVM precompile** for on-chain verification (upstream engineering: ava-labs/libevm PR #329, with a published working proof of concept); (3) **Quill Verifier** contracts that cryptographically bind an address to its ML-DSA public key; (4) **ERC-1271** (EIP-1271) contract signature validation; and (5) **Safe smart-account integration**, where a Quill Verifier can act as a Safe owner. Classical EVM accounts (ECDSA) are breakable by a sufficiently large quantum computer; Quill is Avalanche's official answer, which is why StarsVPN tracks it rather than competing with it.

## 4. Design

### 4.1 What StarsVPN builds around Quill

```mermaid
flowchart LR
    QK["Quill Key - ML-DSA-65 (candidate)"] --> SIG["ML-DSA signature"]
    SIG --> V["Verification - official precompile when it ships"]
    V --> QV["Quill Verifier - immutable address-to-key binding"]
    QV --> E["ERC-1271 validation"]
    E --> C["Safe smart accounts and consumer contracts"]
```

- **Adopt, do not fork:** official verifier semantics, official precompile, official interfaces ([quill-verifier.md](quill-verifier.md), [mldsa-precompile.md](mldsa-precompile.md)).
- **Adapters first:** upgrade-ready ERC-1271 adapters so activation is a switch, not a redesign ([erc1271.md](erc1271.md), [architecture.md](architecture.md)).
- **Honest tiers:** every wallet surface shows `CLASSICAL`, `HYBRID`, or `POST-QUANTUM SMART ACCOUNT` ([smart-account.md](smart-account.md)).
- **Planned migration:** user-authorized, asset-preserving, tested before any mainnet claim ([wallet-migration.md](wallet-migration.md), [recovery.md](recovery.md)).
- **Watch upstream:** monitoring and a release pipeline with no automatic consensus activation ([upstream-compatibility.md](upstream-compatibility.md)).

### 4.2 Why Quill instead of a custom PQ account scheme

1. **Security engineering discipline.** A custom scheme would be home-rolled post-quantum cryptography sitting next to consensus — the classic failure mode. Quill concentrates review on official, audited code ([ADR-0007](../adr/0007-quill-integration.md)).
2. **Ecosystem compatibility.** Safe, ERC-1271 tooling, wallets, and indexers already speak these interfaces; a custom scheme would permanently split the wallet ecosystem.
3. **Upstream maintenance.** Ava Labs maintains the precompile and the verifier semantics; StarsVPN inherits fixes and audits instead of maintaining divergent consensus-adjacent code.
4. **Standardized cryptography.** ML-DSA is standardized in FIPS 204 under the NIST PQC project — no novel assumptions.

### 4.3 Upstream-dependency honesty (binding for every file in this directory)

- The ML-DSA precompile is **not active** in any StarsVPN network; no official compatible Subnet-EVM/libevm release has shipped.
- StarsVPN **never** deploys an unaudited experimental fork of libevm or an ad-hoc Solidity ML-DSA verifier.
- A PQ badge is **never** displayed merely because a wallet uses an EVM address.
- Until activation, StarsVPN builds adapters, tests, tier labels, and migration designs — all labeled PROPOSED or UPSTREAM DEPENDENCY — and states plainly that account authorization remains classical and quantum-vulnerable.

### 4.4 Directory index

| File | Contents |
|---|---|
| [overview.md](overview.md) | This file |
| [architecture.md](architecture.md) | End-to-end authorization path, verification seam, gas discipline |
| [quill-keys.md](quill-keys.md) | ML-DSA key lifecycle: generation, storage, backup, rotation, revocation |
| [quill-verifier.md](quill-verifier.md) | Verifier design principles and the no-silent-modification policy |
| [mldsa-precompile.md](mldsa-precompile.md) | Upstream precompile status and integration checklist |
| [erc1271.md](erc1271.md) | EIP-1271 semantics, accepted operations, fallback, replay protection |
| [safe-integration.md](safe-integration.md) | Verifiers as Safe owners; StarsVPN account plan |
| [smart-account.md](smart-account.md) | The three wallet tiers and labeling policy |
| [wallet-migration.md](wallet-migration.md) | Asset-preserving, user-authorized migration design |
| [recovery.md](recovery.md) | Recovery, timelocked rotation, lost-key scenarios per tier |
| [upstream-compatibility.md](upstream-compatibility.md) | Monitoring and release pipeline |
| [testing.md](testing.md) | Test matrix (all PROPOSED until implemented) |
| [security-review.md](security-review.md) | Audit plan, misuse cases, activation criteria |

## 5. Dependencies

- **Upstream:** official ML-DSA precompile shipping in a compatible Subnet-EVM/libevm release (gates every PQ account feature); Safe as the smart-account substrate.
- **Internal:** the Subnet-EVM L1 ([../blockchain/subnet-evm.md](../blockchain/subnet-evm.md)), contracts ([../contracts/quill-integration.md](../contracts/quill-integration.md)), clients ([../clients/wallet-integration.md](../clients/wallet-integration.md)).

## 6. Security assumptions

ML-DSA (FIPS 204) unforgeability holds against quantum and classical adversaries; official implementations are correct and constant-time; every integration honors the verifier's immutable binding. Until activation, all accounts remain quantum-vulnerable — an honestly documented residual risk ([ADR-0008](../adr/0008-evm-wallet-compatibility.md)).

## 7. Limitations

No upstream release date exists for the precompile, so StarsVPN cannot honestly schedule activation. Exact precompile address, gas schedule, parameter sets, and input formats are read from the official release notes at activation time — not assumed now ([mldsa-precompile.md](mldsa-precompile.md)).

## 8. Test requirements

The full Quill test matrix (key generation, verifier deployment, binding, valid/invalid/wrong-key signatures, ERC-1271, Safe owners, replacement attempts, recovery, replay, gas, Subnet-EVM compatibility) is defined in [testing.md](testing.md); every entry is PROPOSED until implemented.

## 9. Implementation status

**UPSTREAM DEPENDENCY** — the Quill account stack cannot activate until the official ML-DSA precompile ships in a compatible Subnet-EVM/libevm release ([ADR-0007](../adr/0007-quill-integration.md)). The ERC-1271 adapters, tier labeling, migration tooling, and recovery designs in this directory are **PROPOSED**. Nothing is deployed to any network; no audit has occurred; no benchmark has been run.

## 10. Related documents

- [architecture.md](architecture.md) · [mldsa-precompile.md](mldsa-precompile.md) · [smart-account.md](smart-account.md) · [upstream-compatibility.md](upstream-compatibility.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) · [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)
- [../GLOSSARY.md](../GLOSSARY.md) · [../README.md](../README.md) · [../SPEC.md](../SPEC.md) Part IV · [../../SPEC-CANON.md](../../SPEC-CANON.md) §3

## 11. References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
