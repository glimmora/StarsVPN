# Sphinx Analysis — What StarsVPN Adopts, Adapts, and Rejects

**Status:** PROPOSED (adopted discipline) · RESEARCH REQUIRED (open items) · **Decision records:** [ADR-0011](../adr/0011-onion-routing.md), [ADR-0012](../adr/0012-sphinx-vs-outfox.md)

## 1. Purpose

Record precisely which parts of the Sphinx mix-network packet format (arXiv:2312.08028) StarsVPN
adopts for v1, which it adapts and how, and which it rejects — so the corpus never claims Sphinx
compatibility where only Sphinx-inspired discipline exists.

## 2. Scope

Sphinx's relevance to the StarsVPN data plane. Loopix borrowing: [loopix-analysis.md](loopix-analysis.md);
Outfox: [outfox-analysis.md](outfox-analysis.md); the research summary:
[../research/sphinx.md](../research/sphinx.md).

## 3. Background & research

Sphinx is a compact, provably secure packet format for mix networks: a fixed-size routing header
processed hop by hop, an ephemeral Diffie–Hellman operation per hop **per packet**, per-hop header
MACs, stored-tag replay protection, single-use reply blocks (SURBs) for replies, and fixed-size
padded payloads. Its security analysis rests on DDH-type group assumptions. StarsVPN engaged Sphinx
through [ADR-0012](../adr/0012-sphinx-vs-outfox.md), which selected its header/replay discipline
while replacing its key-establishment economics.

## 4. Analysis

### 4.1 What StarsVPN adopts

- **Header MACs per hop** — realized as per-layer AEAD tags: every hop authenticates its own layer
  before acting on it ([onion-routing.md](onion-routing.md) §4.3).
- **Compact per-hop metadata** — fixed-size fields; a hop reads only a small hop hint (next hop or
  deliver flag), never bulk routing state ([packet-format.md](packet-format.md) §4.2).
- **Replay tags** — explicit per-packet tags checked against bounded replay state. Sphinx stores
  every processed tag; StarsVPN bounds the state with per-hop sliding windows (candidate 64–128
  packets).
- **Disciplined processing order** — parse fixed header → check replay → authenticate own layer →
  peel → forward; never out of order, never beyond the relay's own layer.

### 4.2 What StarsVPN adapts

- **Per-packet header DH → setup-time KEM.** Sphinx's blinding lineage is replaced by
  HKDF-SHA-256-derived per-hop keys over the full circuit-setup transcript (hybrid
  X25519 + ML-KEM-768), domain-separated per hop and direction. Reason: an ML-KEM-768 encapsulation
  carries ~2.2 KB of key material per hop (1,184 + 1,088 bytes) versus a 32-byte X25519 ephemeral,
  and no standardized KEM analogue of Sphinx's header blinding exists — per-packet KEM headers are
  economically impossible at VPN rates ([onion-routing.md](onion-routing.md) §4.6;
  [ADR-0011](../adr/0011-onion-routing.md)).
- **Stored-tag replay sets → bounded sliding windows**, avoiding unbounded state growth at relay
  bandwidths (final sizing is a measured decision).
- **Fixed-size padded payloads → profile-driven padding buckets.** Fixed-size packets resist
  length partitioning but fight streaming MTU economics; the candidate answer is fixed header plus
  padded payload buckets, evaluated in HIGH_ANONYMITY first (ADR-0012 open question,
  [traffic-obfuscation.md](traffic-obfuscation.md)).

### 4.3 What StarsVPN rejects

- **Per-packet DH** — quantum-vulnerable in Sphinx's classical form, KEM-incompatible in a
  post-quantum form (economics above).
- **SURBs.** v1's header discipline is **forward-only**: the Sphinx-style header encodes only the
  client→exit path. Return traffic rides the same client-built circuit under an independent return
  key set ([ADR-0012](../adr/0012-sphinx-vs-outfox.md)), not per-message reply blocks. A true
  SURB-analog — pre-built return paths that **third parties** could use to reach a client without
  learning its location — does not exist in v1 and is an **open research question** (flagged; no
  candidate design is claimed).
- **Unbounded replay caches** (state-exhaustion vector) and **DDH-type assumptions as the
  confidentiality foundation** (replaced by hybrid KEM + AEAD).

### 4.4 Honesty note

Adopting Sphinx's discipline does not import its proofs: Sphinx's analysis covers one-way mix
messages under DDH-type assumptions; StarsVPN's construction is a different object (bidirectional
VPN streams, setup-time KEM) and carries its own unproven-until-tested properties. The mandatory
claim stands: **multi-hop VPN does not guarantee anonymity against a global passive adversary**
([SPEC-CANON.md §6](../../SPEC-CANON.md)).

## 5. Dependencies

[ADR-0012](../adr/0012-sphinx-vs-outfox.md) (packet discipline),
[ADR-0011](../adr/0011-onion-routing.md) (layer construction),
[ADR-0018](../adr/0018-cryptographic-agility.md) (suite identifiers in the version field).

## 6. Security assumptions

Per-layer AEAD authenticity; setup-transcript binding; bounded replay-state integrity.

## 7. Limitations

Fixed-size-packet evaluation, sliding-window sizing, and any future SURB-analog are unresolved
research items; Sphinx's security proofs do not transfer automatically to this adaptation.

## 8. Test requirements

Header replay-tag collisions and expiry; corrupted-layer peeling; cross-circuit tag reuse;
forward/return key independence; unknown-version rejection; padding-bucket overhead measurement
(per the ADR-0012 test list).

## 9. Implementation status

**PROPOSED** for the adopted header/replay discipline (canonical for v0.1.0 via ADR-0012);
**RESEARCH REQUIRED** for fixed-size packet evaluation and any SURB-analog. Nothing is implemented.

## 10. Related documents

- [onion-routing.md](onion-routing.md) · [packet-format.md](packet-format.md) ·
  [loopix-analysis.md](loopix-analysis.md) · [outfox-analysis.md](outfox-analysis.md)
- [../research/sphinx.md](../research/sphinx.md) · [../research/loopix.md](../research/loopix.md)
- [ADR-0011](../adr/0011-onion-routing.md) · [ADR-0012](../adr/0012-sphinx-vs-outfox.md)

## 11. References

- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
