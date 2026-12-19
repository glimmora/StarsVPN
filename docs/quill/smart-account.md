# Wallet Security Tiers — CLASSICAL, HYBRID, POST-QUANTUM SMART ACCOUNT

**Status:** UPSTREAM DEPENDENCY · **Decisions:** [ADR-0008](../adr/0008-evm-wallet-compatibility.md), [ADR-0007](../adr/0007-quill-integration.md) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §3

## 1. Purpose

Precisely define the three StarsVPN wallet security tiers, how a wallet's tier is computed, and the mandatory UI labeling policy — including the explicit prohibition on PQ badges for plain EVM addresses.

## 2. Scope

Tier semantics, computation, and labeling. Migration between tiers: [wallet-migration.md](wallet-migration.md); Safe composition behind tiers: [safe-integration.md](safe-integration.md); recovery per tier: [recovery.md](recovery.md).

## 3. Background & research

A plain EVM address is an ECDSA key; chain-level upgrades do not retroactively protect it, and Shor-type attacks break ECDSA/EdDSA discrete-log security ([../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md)). Presenting EOAs as secure in a project whose thesis is post-quantum privacy would be dishonest, so StarsVPN computes a wallet's security tier from its **actual authorization properties** and displays it on every user-facing surface ([../SPEC.md](../SPEC.md) §7.5, §29). Tiering — rather than a binary supported/unsupported model — is the only honest posture while classical wallets remain necessary for day-one adoption.

## 4. Design

### 4.1 Tier definitions

| Tier | Definition | Authorization | Mandatory label wording |
|---|---|---|---|
| **CLASSICAL** | Standard EVM EOA, or a smart account whose owners authorize by ECDSA only | ECDSA — quantum-vulnerable | "Classical — quantum-vulnerable while assets remain here" |
| **HYBRID** | Account whose authorization combines classical and PQ policies, with an explicit policy per operation class | ECDSA and/or ML-DSA per explicit account policy; where the policy is both-required, **both** must sign | "Hybrid — classical plus post-quantum authorization policy" |
| **POST-QUANTUM SMART ACCOUNT** | Quill-compatible account: ML-DSA owners (Quill Verifiers), ERC-1271 validation, multisig, recovery ([quill-verifier.md](quill-verifier.md)) | ML-DSA only | "Post-quantum smart account" |

### 4.2 Tier computation

Computed at connection time from on-chain authorization structure via read-only checks:

- EOA → `CLASSICAL`.
- Smart account / Safe → inspect the owner set and its policies: all owners PQ (Quill Verifiers, once the precompile is active) → `POST-QUANTUM SMART ACCOUNT`; mixed PQ and classical → `HYBRID`; EOA-only owners → `CLASSICAL`.
- Never computed from address format, chain membership, or product claims.

### 4.3 Labeling policy (mandatory on every surface)

1. The tier label is always displayed — clients, wallet integrations, marketplace, documentation. It is not a settings toggle.
2. `CLASSICAL` always carries the quantum-vulnerable wording. Classical EVM EOA transactions are never described as post-quantum secure.
3. **No PQ badge for a plain EVM address, ever** ([../../SPEC-CANON.md](../../SPEC-CANON.md) §3). A dedicated negative test enforces it: no code path renders a PQ badge for an EOA ([../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) test requirements, [testing.md](testing.md) QT-14).
4. Until the official precompile activates, no wallet can honestly hold the `POST-QUANTUM SMART ACCOUNT` tier on any StarsVPN network; surfaces that would display it instead display the honest migration-pending state.
5. Tiers change only by the owner's explicit action ([wallet-migration.md](wallet-migration.md)); the network never re-labels or upgrades an account silently.

### 4.4 Tier transitions

```mermaid
stateDiagram-v2
    state "CLASSICAL" as C
    state "HYBRID" as H
    state "POST-QUANTUM SMART ACCOUNT" as P
    [*] --> C : connect a standard EVM wallet
    C --> H : add PQ owner or PQ policy - explicit owner action
    H --> P : remove classical authorization paths - explicit owner action
    P --> H : re-add a classical fallback - explicit owner action, discouraged by policy
```

## 5. Dependencies

Tier computation needs only read calls; the PQ tier itself needs the upstream precompile; HYBRID policies need the ERC-1271 adapters ([erc1271.md](erc1271.md)).

## 6. Security assumptions

On-chain authorization structure is readable and truthful (EVM transparency); tier computation is correct and tested; no wallet integration caches a tier across authorization-structure changes without re-reading on-chain state.

## 7. Limitations

Tiering prevents false PQ safety impressions but does not protect unmigrated assets: `CLASSICAL` accounts remain quantum-vulnerable for as long as users keep assets in them — mitigated by tier visibility and migration tooling, not eliminated ([../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md)). The exact HYBRID both-required policy set (which operations require both signatures) is a candidate fixed at implementation time.

## 8. Test requirements

Tier classification tests (EOA, PQ-only Safe, mixed Safe, adapter-owned accounts); the no-PQ-badge negative test; label persistence across all surfaces ([testing.md](testing.md) QT-14).

## 9. Implementation status

**UPSTREAM DEPENDENCY** — tier definitions and labeling are accepted design ([ADR-0008](../adr/0008-evm-wallet-compatibility.md)), but no client or wallet integration exists, and the POST-QUANTUM tier cannot materialize until the official precompile ships. Tier-computation and label code: **PROPOSED**.

## 10. Related documents

- [overview.md](overview.md) · [erc1271.md](erc1271.md) · [safe-integration.md](safe-integration.md) · [wallet-migration.md](wallet-migration.md) · [recovery.md](recovery.md)
- [../clients/wallet-integration.md](../clients/wallet-integration.md) · [../clients/quill-wallet.md](../clients/quill-wallet.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md)

## 11. References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
