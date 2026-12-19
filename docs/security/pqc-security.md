# Post-Quantum Implementation Security — Nonces, Hedging, KEM Pitfalls, Combiners, Supply Chain

**Status:** PROPOSED (no PQC code beyond an empty scaffold crate) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §5 · **Decision:** [ADR-0011](../adr/0011-onion-routing.md), [ADR-0018](../adr/0018-cryptographic-agility.md)

## 1. Purpose

Analyze the risks of **implementing** post-quantum cryptography wrong even when the algorithms are
right: nonce and hedging discipline for ML-DSA, KEM decapsulation pitfalls, hybrid-combiner flaws,
library supply chain, downgrade, and divergence between implementations and the FIPS standards.
Algorithm-level adversary analysis is [../cryptography/threat-model.md](../cryptography/threat-model.md).

## 2. Scope

All StarsVPN PQC use sites: transport KEM (X25519 + ML-KEM-768), node identity and receipts
(ML-DSA-65), optional anchors (SLH-DSA), release/config signing, and (upstream) Quill account
verification. Node/ops hardening is [node-security.md](node-security.md).

## 3. Background & research

StarsVPN never implements PQC from scratch — maintained, reviewed libraries only
([SPEC-CANON.md](../../SPEC-CANON.md) §5). But calling a library correctly is still a security
discipline: FIPS 204 signing has deterministic and hedged variants, ML-KEM decapsulation defines
implicit rejection, and the master spec explicitly forbids assuming that combining two algorithms
yields a secure hybrid ([../SPEC.md](../SPEC.md) Part VI §9.1 — composition must be reviewed, not
assumed). These implementation-level failure modes are the subject here.

## 4. Design — risk register

| Risk | Failure mode | Control (design) |
|---|---|---|
| **Nonce misuse (AEAD)** | Reusing a ChaCha20-Poly1305 / AES-256-GCM nonce under the same key breaks confidentiality and integrity catastrophically | Strict per-key monotonic counters; nonce-exhaustion handling (rekey before wrap); per-hop keys limit blast radius; counter discipline tested at replay-window boundaries ([ADR-0011](../adr/0011-onion-routing.md)) |
| **Non-hedged ML-DSA signing** | Pure deterministic signing is exposed to fault-injection and side-channel key-recovery attacks that leak the key across correlated signatures | Use FIPS 204 hedged signing (randomized with the seed) wherever the library exposes it; document the variant per use site; signing runs on the key-holding host only |
| **KEM decapsulation pitfalls** | ML-KEM decapsulation must not reveal whether a ciphertext was valid (implicit rejection/foiling); explicit error paths or timing leaks enable chosen-ciphertext attacks; non-constant-time code leaks secrets | Use the library's encapsulate/decapsulate API verbatim — never re-implement the check; constant-time requirements inherited from the library and verified in selection; decapsulation-failure oracle tests ([../cryptography/ml-kem.md](../cryptography/ml-kem.md)) |
| **Hybrid combiner flaws** | Naive XOR/concat of two shared secrets can be weaker than either; unauthenticated transcripts allow identity-misbinding or key-substitution; the composite must fail if **either** component is tampered | HKDF-SHA-256 over **both** shared secrets **and the full handshake transcript**, domain-separated per hop and bound to the circuit nonce; fail-closed on any component mismatch; the combiner itself is an explicit external-review item — never assumed ([../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md)) |
| **Library supply chain** | Compromised or typo-squatted crate, stale fork, or silent upstream change introduces backdoors or breaks determinism | Pinned, lockfile-verified dependencies; maintained-and-reviewed library policy; dependency review in CI; cargo-audit-style vulnerability scanning; every PQ artifact traces to a named release |
| **Downgrade attacks** | An adversary strips PQ components from negotiation so the session falls back to classical-only | On-wire suite/version identifiers on every handshake and signature; unknown suites fail closed; negotiation transcript bound into HKDF (downgrade is detectable and breaks derived keys); PQ-required clients silently refuse classical-only fallback ([ADR-0018](../adr/0018-cryptographic-agility.md)) |
| **Implementation-vs-standard divergence** | Draft-era or divergent parameter sets (ML-DSA-44/65/87 confusion), mismatched test vectors, or subtle encoding differences make nodes disagree or interop fail — or worse, accept invalid material | Standards named by FIPS number and parameter set in the suite registry; known-answer test vectors pinned in CI; cross-platform interop required before release ([../SPEC.md](../SPEC.md) §9.5); any divergence from the standard text is a defect |

### 4.1 Cross-cutting rules

- One suite per context, named in the versioned registry; no ad-hoc algorithm selection.
- Key generation only from secure entropy on the key-holding host; no key material in
  application databases, public RPC, or repositories ([SPEC-CANON.md](../../SPEC-CANON.md) §10).
- `stars-crypto` exists today only as an empty scaffold crate: **no PQC implementation exists yet**,
  so every control above is unexercised design.

## 5. Dependencies

Maintained PQC libraries (selection documented per primitive); the suite registry and policy engine
([ADR-0018](../adr/0018-cryptographic-agility.md)); CI pinned-vectors and interop jobs; the Quill
upstream stack for account-side verification ([quill-security.md](quill-security.md)).

## 6. Security assumptions

Selected libraries correctly implement FIPS 203/204/205 and are constant-time where required;
entropy sources are sound; the combiner review actually happens before mainnet (it is a gate, not a
formality).

## 7. Limitations

Implementation risk cannot be fully assessed before implementation exists; library selection is
open; side-channel posture is inherited from libraries and host hardening, not proven here. The
hedged-vs-deterministic variant per use site is an open question with candidate answer "hedged
everywhere the API allows".

## 8. Test requirements

Known-answer vectors per primitive in CI; nonce-reuse and nonce-exhaustion negative tests;
decapsulation-failure (foiling) tests; hybrid fail-closed tests (tamper either KEM component →
handshake aborts); downgrade-attempt rejection per context; cross-platform interop
([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)); wire-format conformance
across node/client platforms ([../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** — the discipline is defined, no code exists to enforce it (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)); `stars-crypto` is an empty scaffold. Quill-side
verification: UPSTREAM DEPENDENCY.

## 10. Related documents

- [threat-model.md](threat-model.md) · [quill-security.md](quill-security.md) ·
  [node-security.md](node-security.md) · [routing-security.md](routing-security.md)
- [../cryptography/overview.md](../cryptography/overview.md) ·
  [../cryptography/threat-model.md](../cryptography/threat-model.md) ·
  [../cryptography/ml-kem.md](../cryptography/ml-kem.md) · [../cryptography/ml-dsa.md](../cryptography/ml-dsa.md) ·
  [../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md) ·
  [../cryptography/key-management.md](../cryptography/key-management.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)
- [../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)

## 11. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- WireGuard (symmetric-phase nonce/rekey discipline) — https://www.wireguard.com/
- Tor specifications (replay-cache precedent) — https://spec.torproject.org/
- Quill (upstream account-side PQ) — https://www.avalanche.com/quill
