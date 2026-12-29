# ADR-0011: Onion Routing with Circuit-Setup KEM and Symmetric Per-Packet Layers

- **Status:** Accepted, canonical for v0.1.0
- **Date:** 2026-12-19
- **Purpose / Scope:** Defines the data-plane onion-encryption architecture for multi-hop
  forwarding (entry → middle → exit) on the StarsVPN L1 VPN, per master spec Part VIII and
  SPEC-CANON §5–§6. Covers per-hop key establishment, per-packet encryption, replay protection
  and rekeying. Does not cover cover traffic (ADR-0013) or payment authorization (ADR-0017).

## Problem

StarsVPN must forward VPN traffic through multiple independently operated relays so that no
single honest relay sees both the client endpoint and the destination. The construction must
provide per-hop confidentiality and integrity, replay protection, and forward secrecy against
a quantum-capable adversary — while keeping per-packet cost compatible with low-latency,
high-bandwidth VPN usage. Post-quantum key establishment (KEM) has different size and CPU
economics than classical Diffie–Hellman (DH), so classical onion designs cannot be copied
unchanged.

## Requirements

- Default **3-hop** circuits; 2-hop permitted by policy; entry/middle/exit role boundaries are
  design goals, not unconditional guarantees.
- Independent keys per hop; each relay strips only its own layer and learns only forwarding data.
- Prevent: replay, route manipulation, unauthorized relay substitution, packet tampering, session
  linking, key reuse, cross-circuit contamination.
- PQ key establishment: hybrid **X25519 + ML-KEM-768** per hop, combined via HKDF-SHA-256 over the
  full handshake transcript, with session binding, replay protection and downgrade protection.
- AEAD: **ChaCha20-Poly1305** primary (AES-256-GCM only where hardware AES is justified); strict
  nonce management; periodic rekeying; forward secrecy.
- No PQC implemented from scratch; maintained, reviewed libraries only.

## Research

