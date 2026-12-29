# ADR-0009: Post-Quantum Wallet Migration

**Status:** Accepted, canonical for v0.1.0
**Date:** 2026-12-19
**Supersedes:** none

## Problem

When Quill-compatible smart accounts become available (ADR-0007), existing users hold STV
balances, provider stakes, escrow, rewards, and governance eligibility in classical accounts.
This ADR defines how users migrate upward through the wallet tiers (ADR-0008) without losing
assets or rights, without being forced, and without creating replay or theft hazards in the
hybrid period. Scope: account migration mechanics on the StarsVPN L1; network-level token
migrations (e.g. ERC-20 → native, if any legacy token is ever found) follow the same authorization
principles and `../SPEC.md` §46.

## Requirements

- Migration must **preserve**: STV balances, provider stakes, escrow positions, accumulated
  rewards, governance eligibility, and existing application permissions (`../SPEC.md` §7.6).
- **Explicit authorization is required for any asset movement** — no forced or automatic
  transfers; unused assets are never swept.
- Migration must be **tested against the actual contract architecture before mainnet** — no
  promises of correctness without tests.
- Hybrid mode needs **replay protection**: a transaction valid for a classical account must not
  be replayable against the migrated smart account, and vice versa.
- Recovery must not depend on trusting a migration operator: users keep custody throughout.

## Research

The Quill material defines the destination state: smart accounts whose authorization is
ML-DSA-based, validated via ERC-1271, integrable with Safe (Quill Verifiers as owners). Because
the destination account type did not exist when users' assets were acquired, migration is
necessarily a user-driven re-authorization event, not a chain-side rewrite: the only way to move
assets without the holder's signature is to break the chain's security model, which is exactly
what "explicit authorization" forbids. FIPS 204 supplies the ML-DSA properties (deterministic
verification, domain-separated signing context), which — combined with EVM chain-ID binding and
per-account nonces — are the technical ingredients for replay protection between classical and
smart-account authorization paths. The master spec (§7.6, §46) supplies the constraint set:
preserve everything, move nothing without authorization, test everything, never assume automatic
conversion.

### References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s

## Alternatives considered

1. **Governance snapshot + airdrop to new smart accounts.** Technically clean, single event.
   Rejected: it is a forced transfer by another name — assets move without per-user explicit
   authorization, and any snapshot bug becomes a systemic misallocation that is hard to undo.
2. **State-replacing hard fork (rewrite balances into smart accounts).** Rejected: violates
   "no forced transfers"; a consensus rewrite of account authorization semantics would also
   break every external wallet and indexer at once.
3. **Leave migration entirely to users with no tooling.** Rejected: error-prone (wrong
   recipient, missed approval), high loss risk; the spec requires preserving eligibility and
   rewards, which demands contract-level migration support.
4. **Operator-custodied migration service.** Rejected: introduces a trusted third party into a
   system whose design goal is removing trusted parties.

## Decision

**Migrations are user-authorized, tooling-assisted, and asset-preserving.** The supported path:
a user deploys (or is assigned) a smart account — Safe-compatible per ADR-0007 — and explicitly
authorizes each movement: transferring STV, re-locking provider stake into the new account,
claiming rewards, re-attaching escrow positions, and re-registering governance eligibility.
Contracts provide migration-aware functions so that eligibility histories follow the *account
owner*, not the address (governance eligibility and reward accrual are portable by explicit
re-assignment, not lost or duplicated). **No forced transfers ever occur**; unmigrated classical
accounts keep working and keep their assets (with the ADR-0008 CLASSICAL label). **Replay
protection in hybrid mode**: every authorization is bound to (chain ID 42661 candidate, target
contract, account nonce, and authorization-type domain separator), so a classical signature is
never valid as smart-account authorization and vice versa. Migration flows are tested on
isolated development networks and Fuji where applicable, against the actual contract
architecture, before any mainnet claim about migration is published.

## Security consequences

Explicit per-user authorization and no-operator-custody remove migration-as-theft vectors.
Domain-separated, nonce-bound authorizations close hybrid replay windows. Residual risk: users
who never migrate remain quantum-vulnerable (visible via the tier label); phishing that imitates
the migration flow is a user-targeted risk — mitigated by canonical tooling and client-side
verifiable destination contracts, documented in advance.

## Privacy consequences

Migration transactions are public; the timing of a given account's migration is observable and
linkable to its balances. This is inherent to a public ledger and will be stated in user
documentation; no client-activity data is involved.

## Performance consequences

One-time gas cost per migrated asset position; no ongoing overhead. Governance-eligibility
re-assignment is a single mapping update, not a loop over history.

## Economic consequences

Users lose nothing economically: stakes, rewards, escrow, and eligibility carry over. No
migration fee is charged by the protocol (third-party wallet UIs may charge their own fees).

## Migration requirements

Migration tooling and migration-aware contract functions must exist before ADR-0007 activation
on mainnet; documentation must state exactly which actions a user must take, and that
inaction merely keeps the CLASSICAL tier — it never forfeits assets.

### Test requirements

- End-to-end migration tests on a devnet with the actual contract set: balance, provider stake,
  escrow, rewards, governance eligibility, application permissions all preserved; no
  duplication, no loss.
- Replay tests across hybrid mode: classical signatures rejected in smart-account paths and
  converse, including same-message cross-account attempts with and without nonces.
- Negative tests: unapproved movement attempts revert; no sweep function exists.
- Fuji (testnet) rehearsal of the full user path before mainnet publication.

## Rejected alternatives

- Snapshot + airdrop: rejected — forced transfer, systemic snapshot risk.
- State-replacing hard fork: rejected — forced transfer, ecosystem breakage.
- Untooled DIY migration: rejected — lossy; fails the preservation requirement.
- Custodial migration service: rejected — introduces a trusted operator.

## Related ADRs / documents

- [ADR-0007 — Quill integration](0007-quill-integration.md)
- [ADR-0008 — EVM wallet compatibility](0008-evm-wallet-compatibility.md)
- [ADR-0003 — Native STV architecture](0003-native-stv-architecture.md)
- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §3, §10 · [`../SPEC.md`](../SPEC.md) §7.6, §46

## Implementation status

PROPOSED — decision accepted and canonical for v0.1.0; no migration contracts or tooling exist,
and the PQ destination tier awaits ADR-0007's upstream precompile.
