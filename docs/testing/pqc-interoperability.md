# PQC Interoperability — Cross-Implementation and Cross-Platform Cryptographic Tests

**Status:** PROPOSED (no interop test has run) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §5 · **Spec:** [../SPEC.md](../SPEC.md) §47 (ML-DSA/ML-KEM interoperability workflows)

## 1. Purpose

Define the post-quantum interoperability test program: cross-implementation vector testing for
ML-KEM-768 and ML-DSA-65, hybrid handshake vectors across all client platforms, invalid-input
rejection, replay and downgrade resistance, key-substitution resistance, and session-rekeying
continuity. Goal: any conforming, audited implementation of FIPS 203/204 interoperates with
StarsVPN components, and non-conforming inputs fail closed everywhere.

## 2. Scope

The VPN cryptographic suite of [../cryptography/overview.md](../cryptography/overview.md) §4 as
used by nodes and the four clients. Wallet-tier ML-DSA on-chain verification is
[quill-testing.md](quill-testing.md); primitive-level unit correctness is
[unit-testing.md](unit-testing.md); end-to-end transport behavior is [vpn-testing.md](vpn-testing.md).

## 3. Background & research

FIPS 203 (ML-KEM) and FIPS 204 (ML-DSA) are finalized with official validation programs; NIST
publishes known-answer and ACVP vectors for implementations as they are validated. The StarsVPN
hybrid design (X25519 + ML-KEM-768, HKDF-SHA-256 over the full handshake transcript,
[ADR-0011](../adr/0011-onion-routing.md)) makes transcript-binding an interop surface: any
implementation must derive identical keys from identical transcripts, or the circuit fails closed.
Cross-platform negotiation across all four clients is mandated by the cryptography corpus
([../cryptography/overview.md](../cryptography/overview.md) §8) and master spec Part VI §9.5.

## 4. Design

### 4.1 Cross-implementation primitive vectors

- **ML-KEM-768:** official NIST KAT/ACVP vectors where published, executed against the selected
  audited library; then cross-implementation vectors — encapsulation from at least one other
  independently maintained implementation must decapsulate correctly (candidate: ≥ 2
  independently maintained implementations total, selected at implementation time,
  [../cryptography/ml-kem.md](../cryptography/ml-kem.md)). Implicit-rejection behavior must match
  FIPS 203 (a malformed ciphertext yields a pseudorandom shared secret; the handshake then fails
  its transcript check — never a distinguishable early abort).
- **ML-DSA-65:** official vectors for keygen/sign/verify; cross-implementation signature
  verification; context-string handling per FIPS 204 exactly as specified in
  [../cryptography/authentication.md](../cryptography/authentication.md).
- **Policy:** vectors are committed as test fixtures; all algorithms come from maintained,
  reviewed libraries — never implemented from scratch ([SPEC-CANON.md](../../SPEC-CANON.md) §5).

### 4.2 Hybrid handshake vectors across platforms

Recorded transcript fixtures (candidate list: one per suite version) are verified to derive
identical per-hop traffic keys on every platform pair — node ↔ node, client ↔ entry, and each of
Android/Windows/Linux/iOS against the same node release
([../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md),
[../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)). A fixture failing
on any platform is a release blocker. Negotiated suite identifiers are validated against the
suite registry lifecycle (ACTIVE/SOFT-DEPRECATED/REJECTED,
[../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)).

### 4.3 Negative interoperability (invalid input rejection)

| Class | Required behavior |
|---|---|
| Invalid ML-KEM ciphertext | decapsulation yields implicit rejection; handshake aborts cleanly; no distinguishable error leaks a valid-key oracle |
| Invalid ML-DSA signature | verification fails; control-plane message rejected ([../cryptography/ml-dsa.md](../cryptography/ml-dsa.md)) |
| Malformed/truncated handshake frames | rejected before parsing side effects ([../routing/packet-format.md](../routing/packet-format.md)) |

### 4.4 Replay, downgrade, and key-substitution tests

- **Replay:** captured handshakes replayed at any hop fail (per-hop replay windows + circuit
  nonces, [../cryptography/encryption.md](../cryptography/encryption.md)); replayed control-plane
  messages fail nonce/domain checks.
- **Downgrade:** PQ-required clients silently refuse classical-only fallbacks — a
  stripped-of-ML-KEM handshake proposal must fail closed with no partial session state
  ([SPEC-CANON.md](../../SPEC-CANON.md) §5); tampered suite/version fields never negotiate a
  weaker suite than both endpoints' minimums.
- **Key substitution:** swapping, reordering, or substituting node ML-DSA identity keys
  mid-handshake fails authentication; identity binding is checked at circuit setup against the
  registered key ([../nodes/node-identity.md](../nodes/node-identity.md)).

### 4.5 Session rekeying continuity

Per [../cryptography/forward-secrecy.md](../cryptography/forward-secrecy.md): rekey derivation
chains produce per-epoch keys that (a) differ from all prior keys, (b) decrypt traffic sent under
the new epoch and reject traffic under the old one, and (c) keep flows alive across the rekey —
a rekey must not force a circuit rebuild.

## 5. Dependencies

Official NIST vector sources as published; at least two audited implementations of each primitive
(candidate selection recorded when implementation begins); all four client platforms and the node
release under test; the suite registry.

## 6. Security assumptions

Fixtures contain no production keys; libraries are constant-time-correct per their audits — an
inherited assumption tracked with dependency updates ([../cryptography/threat-model.md](../cryptography/threat-model.md)).

## 7. Limitations

Vector availability depends on NIST publication schedules; cross-implementation tests cannot prove
conformance exhaustively — they sample official vectors and cross-check invariants; on-chain
ML-DSA verification remains upstream-gated ([quill-testing.md](quill-testing.md) §4.1). No vectors
have been executed; nothing has been verified.

## 8. Test requirements

Self-referential: §4.1–§4.5 is the requirement set; CI carries the ML-KEM/ML-DSA interoperability
workflows of spec §47; failures block release labeling.

## 9. Implementation status

**PROPOSED** — the interop program is defined; zero vectors, fixtures, or cross-platform runs exist.

## 10. Related documents

- [unit-testing.md](unit-testing.md) · [fuzzing.md](fuzzing.md) · [vpn-testing.md](vpn-testing.md) · [quill-testing.md](quill-testing.md) · [anonymity-testing.md](anonymity-testing.md) · [performance.md](performance.md)
- [../cryptography/overview.md](../cryptography/overview.md) · [../cryptography/ml-kem.md](../cryptography/ml-kem.md) · [../cryptography/ml-dsa.md](../cryptography/ml-dsa.md) · [../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md) · [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) · [../cryptography/forward-secrecy.md](../cryptography/forward-secrecy.md)
- [../security/pqc-security.md](../security/pqc-security.md) · [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) · [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 11. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- WireGuard — https://www.wireguard.com/
- Quill — https://www.avalanche.com/quill
