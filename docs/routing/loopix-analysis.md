# Loopix Analysis — Cover-Traffic Concepts Confined to HIGH_ANONYMITY

**Status:** PROPOSED (confinement architecture) · RESEARCH REQUIRED (parameters) · **Decision record:** [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)

## 1. Purpose

Analyze Loopix (arXiv:1703.00536) — loop/drop cover traffic, padding, delay pools, provider-based
mixes — state exactly what StarsVPN borrows for the opt-in HIGH_ANONYMITY profile, and why always-on
mixing is rejected for a consumer VPN.

## 2. Scope

Loopix's contributions to StarsVPN's privacy profiles. Cover-traffic design detail:
[cover-traffic.md](cover-traffic.md); timing/padding measures:
[traffic-obfuscation.md](traffic-obfuscation.md); research summary:
[../research/loopix.md](../research/loopix.md).

## 3. Background & research

Loopix is an account-based mix network positioned between low-latency onion routing (Tor) and
high-latency email mixnets. Its mechanisms: **loop covers** (a client sends messages that traverse
a path and loop back to itself via its provider); **drop covers** (payloads discarded at a chosen
mix); **Poisson-distributed message emission**; **exponential per-mix delays** (delay pools);
**fixed-size padded payloads**; and **provider-based accounts** with mailboxes and long-lived
connections. Its latency–anonymity trade-off is explicitly tunable — the property StarsVPN borrows.

## 4. Analysis

### 4.1 What StarsVPN borrows — HIGH_ANONYMITY only

- **Both cover classes**, with a candidate mix **biased toward drop covers** (cheaper per byte)
  plus a lower rate of loop covers that exercise the full path including the client's provider
  ([cover-traffic.md](cover-traffic.md) §4.2–§4.3).
- **Delay-pool behavior**, realized as randomized hold times drawn from candidate distributions
  (Loopix-style exponential delays; parameters candidate) at relays
  ([traffic-obfuscation.md](traffic-obfuscation.md) §4.2).
- **Fixed-size padded payloads**, realized as padding buckets on the Sphinx-derived framing
  ([packet-format.md](packet-format.md) §4.6).
- **Stronger route diversity and rotation** in that profile ([route-diversity.md](route-diversity.md)).

Profile isolation is enforced at negotiation: these features are **forbidden** in LOW_LATENCY and
BALANCED_PRIVACY, and HIGH_ANONYMITY itself is **opt-in and off by default** (SPEC-CANON §6).

### 4.2 Why always-on mixing is rejected for a consumer VPN

The mix defenses that defeat timing correlation are precisely the ones that add **seconds of delay
and multiples of bandwidth**. Streaming, voice, and gaming are delay- and jitter-intolerant;
forced cover traffic multiplies bandwidth, CPU, and battery cost for every user. Forcing mixnet
behavior into normal connections would make the default product unusable, and users would disable
it — leaving a marketed anonymity feature with no real coverage, which would be dishonest. The
corpus therefore confines mixing-shaped defenses to the users who choose them
([../research/mixnet.md](../research/mixnet.md); ADR-0013).

### 4.3 What is not adopted

- **The account model.** Loopix providers hold user accounts and mailboxes — accountability by
  design, linkage by design. StarsVPN providers carry circuits, not user accounts; accountability
  comes from staked providers and evidence-based penalties
  ([ADR-0006](../adr/0006-provider-staking.md)), not from provider-side user registration.
- **Mixnet as the default transport** (latency; §4.2).
- **Loopix parameters verbatim.** All rates and delay distributions are candidates pending
  measurement; no figure is claimed until benchmarks exist.

### 4.4 Honesty note

Even HIGH_ANONYMITY is a hardened **low-latency onion path**, not a mixnet: it raises the cost of
timing/volume/size correlation for bounded (non-global) observers. **Multi-hop VPN — with or
without cover traffic — does not guarantee anonymity against a global passive adversary**
([SPEC-CANON.md §6](../../SPEC-CANON.md); mandatory claim of ADR-0013).

## 5. Dependencies

[ADR-0011](../adr/0011-onion-routing.md) layers — covers ride the same AEAD and replay windows, so
forged covers fail closed; [ADR-0012](../adr/0012-sphinx-vs-outfox.md) framing; the open billing
treatment with [ADR-0016](../adr/0016-micropayments.md)/[ADR-0017](../adr/0017-escrow-and-settlement.md).

## 6. Security assumptions

Cover indistinguishability from data packets (same framing, same authentication, same replay
windows); delay-queue resource bounds at relays; profile enforcement at negotiation.

## 7. Limitations

Cover rates, delay distributions, and the billing treatment of cover bytes are open
([cover-traffic.md](cover-traffic.md) §4.7); blending (n−1) resistance at StarsVPN's scale is
unmeasured ([../research/mixnet.md](../research/mixnet.md)).

## 8. Test requirements

Profile-negotiation enforcement; drop/loop cover indistinguishability from data packets;
delay-queue bounds; cover-packet replay rejection; billing-tag correctness; latency and overhead
measurement for parameter finalization.

## 9. Implementation status

**PROPOSED** for the confinement architecture (canonical for v0.1.0 via
[ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)); **RESEARCH REQUIRED** for cover rates,
delay distributions, and the cover-bytes billing decision. No implementation, benchmark, or user
study exists.

## 10. Related documents

- [cover-traffic.md](cover-traffic.md) · [traffic-obfuscation.md](traffic-obfuscation.md) ·
  [route-diversity.md](route-diversity.md) · [sphinx-analysis.md](sphinx-analysis.md)
- [../research/loopix.md](../research/loopix.md) · [../research/mixnet.md](../research/mixnet.md)
- [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) · [ADR-0011](../adr/0011-onion-routing.md) ·
  [ADR-0012](../adr/0012-sphinx-vs-outfox.md)

## 11. References

- Loopix — https://arxiv.org/abs/1703.00536
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Tor specifications — https://spec.torproject.org/
