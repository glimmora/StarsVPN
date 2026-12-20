# ADR-0018: Cryptographic Agility — Versioned Suite Registry and Downgrade Policy

- **Status:** Accepted, canonical for v0.1.0
- **Date:** 2026-12-19
- **Purpose / Scope:** Defines a versioned cryptographic suite registry covering every
  cryptographic context in StarsVPN, the policy engine that prevents silent downgrade, and
  deprecation/migration rules so algorithm replacement never requires ecosystem redesign.
  Per SPEC-CANON §3, §5, §8 and master spec Part VI §9.4.

## Problem

Post-quantum standards are young: NIST has finalized FIPS 203/204/205, but cryptanalysis,
implementation pitfalls, and future revisions (e.g., parameter changes or successor algorithms)
are expected over StarsVPN's lifetime. The project also runs multiple cryptographic contexts
(VPN transport, node identity, wallets, control plane, receipts, releases, cross-chain
messaging) at different PQ maturity levels. Without an agility framework, a single algorithm
failure — classical or PQ — would force a protocol fork.

## Requirements

- Support future changes to: KEM algorithms, signature algorithms, hash functions, AEAD
  algorithms, key derivation, and certificate/credential formats (master spec Part VI §9.4).
- Versioned protocol negotiation everywhere; **prevent silent downgrade to classical-only
  cryptography when policy requires PQ** (master spec Part VI §9.4).
- Wallet tiers must stay honestly labeled: CLASSICAL (quantum-vulnerable), HYBRID,
  POST-QUANTUM SMART ACCOUNT (Quill-compatible); never a PQ badge merely for using an EVM
  address (SPEC-CANON §3).
- Quill integration is an UPSTREAM DEPENDENCY: never claim the ML-DSA precompile is active before
  an official Subnet-EVM/libevm release.
- Every context must migrate without redesign.

## Research

- **FIPS 203/204/205** (https://csrc.nist.gov/pubs/fips/203/final, https://csrc.nist.gov/pubs/fips/204/final,
  https://csrc.nist.gov/pubs/fips/205/final): the NIST PQ standards StarsVPN builds on (ML-KEM-768,
  ML-DSA-65, SLH-DSA); standards bodies continue to review them, so algorithm substitution must be
  planned, not assumed impossible.
