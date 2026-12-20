# Hybrid Key Exchange — X25519 + ML-KEM-768 per Hop

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5 · **Status:** PROPOSED

## 1. Purpose

Specify the v1 per-hop key-establishment construction: why it is hybrid, the exact combiner design,
what is bound into the transcript, how downgrades are prevented, and where forward secrecy comes
from. This is the heart of the data-plane handshake (ADR-0010/ADR-0011).

## 2. Scope

The circuit-setup handshake between client and each relay (entry, middle, exit). Packet-layer
AEAD, rekey chains, and replay windows are covered in [encryption.md](encryption.md) and
[forward-secrecy.md](forward-secrecy.md).

## 3. Background & research

Classical authenticated key exchange (X25519) is mature but quantum-broken in principle (Shor-type
attacks). Post-quantum KEMs (FIPS 203) resist those attacks but are cryptanalytically young. The
standard industry answer during the migration era is to run both and combine them so an adversary
must break both. The master spec explicitly warns that **combining two algorithms does not
automatically produce a secure hybrid protocol** (Part VI §9.1) — the combiner and the
transcript binding must be reviewed as a composition. Sphinx's per-packet DH was rejected for the
KEM era ([../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md)), so the hybrid KEM
runs once per hop at circuit setup.

## 4. Design

### 4.1 Why hybrid during migration

1. **Harvest-now-decrypt-later:** a recording adversary storing today's X25519-only handshake
   decrypts recorded traffic once a CRQC exists. The ML-KEM-768 component closes that window for
   recorded traffic as long as it holds.
2. **Implementation-maturity insurance:** if ML-KEM-768 falls to cryptanalysis, X25519 still
   protects the classical threat model.
3. **Single-minded cost:** the hybrid adds one X25519 exchange (32-byte artifacts) on top of
   ML-KEM-768 — marginal against the KEM's kilobyte-scale setup messages.

PQ-only is not selected for v1 because lattice assurance is young; classical-only is forbidden by
policy (§4.4).

### 4.2 Combiner design

For each hop, the client and relay run X25519 and ML-KEM-768 in parallel:

```mermaid
flowchart LR
    X["X25519(ephemeral)" ] -->|ss_X| H["HKDF-SHA-256"]
    M["ML-KEM-768 Encaps/Decaps"] -->|ss_PQ| H
    T["Full handshake transcript (incl. version, suite IDs, identities, circuit id, nonces)"] -->|transcript hash| H
    H -->|OKM domain-separated per hop| K["Per-hop initial traffic keys + rekey chain seed"]
```

- Both shared secrets and the **full handshake transcript** are input to HKDF-SHA-256 — never a
  naive concatenation of secrets, and never a transcript-free combination.
- HKDF `info` strings domain-separate every output: protocol version, suite identifiers, hop
  index/role, key purpose (forward vs return direction, rekey chain). One handshake therefore
  yields cryptographically independent keys per hop and per direction
  ([key-management.md](key-management.md)).
- Return-path keys (exit → client direction) derive from the same transcript with distinct `info`,
  keeping them independent of forward keys per ADR-0012.

### 4.3 Transcript binding

The transcript hash binds, at minimum: protocol version and suite identifiers, the client's and
relay's node-identity commitments (ML-DSA-65-verified at setup,
[authentication.md](authentication.md)), the circuit identifier/nonce, all exchanged ephemeral
public keys and KEM ciphertexts, and the handshake message nonces. Consequences: any tampering,
reordering, or version-flipping changes the derived keys; identity-misbinding and
key-substitution attempts fail because the identity commitment is inside the KDF input.

### 4.4 Downgrade protection

- The handshake is versioned (v1) and every message carries explicit suite identifiers; unknown
  suites fail closed (reject, never guess).
- **Policy:** clients configured to require PQ **silently refuse** classical-only fallbacks
  (SPEC-CANON §5) — no prompt, no accepting risk on the user's behalf, no social-engineering
  surface.
- Because the offered suite list is inside the transcript, an active attacker's attempt to strip
  the ML-KEM component changes the transcript and the handshake fails rather than degrading.
- Classical-only negotiation is forbidden by the suite registry for transport contexts
  ([cryptographic-agility.md](cryptographic-agility.md)).

### 4.5 Forward secrecy

Ephemeral keys are generated fresh **per circuit, per hop**; nothing long-term enters the KDF
except identity commitments (public data). Periodic rekeying evolves per-hop keys from the
handshake-derived rekey chain and erases predecessors, restoring forward secrecy in bounded epochs
([forward-secrecy.md](forward-secrecy.md)). Compromise of a relay's long-term identity key does
**not** decrypt past handshakes — it enables future impersonation until revocation.

## 5. Dependencies

Audited X25519 + ML-KEM-768 + HKDF-SHA-256 implementations; ML-DSA-65 identity verification;
versioned handshake framing ([protocol-versioning.md](protocol-versioning.md)).

## 6. Security assumptions

IND-CCA security of ML-KEM-768, CDH-type hardness of X25519, PRF security of HKDF-SHA-256 — and
the **composition claim**: that the combiner (both secrets + authenticated transcript into HKDF)
preserves the security of the components. The hybrid is at least as strong as either component for
passive confidentiality; the active-adversary property depends on the transcript binding above.

## 7. Limitations — honest note

**The security of the composition must be reviewed, not assumed.** The master spec (Part VI §9.1)
requires a reviewed construction and documented security rationale before implementation; external
cryptographic review of the exact combiner, transcript format, and KDF `info` strings is a
pre-implementation gate. No benchmarks exist for handshake latency on client hardware; the KEM
component makes setup messages kilobyte-scale per hop (estimate from FIPS 203 parameter sizes).

## 8. Test requirements

Transcript-binding tests (flip any field → different keys); downgrade attempts refused silently by
PQ-required clients; component-failure orientation (corrupt only the X25519 or only the KEM
element → handshake must fail); identity-misbinding and key-substitution vectors; cross-library
interoperability; nonce/circuit-id uniqueness enforcement
([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — the construction is canonical for v0.1.0 per SPEC-CANON §5 and is
coded in `node/crates/stars-crypto/src/hybrid.rs` (byte-exact per-hop messages:
`node/crates/stars-proto/src/hop_setup.rs`). The mandated external review of the composition
(§7) has not occurred, so this is not yet a reviewed construction.

## 10. Related documents

- [overview.md](overview.md) · [ml-kem.md](ml-kem.md) · [encryption.md](encryption.md) ·
  [authentication.md](authentication.md) · [forward-secrecy.md](forward-secrecy.md) ·
  [cryptographic-agility.md](cryptographic-agility.md) · [protocol-versioning.md](protocol-versioning.md)
- [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md) ·
  [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md)
- [../SPEC.md](../SPEC.md) Part VI §9.1 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §5

## 11. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- WireGuard — https://www.wireguard.com/
- Tor specifications — https://spec.torproject.org/
- Sphinx packet format — https://arxiv.org/abs/2312.08028
