# Cryptographic Threat Model — Adversary Classes and Security Targets

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5–§6 · **Status:** PROPOSED

## 1. Purpose

State what the v1 cryptographic suite defends against, against whom, at what security level — and,
just as importantly, what cryptography does **not** defend against. The system-level threat model
(including operational, economic, and contract threats) lives in
[../security/threat-model.md](../security/threat-model.md); this file covers only the cryptographic
layer.

## 2. Scope

Cryptographic adversaries and guarantees for: per-hop key establishment, packet AEAD, node
identity signatures, receipts, and anchor keys. Non-cryptographic defenses (cover traffic, padding,
route diversity) are out of scope here and covered in
[../adr/0013-loopix-high-anonymity-mode.md](../adr/0013-loopix-high-anonymity-mode.md).

## 3. Background & research

The adversary model follows the VPN transport decisions (ADR-0010/0011): hybrid key establishment
exists because recorded classical traffic is decryptable later by a quantum-capable adversary
("harvest now, decrypt later"), and identity signatures are lattice-based because ECDSA would be
forged by the same adversary. The NIST security categories (from the NIST PQC project) provide the
standard yardstick: Category 1 ≈ key-search effort on AES-128, Category 3 ≈ AES-192,
Category 5 ≈ AES-256.

## 4. Design — adversary classes

- **Local / on-path adversary (classical, passive or active).** Observes or manipulates traffic
  between client and entry, or between hops. Defeated by: AEAD integrity, replay windows, and
  transcript-bound key establishment. Cannot read onion layers without the corresponding hop key.
- **Global passive adversary.** Records all traffic on all links, forever. Cryptography gives
  confidentiality of layered payloads **but does not give anonymity**: timing, volume, and size
  correlations remain, and the network-level honest claim stands — multi-hop VPN does not
  guarantee anonymity against a global passive adversary (SPEC-CANON §6).
- **Global active adversary.** Injects, drops, reorders, or rewrites packets; attempts replay,
  relay substitution, key substitution, and downgrade to classical-only suites. Defeated by: per-hop
  AEAD authentication, per-hop replay windows + circuit nonces, ML-DSA-65 identity verification at
  setup, transcript binding (any alteration changes derived keys), and the PQ policy floor.
- **Quantum-capable adversary (CRQC).** Assumptions: a cryptographically relevant quantum computer
  exists at some future time — timing is unknown and no claim about it is made; Shor-type attacks
  break ECDH/ECDSA outright, while Grover-type attacks only erode symmetric strength quadratically,
  keeping 256-bit symmetric keys comfortable. Against recorded traffic, only the ML-KEM-768
  component matters: classical X25519 recorded today is decryptable then; hybrid handshakes
  preserve confidentiality as long as ML-KEM-768 holds. CRQC also forges any CLASSICAL
  (ECDSA) wallet credential — hence tier labeling (SPEC-CANON §3).
- **Compromised or malicious providers.** Adjacent colluding pairs can link client↔destination;
  a compromised relay sees its own layer only until the next rekey
  ([forward-secrecy.md](forward-secrecy.md)). A malicious provider cannot forge another node's
  identity or receipts (ML-DSA-65 unforgeability) and cannot settle twice (idempotent settlement,
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)).

### 4.1 What each primitive defends

| Primitive | Defends against | Fails if |
|---|---|---|
| Hybrid X25519 + ML-KEM-768 | Passive/active key recovery, HNDL of recorded handshakes | Both components broken (see 4.2) |
| ChaCha20-Poly1305 / AES-256-GCM | Payload eavesdropping, tampering, injection per hop | Hop key or nonce discipline broken |
| ML-DSA-65 | Node-identity forgery, fake control messages, forged receipts, forged releases/config | Lattice (Module-SIS/Module-LWE) broken |
| SLH-DSA (optional anchors) | Same artifact forgery **even if lattice assumptions fail** | Underlying hash weakens |
| HKDF-SHA-256 transcript binding | Downgrade, cross-protocol, key-substitution, identity-misbinding | Non-malleable transcript not actually authenticated |

