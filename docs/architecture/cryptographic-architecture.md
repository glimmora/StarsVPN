# Cryptographic Architecture — v1 Suite, Key Hierarchy, Agility

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §3, §5

## 1. Purpose

Define the complete cryptographic architecture: the v1 algorithm suite, the key hierarchy across
node identities, circuit keys, and wallet tiers, algorithm versioning and negotiation, cryptographic
agility hooks, and the implementation policy that keeps all of this honest and auditable.

## 2. Scope

Cryptographic selection and key management at architecture level. Protocol wire-format details live
in [../clients/client-protocol.md](../clients/client-protocol.md) and
[../cryptography/](../cryptography/overview.md); Quill's smart-account architecture lives in
[../quill/overview.md](../quill/overview.md).

## 3. Background & research

The v1 suite follows the NIST post-quantum standards (FIPS 203 ML-KEM, FIPS 204 ML-DSA, FIPS 205
SLH-DSA) combined classically where long-term compatibility matters (hybrid X25519 + ML-KEM-768).
Per ADR-0012, KEM-based design forced a departure from Sphinx-style per-packet DH (see
[data-plane.md](data-plane.md)). Per ADR-0018, every algorithm slot is versioned so migrations do not
require redesigning the system. Quill governs on-chain smart-account authorization only and is an
**upstream dependency**; the VPN transport suite is independent of it.

## 4. Design

### 4.1 v1 suite (canonical, per SPEC-CANON §5)

| Purpose | v1 selection | Notes |
|---|---|---|
| Circuit key establishment (per hop) | Hybrid **X25519 + ML-KEM-768** | FIPS 203; combined via HKDF-SHA-256 over the full handshake transcript |
| Node identity & control-plane signatures | **ML-DSA-65** | FIPS 204 |
| Long-lived anchor signatures (optional) | **SLH-DSA** | FIPS 205, where hash-based defense-in-depth is justified |
| AEAD | **ChaCha20-Poly1305** (primary); AES-256-GCM only where hardware AES is justified | Strict nonce management; per-hop keys |
| KDF | **HKDF-SHA-256** | Session binding, rekey derivation |
| Replay protection | Per-hop replay windows + circuit nonces | v1 constants, candidate until frozen |

Handshake is versioned (v1); downgrade protection: clients configured to require PQ **silently
refuse** classical-only fallbacks.

### 4.2 Key hierarchy

```mermaid
flowchart TB
    ID["Node identity key - ML-DSA-65"] --> SIG["Announcements, setup acks, receipts, config"]
    AN["Anchor signatures - optional SLH-DSA"] --> CFG["Long-lived config and release anchors"]
    CS["Circuit setup - hybrid X25519 + ML-KEM-768 per hop"] --> KD["HKDF-SHA-256 over transcript"]
    KD --> H1["Entry hop key"]
    KD --> H2["Middle hop key"]
    KD --> H3["Exit hop key"]
    H1 --> A1["ChaCha20-Poly1305 layer 1"]
    H2 --> A2["ChaCha20-Poly1305 layer 2"]
    H3 --> A3["ChaCha20-Poly1305 layer 3"]
    W1["Wallet CLASSICAL - ECDSA EOA"] --> P1["On-chain authorization - quantum-vulnerable, labeled"]
    W2["Wallet HYBRID"] --> P2["Policy - classical plus PQ authorization"]
    W3["Wallet PQ smart account - Quill"] --> P3["ML-DSA via ERC-1271 - upstream gated"]
```

- **Node identity keys (ML-DSA-65):** long-lived, hardware-backed storage where supported, generated
  from secure entropy, never in application databases or public RPC; rotation via re-registration.
  Used for: directory announcements, setup acknowledgment signing, usage receipts, configuration and
  release manifests.
- **Circuit ephemeral keys:** established per circuit per hop via the hybrid KEM; evolve via HKDF
  rekey chains (forward secrecy); erased at teardown. Never mixed with identity keys.
- **Wallet tiers** (always displayed): `CLASSICAL` (EOA/ECDSA — quantum-vulnerable and labeled as
  such), `HYBRID` (classical + PQ authorization policy), `POST-QUANTUM SMART ACCOUNT`
  (Quill-compatible, ML-DSA via ERC-1271). A PQ badge is never shown merely because a wallet uses an
  EVM address.
- **Optional SLH-DSA anchors:** for long-lived manifests whose integrity must survive even if
  lattice assumptions weaken — used only where justified, never by default everywhere.

### 4.3 Versioning and negotiation

- Every handshake and signed artifact carries a **version** and **suite identifiers**; v1 is the
  initial frozen set. Negotiation picks the highest mutually supported version.
