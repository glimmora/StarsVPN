# Research Summary: Avalanche Quill (Post-Quantum Smart Accounts)

**Purpose / scope.** Summarizes Quill — Avalanche's post-quantum smart-account architecture — and
records StarsVPN's integration posture. Quill is external upstream work whose status is
**UPSTREAM DEPENDENCY**; the decision record is [ADR-0007](../adr/0007-quill-integration.md).

## What it is

Quill is Avalanche's announced post-quantum smart-account architecture for EVM chains. It combines
ML-DSA (FIPS 204) keys with on-chain verification through an official EVM precompile, smart
account-layer contracts, and existing smart-account standards. Avalanche has published a working
proof of concept of post-quantum signature verification in an Avalanche EVM environment; the
underlying upstream engineering line is ava-labs/libevm PR #329 (ML-DSA precompile research).

## Core mechanisms

- **Quill Keys.** ML-DSA keypairs (FIPS 204) used for account authorization instead of ECDSA,
  whose discrete-log security is broken by quantum adversaries (Shor-type attacks).
- **ML-DSA EVM precompile.** Consensus-deterministic on-chain ML-DSA verification. Solidity-level
  ML-DSA verification is consensus-risky (gas cost, determinism, no audit history), which is why
  the precompile exists upstream — StarsVPN must neither duplicate nor preempt it.
- **Quill Verifiers.** Contracts that cryptographically bind an account address to its ML-DSA
  public key: immutable binding (no unauthorized key replacement), minimal mutable state, and a
  small audit surface.
- **ERC-1271 (EIP-1271) validation.** The standard smart-account signature interface
  (`isValidSignature`), so dapps and infrastructure verify Quill-backed accounts through a
  uniform contract call rather than new signature semantics.
- **Safe integration.** Quill Verifiers are designed to act as owners of Safe smart accounts,
  giving existing smart-account users a PQ path without abandoning the Safe ecosystem.

## Security model

Account-level quantum resistance: once active, authorization requires ML-DSA signatures verified
by the precompile, and verifier immutability prevents silent key substitution. Costs and sizes are
structural: ML-DSA signatures and public keys are kilobyte-scale (FIPS 204 parameter sets) —
orders of magnitude larger than ECDSA — so verification is gas-heavy and client signing is
measurably slower. Exact precompile address, gas cost, parameter set, and input formats are
**read from the official release notes at activation time** — not assumed now.

## What StarsVPN adopts

Quill as the preferred PQ smart-account architecture (ADR-0007): upgrade-ready ERC-1271 adapter
contracts built and tested now, so activation is a configuration/upgrade step; the wallet
security tiers of [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §3 — `CLASSICAL` (ECDSA,
quantum-vulnerable, labeled as such), `HYBRID`, `POST-QUANTUM SMART ACCOUNT` — always shown to
users; activation only when an official compatible Subnet-EVM/libevm release ships, rehearsed on
an isolated devnet/staging network first.

## What StarsVPN rejects

- **Assuming Quill is present in any Subnet-EVM release until officially shipped.** No release
  may be pinned expecting the ML-DSA precompile; every user-facing surface states that ML-DSA
  account verification is not active until then.
- Deploying an unaudited experimental fork of libevm or Subnet-EVM to get PQ accounts early
  (breaks compatibility with official releases, strands consensus code, no audit history).
- Production Solidity-approximated ML-DSA verification.
- Displaying a PQ badge merely because a wallet uses an EVM address.

## Open questions

- Precompile semantics (address, gas schedule, input encoding, ML-DSA parameter set) until the
  official release ships; adapters must isolate these behind a versioned interface
  ([ADR-0018](../adr/0018-cryptographic-agility.md)).
- Migration sequencing for existing accounts — [ADR-0009](../adr/0009-pq-wallet-migration.md).
- Whether optional SLH-DSA (FIPS 205) anchors apply to account-layer authorization or only to
  long-lived anchor signatures per [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §5.

## Test requirements

On an isolated devnet: verifier binding immutability; ERC-1271 flows with Safe; rejection of
tampered/invalid ML-DSA signatures; replay and downgrade resistance; conformance to official
precompile semantics when the release ships; negative tests proving adapters cannot authorize
classically where policy requires PQ.

## Implementation status

UPSTREAM DEPENDENCY — Quill is announced with a published PoC, but no official Subnet-EVM/libevm
release ships the ML-DSA precompile yet; StarsVPN's ERC-1271 adapters and wallet tiers are
PROPOSED. Nothing is implemented or audited.

## Related documents

- [subnet-evm.md](subnet-evm.md) · [post-quantum.md](post-quantum.md) (sibling)
- [ADR-0007](../adr/0007-quill-integration.md) · [ADR-0008](../adr/0008-evm-wallet-compatibility.md) ·
  [ADR-0009](../adr/0009-pq-wallet-migration.md) · [ADR-0018](../adr/0018-cryptographic-agility.md)
- `../quill/overview.md` (planned) · `../quill/upstream-compatibility.md` (planned)

## References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