### 4.2 Security level targets

- Lattice primitives: **NIST Category 3** — ML-KEM-768 and ML-DSA-65 are both Category 3
  parameter sets (per FIPS 203/204).
- SLH-DSA anchors: Category 1/3/5 parameter sets available; selection is an open question
  ([slh-dsa.md](slh-dsa.md)).
- Symmetric layer: 256-bit keys (ChaCha20, AES-256) and 128-bit authentication tags —
  quantum-erosion headroom via Grover-type reasoning.
- Hybrid (X25519 + ML-KEM-768) target: **at least** the security of each component; the composite
  must never be weaker than either.

### 4.3 Composite / hybrid reasoning

The hybrid design is intentionally pessimistic: an adversary must break **both** X25519 (classical)
and ML-KEM-768 (post-quantum) to recover a hop key, because both shared secrets and the full
transcript feed HKDF-SHA-256 ([hybrid-key-exchange.md](hybrid-key-exchange.md)). This is
belt-and-braces: lattices are young; X25519 is mature. The composition itself (combiner choice,
transcript binding, downgrade handling) is a separate attack surface and **must be reviewed
externally, not assumed** — the master spec explicitly forbids assuming that combining two
algorithms automatically yields a secure hybrid protocol (Part VI §9.1).

## 5. Dependencies

Threat analysis assumes the library policy holds (maintained, audited implementations —
[overview.md](overview.md)); an insecure implementation voids every assumption above.

## 6. Security assumptions

Authenticated handshake transcripts (ML-DSA-65-verified node identities at setup); secure entropy
sources for key generation; side-channel-free library code; honest directory/registry listing of
revoked identities ([key-management.md](key-management.md)).

## 7. Limitations — explicit non-goals

1. **Traffic analysis is NOT solved by cryptography.** Timing, size, and volume correlation
   against a global passive adversary remain open; see
   [../research/traffic-analysis.md](../research/traffic-analysis.md) and
   [../adr/0013-loopix-high-anonymity-mode.md](../adr/0013-loopix-high-anonymity-mode.md) for the
   non-cryptographic mitigations under study.
2. Endpoint compromise (client malware, hostile exit destination) is out of scope.
3. Social engineering, Sybil economics, and governance capture are system-level threats
   ([../security/threat-model.md](../security/threat-model.md)).
4. Side-channel resistance is inherited from libraries, not proven here.
5. Long-lived node identity keys are not forward-secret by design
   ([forward-secrecy.md](forward-secrecy.md)).

## 8. Test requirements

Downgrade-attempt rejection (PQ-required clients refuse classical-only silently); invalid
ciphertext/signature rejection; replay windows; key-substitution and identity-misbinding tests;
hybrid component-failure orientation (fail if either KEM component is tampered); cross-platform
interoperability (master spec Part VI §9.5).

## 9. Implementation status

**PROPOSED** — the threat model is designed and consistent with ADR-0010/0011/0018; no
implementation, adversary simulation, or audit exists yet.

## 10. Related documents

- [overview.md](overview.md) · [hybrid-key-exchange.md](hybrid-key-exchange.md) ·
  [encryption.md](encryption.md) · [authentication.md](authentication.md) ·
  [forward-secrecy.md](forward-secrecy.md)
- [../security/threat-model.md](../security/threat-model.md) ·
  [../research/traffic-analysis.md](../research/traffic-analysis.md) ·
  [../research/post-quantum.md](../research/post-quantum.md)
- [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md) ·
  [../adr/0013-loopix-high-anonymity-mode.md](../adr/0013-loopix-high-anonymity-mode.md)
- [../SPEC.md](../SPEC.md) Part VI · [../../SPEC-CANON.md](../../SPEC-CANON.md) §5–§6

## 11. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