- Downgrade protection is policy-enforced: PQ-requiring clients refuse classical-only sessions
  silently (no prompt to accept risk), preventing social-engineering downgrades.
- KDF `info` strings bind: protocol version, algorithm identifiers, circuit nonce, hop role — so key
  material is never reused across versions, hops, or purposes.

### 4.4 Cryptographic agility hooks

- **Algorithm registries:** each slot (KEM, signature, AEAD, KDF, hash) is an identifier; adding a
  v2 suite is a registry change plus negotiation support, not a redesign.
- **Contract-side seams:** the ERC-1271 adapter and the ZK verifier interface are the on-chain
  agility points — swaps happen behind stable interfaces with timelocked governance.
- **Separation of concerns** (per ADR-0018): transport, node identity, wallet signing, smart-account
  authorization, validator authentication, control-plane authentication, payment receipts, release
  signing, and cross-chain messaging are independently versioned domains.
- **Deprecation policy:** algorithms get announced deprecation schedules; no silent removal.

### 4.5 Implementation policy

1. All algorithms come from **maintained, reviewed, audited libraries** — never hand-rolled, never
   experimental forks of consensus-relevant code.
2. Consensus-relevant cryptography (anything verified on-chain) additionally requires upstream
   releases (Subnet-EVM/libevm) — no unaudited precompile forks.
3. Dependency review in CI (vulnerable-dependency scanning, reproducible builds).
4. Cross-library and cross-platform interoperability tests are mandatory before any suite freeze
   ([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)).

### 4.6 PQ status honesty

- The ML-DSA EVM precompile (Quill) is **UPSTREAM DEPENDENCY** — not active in any StarsVPN network
  today, and must not be claimed active until an official compatible Subnet-EVM/libevm release ships.
- STV L1 transactions today would be classical (ECDSA EOA / CLASSICAL tier) — honestly labeled.
- Elliptic-curve SNARKs are **not** post-quantum and are never labeled so; ZK direction prefers
  STARK-family (hash-based, transparent) where PQ plausibility matters.
- Harvest-now-decrypt-later applies to recorded classical traffic; the v1 hybrid transport is the
  mitigation for VPN traffic recorded from day one.

## 5. Dependencies

- NIST-standard implementations (FIPS 203/204/205) from maintained libraries.
- Quill upstream (libevm PR #329 and official Subnet-EVM releases) for the PQ wallet tier only.
- Data/control/settlement planes consume this suite ([data-plane.md](data-plane.md),
  [control-plane.md](control-plane.md), [settlement-plane.md](settlement-plane.md)).

## 6. Security assumptions

- Hybrid construction confidentiality: attacker must break **both** X25519 and ML-KEM-768 to recover
  hop keys; transcript binding prevents key-substitution and identity-misbinding attacks.
- ML-DSA-65 unforgeability for node identity; replay windows hold per hop (see [data-plane.md](data-plane.md)).
- Library implementations are constant-time-correct per their audits — an inherited assumption,
  tracked with dependency updates.

## 7. Limitations

- Suite v1 is frozen for design only; benchmarks (handshake latency, packet overhead, KEM cost on
  client hardware) do not exist yet and must precede the interoperability freeze.
- SLH-DSA usage is optional and not yet placed in concrete artifacts.
- Wallet PQ tier activation is blocked on upstream Quill (UPSTREAM DEPENDENCY); HYBRID tier policy
  details are PROPOSED.

## 8. Test requirements

ML-KEM/ML-DSA interoperability across libraries; hybrid handshake proof-orientation checks
(ECDH vs KEM component failures); invalid ciphertext/signature rejection; replay and downgrade
attempts; rekey-chain forward-secrecy verification; cross-platform suite negotiation on all four
clients ([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md),
[../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** — the suite is selected and versioned; no production implementation exists. Quill /
ML-DSA precompile: **UPSTREAM DEPENDENCY**. Suite v2 candidates and deprecation schedules: none yet
(RESEARCH REQUIRED when the time comes). All libraries to be finalized at implementation time from
the maintained set.

## 10. Related documents

- [system-overview.md](system-overview.md) · [data-plane.md](data-plane.md) · [control-plane.md](control-plane.md)
- [../cryptography/overview.md](../cryptography/overview.md), [../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md),
  [../cryptography/cryptographic-agility.md](../cryptography/cryptographic-agility.md),
  [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md),
  [../cryptography/key-management.md](../cryptography/key-management.md)
- [../quill/overview.md](../quill/overview.md), [../quill/quill-keys.md](../quill/quill-keys.md)
- [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md),
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 11. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Quill — https://www.avalanche.com/quill ·
  Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- Sphinx (per-packet DH comparison) — https://arxiv.org/abs/2312.08028
- WireGuard (symmetric tunneling baseline) — https://www.wireguard.com/
