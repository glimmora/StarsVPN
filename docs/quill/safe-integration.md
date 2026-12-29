# Safe Smart Accounts — Quill Verifiers as Owners, StarsVPN Account Plan

**Status:** UPSTREAM DEPENDENCY · **Decision:** [ADR-0007](../adr/0007-quill-integration.md) · **Spec:** [../SPEC.md](../SPEC.md) §7.4

## 1. Purpose

Define how Quill Verifiers compose with Safe smart accounts, and the StarsVPN account plan for treasury, governance, validator administration, reward management, escrow administration, emergency controls, institutional accounts, and ordinary users.

## 2. Scope

Account composition and deployment policy. Signature semantics: [erc1271.md](erc1271.md); the verifier contract: [quill-verifier.md](quill-verifier.md); migration into Safes: [wallet-migration.md](wallet-migration.md); recovery: [recovery.md](recovery.md).

## 3. Background & research

Safe is a widely deployed modular smart-account standard: threshold multisig semantics, extension modules, and ERC-1271-based signature validation. Because a Safe owner can be any contract that answers ERC-1271, a **Quill Verifier can act as a Safe owner** — the composition Avalanche's Quill material describes. A Safe with one or more Quill Verifier owners gains ML-DSA authorization inside its existing threshold machinery, with no new account code. StarsVPN adopts Safe-compatible accounts as its smart-account substrate ([../SPEC.md](../SPEC.md) §7.4) while explicitly **not** requiring every user to run one — ordinary EVM wallets remain fully supported during migration ([../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md)).

## 4. Design

### 4.1 Composition mechanics

```mermaid
flowchart TB
    TX["Transaction to a Safe"] --> TH["Threshold check across owners"]
    TH --> O1["EOA owner - ECDSA approval"]
    TH --> O2["Quill Verifier owner - ML-DSA approval"]
    O2 --> V["Verifier validates through the official precompile"]
    V --> M["Returns magic value 0x1626ba7e"]
    M --> OK["Approval counts toward threshold"]
    OK --> EX["Safe executes the transaction"]
```

- A Quill Verifier owner contributes an ML-DSA-backed approval; Safe's ERC-1271 flow queries the verifier, which validates through the verification seam ([architecture.md](architecture.md)).
- Owner-set composition determines the account's tier ([smart-account.md](smart-account.md)): all-PQ owners → `POST-QUANTUM SMART ACCOUNT`; mixed PQ and classical → `HYBRID`; EOA-only → `CLASSICAL`.
- Safe modules (recovery, spending limits) are candidate selections at implementation time, restricted to audited, maintained options.
- Where StarsVPN needs policy enforcement (PQ-required configurations, fallback rules), the ERC-1271 adapter is the Safe owner; otherwise plain EOAs or verifiers are owners directly.

### 4.2 StarsVPN account plan (candidate configurations until deployment)

| Account | Composition (candidate) | Notes |
|---|---|---|
| STV treasury | Safe, M-of-N with PQ-required policy once active | Threshold and owner set fixed by governance; timelocked |
| Governance | Safe multisig over parameter changes | Composes with launch posture: multisig + timelock, progressive decentralization ([../../SPEC-CANON.md](../../SPEC-CANON.md) §10) |
| Validator administration | Safe over validator-manager operations ([../blockchain/validator-manager.md](../blockchain/validator-manager.md)) | ACP-99 flow unaffected; only the authorization layer changes |
| Provider reward management | Safe over reward distribution | Batched operations ([ADR-0016](../adr/0016-micropayments.md)) |
| Escrow administration | Safe over escrow parameters — never custody of user funds | Escrow logic itself unchanged ([../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)) |
| Emergency controls | Safe + timelock + documented pause procedure | Authorization policy documented per [../../SPEC-CANON.md](../../SPEC-CANON.md) §10 |
| Institutional accounts | Optional dedicated Safes with PQ-required policy | PQ option without new assets ([ADR-0007](../adr/0007-quill-integration.md)) |
| User smart accounts | Optional; never required | Ordinary EVM wallets remain fully supported |

### 4.3 What Safes never become

Safes hold administrative authority, not user custody: no StarsVPN Safe owns user STV balances, provider stakes, or escrow positions by default. Users keep custody throughout ([../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)).

## 5. Dependencies

Safe contracts (official, audited deployments); the official Quill Verifier reference; StarsVPN's ERC-1271 adapters; the official ML-DSA precompile for PQ owner approvals.

## 6. Security assumptions

Safe's threshold and ERC-1271 checks are correct; owner sets are configured per documented policy and every change is timelocked; verifier owners are immutable ([quill-verifier.md](quill-verifier.md)), so a Safe's PQ guarantee cannot silently weaken.

## 7. Limitations

Until the precompile ships, a "Quill Verifier as Safe owner" configuration cannot authorize anything on any production network; institutional PQ-required policies therefore cannot be enforced yet — only designed and labeled. Thresholds, owner sets, and module choices are candidates fixed at deployment time.

## 8. Test requirements

Safe owner integration with verifier owners ([testing.md](testing.md) QT-8); threshold arithmetic with mixed owner types; recovery module behavior (QT-10); unauthorized owner and key replacement attempts rejected (QT-9); tier computation for each composition (QT-14).

## 9. Implementation status

**UPSTREAM DEPENDENCY** — the composition is designed and matches upstream Quill guidance, but PQ owner approvals require the official precompile; no StarsVPN Safe (treasury, governance, or otherwise) exists or is deployed anywhere. The account plan and all configurations are **PROPOSED**.

## 10. Related documents

- [overview.md](overview.md) · [erc1271.md](erc1271.md) · [smart-account.md](smart-account.md) · [wallet-migration.md](wallet-migration.md) · [recovery.md](recovery.md)
- [../contracts/governance.md](../contracts/governance.md) · [../contracts/treasury.md](../contracts/treasury.md) · [../blockchain/validator-manager.md](../blockchain/validator-manager.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)

## 11. References

- Safe — https://safe.global
- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
