# Cryptography Overview — StarsVPN v1 VPN Cryptographic Suite

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5 · **Status:** PROPOSED

## 1. Purpose

Give the single authoritative summary of the StarsVPN v1 cryptographic suite: which algorithms are
used, in which plane, under which library and agility policy. This directory
(`docs/cryptography/`) is the detailed reference; this file is the map.

## 2. Scope

VPN transport, node identity, control-plane authentication, receipts, and configuration/release
signing. Wallet-tier cryptography is summarized here and detailed in
[../quill/quill-keys.md](../quill/quill-keys.md) (Quill is an upstream dependency, not part of the
StarsVPN-controlled suite). ZK proof systems are out of scope here (see
[../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md)).

## 3. Background & research

The v1 suite follows the finalized NIST post-quantum standards — FIPS 203 (ML-KEM), FIPS 204
(ML-DSA), FIPS 205 (SLH-DSA) — combined classically where long-term migration insurance matters
(hybrid X25519 + ML-KEM-768). Per ADR-0011/ADR-0012, KEM economics (kilobyte-scale encapsulations)
forced a departure from Sphinx-style per-packet Diffie–Hellman: StarsVPN establishes per-hop keys
once at circuit setup and uses symmetric onion layers per packet. Per ADR-0018, every algorithm
slot is versioned so algorithm replacement never requires ecosystem redesign.

## 4. Design — the v1 suite

| Purpose | v1 selection | Where used | Details |
|---|---|---|---|
| Per-hop key establishment (circuit setup) | Hybrid **X25519 + ML-KEM-768** | Data-plane transport | [hybrid-key-exchange.md](hybrid-key-exchange.md) |
| Node identity & control-plane signatures | **ML-DSA-65** | Identity, control plane, receipts, manifests, config | [ml-dsa.md](ml-dsa.md) |
| Long-lived anchor signatures (optional) | **SLH-DSA** | Only where hash-based defense-in-depth is justified | [slh-dsa.md](slh-dsa.md) |
| AEAD | **ChaCha20-Poly1305** (primary); AES-256-GCM only where hardware AES is justified | Per-packet onion layers | [encryption.md](encryption.md) |
| KDF | **HKDF-SHA-256** | Transcript combiner, session binding, rekey derivation | [hybrid-key-exchange.md](hybrid-key-exchange.md) |
| Replay protection | Per-hop replay windows + circuit nonces | Data plane | [encryption.md](encryption.md) |

### 4.1 Usage map — which primitive guards which plane

- **Transport (data plane):** the client performs one authenticated handshake per hop at circuit
  setup using hybrid X25519 + ML-KEM-768; HKDF-SHA-256 over the full handshake transcript derives
  independent per-hop traffic keys; each packet then carries nested ChaCha20-Poly1305 onion layers
  with strict per-hop nonce management and periodic rekeying
  ([../adr/0011-onion-routing.md](../adr/0011-onion-routing.md)).
- **Identity:** every node holds a long-lived ML-DSA-65 identity key, verified at provider
  registration and used to sign announcements, setup acknowledgments, control-plane messages,
  usage receipts, configuration, and release manifests ([authentication.md](authentication.md)).
- **Receipts:** providers counter-sign usage receipts under node identity (ML-DSA-65) — the
  settlement evidence of [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md);
  client-side vouchers use the wallet-tier credential instead (CLASSICAL today, honestly labeled).
- **Wallet:** per-tier authorization — `CLASSICAL` (ECDSA EOA, quantum-vulnerable, labeled as
  such), `HYBRID`, `POST-QUANTUM SMART ACCOUNT` (Quill-compatible, ML-DSA via ERC-1271;
  **upstream dependency**, [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)).
- **Anchors (optional):** SLH-DSA only for long-lived root/anchor keys where lattice-independent
  defense-in-depth is justified ([slh-dsa.md](slh-dsa.md)).

