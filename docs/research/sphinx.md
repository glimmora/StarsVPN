# Research Summary: Sphinx Packet Format

**Purpose / scope.** Summarizes the Sphinx mix packet format (arXiv:2312.08028), analyzes why its
per-packet Diffie–Hellman construction does not map economically to KEM-based post-quantum
handshakes, and records what StarsVPN adapts versus replaces. Decision records:
[ADR-0011](../adr/0011-onion-routing.md) (layer construction) and
[ADR-0012](../adr/0012-sphinx-vs-outfox.md) (packet discipline).

## What it is

Sphinx is a compact, provably secure packet format for mix networks. It gives each message a
fixed-size routing header processed hop by hop, so mixes need only constant per-packet work, and
it is designed to defeat replay, tagging, and path-length-learning attacks within its mix
context. Its security analysis rests on decisional-Diffie–Hellman-type group assumptions.

## Core mechanisms

- **Per-hop header processing.** The header carries a group element plus nested per-hop routing
  material. Each mix performs an ephemeral DH computation with its long-term key, derives its
  per-hop keys through a KDF, verifies a **per-hop MAC** over the header, strips its routing
  layer, and blinds the group element so the next hop cannot link the packet to its predecessor.
- **Replay protection.** Each mix stores the authentication tag of every header it has processed
  and rejects any packet whose tag reappears (single-use headers; the stored-tag set is the mix's
  replay state).
- **Single-use reply blocks (SURBs).** A receiver can pre-build nested return paths so
  correspondents can route replies back without learning its location; single-use because
  replaying SURBs undermines the security analysis.
- **Fixed-size padded payloads**, so all packets look alike regardless of path length.

## Why per-packet DH does not map to KEM-based post-quantum handshakes

Sphinx's economics depend on tiny group elements: a fresh per-packet DH needs only a ~32-byte
X25519-style header element, and exponentiation-based blinding hands the (blinded) element to the
next hop. FIPS 203 ML-KEM-768 exchanges a 1,184-byte public key for a 1,088-byte ciphertext per
encapsulation; carrying encapsulations for every hop in every packet would inflate header size
and per-packet CPU by orders of magnitude at VPN streaming rates, and there is no standardized
KEM analogue of Sphinx's blinding that lets a relay transform an encapsulation for the next hop.
Conclusion (ADR-0011): **establish hop keys once per circuit at setup** with hybrid
X25519 + ML-KEM-768, derive per-hop symmetric keys via HKDF-SHA-256 over the full handshake
transcript, and use **symmetric onion layers per packet** with periodic rekeying.

## What StarsVPN adapts

- Header discipline: fixed-size, deterministic layer-peeling order, per-hop authentication of
  the header (AEAD tags in StarsVPN's construction).
- Replay protection: bounded per-hop replay state — per-hop replay windows plus circuit nonces
  ([`../../SPEC-CANON.md`](../../SPEC-CANON.md) §5); sliding-window alternatives are candidates
  where tag sets get large.
- SURB concept, adapted: instead of per-message reply blocks, the client establishes a
  return-path key set for the same circuit at setup; forward and return keys are cryptographically
  independent (ADR-0012).
- Padded payload buckets in the HIGH_ANONYMITY profile ([loopix.md](loopix.md)).

## What StarsVPN rejects

Wholesale adoption: per-packet public-key operations in the header; the one-way messaging model
(VPN flows are bidirectional and MTU-sensitive); unbounded replay caches (state exhaustion
vector); DDH-type assumptions as the confidentiality foundation (replaced by hybrid
KEM + AEAD).

## Open questions

- Fixed-size packets versus variable MTU: candidate is fixed header + padded payload buckets,
  evaluated in HIGH_ANONYMITY first (ADR-0012).
- Replay-state cost at relay bandwidths: stored-tag sets versus sliding windows — measurement
  required.

## Test requirements

Header replay-tag collisions and expiry; corrupted-layer peeling; cross-circuit tag reuse;
forward/return key independence; version rejection of unknown suite identifiers; bandwidth
overhead of padding buckets before HIGH_ANONYMITY pricing is finalized.

## Implementation status

PROPOSED for the Sphinx-inspired header and replay discipline (canonical for v0.1.0 via
ADR-0012); RESEARCH REQUIRED for fixed-size packet evaluation and replay-window sizing. No
implementation or benchmarks exist. Multi-hop VPN does not guarantee anonymity against a global
passive adversary ([`../../SPEC-CANON.md`](../../SPEC-CANON.md) §6).

## Related documents

- [loopix.md](loopix.md) · [outfox.md](outfox.md) · [onion-routing.md](onion-routing.md) (sibling)
- [ADR-0011](../adr/0011-onion-routing.md) · [ADR-0012](../adr/0012-sphinx-vs-outfox.md) ·
  [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) · [ADR-0018](../adr/0018-cryptographic-agility.md)
- [../architecture/data-plane.md](../architecture/data-plane.md) ·
  `../routing/packet-format.md` (planned) · `../cryptography/hybrid-key-exchange.md` (planned)

## References

- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Tor specifications — https://spec.torproject.org/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
