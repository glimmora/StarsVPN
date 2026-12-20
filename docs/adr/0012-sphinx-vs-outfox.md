# ADR-0012: Sphinx versus Outfox for Data-Plane Packet Design

- **Status:** Accepted, canonical for v0.1.0
- **Date:** 2026-12-19
- **Purpose / Scope:** Selects the packet/header discipline for onion-encrypted VPN forwarding
  by comparing the Sphinx and Outfox research designs, and states which ideas are adopted now,
  adapted, or deferred as research. Companion to [ADR-0011](0011-onion-routing.md) (layer
  construction) and [ADR-0013](0013-loopix-high-anonymity-mode.md) (cover traffic).

## Problem

StarsVPN needs a wire format for layered packets that is disciplined, replay-resistant, and
compatible with post-quantum key establishment. Two candidate research designs exist — Sphinx
and Outfox — but each carries cryptographic assumptions, packet formats, and traffic models that
do not transfer automatically to a bidirectional, bandwidth-sensitive VPN built on hybrid KEMs.

## Requirements

- Packet processing must support per-hop peeling with authentication and replay protection.
- Format must work with hybrid X25519 + ML-KEM-768 key establishment performed at circuit setup
  (SPEC-CANON §5), i.e., no assumption of per-packet public-key operations in the header.
- Must not be blindly combined from incompatible research protocols (master spec Part VIII §13).
- Must remain honest about unproven assumptions; Outfox/Sphinx ideas may only be used after their
  assumptions are validated (master spec Part VIII §17).

## Research

