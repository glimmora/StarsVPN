# Outfox Analysis — Adaptive Hybrid Routing, Deferred as Research

**Status:** RESEARCH REQUIRED (deferred; not adopted for v1) · **Decision record:** [ADR-0012](../adr/0012-sphinx-vs-outfox.md)

## 1. Purpose

Analyze Outfox (arXiv:2412.19937) — a hybrid unicast/mix adaptive routing design — record why it is
relevant to StarsVPN's route policies yet explicitly deferred as research for v1, and state the
criteria under which it could be adopted later.

## 2. Scope

Outfox's routing concept only. Packet discipline: [sphinx-analysis.md](sphinx-analysis.md);
profile machinery: [cover-traffic.md](cover-traffic.md); research summary:
[../research/outfox.md](../research/outfox.md).

## 3. Background & research

Outfox (2024) is a research design in which the same endpoints can be served by **low-latency
unicast paths** or **mix-style paths**, with an adaptive mechanism steering traffic between the two
per flow or per policy — balancing latency against anonymity — plus adaptive anti-traffic-analysis
defenses that respond to observed conditions. It is newer research than the Tor/Sphinx/Loopix
lineage; this corpus records it at the level of its hybrid-routing concept (confidence note in
[../research/outfox.md](../research/outfox.md)).

## 4. Analysis

### 4.1 What is relevant

- **Per-flow path flexibility.** v1 assigns one profile and one handling discipline per session for
  the session's whole lifetime. Outfox suggests the next step: per-flow (or per-traffic-class)
  selection — interactive flows ride low-latency handling while bulk flows receive mix-style
  handling — without the user manually splitting sessions.
- **Adaptive route policies.** A network that shifts handling by policy knob is a natural extension
  of StarsVPN's LOW_LATENCY / BALANCED_PRIVACY / HIGH_ANONYMITY spectrum
  ([SPEC-CANON.md §6](../../SPEC-CANON.md); [overview.md](overview.md) §4.5).
- **Switching behavior under attack.** Defenses that respond to observed conditions, rather than
  paying fixed costs everywhere, are conceptually attractive for a paid network in which bandwidth
  overhead is real money ([cover-traffic.md](cover-traffic.md) §4.6).

### 4.2 Why it is deferred for v1

1. **Unsettled security analysis.** Whether Outfox's anonymity claims survive provider collusion and
   adversarial influence over route control is not established for StarsVPN's context
   ([ADR-0012](../adr/0012-sphinx-vs-outfox.md) open questions).
2. **Post-quantum compatibility.** The routing-control channel would need a PQ-compatible design
   under the same KEM economics that reshaped Sphinx ([sphinx-analysis.md](sphinx-analysis.md));
   none is specified.
3. **Switching as a signal.** Per-class switching may itself be distinguishable — two users with
   identical settings diverging by traffic class — and measurement is required before any claim.
4. **Maturity.** v0.1.0 canonical decisions rest on the deployed and validated lineage (Tor,
   WireGuard-style rekey, Sphinx discipline); Outfox has no comparable deployment history.

### 4.3 Potential future adoption criteria

Outfox-style adaptive routing would be revisited only if **all** of the following hold:
(1) a validated collusion analysis under adversarial route control; (2) a post-quantum-compatible
routing-control design through the [ADR-0018](../adr/0018-cryptographic-agility.md) agility
framework; (3) measurement showing switching leaks less than it hides; (4) policy transparency —
no silent override of user-selected profiles, switching must be user-visible; (5) benchmarks
against the single-discipline profiles at VPN bandwidths. Any adoption would arrive as a negotiated
v2 capability, not as a change to v1 circuits.

## 5. Dependencies

None at runtime — nothing of Outfox is in v1. Future work would depend on the profile machinery of
[ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) and the agility registry of ADR-0018.

## 6. Security assumptions

Not applicable to v1. Any future adoption must state its own assumptions (collusion model,
control-channel indistinguishability, PQ status) before activation.

## 7. Limitations

The corpus records Outfox at concept level; details of its adaptive mechanism beyond the hybrid
concept are not reproduced ([../research/outfox.md](../research/outfox.md)). The mandatory honesty
clause is unchanged: **multi-hop VPN does not guarantee anonymity against a global passive
adversary**, with or without adaptive routing ([SPEC-CANON.md §6](../../SPEC-CANON.md)).

## 8. Test requirements (if ever activated)

Profile-integrity tests (switching respects user policy); control-channel indistinguishability
measurement; collusion-scenario simulations; PQ handshake conformance; latency/anonymity
benchmarking against the single-discipline profiles.

## 9. Implementation status

**RESEARCH REQUIRED** — deferred by [ADR-0012](../adr/0012-sphinx-vs-outfox.md); not adopted for
v1; no implementation, benchmark, or validation exists.

## 10. Related documents

- [sphinx-analysis.md](sphinx-analysis.md) · [loopix-analysis.md](loopix-analysis.md) ·
  [route-selection.md](route-selection.md) · [cover-traffic.md](cover-traffic.md)
- [../research/outfox.md](../research/outfox.md) ·
  [../research/traffic-analysis.md](../research/traffic-analysis.md)
- [ADR-0012](../adr/0012-sphinx-vs-outfox.md) · [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) ·
  [ADR-0018](../adr/0018-cryptographic-agility.md)

## 11. References

- Outfox — https://arxiv.org/abs/2412.19937
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Tor specifications — https://spec.torproject.org/
