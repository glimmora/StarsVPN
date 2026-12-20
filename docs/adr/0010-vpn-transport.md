# ADR-0010: VPN Transport — Onion-Encrypted Tunnels

**Status:** Accepted, canonical for v0.1.0
**Date:** 2026-12-19
**Supersedes:** none

## Problem

StarsVPN needs a data-plane transport that provides route privacy (no single operator sees both
client and destination) and post-quantum confidentiality, at VPN line-rate performance, over
commodity networks. This ADR selects the transport architecture: tunnel topology, when and how
per-hop keys are established, packet-layer cryptography, replay protection, and rekeying.
Scope: transport mechanics only — circuit *construction* policy and packet *format* details are
[ADR-0011](0011-onion-routing.md) (onion routing) and
[ADR-0012](0012-sphinx-vs-outfox.md) (Sphinx versus Outfox).

## Requirements

- Route privacy via layered encryption over a multi-hop circuit (default 3-hop: entry → middle →
  exit; 2-hop permitted by policy) (`SPEC-CANON.md` §6).
- Post-quantum key establishment: hybrid **X25519 + ML-KEM-768** (FIPS 203), combined via
  HKDF-SHA-256 over the full handshake transcript — never naive concatenation.
- AEAD per hop: **ChaCha20-Poly1305** primary (AES-256-GCM only where hardware AES is
  justified); strict nonce management.
- Replay protection: per-hop replay windows + circuit nonces; periodic rekeying.
- Versioned handshake (v1) with downgrade protection: clients configured to require PQ silently
  refuse classical-only fallbacks.
- Packet forwarding never requires a per-packet blockchain RPC call (`SPEC-CANON.md` §4).
- All algorithms from maintained, reviewed libraries; never implement PQC from scratch.
- Honest claim: multi-hop VPN does not guarantee anonymity against a global passive adversary.

## Research

Tor's onion design shows the layered-encryption model: the client wraps packets in successive
AEAD layers; each relay peels exactly one layer and learns only adjacent-hop information. Its
specifications document both the power of this design and its operational realities (replay
windows, circuit lifetimes, rotation). The Sphinx packet format achieves strong unlinkability via
a **per-packet Diffie-Hellman** trick; `SPEC-CANON.md` §5 records the decisive economic
objection: per-packet DH is incompatible with lattice KEMs — ML-KEM encapsulations are
kilobyte-scale, so a per-packet KEM would multiply per-packet overhead by orders of magnitude at
line rate. WireGuard demonstrates that single-hop tunnels are fast and simple, but its model
grants the one server both client and destination visibility — precisely what route privacy
forbids. Loopix and Outfox inform later ADRs (0013, 0012) on cover traffic and per-packet
formats. FIPS 203 (ML-KEM) and the Tor onion layering together define the v1 selection:
KEM-based per-hop keys **established once at circuit setup**, then cheap symmetric layers per
packet.

### References

- Tor specifications — https://spec.torproject.org/
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- WireGuard — https://www.wireguard.com/
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final

## Alternatives considered

1. **WireGuard-style single-hop tunnels.** Excellent performance and simplicity. Rejected: one
   operator sees both the client endpoint and the destination — no route privacy, which is a core
   product requirement.
2. **Plain TLS relays (chained TLS sessions).** Easy to build with existing libraries. Rejected:
   each relay terminates TLS and observes plaintext payloads; no layered anonymity at all.
3. **Sphinx-style per-packet DH (or per-packet KEM emulation).** Strongest per-packet
   unlinkability. Rejected for v1: per-packet DH conflicts with the PQ KEM economics above;
   evaluated in full in [ADR-0012](0012-sphinx-vs-outfox.md).
4. **Classical-only handshake (X25519 only) with PQ added later.** Cheapest handshake. Rejected:
   breaks the PQ downgrade-protection requirement and harvest-now/decrypt-later threatens
   recorded traffic.

## Decision

**Onion-encrypted tunnels are the StarsVPN data-plane transport.** Transport is **UDP-first
with controlled TCP fallback** (fallback only for middleboxes blocking UDP, policy-controlled
and never a silent downgrade of cryptographic strength). **Per-hop keys are established at
circuit setup** with each selected provider independently, via hybrid **X25519 + ML-KEM-768**
combined through HKDF-SHA-256 over the full handshake transcript (versioned handshake v1).
**Data packets carry symmetric onion layers**, one ChaCha20-Poly1305 layer per hop, each relay
authenticating and removing only its own layer, with strict per-hop nonce management, **per-hop
replay windows plus circuit nonces**, and **periodic rekeying** (HKDF-derived forward-secure key
evolution per hop). Clients requiring PQ silently refuse classical-only fallbacks. Forwarding is
fully off-chain; eligibility data is cached with short-lived verifiable proofs.

