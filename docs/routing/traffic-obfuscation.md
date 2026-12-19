# Traffic Obfuscation — Padding, Jitter, Burst Shaping, DNS Uniformity

**Status:** PROPOSED (measure set) · RESEARCH REQUIRED (effectiveness) · **Decision record:** [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)

## 1. Purpose

Specify the traffic-analysis countermeasures StarsVPN offers per privacy profile — packet padding
and size quantization, timing jitter (HIGH_ANONYMITY only), burst shaping, DNS query uniformity —
and state honestly what they cannot do against website fingerprinting.

## 2. Scope

Obfuscation of traffic metadata (size, timing, volume). Content confidentiality is the onion layers
([onion-routing.md](onion-routing.md)); cover generation is [cover-traffic.md](cover-traffic.md);
the attack landscape is [../research/traffic-analysis.md](../research/traffic-analysis.md).

## 3. Background & research

Low-latency forwarding structurally preserves timing and volume end to end. Published research
shows packet-size and timing features identify sites and flows despite encryption, and that
padding-only defenses have been repeatedly eroded by adaptive classifiers (closed-world website
fingerprinting results are consistently strong; open-world reliability is contested —
[../research/traffic-analysis.md](../research/traffic-analysis.md)). ADR-0013 therefore ships
obfuscation as **profile-scoped, measured-later** defenses, never as guarantees.

## 4. Design

### 4.1 Packet padding and size quantization (candidates)

- `LOW_LATENCY`: minimal padding (MTU alignment only).
- `BALANCED_PRIVACY`: standard padding to a small candidate set of size classes.
- `HIGH_ANONYMITY`: quantization to **fixed size buckets** on the Sphinx-derived framing
  ([packet-format.md](packet-format.md) §4.6); candidate bucket sets are to be chosen by
  measurement — no bucket sizes are claimed here.
- Padding is applied per layer with explicit length fields; it costs bandwidth and is priced into
  the profile ([cover-traffic.md](cover-traffic.md) §4.6).

### 4.2 Timing jitter — HIGH_ANONYMITY only

Randomized hold times drawn from candidate distributions (Loopix-style exponential delays;
parameters candidate) delay packets at relays. **Forbidden in LOW_LATENCY and BALANCED_PRIVACY** —
jitter is exactly the latency a streaming user refused; the restriction is enforced at profile
negotiation. Delay queues at relays carry resource bounds (state-exposure limit, ADR-0013).

### 4.3 Burst shaping (candidate)

Bounded batching/coalescing of small packets within short candidate windows to blur burst
boundaries. Honest limits: queues add latency and relay state; effectiveness is unmeasured; shaping
that visibly varies with traffic may itself become a signal. Deferred to measurement.

### 4.4 DNS query uniformity (candidate)

DNS must never leak outside the tunnel (mandatory leak protection, SPEC-CANON §9). Within the
tunnel, candidate measures pad DNS messages to fixed sizes so **name length** does not leak, and
normalize resolver timing toward uniformity. Limits: **when** a user resolves remains observable;
DNS metadata is blurred, not erased.

### 4.5 Limits against website fingerprinting — stated plainly

1. **No StarsVPN profile claims website-fingerprinting resistance.** Closed-world attacks are
   consistently strong in published research; open-world reliability is contested but not refuted;
   padding-only defenses have a record of being eroded by adaptive classifiers
   ([../research/traffic-analysis.md](../research/traffic-analysis.md)).
2. Quantization hides size features only; timing and volume remain. Covers (HIGH_ANONYMITY only)
   raise the cost of volume/timing correlation but are unmeasured per unit of cost
   ([cover-traffic.md](cover-traffic.md)).
3. Effectiveness of every measure on this page is **RESEARCH REQUIRED**: it must be measured in the
   anonymity-testing program (Phase 13) before any public claim; until then, no marketing copy may
   assert protection.
4. Mandatory claim, unchanged: **multi-hop VPN does not guarantee anonymity against a global
   passive adversary** ([SPEC-CANON.md §6](../../SPEC-CANON.md)).

## 5. Dependencies

Packet framing ([packet-format.md](packet-format.md)); profile negotiation (ADR-0013); client DNS
enforcement ([../clients/client-protocol.md](../clients/client-protocol.md) — planned).

## 6. Security assumptions

Padding and jitter parameters are negotiated per profile; relays enforce profile integrity; delay
queues are bounded.

## 7. Limitations

Every candidate parameter is unmeasured; the strongest measure set lives in HIGH_ANONYMITY at real
bandwidth cost; residual attack surface (tagging variants, congestion timing, active probing) is
out of this page's scope — see [../research/traffic-analysis.md](../research/traffic-analysis.md).

## 8. Test requirements

Profile-scoped enforcement of jitter and padding; padding-bucket overhead measurement (before
HIGH_ANONYMITY pricing); DNS leak tests per client platform; delay-queue bounds; anonymity-testing
measurement of website-fingerprinting exposure before any claim
([../testing/anonymity-testing.md](../testing/anonymity-testing.md) — planned).

## 9. Implementation status

**PROPOSED** for the measure set; **RESEARCH REQUIRED** for every effectiveness question. No
implementation, benchmark, or user study exists.

## 10. Related documents

- [cover-traffic.md](cover-traffic.md) · [onion-routing.md](onion-routing.md) ·
  [packet-format.md](packet-format.md) · [loopix-analysis.md](loopix-analysis.md)
- [../research/traffic-analysis.md](../research/traffic-analysis.md) ·
  [../research/loopix.md](../research/loopix.md)
- [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)

## 11. References

- Loopix — https://arxiv.org/abs/1703.00536
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Outfox — https://arxiv.org/abs/2412.19937
- Tor specifications — https://spec.torproject.org/
