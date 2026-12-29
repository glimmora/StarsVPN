# Post-Quantum Cryptography (NIST FIPS 203/204/205) — Research Summary

**Status:** PROPOSED (suite adoption) · **Feeds:** [ADR-0011](../adr/0011-onion-routing.md), [ADR-0018](../adr/0018-cryptographic-agility.md) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §3, §5

## Purpose and scope

Summarizes the three NIST post-quantum standards StarsVPN builds on, the hybrid composition rule,
migration and agility guidance, and implementation risks. Avalanche-specific smart-account
integration is in [quill.md](quill.md) and
[ADR-0007](../adr/0007-quill-integration.md). All sizes below are the published FIPS parameter
sizes.

## What it is

NIST finalized the first post-quantum standards in 2024: **FIPS 203 ML-KEM** (key encapsulation,
derived from Kyber), **FIPS 204 ML-DSA** (digital signatures, derived from Dilithium), and
**FIPS 205 SLH-DSA** (stateless hash-based signatures, derived from SPHINCS+). Security
categories reference classical workloads (roughly AES-128/192/256 key search for categories
1/3/5).

| Standard | Parameter sets | Categories | Public keys | Ciphertext / signature |
|---|---|---|---|---|
| ML-KEM | 512 / 768 / 1024 | 1 / 3 / 5 | 800 / 1,184 / 1,568 B | ct 768 / 1,088 / 1,568 B |
| ML-DSA | 44 / 65 / 87 | 2 / 3 / 5 | 1,312 / 1,952 / 2,592 B | sig 2,420 / 3,309 / 4,627 B |

- **ML-KEM** is for key establishment (confidentiality). Decapsulation uses *implicit rejection*:
  invalid ciphertexts yield pseudorandom keys rather than errors, removing a distinguishing
  oracle.
- **ML-DSA** is the general-purpose signature scheme (pure and pre-hash modes; hedged signing
  included in FIPS 204).
- **SLH-DSA** provides categories 1–5 in SHA-256 and SHAKE-256 flavors with small/fast-signing
  variants; signatures are kilobyte-scale (published sizes span roughly 8–50 KB). It is the slowest
  and largest option but rests on the most conservative assumptions — hash functions only — which
  suits long-lived, high-assurance anchors.

## Hybrid composition

PQ algorithms are young and cryptanalysis continues, so StarsVPN requires hybrid key
establishment (**X25519 + ML-KEM-768**): the exchange stays secure if **either** leg holds. The
binding rule is the critical part — both shared secrets, both public keys and ciphertexts, the
peer identity, and the full handshake transcript are fed through **HKDF-SHA-256** (SPEC-CANON
§5), so an adversary must break both legs and cannot mix, substitute, or replay key material.
Transcript binding also makes downgrade attempts detectable and testable
([ADR-0018](../adr/0018-cryptographic-agility.md)).

## Migration and cryptographic agility

- **"Harvest now, decrypt later"** makes PQ key establishment urgent for traffic whose
  confidentiality must survive into the quantum era; signatures become urgent where future
  verification must resist forgery.
- Agility rules (ADR-0018): a versioned suite registry; explicit suite identifiers on the wire;
  unknown suites fail closed; deprecation states with announced dates; overlapping dual-stack
  transition windows; policy floors so clients configured to require PQ silently refuse
  classical-only fallback.
- Wallet-tier honesty (SPEC-CANON §3): `CLASSICAL` (ECDSA) is always labeled quantum-vulnerable;
  no PQ badge merely for using an EVM address.

## Implementation risks (the part that actually breaks systems)

- **Never hand-roll PQC.** Constant-time lattice arithmetic, rejection sampling, and decoding are
  trap-prone; only maintained, audited libraries (SPEC-CANON §5 rule).
- **Nonce-class failures:** ML-DSA derives per-signature randomness; reusing or mismanaging it
  can expose the private key, exactly like ECDSA nonce failures. Non-hedged deterministic signing
  enlarges fault-injection exposure.
- **KEM pitfalls:** implicit-rejection handling; side channels in decapsulation;
  pre-standardization "Kyber" and FIPS "ML-KEM" use different domain separation and are not
  interchangeable.
- **Upstream discipline:** never deploy unaudited experimental forks of EVM verification code; the
  Quill ML-DSA precompile remains **UPSTREAM DEPENDENCY** until an official Subnet-EVM/libevm
  release ships (research: PR #329).

## What StarsVPN adopts

Hybrid X25519 + ML-KEM-768 per-hop KEM; ML-DSA-65 for node identity, control-plane signatures and
receipts; optional SLH-DSA for long-lived anchors; ChaCha20-Poly1305 AEAD; HKDF-SHA-256
transcript binding; the agility registry and deprecation process of ADR-0018.

## What StarsVPN rejects

Hand-rolled PQC; classical-only transport; PQ labels where none is earned; big-bang algorithm
migrations without overlap windows.

## Open questions

Where SLH-DSA anchors justify their cost; rekey cadence versus forward-secrecy epochs; on-chain
ML-DSA verification cost until the precompile ships; monitoring of future NIST revisions.

## Implementation status

**PROPOSED** — suite selection is canonical for v0.1.0 (SPEC-CANON §5) with no implementation;
Quill on-chain verification is **UPSTREAM DEPENDENCY**; no audits or benchmarks exist.

## Related documents

- [quill.md](quill.md) · [zero-knowledge.md](zero-knowledge.md) · [onion-routing.md](onion-routing.md) ·
  [comparative-analysis.md](comparative-analysis.md)
- [ADR-0007 — Quill integration](../adr/0007-quill-integration.md) ·
  [ADR-0009 — PQ wallet migration](../adr/0009-pq-wallet-migration.md) ·
  [ADR-0011 — Onion routing](../adr/0011-onion-routing.md) ·
  [ADR-0018 — Cryptographic agility](../adr/0018-cryptographic-agility.md)
- [Cryptographic architecture](../architecture/cryptographic-architecture.md)
- [SPEC-CANON.md](../../SPEC-CANON.md) §3, §5, §8

## References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Quill — https://www.avalanche.com/quill
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
