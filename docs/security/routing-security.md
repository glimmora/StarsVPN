# Routing Security — Circuit-Level Attacks, Collusion, Sybil Economics, Eclipse

**Status:** PROPOSED (no routing code is implemented) · **Spec:** [../SPEC.md](../SPEC.md) §37–§40 · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §6

## 1. Purpose

Analyze attacks against the routing layer — the construction and forwarding of circuits through
entry/middle/exit relays — and state honestly what survives each one: replay, tagging, route
manipulation, unauthorized relay substitution, circuit linking, cross-circuit contamination,
relay collusion, Sybil route capture economics, directory eclipse, and the weaknesses of cover
traffic.

## 2. Scope

The data and control plane between client and relays. Packet-level cryptography is
[ADR-0011](../adr/0011-onion-routing.md); adversary classes are [threat-model.md](threat-model.md);
traffic-analysis research is [../research/traffic-analysis.md](../research/traffic-analysis.md).

## 3. Background & research

StarsVPN builds client-constructed 3-hop circuits (2-hop by policy) with per-hop keys established
at circuit setup and symmetric per-packet onion layers — the Tor/WireGuard-proven "setup-time keys,
symmetric layers" model ([ADR-0011](../adr/0011-onion-routing.md)). Known attack classes against
onion networks (replay, tagging, collusion, Sybil, eclipse) are documented in the Tor
specifications (https://spec.torproject.org/) and the Loopix/Outfox literature; StarsVPN adds the
stake-tier economics of [ADR-0006](../adr/0006-provider-staking.md).

## 4. Design — attack analysis

### 4.1 Replay

Replayed packets (captured earlier, re-injected) or replayed handshake messages. Defense: per-hop
sliding replay windows (candidate 64–128 packets) plus circuit nonces bound into every key; unknown
suites fail closed. Residual: window-edge behavior is a tuning parameter; replay of *cover* packets
must fail identically ([ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)).

### 4.2 Tagging

A corrupt relay modifies packets so a downstream colluder can recognize them ("tagging"), or uses
selective dropping to encode bits into timing. Defense: per-hop AEAD authentication makes modified
packets fail at the next layer — naive tagging is detectable-by-failure; transcript binding means
handshake tampering changes all derived keys. Residual: **selective-drop timing tagging remains** —
an authenticated failure still leaks timing; stated plainly, not solved.

### 4.3 Route manipulation

Attempts to steer circuit construction: hostile directory ordering, manipulated eligibility data, or
client-side injection of relay sets. Defense: entry/middle are selected randomly among eligible
providers; route quality is computed client-side, never dictated by the directory
([../nodes/discovery.md](../nodes/discovery.md) §4.3); eligibility is verified against the on-chain
registry, and snapshots without valid signature + matching anchor hash are discarded. Residual:
influence through *which providers exist* (Sybil, row 8) rather than *how they are ranked.

### 4.4 Unauthorized relay substitution

Inserting an impostor relay into a circuit (man-in-the-middle at setup). Defense: every hop
authenticates with its ML-DSA-65 identity key at circuit setup, matched against the anchored
directory and registry eligibility; AEAD under hop keys means an impostor cannot even successfully
receive packets. Residual: a *compromised genuine relay host* is substitution by another name —
bounded by suspension latency (one authorization TTL worst case,
[../nodes/node-identity.md](../nodes/node-identity.md) §4.4).

### 4.5 Circuit linking and cross-circuit contamination

Attempts to link two circuits (same client inference) or cross-contaminate state (replaying material
from circuit A into circuit B). Defense: circuit nonces are unique per circuit; hop keys are
domain-separated and transcript-bound; circuit teardown erases per-hop state
([ADR-0011](../adr/0011-onion-routing.md)). Residual: an external observer can still correlate
circuits by timing overlap — a traffic-analysis residual, not a cryptographic one.

### 4.6 Relay collusion — stated plainly

**An adversary operating both the entry and the exit of a circuit defeats path privacy for that
circuit**: the entry sees the client endpoint, the exit sees the destination, and
timing/volume correlation joins them. No amount of layered cryptography prevents this, because both
observations are legitimate by design. Mitigations are economic and topological, and only raise the
cost: stake tiers (candidate 100/500/2,500/10,000 STV with exit floors highest,
[ADR-0006](../adr/0006-provider-staking.md)), diversity-aware selection (geography, AS, ownership),
and registry grouping of co-controlled nodes ([../nodes/node-identity.md](../nodes/node-identity.md)
§4.6). Residual: ownership metadata is self-declared in v1, so hidden co-control is possible; a
global passive adversary needs no collusion at all (see §4.9).

### 4.7 Sybil route capture economics

Route capture = being both ends of many circuits. Under candidate tiers, an adversary needs n
identities × tier-floor stake for n capture opportunities, with exit-role floors at or above the
Professional tier — cluster cost grows linearly-to-superlinearly with capture capacity
([ADR-0006](../adr/0006-provider-staking.md)). Capture is further limited by randomized
entry/middle selection and diversity requirements (co-controlled nodes are treated as one ownership
unit). Residual, stated honestly: **no fabricated attack-cost numbers exist** — tier values are
candidates pending economic simulation; wealthy adversaries can afford clusters; stake raises cost,
it does not set a ceiling.

### 4.8 Eclipse of the directory

A hostile/compromised directory (or a network-level partition) withholds providers or serves stale
snapshots — **eclipse by omission**. Fabricated providers fail (registry anchoring + per-entry
signatures), so the attack degrades diversity, not authenticity. Defense: multi-endpoint fetch
with comparison, anchor-hash equality checks across sources, stale-snapshot rejection, and treating
route-quality degradation as a signal ([../nodes/discovery.md](../nodes/discovery.md) §4.4).
Residual: worst in a small early network; decentralized discovery is RESEARCH REQUIRED.

### 4.9 Cover-traffic weaknesses

Loopix-inspired covers/padding exist only in opt-in `HIGH_ANONYMITY`, off by default
([ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)). Weaknesses, stated honestly: covers raise
cost for **bounded** observers only; they do **not** defeat a global passive adversary; their
effectiveness per unit cost is unmeasured (no benchmarks exist); padding erodes against adaptive
size classifiers; billing treatment of cover bytes is an open question (candidates: non-billable
tagged covers vs normal billing) with an abuse vector if free. Residual: until anonymity testing
measures it, `HIGH_ANONYMITY` is a cost increase, not a guarantee — and must never be marketed as
one.

## 5. Dependencies

The cryptographic suite and suite registry ([ADR-0018](../adr/0018-cryptographic-agility.md)); the
on-chain registry and directory anchoring; stake-tier economics; the diversity-aware client
selection policies ([../routing/route-selection.md](../routing/route-selection.md)).

## 6. Security assumptions

ML-DSA-65 identity unforgeability; per-hop AEAD integrity under strict nonce discipline; replay
windows enforced at every hop; registry/directory anchoring is consulted honestly by clients.

## 7. Limitations

No routing implementation, no adversary simulation, and no anonymity measurement exists. All
detection claims describe designed-in signals. The honest claim of [SPEC-CANON.md](../../SPEC-CANON.md)
§6 applies to every section above: multi-hop VPN does not guarantee anonymity against a global
passive adversary.

## 8. Test requirements

Replay-window boundary and wrap tests; tagging/modification rejection; cross-circuit contamination
attempts; relay-substitution rejection; downgrade attempts; collusion simulation (co-controlled
entry/exit pair); Sybil-cluster routing simulation (diversity engine avoids co-controlled nodes);
eclipse-by-omission drills with degraded route-quality reporting; cover-packet replay and
indistinguishability ([../testing/vpn-testing.md](../testing/vpn-testing.md),
[../testing/anonymity-testing.md](../testing/anonymity-testing.md)).

## 9. Implementation status

**PROPOSED** — the routing attack analysis is design-stage; cover-traffic effectiveness is
RESEARCH REQUIRED; nothing is implemented, measured, or audited (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [threat-model.md](threat-model.md) · [privacy-audit.md](privacy-audit.md) ·
  [pqc-security.md](pqc-security.md) · [economic-attacks.md](economic-attacks.md) ·
  [overview.md](overview.md)
- [../routing/onion-routing.md](../routing/onion-routing.md) · [../routing/packet-format.md](../routing/packet-format.md) ·
  [../routing/route-selection.md](../routing/route-selection.md) · [../routing/route-diversity.md](../routing/route-diversity.md) ·
  [../routing/cover-traffic.md](../routing/cover-traffic.md) · [../routing/failure-recovery.md](../routing/failure-recovery.md)
- [../nodes/discovery.md](../nodes/discovery.md) · [../nodes/node-identity.md](../nodes/node-identity.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md) ·
  [../adr/0013-loopix-high-anonymity-mode.md](../adr/0013-loopix-high-anonymity-mode.md) ·
  [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md)

## 11. References

- Tor specifications — https://spec.torproject.org/
- Loopix — https://arxiv.org/abs/1703.00536
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Outfox — https://arxiv.org/abs/2412.19937
- FIPS 204 (ML-DSA identity) — https://csrc.nist.gov/pubs/fips/204/final
- WireGuard — https://www.wireguard.com/
- VPN0 (service-verification context) — https://arxiv.org/abs/1910.00159
