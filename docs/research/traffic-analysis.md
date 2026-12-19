# Traffic Analysis — Research Summary

**Status:** RESEARCH REQUIRED (all effectiveness questions) · **Feeds:** [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §6

## Purpose and scope

Summarizes what traffic analysis can do to an encrypted multi-hop VPN, the adversary models
StarsVPN reasons about, the known defenses and their limits, and the mandatory honesty rule that
governs every user-facing claim. Circuit cryptography is covered in
[onion-routing.md](onion-routing.md); cover-traffic design in [mixnet.md](mixnet.md).

## What it is

Traffic analysis extracts information from metadata — packet sizes, timing, volume, direction,
burst structure — without breaking encryption. Low-latency anonymity systems are structurally
exposed: they relay packets promptly, so timing and volume features survive every onion layer.

## Core techniques

- **Packet-size and timing patterns:** application behavior (page loads, voice frames, streaming
  chunks) imprints recognizable size/timing signatures on encrypted flows.
- **Flow correlation (entry/exit correlation):** an adversary observing both the client-side and
  destination-side links matches the two halves of a connection by timing and volume signature.
  This is the canonical attack on onion routing; it needs vantage at both ends — for example the
  client's ISP and the destination's hosting network.
- **Website fingerprinting:** classifying which site a user visits from an encrypted trace.
  Published closed-world laboratory results are consistently strong; open-world, real-world
  reliability remains contested. Treat as a live risk, not a solved problem.
- **Active attacks:** *tagging* (corrupting packets so they can be recognized downstream —
  authenticated layers make naive tagging detectable, but selective-drop timing remains
  residual); *congestion/clogging* (inducing queueing delays to trace circuits); *active probing*
  (crafted probes to confirm a suspected relay — established in bridge-detection contexts).

## Adversary models

- **Local/partial observer:** the realistic default — a client ISP, a destination-side AS, or an
  on-path adversary. Multi-hop routing over diverse relays genuinely raises this adversary's
  cost.
- **Colluding relays:** an entry+exit pair under common control links client to destination for
  affected circuits; stake tiers and diversity requirements (ownership, AS, geography) are the
  economic and routing mitigations.
- **Global passive adversary (GPA):** observes all links. **Explicit honest statement, mandatory
  everywhere (SPEC-CANON §6): multi-hop VPN does not defeat a global passive observer.**
  Interactive flows carry end-to-end timing that survives any number of hops.

## Defenses and their limits

- **Padding / fixed-size buckets:** hide size features only, cost bandwidth at streaming rates,
  and published attacks have repeatedly eroded padding-only defenses against adaptive classifiers.
- **Cover traffic:** hides volume and timing at the price of multiplied bandwidth and battery;
  anonymity-per-byte for StarsVPN's design is unmeasured.
- **Route rotation and diversity:** limit persistent-observation windows and spread exposure
  across providers; no effect on live GPA correlation.
- **Delays and mixing:** meaningful protection requires second-scale holds — the mixnet trade-off
  ([mixnet.md](mixnet.md)).

## What StarsVPN adopts

Honest profile separation ([ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)):
`LOW_LATENCY` ships no defenses and says so; `BALANCED_PRIVACY` adds route diversity and rotation
policies; `HIGH_ANONYMITY` adds Loopix-style padding, randomized delays, and loop/drop covers —
all opt-in and off by default. Residual-risk disclosure follows the §6 claim in every profile,
with effectiveness measured, not assumed (anonymity testing, Phase 13).

## What StarsVPN rejects

Any claim of GPA-proof anonymity; forced cover traffic for all users; defenses shipped without
measurement; treating website fingerprinting as solved.

## Open questions

Residual website-fingerprinting accuracy at VPN bandwidths; anonymity metrics StarsVPN can
honestly publish; cover-traffic effectiveness per unit cost; whether adaptive unicast/mix
switching (Outfox-style) preserves anonymity under adversarial route influence.

## Implementation status

**RESEARCH REQUIRED** — no defense on this page is measured; the honesty policy and the profile
split are **PROPOSED** (canonical via ADR-0013). No implementation, benchmarks, or user studies
exist.

## Related documents

- [onion-routing.md](onion-routing.md) · [mixnet.md](mixnet.md) · [loopix.md](loopix.md) ·
  [outfox.md](outfox.md) · [sphinx.md](sphinx.md) · [comparative-analysis.md](comparative-analysis.md)
- [ADR-0012 — Sphinx vs Outfox](../adr/0012-sphinx-vs-outfox.md) ·
  [ADR-0013 — Loopix high-anonymity mode](../adr/0013-loopix-high-anonymity-mode.md)
- [Security boundaries](../architecture/security-boundaries.md) ·
  [Threat model](../security/threat-model.md) (corpus plan) ·
  [Anonymity testing](../testing/anonymity-testing.md) (corpus plan)
- [SPEC-CANON.md](../../SPEC-CANON.md) §6

## References

- Tor specifications — https://spec.torproject.org/
- Loopix — https://arxiv.org/abs/1703.00536
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Outfox — https://arxiv.org/abs/2412.19937
