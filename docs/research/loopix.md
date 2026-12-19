# Research Summary: Loopix (Account-Based Mix Network)

**Purpose / scope.** Summarizes Loopix (arXiv:1703.00536) and records which of its concepts
StarsVPN borrows for the opt-in HIGH_ANONYMITY profile. Decision record:
[ADR-0013](../adr/0013-loopix-high-anonymity-mode.md); packet framing:
[ADR-0012](../adr/0012-sphinx-vs-outfox.md).

## What it is

Loopix is an account-based mix network positioned between low-latency onion routing (e.g., Tor)
and high-latency email mixnets: users get low-latency message delivery while mixes add deliberate
delays and cover traffic to raise an observer's cost. Its latency–anonymity trade-off is tunable
through explicit parameters, which is the property StarsVPN borrows.

## Core mechanisms

- **Provider infrastructure.** Users register accounts with providers, which maintain mailboxes
  and long-lived connections; layered mixes relay messages through mix chains toward recipients'
  providers. The account model trades anonymity for accountability and abuse resistance —
  providers know their users by design.
- **Cover traffic.** Two classes: **loop covers**, which a user sends through a mix path that
  loops back to the user's own provider, making full-path liveness and traffic shape observable
  at every hop at full transport cost; and **drop covers**, which are discarded at a chosen mix —
  cheaper per byte, and sufficient to pad upstream segments, since neither type generates exit
  traffic.
- **Poisson-distributed message emission** and **exponential per-mix delays**, so the timing of
  any single message is not evidence of anything.
- **Fixed-size padded payloads**, hiding message lengths.

## Security model

Loopix's defenses raise the cost of timing, volume, and size correlation for bounded (non-global)
observers; they do not defeat a global passive adversary. The account model means providers can
link users to their traffic patterns — an accountability feature, not a privacy feature. Cover
traffic must be indistinguishable from real traffic, so forged-cover injection must fail closed
(covers ride the same authenticated layers and replay windows as data).

## What StarsVPN adopts

**Cover-traffic concepts only, and only in the opt-in HIGH_ANONYMITY profile** (off by default;
never forced into LOW_LATENCY or BALANCED_PRIVACY — [`../../SPEC-CANON.md`](../../SPEC-CANON.md)
§6, ADR-0013):

- both loop and drop covers, with a candidate mix biased toward drop covers (cheaper) plus a
  lower rate of loop covers exercising the full path including the client's provider;
- randomized hold times drawn from candidate distributions (Loopix-style exponential delays;
  parameters candidate);
- payload padding to fixed buckets (Sphinx-derived framing, [sphinx.md](sphinx.md));
- stronger route diversity and rotation in that profile.

## What StarsVPN rejects

- Loopix as the default transport: delayed mixing would destroy the primary VPN product.
- Forced cover traffic in any other profile (contradicts SPEC-CANON §6).
- The account model: StarsVPN providers do not hold user accounts or mailboxes; Loopix's
  provider–user linkage is not adopted.
- Default-latency padding everywhere (overhead without user consent).

## Open questions

- Cover rates and delay distributions: candidate parameters, finalized only after measurement —
  no figures claimed until benchmarks exist.
- Billing treatment of cover bytes: candidate (a) non-billable, tagged inside the encrypted
  accounting layer (preferred for honest usage accounting, must not become a free-bandwidth
  abuse vector), or candidate (b) billed normally; decided with ADR-0016/0017 after economic
  simulation.

## Test requirements

Profile-negotiation enforcement (HIGH_ANONYMITY-only features); drop/loop cover
indistinguishability from data packets; delay-queue resource bounds; cover-packet replay;
billing-tag correctness under candidate (a); latency and overhead measurement for parameter
finalization.

## Implementation status

PROPOSED for the cover-traffic architecture within HIGH_ANONYMITY (canonical for v0.1.0 via
ADR-0013); RESEARCH REQUIRED for cover rates, delay distributions, and the cover-bytes billing
decision. No implementation, benchmarks, or user studies exist. Mandatory honesty claim:
multi-hop VPN — with or without cover traffic — does not guarantee anonymity against a global
passive adversary ([`../../SPEC-CANON.md`](../../SPEC-CANON.md) §6).

## Related documents

- [sphinx.md](sphinx.md) · [outfox.md](outfox.md) · [mixnet.md](mixnet.md) ·
  [traffic-analysis.md](traffic-analysis.md) (sibling)
- [ADR-0011](../adr/0011-onion-routing.md) · [ADR-0012](../adr/0012-sphinx-vs-outfox.md) ·
  [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) ·
  [ADR-0016](../adr/0016-micropayments.md) · [ADR-0017](../adr/0017-escrow-and-settlement.md)
- `../routing/cover-traffic.md` (planned) · `../routing/loopix-analysis.md` (planned)

## References

- Loopix — https://arxiv.org/abs/1703.00536
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Tor specifications — https://spec.torproject.org/