- **Sphinx** (https://arxiv.org/abs/2312.08028): a compact mix-network packet format with a
  fixed-size routing header; each hop performs an ephemeral DH operation and blinds the header
  for the next hop; tag-based replay protection stored by mixes; single-use reply blocks (SURBs)
  let clients receive replies without revealing their location. Security rests on DDH-type
  assumptions and per-packet DH in the header.
- **Outfox** (https://arxiv.org/abs/2412.19937): a hybrid unicast/mix routing design that
  adaptively steers traffic between low-latency unicast paths and mixnet-style handling according
  to traffic requirements — attractive for a network that serves both LOW_LATENCY and
  HIGH_ANONYMITY profiles, but a security analysis under provider collusion and PQ KEM
  substitution is not established in StarsVPN's corpus today.
- **KEM compatibility:** Sphinx's per-hop header DH does not survive the FIPS 203 ML-KEM-768
  substitution (1,184-byte public keys, 1,088-byte ciphertexts vs 32-byte X25519 keys); header
  economics collapse — see [ADR-0011](0011-onion-routing.md).
- **Traffic model mismatch:** Sphinx targets one-way mix messages plus SURB replies; VPN flows
  are bidirectional, streaming, and MTU-sensitive.

## Alternatives considered

1. Adopt Sphinx wholesale — best-studied header format, but its per-packet DH is
   quantum-vulnerable and KEM-incompatible, and fixed mix-message sizing fights VPN streaming.
2. Adopt Outfox wholesale — adaptive routing matches our profiles, but it is newer research whose
   collusion and PQ analyses are not settled enough for a canonical v0.1.0 decision.
3. Tor-style cell protocol with no fixed-size header discipline — flexible, but weaker against
   length-based partitioning and less rigorously specified header hygiene.
4. WireGuard-only single hop — excellent transport but no multi-hop anonymity layering.

## Decision

- **Adopt Sphinx-inspired packet and header discipline**, adapted for circuit-setup KEM:
  fixed-size routing header fields per hop where feasible; explicit per-hop replay tags checked
  against bounded state; deterministic layer-peeling order; blinding replaced by HKDF-derived
  per-hop keys from the circuit-setup transcript (ADR-0011).
- **Adapt SURBs to bidirectional streams:** instead of per-message reply blocks, the client
  establishes a return-path key set for the same circuit at setup; the exit encrypts downstream
  traffic to the client through the reverse layer order. One circuit, two directed key sets.
- **Defer Outfox as research:** adaptive unicast/mix switching per traffic class is recorded as a
  candidate future extension aligned with the privacy profiles (ADR-0013), gated on a collusion
  analysis and PQ-compatible routing-control design. Not canonical for v0.1.0.
- **Honest open questions (explicit, with candidate directions):**
  - Fixed-size packets vs variable MTU: fixed sizes resist length partitioning but add padding
    overhead at streaming rates; candidate answer is fixed header + padded payload buckets,
    evaluated in HIGH_ANONYMITY first.
  - Sphinx tag-replay state at VPN relay bandwidths needs measurement against the candidate
    sliding-window alternative.
  - Whether Outfox's adaptive routing preserves its anonymity claims when route control is
    influenced by adversarial providers is unresolved.

## Security consequences

Header replay tags bound per-hop replay; Sphinx-style blinding lineage is replaced by
HKDF-domain-separated keys, which removes header DH size pressure but concentrates trust in the
setup transcript — hence transcript binding and downgrade tests are mandatory. SURB-analog
return keys must be cryptographically independent of forward keys to prevent exit-to-entry
correlation through key reuse.

## Privacy consequences

Fixed-size headers and disciplined padding make hops less distinguishable; the return-path
adaptation keeps reply traffic inside the same circuit so SURB-style unlinkability questions do
not arise per packet. Length and timing remain observable (ADR-0013 covers this only in
HIGH_ANONYMITY); no claim of protection against global traffic correlation is made.

## Performance consequences

Header peeling is symmetric-only per packet; replay tags are constant-size; padding buckets cost
bandwidth (candidate percentages to be set by measurement). Setup pays the hybrid KEM cost once
per circuit direction (ADR-0011).

## Economic consequences

Padding and cover-compatible framing raise per-GB cost in HIGH_ANONYMITY; that profile's pricing
must reflect measured padding overhead (candidate parameter, see ADR-0016/0017 for accounting).
Fixed headers simplify relay hardware requirements.

## Migration requirements

Wire format v1 is versioned; header layout carries a suite identifier so future formats
(e.g., a KEM-native Sphinx successor or an Outfox-derived profile switch) can negotiate cleanly
per ADR-0018. Relay software must reject unknown versions rather than guess.

## Rejected alternatives

- Sphinx wholesale adoption (per-packet DH, unidirectional messaging model).
- Outfox as the canonical v0.1.0 design (insufficient collusion/PQ validation).
- Per-platform ad-hoc packet formats (violates the one-protocol rule of ADR-0020).
- Unbounded replay caches (state exhaustion attacks).

## Test requirements

Header replay-tag collisions and expiry; layer-peeling with corrupted layers; cross-circuit tag
reuse; return-path key independence; version rejection; interop across node implementations;
bandwidth-overhead measurement of padding buckets before HIGH_ANONYMITY pricing is finalized.

## Related ADRs/documents

- [ADR-0011 — Onion routing](0011-onion-routing.md) (layer construction this ADR formats).
- [ADR-0013 — Loopix high-anonymity mode](0013-loopix-high-anonymity-mode.md).
- [ADR-0018 — Cryptographic agility](0018-cryptographic-agility.md).
- [../SPEC.md](../SPEC.md) Part VIII §13, §17; [../../SPEC-CANON.md](../../SPEC-CANON.md) §5–§6.

## Implementation status

The Sphinx-inspired header/replay discipline (canonical for v0.1.0) is IMPLEMENTED (unaudited):
the fixed header in `node/crates/stars-wire/src/lib.rs`, hop hints and per-layer fields in
`node/crates/stars-wire/src/onion.rs`, and layered peeling with a separate return-direction key
set in `node/crates/stars-crypto/src/onion.rs`. **RESEARCH REQUIRED** for Outfox-style adaptive
routing and for fixed-size packet evaluation. No benchmarks exist; all widths remain candidate.

## References

- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Outfox — https://arxiv.org/abs/2412.19937
- Tor specifications — https://spec.torproject.org/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
