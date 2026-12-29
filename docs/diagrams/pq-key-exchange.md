# PQ Key Exchange Diagram — Hybrid Circuit Setup and Rekey

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §5

## 1. Purpose and scope

Circuit-setup key establishment: hybrid **X25519 + ML-KEM-768** per hop, combined via HKDF-SHA-256 over
the full handshake transcript, and epoch-based rekeying for forward secrecy. This flow is independent
of Quill (it governs VPN transport, not on-chain accounts).

## 2. Setup handshake (per hop, versioned v1)

```mermaid
sequenceDiagram
    participant Cl as Client
    participant En as Entry node
    participant Mi as Middle node
    participant Ex as Exit node
    Note over Cl: v1 handshake, PQ required by policy, no classical fallback
    Cl->>En: Hop 1 setup - X25519 ephemeral share plus ML-KEM-768 encapsulation
    En-->>Cl: X25519 share plus ML-KEM-768 ciphertext, ML-DSA-65 signed ack
    Cl->>Mi: Hop 2 setup relayed through the entry node
    Mi-->>Cl: Hop 2 KEM response, signed ack
    Cl->>Ex: Hop 3 setup relayed through entry and middle
    Ex-->>Cl: Hop 3 KEM response, signed ack
    Note over Cl,Ex: HKDF-SHA-256 over the full transcript binds version, circuit nonce, hop identities, both KEM outputs
    Note over Cl,Ex: Domain separation yields independent per-hop AEAD keys
```

## 3. Key schedule and rekey chain

```mermaid
flowchart LR
    TR["Full handshake transcript - version, circuit nonce, identities, X25519 and ML-KEM-768 outputs"]
    KD["HKDF-SHA-256, domain-separated per hop"]
    K1["Entry hop key"]
    K2["Middle hop key"]
    K3["Exit hop key"]
    AE["ChaCha20-Poly1305 onion layers per packet"]
    RK["Rekey - HKDF chain from the current epoch, candidate interval, old keys erased"]

    TR --> KD
    KD --> K1
    KD --> K2
    KD --> K3
    K1 --> AE
    K2 --> AE
    K3 --> AE
    AE -->|"each epoch"| RK
    RK -->|"next-epoch keys"| AE
```

## 4. What the diagrams show

The hybrid property is the core security argument: an attacker must break **both** X25519 and ML-KEM-768
to recover hop-key material, so the compromise of one primitive alone does not break confidentiality.
Each hop runs its own authenticated exchange; setup messages requiring node authentication are signed
with the node's ML-DSA-65 identity key. The combined secret is extracted and expanded with HKDF-SHA-256
over the **full transcript**: KDF info strings bind protocol version, algorithm identifiers, circuit
nonce, hop role, and hop identities. This transcript binding prevents key-substitution,
identity-misbinding, route-manipulation, and cross-circuit contamination, and guarantees no key reuse
across versions, hops, or purposes. The handshake is explicitly versioned (v1); clients configured to
require PQ silently refuse classical-only fallback — downgrade protection is policy-enforced, never a
user prompt. After setup, all per-packet work is symmetric AEAD only (companion flow in
[onion-routing.md](onion-routing.md)); the kilobyte-scale KEM costs land once per circuit and amortize
over the session. Forward secrecy is **epoch-based, not per-packet**: each hop-key chain rekeys on a
schedule (candidate interval inspired by WireGuard's 120 s cycle, finalized by benchmarks) by deriving
next-epoch keys from the current epoch via HKDF; after rekey, old epoch keys are erased, so recorded
traffic remains protected even if a node key is later compromised — bounded by one epoch of exposure
for a long-lived node compromise. All primitives come from maintained, reviewed libraries;
nothing is implemented from scratch.

## 5. Related documents

- [../architecture/cryptographic-architecture.md](../architecture/cryptographic-architecture.md) — authoritative suite and key hierarchy
- [../architecture/control-plane.md](../architecture/control-plane.md) — where the setup handshake lives
- [../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md) · [../cryptography/forward-secrecy.md](../cryptography/forward-secrecy.md) · [../cryptography/key-management.md](../cryptography/key-management.md) · [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) · [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)
- Companion packs: [onion-routing.md](onion-routing.md) · [system-architecture.md](system-architecture.md)

## 6. Test requirements

Cross-library ML-KEM/ML-DSA interoperability; transcript-tampering and key-substitution rejection;
downgrade-attempt refusal; rekey continuity without circuit interruption; nonce-exhaustion handling;
cross-platform negotiation on all four clients ([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md),
[../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 7. Implementation status

**PROPOSED** — no handshake is implemented and no benchmark exists; the rekey interval and replay-window
constants are candidates pending tests ([SPEC-CANON.md](../../SPEC-CANON.md) §5). The VPN transport
suite does not depend on the upstream Quill precompile.

## 8. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Sphinx (per-packet DH comparison) — https://arxiv.org/abs/2312.08028
- WireGuard (rekey-cycle baseline) — https://www.wireguard.com/
