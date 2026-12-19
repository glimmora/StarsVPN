# Wallet Migration — Preserving Assets While Moving Up the Tiers

**Status:** UPSTREAM DEPENDENCY (tooling PROPOSED) · **Decision:** [ADR-0009](../adr/0009-pq-wallet-migration.md) · **Spec:** [../SPEC.md](../SPEC.md) §7.6

## 1. Purpose

Design migration from classical accounts to Quill-compatible smart accounts that preserves every asset and right, requires explicit user authorization for every movement, never converts anything automatically, and is tested against the actual contract architecture before any mainnet claim is published.

## 2. Scope

User-account migration on the StarsVPN L1. Tier definitions: [smart-account.md](smart-account.md); destination account type: [safe-integration.md](safe-integration.md); recovery afterward: [recovery.md](recovery.md). Network-level token migrations, if any are ever found, follow the same authorization principles ([../SPEC.md](../SPEC.md) §46).

## 3. Background & research

The destination account type did not exist when users' assets were acquired, so migration is necessarily a **user-driven re-authorization event**, not a chain-side rewrite: moving assets without the holder's signature would break the chain's security model — exactly what "explicit authorization" forbids ([../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)). Rejected alternatives, recorded in the ADR: governance snapshot + airdrop (forced transfer with systemic snapshot risk), state-replacing hard fork (forced transfer plus ecosystem breakage), un-tooled DIY migration (lossy), and operator-custodied migration services (introduces a trusted third party).

## 4. Design

### 4.1 What migration must preserve

STV balances · provider stakes · escrow positions · accumulated rewards · governance eligibility · existing application permissions. Eligibility and reward histories follow the **account owner** through explicit re-assignment — never lost, never duplicated.

### 4.2 Non-negotiable rules

1. **Explicit authorization for any asset movement.** Every transfer, re-lock, and re-assignment is individually authorized by the current account holder.
2. **No automatic conversion.** No snapshot, no airdrop, no sweep function exists in any contract; unmigrated accounts keep working and keep their assets, with the `CLASSICAL` label ([smart-account.md](smart-account.md)). Inaction never forfeits assets.
3. **Honest explanation.** Interfaces state plainly that migration means deploying a new Safe-compatible account and transferring funds and re-assigning positions to it — the requirement is never obscured behind "automatic" language ([../SPEC.md](../SPEC.md) §7.6).
4. **No custody.** Users keep custody throughout; no migration operator ever holds assets or keys.

### 4.3 The supported flow (deploy-new-Safe + transfer)

```mermaid
flowchart TB
    P1["User reviews exactly what will be preserved"] --> P2["Deploy or receive a new Safe-compatible account"]
    P2 --> P3["Add a PQ owner - Quill Verifier - once upstream is active"]
    P3 --> P4["Authorize each movement - STV, stake re-lock, rewards, escrow, governance, permissions"]
    P4 --> P5["Migration-aware contracts re-assign eligibility to the new account"]
    P5 --> P6["Old account remains valid and labeled CLASSICAL - keep or drain, user's choice"]
```

Migration-aware contract functions (PROPOSED, [../contracts/quill-integration.md](../contracts/quill-integration.md)) implement the re-assignments: governance eligibility and reward accrual move by an explicit mapping update, never by looping over history.

### 4.4 Replay protection in the hybrid window

During migration the same person holds a classical account and a smart account. Every authorization is bound to (chain ID 42661 candidate, target contract, account nonce, authorization-type domain separator), so a classical signature is never valid as smart-account authorization and vice versa ([../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md); mechanism detail in [erc1271.md](erc1271.md) §4.4).

### 4.5 Testing gates before any real migration

1. **Devnet (isolated):** full end-to-end preservation suite ([testing.md](testing.md) QT-15), hybrid replay suite (QT-16), and negative tests — unapproved movement attempts revert; no sweep function exists.
2. **Fuji (testnet):** full user-path rehearsal against the actual deployed contract architecture, where applicable.
3. **Mainnet:** only after gates 1–2 pass and the tooling is audited ([security-review.md](security-review.md) checkpoint D). Until then, no mainnet migration capability is published and no migration claim is made.

## 5. Dependencies

Migration-aware contract functions; Safe deployment tooling; destination-account tier checks; the upstream precompile for PQ owners on the destination account; canonical, verifiable destination contract addresses published in advance.

## 6. Security assumptions

Replay binding (chain ID + nonce + domain separation) is correct; migration functions cannot create eligibility duplication; canonical documented destinations defeat migration-phishing imitation — user-targeted phishing remains a residual risk mitigated by client-side destination verification.

## 7. Limitations

Migration timing is public and linkable to balances — inherent to a public ledger, stated in user documentation. The PQ destination tier waits on upstream, so today migration can target HYBRID configurations in design only; nothing can be migrated to a PQ account anywhere in production.

## 8. Test requirements

[testing.md](testing.md) QT-15 (preservation), QT-16 (replay), QT-17 (downgrade and no-sweep negatives); the Fuji rehearsal procedure is documented before any mainnet publication ([ADR-0009](../adr/0009-pq-wallet-migration.md) test requirements).

## 9. Implementation status

**UPSTREAM DEPENDENCY** — the PQ destination tier requires the official precompile; migration contracts and tooling do not exist (**PROPOSED** per [ADR-0009](../adr/0009-pq-wallet-migration.md)). Nothing has been migrated anywhere, and no migration claim may be published until the §4.5 gates pass.

## 10. Related documents

- [overview.md](overview.md) · [smart-account.md](smart-account.md) · [safe-integration.md](safe-integration.md) · [recovery.md](recovery.md) · [erc1271.md](erc1271.md)
- [../contracts/quill-integration.md](../contracts/quill-integration.md) · [../payments/escrow.md](../payments/escrow.md) · [../tokenomics/vesting.md](../tokenomics/vesting.md)
- [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md) · [../adr/0003-native-stv-architecture.md](../adr/0003-native-stv-architecture.md) · [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md)

## 11. References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- Safe — https://safe.global
