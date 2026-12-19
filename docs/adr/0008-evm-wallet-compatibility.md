# ADR-0008: EVM Wallet Compatibility and Security Tiers

**Status:** Accepted, canonical for v0.1.0
**Date:** 2026-12-19
**Supersedes:** none

## Problem

At launch, before the ML-DSA precompile is active (ADR-0007) and before most users own
PQ-capable wallets, StarsVPN must decide how ordinary EVM wallets (EOAs) relate to the network.
The network needs real users, fee payers, and stakers on day one — but presenting EOAs as secure
in a project whose thesis is post-quantum privacy would be dishonest. This ADR fixes wallet
support policy and the mandatory security-tier labeling. Scope: wallet interfaces and tiering;
the migration mechanics themselves are ADR-0009.

## Requirements

- Support standard EVM wallets during migration: MetaMask, WalletConnect-compatible wallets,
  standard EOAs (`../SPEC.md` §29) — chain addition, chain-ID validation, RPC configuration,
  STV balance, gas estimation, signing, contract interaction, status/events.
- Three explicit wallet security tiers, always shown to users: **CLASSICAL** (EOA/ECDSA —
  quantum-vulnerable, must be labeled as such), **HYBRID** (classical + PQ authorization
  policy), **POST-QUANTUM SMART ACCOUNT** (Quill-compatible) (`SPEC-CANON.md` §3).
- **Never display a PQ badge merely because a wallet uses an EVM address.**
- Never describe classical EVM EOA transactions as post-quantum secure.
- Do not require all users to use a Safe (`../SPEC.md` §7.4).

## Research

The Quill announcement defines the PQ smart-account target (ML-DSA + Verifier + ERC-1271 + Safe)
and makes explicit that classical EOA signatures remain quantum-vulnerable in the meantime; the
proof-of-concept post describes verified PQ signature validation on an Avalanche EVM environment.
FIPS 204 and the NIST PQC project establish that ECDSA/EdDSA (ECDLP-based) signatures are
breakable by a sufficiently large quantum computer, while ML-DSA is designed to resist it — this
is the entire technical basis for tiering rather than a binary supported/unsupported wallet model.
The master spec (§7.5, §29) mandates the three tiers and the honest labeling requirement.
Nothing in the upstream material promises a date for wallet-side ML-DSA support, so StarsVPN
cannot schedule a forced PQ cutover honestly — supporting classical wallets during migration is
the only honest launch posture.

### References

- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- Quill — https://www.avalanche.com/quill
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography

## Alternatives considered

1. **PQ-only wallets from day one.** Maximum security honesty. Rejected: before the precompile
   ships (ADR-0007) it is technically impossible, and after it ships it would exclude every
   standard wallet user — a self-imposed lockout that kills adoption while a classical tier is
   still safe enough for launch-sized balances under an honest label.
2. **Support classical wallets silently, with no tier labels.** Maximal compatibility and UX
   simplicity. Rejected: violates the spec's honest-status requirement and misrepresents risk in
   a product whose value proposition is PQ readiness.
3. **Pretend EOA = PQ because "the chain is post-quantum".** Rejected: a plain EVM address is an
   ECDSA key; chain-level upgrades do not retroactively protect it. This exact conflation is
   what `SPEC-CANON.md` §3 forbids ("Never display a PQ badge merely because a wallet uses an
   EVM address").
4. **Force every user into a Safe smart account.** Rejected: the spec explicitly does not require
   Safe for all users; adds cost/complexity for low-value accounts during migration.

## Decision

**Classical EOA wallets are supported during migration and are labeled honestly.** Every
StarsVPN user-facing surface (clients, wallet integrations, marketplace, docs) displays one of
three security tiers for the connected wallet, computed from actual authorization properties —
never from address format alone: `CLASSICAL` (EOA/ECDSA, carries an explicit
"quantum-vulnerable" label), `HYBRID` (classical signature + PQ authorization policy, e.g. a
smart account whose owner set includes a Quill Verifier once active), and
`POST-QUANTUM SMART ACCOUNT` (Quill-compatible account, ML-DSA authorization via ERC-1271).
Plain EVM addresses never receive a PQ badge. Classical wallets remain fully functional for gas,
payments, staking, and governance during the migration window; ADR-0009 defines how users move
up the tiers, always by explicit user action.

## Security consequences

Honest labeling prevents a false sense of PQ safety. Residual risk: classical accounts remain
quantum-vulnerable for as long as users keep assets in them — mitigated by tier visibility and
migration tooling, not eliminated. Hybrid tiering raises the bar for high-value accounts
(treasury, governance, escrow admin) before full PQ activation.

## Privacy consequences

Tier labels are computed from public authorization structure; no additional user data is
collected or exposed. The tier of an account is inferable from on-chain state anyway — the label
merely surfaces it truthfully.

## Performance consequences

Negligible: tier computation is a read-only check at connection time. No change to transaction
throughput.

## Economic consequences

Broad day-one compatibility preserves the fee-paying user base and provider onboarding; the
honest label costs nothing and prevents reputational damage from overstated security claims.

## Migration requirements

Tier display must ship with the first wallet integration — it is not an optional UX nicety.
Interfaces must keep working when ADR-0007 activation changes available tiers (a wallet's tier
can only be upgraded by its owner, never silently by the network).

### Test requirements

- Tier-classification tests: EOA → CLASSICAL with quantum-vulnerable label; Safe + Quill
  Verifier owner (once active) → POST-QUANTUM SMART ACCOUNT; mixed owner sets → HYBRID.
- Negative test: no code path renders a PQ badge for a plain EOA address.
- Chain add/validation flow tests (chain ID 42661 candidate) in MetaMask-class wallets.

## Rejected alternatives

- PQ-only wallets from day one: rejected — impossible before the precompile; excludes all
  standard wallets afterwards.
- Unlabeled classical support: rejected — dishonest risk presentation.
- PQ badge for any EVM address: rejected — explicitly forbidden by `SPEC-CANON.md` §3.
- Mandatory Safe for all users: rejected — contrary to spec; tiering instead.

## Related ADRs / documents

- [ADR-0007 — Quill integration](0007-quill-integration.md)
- [ADR-0009 — PQ wallet migration](0009-pq-wallet-migration.md)
- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §3, §9 · [`../SPEC.md`](../SPEC.md) §7.5, §29

## Implementation status

PROPOSED — decision accepted and canonical for v0.1.0; no client or wallet integration exists
yet, and the PQ tier cannot materialize until ADR-0007's upstream dependency resolves.