```mermaid
flowchart LR
    H["Hybrid X25519 + ML-KEM-768 (per hop, circuit setup)"] --> K["HKDF-SHA-256 over transcript"]
    K --> A["ChaCha20-Poly1305 / AES-256-GCM onion layers"]
    I["ML-DSA-65 node identity"] --> C["Control plane, receipts, manifests, config"]
    S["SLH-DSA (optional)"] --> R["Long-lived anchor keys"]
```

### 4.2 Library policy

1. All algorithms come from **maintained, reviewed, audited libraries**; post-quantum cryptography
   is never implemented from scratch (SPEC-CANON §5).
2. Consensus-relevant cryptography (anything verified on-chain) additionally requires official
   upstream releases (Subnet-EVM/libevm) — never an unaudited fork.
3. Cryptographic threat reasoning lives in [threat-model.md](threat-model.md); the mandatory
   honesty clause applies: multi-hop VPN does not guarantee anonymity against a global passive
   adversary, and traffic analysis is not solved by cryptography
   ([../research/traffic-analysis.md](../research/traffic-analysis.md)).

### 4.3 Cryptographic-agility principle

Every algorithm slot carries an explicit version and suite identifier on the wire; suites move
through an ACTIVE → SOFT-DEPRECATED → REJECTED lifecycle governed by the suite registry
([cryptographic-agility.md](cryptographic-agility.md),
[../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)). Clients configured
to require post-quantum protection silently refuse classical-only fallbacks; nothing is ever
silently downgraded ([protocol-versioning.md](protocol-versioning.md)).

## 5. Dependencies

NIST-standard implementations (FIPS 203/204/205) from the maintained library set, selected at
implementation time; HKDF-SHA-256 and the AEADs from the same audited libraries. The Quill
precompile is an upstream dependency for wallet tiers only — the VPN transport suite is independent
of it and works today.

## 6. Security assumptions

Confidentiality of a hop key requires breaking **both** X25519 and ML-KEM-768 (hybrid reasoning in
[threat-model.md](threat-model.md)); ML-DSA-65 unforgeability for node identity; audited libraries
are constant-time-correct — an inherited assumption tracked with dependency updates.

## 7. Limitations

Suite v1 is frozen as design only: no implementation, benchmarks, or audit exist. Candidate
parameters (rekey interval, replay-window size, SLH-DSA parameter set) are labeled as such in the
detail files. Wallet-tier PQ activation is blocked on upstream Quill.

## 8. Test requirements

Per [../testing/pqc-interoperability.md](../testing/pqc-interoperability.md): ML-KEM/ML-DSA
cross-library interoperability; hybrid handshake transcript binding; invalid ciphertext/signature
rejection; replay, downgrade, and key-substitution attempts; rekey chains; cross-platform
negotiation across all four clients (master spec Part VI §9.5).

## 9. Implementation status

**PROPOSED** — the suite is selected and versioned, canonical for v0.1.0 (SPEC-CANON §5). No
production implementation exists; no benchmarks or audits have been run. The Quill ML-DSA
precompile remains an **UPSTREAM DEPENDENCY**.

## 10. Related documents

- [threat-model.md](threat-model.md) · [hybrid-key-exchange.md](hybrid-key-exchange.md) ·
  [key-management.md](key-management.md) · [encryption.md](encryption.md) ·
  [authentication.md](authentication.md) · [forward-secrecy.md](forward-secrecy.md) ·
  [cryptographic-agility.md](cryptographic-agility.md) · [protocol-versioning.md](protocol-versioning.md)
- [../architecture/cryptographic-architecture.md](../architecture/cryptographic-architecture.md)
- [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md) ·
  [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)
- [../SPEC.md](../SPEC.md) Part VI · [../../SPEC-CANON.md](../../SPEC-CANON.md) §3, §5

## 11. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Quill — https://www.avalanche.com/quill
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- WireGuard — https://www.wireguard.com/
