# ADR-0013: Loopix-Inspired HIGH_ANONYMITY Mode

- **Status:** Accepted, canonical for v0.1.0
- **Date:** 2026-12-19
- **Purpose / Scope:** Defines the opt-in `HIGH_ANONYMITY` privacy profile — Loopix-inspired
  cover traffic, padding, delays and mixing — and forbids its use in `LOW_LATENCY` and
  `BALANCED_PRIVACY` profiles. Per SPEC-CANON §6 and master spec Part VIII §16–§17.

## Problem

Low-latency onion routing (ADR-0011) leaves timing, volume and packet-size patterns observable.
Mix-network research (Loopix) shows cover traffic, padding and randomized delays meaningfully
raise an observer's cost — but those defenses multiply bandwidth and add latency, which would
destroy the product value of the default VPN profiles if forced everywhere. StarsVPN needs a
strictly optional high-anonymity mode with honest limits.

## Requirements

- Three privacy profiles: `LOW_LATENCY`, `BALANCED_PRIVACY`, `HIGH_ANONYMITY`.
- Cover traffic, packet padding, mixing and timing obfuscation are allowed **only** in
  `HIGH_ANONYMITY`, and are **off by default**; never forced into the other profiles.
- Cover defenses must be justified by a clearly defined threat model (master spec Part VIII §17).
- Mandatory honest claim everywhere: multi-hop VPN does **not** guarantee anonymity against a
  global passive adversary — with or without cover traffic.
- All rates, delays and cost multipliers are candidate parameters pending measurement.

## Research

- **Loopix** (https://arxiv.org/abs/1703.00536): a mix network positioned between low-latency
  systems (Tor) and high-latency email mixnets. Three traffic classes: user messages, **loop
  covers** (a client sends messages that traverse a path and loop back to itself via its provider)
  and **drop covers** (payloads discarded at a chosen mix); Poisson-distributed message emission
  and exponential per-mix delays; payload padding to a fixed size.
- **Sphinx** (https://arxiv.org/abs/2312.08028): fixed-size padded packets — the padding
  discipline this mode inherits (via ADR-0012).
- **Tor specifications** (https://spec.torproject.org/): example of a deployed low-latency design
  that deliberately omits default cover traffic for performance — the trade-off Loopix quantifies
  from the opposite side.

## Alternatives considered

1. Force Loopix-style cover traffic onto all profiles — rejected: multiplies traffic cost for
   users who chose `LOW_LATENCY` for streaming; contradicts SPEC-CANON §6.
2. No cover traffic anywhere — rejected: `HIGH_ANONYMITY` would be a label with nothing behind it;
   dishonest marketing.
3. Padding-only (no covers, no delays) in HIGH_ANONYMITY — rejected as insufficient: padding
   addresses size only, not timing/volume correlation.
4. Full Loopix deployment with delayed mixing as the default transport — rejected: latency and
   cost are unacceptable for the primary VPN product.

## Decision

- **HIGH_ANONYMITY** (opt-in) enables, on top of normal onion forwarding:
  - payload padding to fixed buckets (ADR-0012 framing);
  - randomized hold times drawn from candidate distributions (Loopix-style exponential delays,
    parameters candidate);
  - **both loop cover and drop cover traffic**, with a candidate mix: predominantly drop covers
    (cheaper per byte — no delivery, yet indistinguishable to earlier hops) plus a lower rate of
    loop covers that exercise the full path including the client's provider;
  - stronger route diversity and rotation policy per SPEC-CANON §6.
- **Loop vs drop cover choice (explicit):** loop covers traverse the entire circuit and return to
  the sender's provider — they make full-path liveness observable to the client and shape
  traffic at every hop, at full transport cost; drop covers are discarded mid-path — cheaper,
  and sufficient to pad upstream segments. Because an adversary watching the exit sees no
  cover-generated exit traffic either way, the candidate design biases toward drop covers and
  uses loop covers to defend provider-to-client segments.
- **Billing treatment of cover traffic is an open question with two candidates:** (a) cover bytes
  are non-billable, tagged inside the encrypted accounting layer; (b) cover bytes are billed
  normally, making the mode's cost visible in the quote. Candidate (a) is preferred for honesty
  of usage accounting but must not create a free-bandwidth abuse vector; final decision with
  ADR-0016/ADR-0017 after economic simulation.

## Security consequences

Cover traffic creates traffic indistinguishable from real traffic, so injection of forged cover
must fail closed (covers use the same AEAD layers and replay windows as data packets, ADR-0011).
Delayed mixing enlarges the window for active attacks such as tagging unless layers authenticate
(which they do per ADR-0011); state at relays for delay queues increases resource exposure.

## Privacy consequences

Raises the cost of timing/volume/size correlation for bounded (non-global) observers and
website-traffic fingerprinting; **does not defeat a global passive adversary** — this limit is a
mandatory user-facing claim. Loop covers additionally hide whether the client is sending real
traffic from its own provider.

## Performance consequences

Latency grows with hold-time distributions (candidate parameters); throughput drops by the
padding-bucket overhead (candidate percentages); client CPU/battery cost rises from generating
covers. No figures are claimed until benchmarks exist.

## Economic consequences

Cover traffic multiplies transferred bytes (candidate multiplier, to be measured — estimate
only, labeled as such). Depending on the billing decision, this cost lands on the client, the
provider, or a treasury subsidy — each with distinct abuse incentives; the economic simulation
required before mainnet (SPEC-CANON §7) must price HIGH_ANONYMITY sessions explicitly.

## Migration requirements

Profile isolation is enforced in negotiation: a session states its profile, and relays verify
that cover/padding features are only used on HIGH_ANONYMITY circuits. If Loopix parameters are
later replaced, only the profile's parameter set changes — other profiles are untouched. Suite
changes go through ADR-0018.

## Rejected alternatives

- Forced cover traffic in all profiles; no cover traffic; padding-only defense; default
  mixnet transport (all rejected above).
- Subsidized unlimited cover bytes with no accounting control (rejected: bandwidth-abuse vector).

## Test requirements

Profile-negotiation enforcement (HIGH_ANONYMITY-only features); drop/loop cover
indistinguishability from data packets; delay-queue resource bounds; replay of cover packets;
billing-tag correctness under candidate (a); latency and overhead measurement for parameter
finalization.

## Related ADRs/documents

- [ADR-0011 — Onion routing](0011-onion-routing.md) — the layers cover traffic rides on.
- [ADR-0012 — Sphinx vs Outfox](0012-sphinx-vs-outfox.md) — padding bucket framing.
- [ADR-0016 — Micropayments](0016-micropayments.md) and [ADR-0017 — Escrow and settlement](0017-escrow-and-settlement.md)
  — billing treatment of cover bytes.
- [../SPEC.md](../SPEC.md) Part VIII §16–§17; [../../SPEC-CANON.md](../../SPEC-CANON.md) §6.

## Implementation status

**PROPOSED** for the profile isolation and cover-traffic architecture (canonical for v0.1.0).
**RESEARCH REQUIRED** for cover rates, delay distributions, and the cover-bytes billing decision.
No implementation, benchmarks, or user studies exist.

## References

- Loopix — https://arxiv.org/abs/1703.00536
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Tor specifications — https://spec.torproject.org/
