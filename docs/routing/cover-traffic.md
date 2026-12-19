# Cover Traffic — Design for HIGH_ANONYMITY (Default OFF)

**Status:** PROPOSED (architecture) · RESEARCH REQUIRED (rates, billing) · **Decision record:** [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)

## 1. Purpose

Specify the cover-traffic design StarsVPN offers **only** in the opt-in HIGH_ANONYMITY profile:
loop covers, drop covers, padding policy, rate candidates, the bandwidth-cost analysis framework,
and the billing interaction — which is an **open question, flagged**. **Cover traffic is off by
default and forbidden in all other profiles.**

## 2. Scope

Cover generation, shaping and cost. Timing/padding obfuscation: [traffic-obfuscation.md](traffic-obfuscation.md);
the layers covers ride: [onion-routing.md](onion-routing.md); Loopix analysis:
[loopix-analysis.md](loopix-analysis.md).

## 3. Background & research

Loopix (arXiv:1703.00536) contributes the two cover classes — **loop covers** (messages that
traverse a path and loop back to the sender via its provider) and **drop covers** (payloads
discarded at a chosen mix) — plus Poisson-distributed emission and exponential per-mix delays.
[ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) confines these to HIGH_ANONYMITY with a
candidate mix biased toward drops; [../research/mixnet.md](../research/mixnet.md) records why a
consumer VPN must not be a full mixnet by default.

## 4. Design

### 4.1 Profile gating

A session declares its privacy profile at negotiation; relays verify that cover and padding
features appear only on HIGH_ANONYMITY circuits. Covers are **never** injected into LOW_LATENCY or
BALANCED_PRIVACY, and HIGH_ANONYMITY itself is opt-in — **default OFF** (SPEC-CANON §6).

### 4.2 Loop covers (client → self via circuit)

The client sends packets that traverse its own circuit and loop back to it. Purpose: full-path
liveness (the client observes its own circuit working end to end) and traffic shaping at **every**
hop, including the provider-to-client segment. Cost: full transport bytes in both directions.

### 4.3 Drop covers (client → random relay)

The client sends cover packets designated for discard at a chosen relay — a hop of its circuit or a
random eligible relay. Earlier hops cannot distinguish them from data packets; no exit traffic is
generated. Cheaper per byte than loop covers and sufficient to pad **upstream** segments. Because
an adversary watching the exit sees no cover-generated traffic either way, the candidate design
biases toward **drop covers**, using a lower rate of loop covers to defend the full path
(ADR-0013).

### 4.4 Padding policy

HIGH_ANONYMITY payloads pad to **fixed buckets** on the Sphinx-derived framing
([packet-format.md](packet-format.md) §4.6); covers use data-packet framing so their outer
appearance is identical. Indistinguishability from data packets is a **test property**: covers ride
the same AEAD layers and replay windows, so forged-cover injection fails closed
([onion-routing.md](onion-routing.md)).

### 4.5 Rates (candidates, clearly marked)

Emission is candidate **Poisson-style** (Loopix-inspired), with independent candidate rates for
loop and drop covers; every value — rates, cover sizes, drop-hop distribution — is a **candidate
parameter pending measurement**. No figure is claimed; none exists yet.

### 4.6 Bandwidth cost analysis framework

Per-session cover overhead =
(loop rate × loop size × both directions) + (drop rate × drop size) + padding overhead — a
**framework, not a number**. The candidate multiplier over raw usage must be **measured and then
labeled an estimate**; client CPU and battery cost from cover generation belongs to the same
measurement plan. Until that measurement exists, HIGH_ANONYMITY pricing cannot be finalized
(ADR-0013 economic consequences).

### 4.7 Billing interaction — open question, flagged

Cover bytes are real bandwidth for providers, so their billing treatment is an **explicit open
question** with two candidates (ADR-0013):

- **(a) non-billable**, tagged inside the encrypted accounting layer — the preferred candidate for
  honest usage accounting; must not become a free-bandwidth abuse vector (needs candidate rate caps
  and abuse-monitoring design);
- **(b) billed normally** — makes the mode's cost visible in the quote.

The decision lands with [ADR-0016](../adr/0016-micropayments.md)/
[ADR-0017](../adr/0017-escrow-and-settlement.md) after the pre-mainnet economic simulation. If
candidate (a) is chosen, provider compensation for carried cover bytes is a further open candidate
(profile surcharge or treasury subsidy — unresolved, no decision implied).

### 4.8 Honesty statement

Cover traffic raises the cost of timing/volume correlation for **bounded (non-global) observers**.
**Multi-hop VPN — with or without cover traffic — does not guarantee anonymity against a global
passive adversary.** This claim is mandatory in every user-facing description of the feature
([SPEC-CANON.md §6](../../SPEC-CANON.md)).

## 5. Dependencies

[ADR-0011](../adr/0011-onion-routing.md) layers and replay windows; [ADR-0012](../adr/0012-sphinx-vs-outfox.md)
framing; profile negotiation; settlement accounting tags under candidate (a).

## 6. Security assumptions

Cover indistinguishability (same AEAD/replay path as data); delay-queue resource bounds at relays;
replayed covers rejected exactly like replayed data.

## 7. Limitations

All rates and distributions are candidates; effectiveness per unit of bandwidth is unmeasured; the
billing treatment is unresolved (§4.7); covers do not affect what an exit-side observer sees of
genuine traffic.

## 8. Test requirements

Profile-negotiation enforcement; drop/loop cover indistinguishability from data packets;
forged-cover rejection; cover-packet replay rejection; rate-cap enforcement (abuse vector);
billing-tag correctness under candidate (a); latency and overhead measurement for parameter
finalization.

## 9. Implementation status

**PROPOSED** for the cover-traffic architecture within HIGH_ANONYMITY (canonical for v0.1.0 via
[ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)); **RESEARCH REQUIRED** for cover rates, delay
distributions, and the cover-bytes billing decision. Nothing is implemented or benchmarked.

## 10. Related documents

- [loopix-analysis.md](loopix-analysis.md) · [traffic-obfuscation.md](traffic-obfuscation.md) ·
  [onion-routing.md](onion-routing.md) · [route-diversity.md](route-diversity.md) ·
  [packet-format.md](packet-format.md)
- [../research/loopix.md](../research/loopix.md) · [../research/mixnet.md](../research/mixnet.md)
- [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) ·
  [ADR-0016](../adr/0016-micropayments.md) · [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 11. References

- Loopix — https://arxiv.org/abs/1703.00536
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Tor specifications — https://spec.torproject.org/