```mermaid
flowchart LR
    Cl[Client] -->|"setup: X25519+ML-KEM-768 per hop (HKDF over transcript)"| E[Entry]
    Cl -->|"setup"| M[Middle]
    Cl -->|"setup"| X[Exit]
    Cl -->|"packet: L3(L2(L1(payload)))"| E
    E -->|"L3(L2(payload))"| M
    M -->|"L3(payload)"| X
    X -->|"plaintext to destination"| D[Internet]
```

## Security consequences

Hybrid KEM protects confidentiality against quantum adversaries for recorded traffic; layered
AEAD means each relay sees only adjacent hops; replay windows block packet replay across
circuits. Residual: rekey intervals bound the forward-secrecy window per hop; coordinated
entry+exit compromise still enables correlation (see below).

## Privacy consequences

Entry sees client endpoint only, middle sees adjacent hops only, exit sees destination only —
as design goals, not unconditional guarantees. **Mandatory honest claim: multi-hop VPN does not
guarantee anonymity against a global passive adversary**; traffic-analysis defenses beyond v1
(padding, cover traffic) belong to [ADR-0013](0013-loopix-high-anonymity-mode.md). No client
activity ever touches the chain.

## Performance consequences

KEM cost is paid once per circuit setup (not per packet); per-packet overhead is dominated by
ChaCha20-Poly1305 symmetric layers — fast on all target platforms including ones without AES
hardware. UDP-first avoids TCP-over-TCP meltdown under lossy paths; TCP fallback trades latency
for reachability. No throughput figures are claimed until benchmarked (none have been run).

## Economic consequences

Larger setup messages (KEM ciphertexts) marginally increase provider bandwidth cost per circuit;
symmetric-layer per-packet cost is negligible. Per-GB/per-minute accounting
([ADR-0016](0016-micropayments.md)) is unaffected by transport choice.

## Migration requirements

Nothing is deployed; v1 ships as the initial client/node protocol with the versioned handshake
enabling future algorithm upgrades ([ADR-0018](0018-cryptographic-agility.md)) without
redesign. A transport change
after launch is a coordinated client/node release, not a chain event — but voucher/settlement
formats must remain transport-agnostic.

### Test requirements

Per `../SPEC.md` §9.5: hybrid handshake correctness and transcript binding; invalid-ciphertext
and invalid-signature rejection; replay and downgrade attempts (PQ-required clients refuse
classical fallback silently); rekey at interval and under stress; per-hop nonce exhaustion
handling; cross-platform interop (Rust node, Kotlin/Swift/Rust clients); TCP-fallback behavior
with middlebox simulation.

## Rejected alternatives

- WireGuard-style single-hop only: rejected — no route privacy by construction.
- Plain TLS relays: rejected — no layered anonymity.
- Per-packet KEM/DH onion: rejected for v1 on cost grounds
  ([ADR-0012](0012-sphinx-vs-outfox.md) evaluates fully).
- Classical-only key establishment: rejected — violates PQ downgrade policy.
- Custom PQC implementations: rejected — maintained, reviewed libraries only.

## Related ADRs / documents

- [ADR-0011 — Onion routing](0011-onion-routing.md) ·
  [ADR-0012 — Sphinx versus Outfox](0012-sphinx-vs-outfox.md) ·
  [ADR-0013 — Loopix-inspired HIGH_ANONYMITY mode](0013-loopix-high-anonymity-mode.md)
- [ADR-0006 — Provider staking](0006-provider-staking.md)
- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §4–§6 · [`../SPEC.md`](../SPEC.md) Parts VI–VIII

## Implementation status

Decision accepted and canonical for v0.1.0 as the v1 transport design. The hybrid per-hop
handshake is IMPLEMENTED (unaudited) in `node/crates/stars-crypto/src/hybrid.rs` and the nested
symmetric onion layers in `node/crates/stars-crypto/src/onion.rs` (framing:
`node/crates/stars-wire/src/onion.rs`); the UDP/TCP transport, the node and client listeners,
and rekey timers do not exist, and no interoperability or performance tests have been run; the
REKEY_SYNC epoch-confirmation message and the HKDF key-evolution chain it confirms are
implemented (unaudited) in `stars-proto::rekey` / `stars-crypto::hybrid`, without rekey timers.
