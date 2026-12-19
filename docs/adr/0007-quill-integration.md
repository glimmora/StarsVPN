# ADR-0007: Quill Integration (Post-Quantum Smart Accounts)

**Status:** Accepted, canonical for v0.1.0
**Date:** 2026-12-19
**Supersedes:** none

## Problem

Classical EVM accounts use ECDSA signatures, which are vulnerable to quantum adversaries
(Shor-type attacks break ECDSA/EdDSA discrete-log security). StarsVPN must define how accounts
become post-quantum, without deploying unaudited cryptography or forking consensus prematurely.
This ADR selects the account-level PQ architecture and defines the interim strategy until
Avalanche's official precompile ships. Scope: blockchain account authorization only — VPN
transport cryptography is independent (ADR-0010).

## Requirements

- Adopt the official Avalanche **Quill** architecture as the preferred PQ smart-account scheme:
  Quill Keys (ML-DSA, FIPS 204), an official EVM precompile for ML-DSA verification, **Quill
  Verifier** contracts binding an address to its key, **ERC-1271** signature validation, and
  **Safe** smart-account integration (`SPEC-CANON.md` §3).
- Verification must be consensus-deterministic (precompile), not Solidity-approximated.
- StarsVPN must never claim Quill is active before an official compatible Subnet-EVM/libevm
  release ships, and must never deploy an unaudited experimental fork.
- ERC-1271 adapters must be upgrade-ready so the account surface does not need to change when
  the precompile activates.
- Verifier semantics preserved: immutable key binding, no unauthorized key replacement, minimal
  mutable state, small audit surface.

## Research

Avalanche introduced Quill as its post-quantum smart-account architecture: ML-DSA keys,
on-chain verification via an EVM precompile, Quill Verifiers that cryptographically bind an
account address to its ML-DSA public key, ERC-1271 integration for smart-account signature
validation, and Safe smart-account compatibility (Quill Verifiers can act as Safe owners). The
announcement and the working proof of concept describe verified post-quantum signature
verification on an Avalanche EVM environment; the underlying upstream engineering work is
ava-labs/libevm PR #329 (ML-DSA precompile). FIPS 204 standardizes ML-DSA; FIPS 203/205
standardize the companion lattice and hash-based primitives tracked elsewhere in this project.
The decisive engineering fact: ML-DSA verification in Solidity is consensus-risky (gas cost,
determinism, no audit history), which is precisely why Ava Labs is building a precompile —
StarsVPN must not duplicate or preempt that work with unaudited forks.

### References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography

## Alternatives considered

1. **Invent a competing custom PQ account scheme.** Full control of parameters and timing.
   Rejected: home-rolled PQ is the classic failure mode; it splits the wallet ecosystem, creates
   a permanent unaudited consensus-adjacent surface, and forfeits upstream maintenance and audit
   effort.
2. **Deploy an unaudited fork of libevm (or a Solidity ML-DSA verifier) "to get PQ early".**
   Rejected explicitly by `SPEC-CANON.md` §3: an experimental fork has no audit history, breaks
   compatibility with official Subnet-EVM releases, and would strand the chain on divergent
   consensus code.
3. **Do nothing; keep ECDSA accounts indefinitely.** Rejected: harvest-now/decrypt-later applies
   to account security too — public keys are visible today; migration must be designed now
   (ADR-0008/0009) even though activation waits on upstream.
4. **Wait silently with no adapter work.** Rejected: ERC-1271 adapters and wallet tiers can be
   built and tested today, so activation becomes a configuration/upgrade step instead of a
   redesign.

## Decision

**Quill is the preferred PQ smart-account architecture for StarsVPN.** Target design: Quill Keys
(ML-DSA per FIPS 204), verification through the **official ML-DSA EVM precompile** (upstream
status: ava-labs/libevm PR #329 — UPSTREAM DEPENDENCY), **Quill Verifier** contracts that bind
an address to its ML-DSA public key with immutable, minimal-state semantics, **ERC-1271**
validation for smart accounts, and **Safe** integration (Quill Verifiers as Safe owners where
supported). StarsVPN builds **upgrade-ready ERC-1271 adapter contracts** and honest wallet-tier
labels now, activates PQ verification only when an official compatible Subnet-EVM/libevm release
ships, and tests activation on an isolated development/staging network first. Until then, every
user-facing surface states that ML-DSA account verification is **not active**. Exact precompile
address, gas cost, parameter set, and input formats are read from the official release notes at
activation time — not assumed now.

## Security consequences

Once active, account authorization is quantum-resistant (ML-DSA) with verifier immutability
preventing unauthorized key replacement. Until activation, accounts remain quantum-vulnerable —
an honestly documented residual risk (ADR-0008). The adapter boundary must not create
signature-malleability or verifier-confusion bugs; conformance tests gate activation.

## Privacy consequences

Smart accounts do not hide balances or actions; EVM transparency is unchanged. ML-DSA public
keys are larger and stored on-chain — a data-availability cost, not a privacy gain or loss
relative to ECDSA accounts.

## Performance consequences

ML-DSA signatures and public keys are kilobyte-scale (FIPS 204 parameter sets) — orders of
magnitude larger than ECDSA signatures — and verification is correspondingly gas-heavy; exact
gas cost is an estimate until the precompile ships and must be measured on the pinned release
before mainnet activation. Client signing time is also measurably slower; wallet UX must budget
for it.

## Economic consequences

No token-economic impact; costs are gas (verification) and engineering (adapters, Safe
integration). Institutional accounts gain a PQ option without new assets.

## Migration requirements

Adapter contracts must be deployable before precompile activation and remain correct (with a
documented switch) afterward; wallet tiers (ADR-0008) and migration paths (ADR-0009) ship first.
Activation itself is a coordinated network upgrade following `../SPEC.md` §8.1 — never automatic.

### Test requirements

- On an isolated devnet: Quill Verifier binding immutability, ERC-1271 flows with Safe, invalid
  and tampered ML-DSA signature rejection, replay/downgrade resistance.
- Conformance to official precompile semantics (address, gas, formats) when the release ships.
- Negative tests proving adapters cannot authorize with classical signatures where policy
  requires PQ.

## Rejected alternatives

- Custom competing PQ account scheme: rejected — unaudited, ecosystem-splitting, unmaintainable.
- Unaudited libevm/Solidity forks deployed early: rejected — no audit history, consensus drift.
- Indefinite ECDSA-only accounts: rejected — quantum-vulnerable by design.
- Assuming Solidity verification equals the precompile: rejected — determinism and gas are
  unproven without the official precompile.

## Related ADRs / documents

- [ADR-0008 — EVM wallet compatibility](0008-evm-wallet-compatibility.md)
- [ADR-0009 — PQ wallet migration](0009-pq-wallet-migration.md)
- [ADR-0002 — Subnet-EVM selection](0002-subnet-evm-selection.md)
- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §3 · [`../SPEC.md`](../SPEC.md) Parts IV–V

## Implementation status

UPSTREAM DEPENDENCY — the decision is accepted and canonical for v0.1.0, but PQ account
verification cannot activate until the official ML-DSA precompile (ava-labs/libevm PR #329)
ships in a compatible Subnet-EVM/libevm release; the ERC-1271 adapters themselves are PROPOSED.
