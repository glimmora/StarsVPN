# Mix Networks — Research Summary

**Status:** PROPOSED (confinement architecture) · **Feeds:** [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §6

## Purpose and scope

Summarizes mix-network concepts — batching, flushing strategies, cascade versus free-route
topologies, and the latency–anonymity trade-off — and states why a consumer VPN must not be a
full mixnet by default and exactly where StarsVPN confines mixing. Loopix specifics are in
[loopix.md](loopix.md); the low-latency baseline is in [onion-routing.md](onion-routing.md).

## What it is

A mix network routes messages through sequences of **mixes**: store-and-forward servers that
collect messages, batch them, permute the batch, and flush it together, so observers cannot match
inputs to outputs by order, size, or timing. Mixes were introduced by David Chaum in 1981 for
untraceable email; modern mixnets wrap each message in layered encryption — the
[Sphinx](https://arxiv.org/abs/2312.08028) packet format is the de-facto construction — so
individual mixes also cannot read transit messages.

## Core mechanisms

- **Batching:** input/output correspondence is hidden only when a batch contains enough
  independent messages; anonymity scales with batch size.
- **Flushing strategies:** *threshold* (flush when N messages accumulate), *timed* (flush every T),
  and *pool* (retain a residual pool even while flushing). Pool mixing resists the **n−1
  (blending) attack**: an adversary suppresses genuine traffic and fills a mix with N−1
  recognizable messages of their own, so the single real message is identifiable on flush.
- **Cascades vs free-route:** a cascade is a fixed chain of mixes that all traffic traverses — if
  any mix is honest, within-batch linking fails for the whole cascade. Free-route networks let
  senders choose different paths, improving scalability and robustness at weaker per-batch
  guarantees.
- **[Loopix](https://arxiv.org/abs/1703.00536):** deliberately positioned between low-latency onion
  routing and email-grade mixnets — Poisson-distributed message emission, exponential per-mix
  delays, loop and drop cover traffic, Sphinx-based packets, and a layered mix topology with
  per-user provider nodes.
- **Latency–anonymity trade-off:** the mix defenses that defeat timing correlation are precisely
  the ones that add seconds of delay and multiples of bandwidth. Interactive traffic cannot wait.

## Why a consumer VPN must not be a full mixnet by default

Streaming, browsing, voice, and gaming are delay- and jitter-intolerant; cover traffic multiplies
bandwidth, CPU, and battery cost for every user; forced mixing would make the default product
unusable, and users would disable it — leaving a marketed anonymity feature with no real coverage.
Shipping that would be dishonest. Honest design confines mixing to the users who choose it.

## How StarsVPN confines mixing

Mixing-shaped defenses exist **only** in the opt-in `HIGH_ANONYMITY` profile
([ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)):

```mermaid
flowchart LR
    P["Privacy profile"] -->|"LOW_LATENCY / BALANCED_PRIVACY"| A["Onion forwarding only<br/>(covers and delays forbidden)"]
    P -->|"HIGH_ANONYMITY (opt-in)"| B["Onion + padding + randomized delays<br/>+ loop/drop covers"]
```

- payload padding to fixed buckets (framing per
  [ADR-0012](../adr/0012-sphinx-vs-outfox.md));
- randomized hold times drawn from candidate distributions (Loopix-style exponential delays);
- loop and drop cover traffic, candidate-biased toward drop covers, indistinguishable from data
  because covers ride the same AEAD layers and replay windows (ADR-0011);
- profile isolation enforced at negotiation: covers are off by default and forbidden in the other
  profiles.

Even `HIGH_ANONYMITY` is a hardened low-latency onion path, **not** a full mixnet, and it does not
defeat a global passive adversary — the SPEC-CANON §6 mandatory claim applies to every profile.

## What StarsVPN rejects

Default mixnet transport; forced cover traffic in all profiles; email-grade latency as any
product mode; mixing parameters claimed without measurement.

## Open questions

Cover rates and delay distributions (candidate parameters); blending-attack resistance at
StarsVPN's scale; billing treatment of cover bytes
([ADR-0016](../adr/0016-micropayments.md) / [ADR-0017](../adr/0017-escrow-and-settlement.md)).

## Implementation status

**PROPOSED** — the confinement architecture is canonical for v0.1.0 via ADR-0013; all mixing
parameters (rates, distributions, billing) are **RESEARCH REQUIRED**. Nothing is implemented or
benchmarked.

## Related documents

- [loopix.md](loopix.md) · [sphinx.md](sphinx.md) · [onion-routing.md](onion-routing.md) ·
  [traffic-analysis.md](traffic-analysis.md) · [outfox.md](outfox.md) ·
  [comparative-analysis.md](comparative-analysis.md)
- [ADR-0012 — Sphinx vs Outfox](../adr/0012-sphinx-vs-outfox.md) ·
  [ADR-0013 — Loopix high-anonymity mode](../adr/0013-loopix-high-anonymity-mode.md) ·
  [ADR-0016 — Micropayments](../adr/0016-micropayments.md) ·
  [ADR-0017 — Escrow and settlement](../adr/0017-escrow-and-settlement.md)
- [Cover traffic](../routing/cover-traffic.md) (corpus plan)
- [SPEC-CANON.md](../../SPEC-CANON.md) §6

## References

- Loopix — https://arxiv.org/abs/1703.00536
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Tor specifications — https://spec.torproject.org/