- **Sphinx** (https://arxiv.org/abs/2312.08028): compact mix packet format whose header performs
  an ephemeral DH operation per hop, per packet. Elegant for mix messages because classical DH
  public keys are 32 bytes (X25519) and ephemeral keys give per-packet forward secrecy.
- **Tor specifications** (https://spec.torproject.org/): circuits with per-hop keys negotiated at
  circuit-extension time, replay caches for handshake cells, and per-circuit symmetric onion
  layers for relayed cells — the closest precedent to "setup-time keys, symmetric per-packet layers".
- **WireGuard** (https://www.wireguard.com/): after a 1-RTT handshake, traffic is pure symmetric
  AEAD with a 120-second rekey cycle — a proven model for the symmetric phase of a long-lived tunnel.
- **FIPS 203 ML-KEM** (https://csrc.nist.gov/pubs/fips/203/final): ML-KEM-768 public keys are
  1,184 bytes and ciphertexts 1,088 bytes. **Why Sphinx's per-packet DH trick does not map to KEM
  economics:** a per-packet, per-hop KEM encapsulation would add ≈2.2 KB of key material per hop
  per packet (1,184 + 1,088 bytes) plus KEM CPU per packet, versus 32 bytes for an X25519 public
  key — roughly 70× the key bytes (estimate from published FIPS 203 parameter sizes).

## Alternatives considered

1. Sphinx-style per-packet ephemeral DH per hop — best forward secrecy granularity, but breaks
   under ML-KEM economics (see Research) and classical-only DH is quantum-vulnerable.
2. Per-packet KEM encapsulation per hop — PQ and per-packet fresh, but packet-size inflation and
   CPU cost make it unusable for a VPN data plane (estimated, not benchmarked).
3. Single-hop VPN with nested client-built tunnels (Tor-style per-flow circuit extension) —
   rejected: more setup round trips per flow, worse streaming behavior.
4. Classical-only onion (X25519 everywhere) — rejected by policy: quantum-vulnerable.

## Decision

- **Circuit setup:** the client performs one authenticated handshake with each hop
  (entry, middle, exit) using hybrid X25519 + ML-KEM-768; per-hop keys are derived with
  HKDF-SHA-256 over the full transcript, domain-separated per hop, and bound to a circuit nonce.
  Handshake v1 is versioned; clients configured to require PQ silently refuse classical-only fallback.
- **Per packet:** the client applies nested AEAD layers (ChaCha20-Poly1305 primary); each relay
  authenticates and removes only its own layer, checks a per-hop sliding replay window
  (candidate: 64–128 packets, final value from testing), and enforces strict per-key nonce counters.
- **Rekeying:** each hop key chain rekeys periodically (candidate interval inspired by WireGuard's
  120 s cycle; final value set by benchmarks); rekey keys derive from the handshake secret chain,
  restoring forward secrecy in bounded epochs rather than per packet.
- **Circuit teardown** erases per-hop state; relays retain no unnecessary session metadata.

```mermaid
flowchart LR
    C["Client"] -->|"setup: hybrid KEM + HKDF"| E["Entry"]
    E -->|"setup"| M["Middle"]
    M -->|"setup"| X["Exit"]
    X -->|"layered symmetric packets"| W["Internet"]
```

## Security consequences

- Forward secrecy is **epoch-based, not per-packet**: compromising a hop key exposes that layer
  only until the next rekey; a quantum adversary recording traffic today retains per-hop layers
  that remain secret as long as the handshake secret chain resists attack.
- Replay windows and circuit nonces bound an adversary's ability to inject or echo traffic;
  per-hop AEAD authentication prevents tampering and unauthorized relay substitution when hop
  identity (ML-DSA-65 per SPEC-CANON §5) is verified at setup.
- Residual risks: long-lived node compromise exposes live layers for up to one epoch; timing and
  size analysis are out of scope here (see ADR-0013).

## Privacy consequences

Layered per-hop encryption means adjacent colluding pairs are needed to link client to
destination (subject to the mandatory honest claim: **multi-hop VPN does not guarantee anonymity
against a global passive adversary**). Setup-time keys reduce per-packet distinguishers versus
per-packet DH headers.

## Performance consequences

Setup cost (3 hybrid KEM handshakes, kilobyte-scale messages) is amortized over a session;
per-packet cost is a small constant number of symmetric AEAD operations plus a replay-window
check. Latency overhead per hop is one AEAD pass; no per-packet public-key operations.

## Economic consequences

KEM costs land at circuit setup, so provider hardware sizing is driven by symmetric throughput,
which is cheap; rekey interval trades CPU and FS granularity. Candidate impact on capacity
planning must be confirmed by benchmarks before provider tiers are finalized
([ADR-0006 — Provider staking](0006-provider-staking.md)).

## Migration requirements

- Handshake v1 carries explicit version and suite identifiers so later suites (ADR-0018) can be
  adopted by negotiation, not redesign.
- If per-packet KEM ever becomes viable (smaller KEMs, hardware acceleration), the wire format
  reserves version space to introduce it as v2 circuits without breaking v1 relays.

## Rejected alternatives

- Sphinx per-packet DH (quantum-vulnerable; incompatible economics under KEM substitution).
- Per-packet KEM encapsulation (size/CPU inflation, unproven at VPN throughput).
- Universal high-latency mixnet forwarding (rejected for default profiles; see ADR-0013).
- Classical-only onion and "trust the exit" single-hop VPN (rejected by policy and threat model).

## Test requirements

Invalid ciphertexts; invalid signatures; replay-window boundary and wrap; downgrade attempts;
key substitution; session hijacking; cross-circuit contamination; mid-session rekey; nonce
exhaustion handling; cross-platform interoperability (master spec Part VI §9.5).

## Related ADRs/documents

- [ADR-0010 — VPN transport](0010-vpn-transport.md) — per-hop AEAD and nonce discipline beneath this ADR.
- [ADR-0012 — Sphinx vs Outfox](0012-sphinx-vs-outfox.md) — packet/header discipline.
- [ADR-0013 — Loopix high-anonymity mode](0013-loopix-high-anonymity-mode.md) — traffic-analysis defenses.
- [ADR-0018 — Cryptographic agility](0018-cryptographic-agility.md) — suite registry and downgrade policy.
- [ADR-0019 — Blockchain/VPN separation](0019-blockchain-vpn-separation.md) — data-plane independence from chain RPC.
- [../SPEC.md](../SPEC.md) Part VIII §14; [../../SPEC-CANON.md](../../SPEC-CANON.md) §5–§6.

## Implementation status

Decision accepted and canonical for v0.1.0. Circuit-setup hybrid handshake and per-hop key
derivation are IMPLEMENTED (unaudited) in `node/crates/stars-crypto/src/hybrid.rs`, and the
per-packet onion sealing/peeling in `node/crates/stars-crypto/src/onion.rs` (layer framing:
`node/crates/stars-wire/src/onion.rs`); the forwarding loop, periodic rekeying, benchmarks, and
audit do not exist. Rekey interval and replay-window size are candidate parameters pending tests.

## References

- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
