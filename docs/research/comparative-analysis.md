# Comparative Analysis — VPN0, Sphinx, Loopix, Outfox, Tor, WireGuard

**Status:** PROPOSED (synthesis of canonical decisions) · **Decisions:** [ADR-0011](../adr/0011-onion-routing.md)–[0014](../adr/0014-vpn0-zk-authorization.md) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §5–§6

## Purpose and scope

One comparison across the six systems the master spec mandates for study, followed by the
synthesis that produced StarsVPN's canonical decisions. Verdict vocabulary: **adopt** (use the
mechanism or precedent as-is), **adapt** (keep the idea, change the mechanism), **reject**
(decline, with reason). Deep dives: [vpn0.md](vpn0.md), [sphinx.md](sphinx.md),
[loopix.md](loopix.md), [outfox.md](outfox.md), [onion-routing.md](onion-routing.md).

## Comparison table

| Dimension | VPN0 | Sphinx | Loopix | Outfox | Tor | WireGuard |
|---|---|---|---|---|---|---|
| Security model | TLS tunnels; exit-side domain attestation; ZK authorization | Cryptographic onion for mix messages (DDH-type assumptions) | Layered mixnet + covers + delays | Adaptive unicast/mix routing per traffic class | Low-latency onion circuits; guards; volunteer relays | Single-hop authenticated Noise tunnel |
| Packet format | Standard TLS records between nodes | Fixed-size header; constant-size padded packets | Sphinx-based packets | Hybrid unicast/mix packets | Fixed 514-byte cells | Compact variable-size UDP packets |
| Key exchange | TLS (classical) | Per-packet ephemeral DH in header | Per-packet DH (Sphinx) | Classical; no PQ design | Circuit-setup handshake, ntor family (classical) | Noise_IK, Curve25519 (classical) |
| Relay topology | Dynamic multi-hop tunnel chains | Sender-chosen mix paths (free-route) | Layered mixes + user-attached providers | Paths switch unicast↔mix adaptively | Volunteer guard/middle/exit relays | None (client–server) |
| Cover traffic | None documented | None (format only; fixed-size padding) | Loop + drop covers; Poisson emission | Only in mix mode | None by default (performance choice) | None |
| Latency class | Low | Mix-class (seconds or more) | Tunable seconds | Adaptive per class | Low (interactive) | Minimal |
| PQ-KEM compatibility | Not addressed in the paper | Incompatible: per-packet DH header collapses under ML-KEM-768 sizes (~2.2 KB per hop vs 32 B X25519) | Inherits the Sphinx limitation | No established PQ analysis | Compatible in principle (setup-time keys; KEM substitution not deployed) | Hard-coded suite, no negotiation (agility counter-example) |
| StarsVPN verdict | **Adapt** — ZK authorization pattern (ADR-0014); reject universal whitelists | **Adapt** — header/replay/padding discipline; reject per-packet DH (ADR-0012) | **Adapt** — covers/delays for opt-in HIGH_ANONYMITY only (ADR-0013) | **Reject** for v0.1.0 — deferred as research pending collusion/PQ analysis (ADR-0012) | **Adapt** — setup-time keys + symmetric per-packet layers; reject volunteer/stakeless model (ADR-0011) | **Adopt** — symmetric-phase discipline and periodic rekey; reject as an anonymity layer (single hop) |

## Synthesis

No single system is StarsVPN's template; the canonical design is a composition filtered by one
decisive axis: **post-quantum KEM compatibility**. Per-packet ephemeral-DH headers (Sphinx, and
Loopix which builds on it) cannot survive ML-KEM substitution — a per-hop, per-packet KEM would
add roughly 2.2 KB of key material per packet against 32 bytes for an X25519 public key — so
StarsVPN establishes hop keys at **circuit setup** and applies **symmetric onion layers per
packet** ([ADR-0011](../adr/0011-onion-routing.md)). Tor proves that model at deployment scale
(setup-time keys, per-circuit symmetric layers, replay caches); WireGuard proves the long-lived
symmetric phase with periodic rekeying. Both are classical, so StarsVPN substitutes the hybrid
X25519 + ML-KEM-768 handshake and ML-DSA-65 identity per SPEC-CANON §5.

From Sphinx, StarsVPN keeps the *discipline* — fixed-size header fields, tag-based replay
protection, deterministic peeling, fixed-size padding — and discards the per-packet DH
([ADR-0012](../adr/0012-sphinx-vs-outfox.md)). From Loopix it borrows loop/drop covers,
randomized delays, and padding, confined to the opt-in `HIGH_ANONYMITY` profile because
mixing-shaped costs destroy the default VPN product
([ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)). From VPN0 it takes the *pattern* of
zero-knowledge access authorization — never the whitelist model
([ADR-0014](../adr/0014-vpn0-zk-authorization.md)). Outfox's adaptive unicast/mix switching suits a
network serving both `LOW_LATENCY` and `HIGH_ANONYMITY`, but its collusion and PQ analyses are not
established, so it is deferred as research ([ADR-0012](../adr/0012-sphinx-vs-outfox.md)).

Honesty across all six: **none of these systems — and therefore no composition of them — defeats
a global passive observer** (SPEC-CANON §6 mandatory claim). Low-latency designs preserve
end-to-end timing; mixnet designs trade latency for it; StarsVPN discloses this in every profile.

## Implementation status

**PROPOSED** — this synthesis reflects canonical v0.1.0 decisions (ADR-0011–0014); table entries
flagged as unestablished (Outfox PQ/collusion analysis, fixed-size packet evaluation, per-packet
KEM feasibility) are **RESEARCH REQUIRED**. Nothing is implemented or benchmarked.

## Related documents

- [onion-routing.md](onion-routing.md) · [mixnet.md](mixnet.md) · [traffic-analysis.md](traffic-analysis.md) ·
  [post-quantum.md](post-quantum.md) · [zero-knowledge.md](zero-knowledge.md) · [research-gaps.md](research-gaps.md)
- [vpn0.md](vpn0.md) · [sphinx.md](sphinx.md) · [loopix.md](loopix.md) · [outfox.md](outfox.md) ·
  [quill.md](quill.md) · [README.md](README.md) (this directory)
- [ADR-0011](../adr/0011-onion-routing.md) · [ADR-0012](../adr/0012-sphinx-vs-outfox.md) ·
  [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) ·
  [ADR-0014](../adr/0014-vpn0-zk-authorization.md) · [ADR-0015](../adr/0015-zk-proof-system.md)
- [SPEC-CANON.md](../../SPEC-CANON.md) §5–§6

## References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
