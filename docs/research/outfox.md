# Research Summary: Outfox (Hybrid Unicast/Mix Routing)

**Purpose / scope.** Summarizes Outfox (arXiv:2412.19937) as research relevant to StarsVPN's route
policies, and records why it is kept as research rather than adopted for v1. Decision record:
[ADR-0012](../adr/0012-sphinx-vs-outfox.md); profile design:
[ADR-0013](../adr/0013-loopix-high-anonymity-mode.md).

## What it is

Outfox is a recent research design (2024) for hybrid routing in anonymity networks: traffic can
be carried either over low-latency **unicast paths** or through **mix paths** with stronger
anonymity properties, and an adaptive mechanism steers traffic between the two according to its
requirements — balancing latency against anonymity — with adaptive defenses against traffic
analysis. Confidence note: this is newer research than Sphinx/Loopix; StarsVPN's corpus records
it at the level of its hybrid-routing concept, and a security analysis under provider collusion
and under post-quantum KEM substitution is **not established** for StarsVPN's context (ADR-0012).
Details of the adaptive mechanism are not reproduced here beyond that level.

## Core mechanisms (at corpus confidence)

- A network in which both unicast-style low-latency forwarding and mixnet-style handling are
  available to the same endpoints.
- Per-traffic (or per-policy) selection of which path class carries a flow, trading latency for
  anonymity protection.
- Adaptive anti-traffic-analysis defenses that respond to observed conditions rather than
  applying fixed costs everywhere.

## Security model

Hybrid routing inherits the security models of both legs: the unicast leg has the weaker
timing-correlation exposure of low-latency onion routing; the mix leg gains delay/cover
protections at latency cost. The open question the corpus flags: whether the anonymity claims
survive when route control is influenced by adversarial providers, and whether the routing
control channel itself remains indistinguishable enough not to become a fingerprinting signal.

## Relevance to StarsVPN route policies

StarsVPN already exposes a policy spectrum — LOW_LATENCY, BALANCED_PRIVACY, HIGH_ANONYMITY
([`../../SPEC-CANON.md`](../../SPEC-CANON.md) §6) — and exit-selection policies (random, fixed,
country, city, exact exit IP, rotating, session-pinned, custom). Outfox is the research direction
for a future extension in which a profile's traffic adaptively switches between low-latency
handling and mix-style handling per traffic class, instead of the v1 model where each session
picks one profile and one discipline for its whole lifetime.

## What StarsVPN adopts

Nothing for v1. Kept as research: a candidate future extension aligned with the privacy profiles,
gated on (1) a validated collusion analysis under adversarial route control, (2) a
post-quantum-compatible routing-control design, and (3) measurement that switching does not leak
more than it hides.

## What StarsVPN rejects

- Adopting Outfox wholesale for v0.1.0: insufficiently validated assumptions for a canonical
  decision (ADR-0012).
- Letting adaptive route control silently override user-selected profiles; any switch mechanism
  must be policy-transparent and user-visible.
- Designing the control channel around classical-only assumptions; any future design uses the
  ADR-0018 agility framework.

## Open questions

- Does adaptive switching preserve anonymity claims when providers influence route control?
- What is the PQ-compatible routing-control design (KEM economics apply here too —
  [sphinx.md](sphinx.md))?
- Does per-class switching create a distinguishable signal (two users with identical settings
  diverging by traffic class)? Measurement required.

## Test requirements (if ever activated)

Profile-integrity tests (switching respects user policy); control-channel indistinguishability
measurement; collusion-scenario simulations; PQ handshake conformance; latency/anonymity
benchmarking against the single-discipline profiles.

## Implementation status

RESEARCH REQUIRED — kept as research; not adopted for v1 (ADR-0012 defers it explicitly). No
implementation, benchmarks, or validation exist. Multi-hop VPN does not guarantee anonymity
against a global passive adversary ([`../../SPEC-CANON.md`](../../SPEC-CANON.md) §6).

## Related documents

- [sphinx.md](sphinx.md) · [loopix.md](loopix.md) · [traffic-analysis.md](traffic-analysis.md) (sibling) ·
  [comparative-analysis.md](comparative-analysis.md) (sibling)
- [ADR-0011](../adr/0011-onion-routing.md) · [ADR-0012](../adr/0012-sphinx-vs-outfox.md) ·
  [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) · [ADR-0018](../adr/0018-cryptographic-agility.md)
- `../routing/outfox-analysis.md` (planned) · `../routing/route-selection.md` (planned)

## References

- Outfox — https://arxiv.org/abs/2412.19937
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Tor specifications — https://spec.torproject.org/
