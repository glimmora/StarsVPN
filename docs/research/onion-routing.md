# Onion Routing — Research Summary

**Status:** PROPOSED (architecture positions) · **Feeds:** [ADR-0011](../adr/0011-onion-routing.md), [ADR-0012](../adr/0012-sphinx-vs-outfox.md) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §5–§6

## Purpose and scope

Summarizes onion routing — the mechanism StarsVPN's data plane is built on — from fundamentals
through the deployed Tor design, its attack surface, and how a low-latency paid VPN differs from
Tor. Packet-format detail lives in [sphinx.md](sphinx.md); traffic-analysis consequences in
[traffic-analysis.md](traffic-analysis.md). Nothing is implemented.

## What it is

Onion routing hides who talks to whom by wrapping data in multiple encryption layers and
relaying it through a circuit of independent relays. The client negotiates a key with each relay,
then applies nested authenticated-encryption layers — one per hop — before sending. Each relay
removes only its own layer and learns only its predecessor and successor; under ideal operation no
single relay sees both the client endpoint and the destination. The concept was introduced by
Goldschlag, Reed, and Syverson at the US Naval Research Laboratory in the 1990s; **Tor**
([spec.torproject.org](https://spec.torproject.org/)) is its reference deployment.

## Core mechanisms

- **Circuit construction:** incremental and hop-by-hop. The client picks a route and performs an
  authenticated key agreement with each hop in turn (Tor: `CREATE`/`EXTEND` cells with ntor-family
  handshakes); each hop learns only adjacent hops. StarsVPN replaces the classical handshake with
  hybrid X25519 + ML-KEM-768, combined via HKDF-SHA-256 over the full transcript
  ([ADR-0011](../adr/0011-onion-routing.md)).
- **Layered forwarding:** per-packet symmetric onion layers. Tor forwards fixed-size 514-byte
  cells under per-circuit symmetric keys; replies traverse the reverse layers.
- **Replay protection:** Tor caches circuit-extension material to reject replayed handshakes;
  data cells carry per-circuit authentication. StarsVPN plans per-hop sliding replay windows
  (candidate: 64–128 packets) plus circuit nonces.
- **Rekey and teardown:** circuits close and keys are erased. Tor clients build fresh circuits
  frequently and assign new streams to newer circuits; WireGuard demonstrates long-lived tunnels
  with a periodic rekey cycle (~120 s) — the model ADR-0011 adopts (candidate interval,
  benchmark-pending).
- **Relay roles:** entry (sees client endpoint), middle, exit (sees destination). Tor additionally
  pins clients to long-lived **guard** relays to limit long-term exposure of the entry position.

## Security model and attack surface

The baseline adversary is a partial observer (client ISP, destination-side network) or a
colluding relay pair; the honest upper bound is a **global passive adversary** (GPA). Known
attacks:

- **Replay** — replayed handshakes or packets; mitigated as above.
- **Tagging** — a malicious relay corrupts packets to mark a flow for later recognition. Per-hop
  AEAD makes naive tagging detectable (corrupted packets fail authentication and drop), but
  selective-drop timing variants remain a research concern.
- **Congestion/clogging** — deliberately induced queuing delays propagate observably through
  low-latency circuits and can trace paths.
- **Website fingerprinting** — packet sizes and timing identify visited sites despite encryption;
  closed-world laboratory results are consistently strong, open-world reliability is contested.
  Treated as an open risk, not a solved one ([traffic-analysis.md](traffic-analysis.md)).

Mandatory honest claim (SPEC-CANON §6): **multi-hop VPN does not guarantee anonymity against a
global passive adversary** — low-latency onion routing preserves timing end to end.

## How a low-latency VPN differs from Tor

Tor is an anonymity overlay: SOCKS-proxy semantics, volunteer relays without payment or
accountability, frequent circuit churn, anonymity-first exit policy. A consumer VPN carries all
device traffic through long-lived, session-pinned tunnels, needs streaming-grade throughput, and
uses paid, staked, accountable providers with policy-driven exit selection (country, rotating,
exact IP). Different products, different trade-offs: StarsVPN adopts the onion mechanism, not
Tor's product model.

## What StarsVPN adopts

Setup-time per-hop keys with symmetric per-packet layers (Tor/WireGuard precedent, ADR-0011);
default 3-hop circuits; replay windows and circuit nonces; periodic rekeying; teardown state
erasure; role separation with diversity requirements (geography, AS, ownership).

## What StarsVPN rejects

Classical-only circuits (policy); per-packet public-key operations (KEM economics); volunteer,
unstaked relays (providers stake STV, ADR-0006); per-stream circuit churn as the default; any
anonymity overstatement.

## Open questions

Guard-analog entry pinning versus random entry selection under paid-provider churn;
replay-window sizing; residual tagging and congestion exposure; website-fingerprinting risk at
VPN bandwidths.

## Implementation status

**PROPOSED** — architecture positions are canonical for v0.1.0 via ADR-0011; quantification of
residual attacks (congestion, website fingerprinting) is **RESEARCH REQUIRED**. No
implementation, benchmarks, or audits exist.

## Related documents

- [mixnet.md](mixnet.md) · [traffic-analysis.md](traffic-analysis.md) · [sphinx.md](sphinx.md) ·
  [loopix.md](loopix.md) · [outfox.md](outfox.md) · [comparative-analysis.md](comparative-analysis.md)
- [ADR-0011 — Onion routing](../adr/0011-onion-routing.md) ·
  [ADR-0012 — Sphinx vs Outfox](../adr/0012-sphinx-vs-outfox.md) ·
  [ADR-0006 — Provider staking](../adr/0006-provider-staking.md)
- [Data plane](../architecture/data-plane.md) ·
  [Cryptographic architecture](../architecture/cryptographic-architecture.md)
- [SPEC-CANON.md](../../SPEC-CANON.md) §5–§6

## References

- Tor specifications — https://spec.torproject.org/
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