- **NIST PQC project** (https://csrc.nist.gov/Projects/Post-Quantum-Cryptography): migration
  guidance and the expectation of multi-year transitions — motivates overlapping validity windows.
- **Quill** (https://www.avalanche.com/quill; libevm PR #329:
  https://github.com/ava-labs/libevm/pull/329): smart-account PQ verification whose availability
  is upstream-controlled — the registry must track it as UPSTREAM DEPENDENCY, not a StarsVPN suite.
- **WireGuard** (https://www.wireguard.com/): an example of a tightly versioned protocol that
  nevertheless hard-requires redesign for algorithm change — the counter-example StarsVPN must
  avoid by carrying explicit suite identifiers.
- **Warp messaging** (https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger):
  cross-chain message authenticity is signed by upstream Avalanche code; StarsVPN composes with it
  but does not control its algorithms — tracked as an external dependency row.

## Alternatives considered

1. Hard-coded v1 algorithms (WireGuard-style) — simplest, but any algorithm event forces a
   breaking fork of the whole ecosystem; rejected.
2. Fully negotiated algorithm zoo without policy — rejected: negotiation without a floor
   enables downgrade; an adversary-controlled negotiation surface grows with every pair.
3. Whole-ecosystem big-bang migration on algorithm events — rejected: violates
   migrate-without-redesign; transitional dual-stack is required.
4. Config-file agility only (no on-wire versions) — rejected: silent downgrade becomes
   undetectable on the wire.

## Decision

- **Versioned suite registry** — one table (documented in the crypto docs and enforced by tests)
  mapping every cryptographic context to allowed suites:

  | Context | v1 suite | Policy floor |
  |---|---|---|
  | VPN transport: hop KEM | Hybrid X25519 + ML-KEM-768, HKDF-SHA-256 over transcript | PQ required |
  | VPN transport: per-packet AEAD | ChaCha20-Poly1305 (AES-256-GCM where hardware-justified) | classical-symmetric OK |
  | Node identity & control-plane auth | ML-DSA-65 | PQ required |
  | Long-lived anchor signatures (optional) | SLH-DSA | PQ required |
  | Wallet signing | ECDSA (CLASSICAL tier) / Quill ML-DSA via ERC-1271 (PQ tier) | tier honesty rules |
  | Service receipts | ML-DSA-65 (node identity) | PQ required |
  | Release/config signing | ML-DSA-65; SLH-DSA where justified | PQ required |
  | Cross-chain messaging (Warp) | upstream-defined | external dependency, tracked |

- **Explicit identifiers on the wire:** every handshake, signature, and credential carries a
  suite/version identifier; unknown suites fail closed (reject, never guess).
- **Policy engine:** per-context minimum security level and PQ-required flags; clients
  configured to require PQ **silently refuse classical-only fallback**; negotiation transcripts
  are bound into HKDF so downgrade attempts are detectable and testable.
- **Deprecation schedule:** each suite entry carries states `ACTIVE → SOFT-DEPRECATED →
  REJECTED` with announced dates; SOFT-DEPRECATED suites still verify but are not newly selected;
  REJECTED suites are refused. The Quill precompile row stays `UPSTREAM DEPENDENCY` until an
  official release ships.
- **Migration without redesign:** adding a suite = registry row + negotiation version + tests;
  hybrid transition windows allow dual verification where needed (e.g., ECDSA→Quill wallet
  migration, [ADR-0009 — PQ wallet migration](0009-pq-wallet-migration.md)).

## Security consequences

Agility bounds the blast radius of algorithm breaks; explicit on-wire versions remove
ambiguous-cipher attacks; the cost is a larger code surface that must be reviewed per suite, and
downgrade tests must exist for every context (test matrix grows linearly with suites).

## Privacy consequences

Suite identifiers are visible on the wire; rare suites can fingerprint old clients — mitigated by
coordinated migration windows and (in HIGH_ANONYMITY) padding/mixing from ADR-0013. No context
gains or loses privacy from agility itself.

## Performance consequences

Identifier bytes and registry lookups are negligible; dual-stack verification during migration
windows costs CPU where active. Larger PQ artifacts (ML-DSA-65 signatures, ML-KEM-768 keys) are
inherent to the suites, not agility.

## Economic consequences

Migration engineering is continuous rather than zero; but avoiding ecosystem forks preserves the
value of deployed nodes, contracts, and clients. Deprecation dates must consider provider
hardware refresh cycles (candidate cadence by governance).

## Migration requirements

- [ADR-0009 — PQ wallet migration](0009-pq-wallet-migration.md) consumes this registry for wallet tiers.
- ADR-0011 (transport) and ADR-0017 (receipts/settlement) read their suites from the registry;
  their wire formats must already carry version bytes so registry updates are non-breaking.
- Registry changes are governance-controlled (multisig + timelock, SPEC-CANON §10); test suites
  must reject builds whose registry rows lack deprecation dates.

## Rejected alternatives

- Hard-coded suites; unbounded negotiation; big-bang migration; config-only agility (all above).

## Test requirements

Downgrade-attempt rejection per context; unknown-suite fail-closed behavior; transcript-binding
detection; SOFT-DEPRECATED non-selection with continued verification; REJECTED-suite refusal;
registry completeness (every crypto use site resolves to a row); documentation lint: no
non-PQ system labeled post-quantum.

## Related ADRs/documents

- [ADR-0011 — Onion routing](0011-onion-routing.md) — transport suite consumer.
- [ADR-0016 — Micropayments](0016-micropayments.md) / [ADR-0017 — Escrow and settlement](0017-escrow-and-settlement.md)
  — voucher, receipt, and settlement signature suites.
- [ADR-0015 — ZK proof system](0015-zk-proof-system.md) — proof-system identifiers join the registry.
- [ADR-0007 — Quill integration](0007-quill-integration.md),
  [ADR-0008 — EVM wallet compatibility](0008-evm-wallet-compatibility.md),
  [ADR-0009 — PQ wallet migration](0009-pq-wallet-migration.md),
  [ADR-0010 — VPN transport](0010-vpn-transport.md) — suite consumers on the wallet and transport side.
- [../SPEC.md](../SPEC.md) Part VI §9.4; [../../SPEC-CANON.md](../../SPEC-CANON.md) §3, §5, §10.

## Implementation status

Registry design canonical for v0.1.0. The v1 suite identifiers are encoded and the handshake's
fail-closed version/suite checks are IMPLEMENTED (unaudited) in
`node/crates/stars-crypto/src/registry.rs` and `node/crates/stars-crypto/src/hybrid.rs`; the
per-context policy engine (floors, deprecation states) does not exist, and the Quill precompile
remains an UPSTREAM DEPENDENCY. Registry v1 table above is candidate until fully test-enforced.

## References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Quill — https://www.avalanche.com/quill
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- WireGuard — https://www.wireguard.com/
