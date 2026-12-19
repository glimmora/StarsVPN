# Route Selection — Policies, Eligibility, Weighting, Client-Side Computation

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §6–§7

## 1. Purpose

Specify how a StarsVPN client selects a circuit: random entry/middle policies with eligibility
filters, the exit policy set, diversity guards, weighting factors — and the requirement that
selection is computed **client-side**, with no server-side tracking of client choices.

## 2. Scope

Selection policy. Exit-role eligibility detail: [exit-selection.md](exit-selection.md); diversity
engineering: [route-diversity.md](route-diversity.md); directory distribution and health checks:
[../architecture/control-plane.md](../architecture/control-plane.md).

## 3. Background & research

Master spec Part VIII §15 defines the required policy set; Tor is the deployed precedent for
client-side path selection from a signed directory. StarsVPN differs from Tor in provider economics
(staked, paid, capacity-advertised providers — [ADR-0006](../adr/0006-provider-staking.md)) and in
offering destination-oriented exit policies (country, city, exact IP) that a consumer VPN product
requires.

## 4. Design

### 4.1 Selection model (client-side, untracked)

- Route selection runs **entirely in the client**, from a signed provider directory plus cached
  chain state refreshed on a slow cycle — no per-selection blockchain RPC
  ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)).
- **No StarsVPN-operated service computes, records, or observes route choices.** The directory is
  pull-only; clients do not submit candidate evaluations, preference telemetry, or policy variants.
  Requirement: **no server-side tracking of selection choices.**
- Honest structural limit, stated rather than hidden: the **providers of the chosen circuit**
  necessarily learn their adjacent hops, and the settlement plane processes signed usage receipts
  naming the circuit's providers
  ([../architecture/settlement-plane.md](../architecture/settlement-plane.md)). The design goal is
  that nothing beyond the chosen circuit's own participants and billing aggregates route-choice
  information.

### 4.2 Random entry and middle — eligibility filters

A provider is eligible for the entry/middle pool only if, at selection time, it:

1. is registered for the role in the provider registry;
2. stakes at or above its **role minimum** (candidate tiers: Starter 100 / Verified 500 /
   Professional 2,500 / Enterprise 10,000 STV; role-based minimums differ, exit highest —
   SPEC-CANON §7);
3. is **not suspended or under an active penalty** (penalties require objective evidence plus an
   appeal process — never allegations alone);
4. advertises **spare capacity** above a candidate threshold;
5. is reachable and healthy per control-plane health checks;
6. speaks a handshake version the client accepts (PQ-requiring clients silently refuse
   classical-only fallback — SPEC-CANON §5).

Entry and middle are then drawn randomly (weighted, §4.5) from the eligible pool, with the middle
**independent of the entry** (diversity guards, §4.4).

### 4.3 Exit policies

| Policy | Behavior |
|---|---|
| Random exit | weighted random draw from eligible exits |
| Fixed exit | user-selected exit node, pinned |
| Exit country | filter by advertised country metadata |
| Exit city | filter by advertised city metadata |
| Exact exit IP | specific registry-advertised egress IP ([exit-selection.md](exit-selection.md) §4.3) |
| Rotating exit | exit changes under explicit session-policy control (cadence candidate) |
| Session-pinned exit | same exit for the configured session duration |
| Custom route | advanced users constrain providers and route (AS exclusions, ownership exclusions, latency/cost bounds); relaxing diversity guards requires explicit user acknowledgment (candidate UX policy) |

### 4.4 Diversity guards (summary)

Geographic, autonomous-system, and ownership diversity rules apply at selection — avoid
co-controlled nodes when ownership information is available; details and honest limits in
[route-diversity.md](route-diversity.md).

### 4.5 Weighting factors (all weights candidate)

Within the eligible pool, random selection is **weighted** by:

- **capacity** — steer away from near-saturated providers;
- **reputation** — node health scores from forwarding behavior
  ([failure-recovery.md](failure-recovery.md) §4.7);
- **latency** — measured RTT estimates toward the client;
- **cost** — provider pricing where heterogeneous.

Weights are candidate parameters, tuned by the pre-mainnet simulation; fresh entropy per selection
avoids repeated-route patterns ([route-diversity.md](route-diversity.md) §4.4).

## 5. Dependencies

Signed directory and health checks ([../architecture/control-plane.md](../architecture/control-plane.md));
provider registry and stake state (cached reads); client RNG quality; exit policies
([exit-selection.md](exit-selection.md)).

## 6. Security assumptions

Directory and registry signatures verify (ML-DSA-65 node identities, SPEC-CANON §5); cached
eligibility state is fresh within its refresh window (candidate); the client's own device is the
selector and is not the adversary being defended against.

## 7. Limitations

Server-side ignorance of choices is bounded by billing receipts (§4.1); directory snapshots age
within the refresh window; weighting is unmeasured until simulation and benchmarks; fixed, exact-IP
and country-filtered policies deliberately narrow diversity — a user-controlled trade-off, surfaced
as such. Multi-hop VPN does not guarantee anonymity against a global passive adversary
([SPEC-CANON.md §6](../../SPEC-CANON.md)).

## 8. Test requirements

Eligibility-filter correctness (stake, suspension, capacity); every exit policy end to end;
diversity-guard enforcement; custom-constraint validation; selection-entropy quality (no
deterministic route repetition); absence of server-side choice telemetry (verified in the privacy
audit, [../security/privacy-audit.md](../security/privacy-audit.md) — planned).

## 9. Implementation status

**PROPOSED** — the full policy set is designed per master spec Part VIII §15; nothing is
implemented; all weights and thresholds are candidate parameters.

## 10. Related documents

- [exit-selection.md](exit-selection.md) · [route-diversity.md](route-diversity.md) ·
  [failure-recovery.md](failure-recovery.md) · [overview.md](overview.md)
- [../architecture/control-plane.md](../architecture/control-plane.md)
- [ADR-0006](../adr/0006-provider-staking.md) ·
  [ADR-0019](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Tor specifications — https://spec.torproject.org/ (client-side path selection precedent)
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
