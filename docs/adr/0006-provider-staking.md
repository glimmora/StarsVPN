# ADR-0006: VPN Provider Stake Tiers and Penalties

**Status:** Accepted, canonical for v0.1.0
**Date:** 2026-12-19
**Supersedes:** none

## Problem

Anyone must be able to offer VPN capacity, but unbounded free entry invites Sybil clusters and
route capture, while careless operators harm clients. This ADR fixes the provider staking design:
tier structure, role-based minimums, penalty policy, and its Sybil-resistance rationale. All
amounts are candidate parameters pending simulation and governance ratification
(`SPEC-CANON.md` §7). Scope: VPN providers only — validator stake is ADR-0005.

## Requirements

- Provider stake is denominated in STV and locked in a provider registry/collateral contract
  (settlement plane).
- Stake must create Sybil cost without pricing out honest small operators.
- Role-based minimums must reflect the differing harm potential of entry, middle, and exit roles;
  the **exit** role carries the **highest** minimum.
- Penalties require **objective evidence** plus an **appeal process**; never allegations, and
  never raw uptime alone (`SPEC-CANON.md` §7; `../SPEC.md` §22).
- Provider identity is separate from validator identity (ADR-0004); stake here confers no
  validator privileges.
- Emergency suspension exists with a documented authorization procedure (`SPEC-CANON.md` §10).

## Research

The Avalanche staking and validator management material establishes that L1 staking systems are
parameterized by role and purpose — validator stake and provider collateral are deliberately
distinct ledgers in this design (ADR-0004/0005). For anonymity networks, the Tor specifications
document relay-adversary behavior: Sybil clusters and colluding relays are the standard attack
against route diversity, and defenses rely on making coordinated multi-node operation expensive
and detectable. Loopix analyzes Sybil pressure in mixnet settings and motivates economic and
topological diversity countermeasures. VPN0 demonstrates the complementary approach of
cryptographic service verification; StarsVPN keeps VPN0-inspired ZK authorization optional and
deferred ([ADR-0014](0014-vpn0-zk-authorization.md)), and requires verifiable service evidence
for penalties below — economic stake plus verifiable evidence is stronger than either alone. The candidate
tier table (Starter 100 / Verified 500 / Professional 2,500 / Enterprise 10,000 STV) encodes
these findings: order-of-magnitude tier steps make operating many colliding identities cost
linear-to-superlinear in cluster size, while the lowest tier keeps entry accessible.

### References

- Staking & validator management blog — https://build.avax.network/blog/staking-and-validator-management
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Tor specifications — https://spec.torproject.org/
- Loopix — https://arxiv.org/abs/1703.00536
- VPN0 paper — https://arxiv.org/abs/1910.00159

## Alternatives considered

1. **Uniform stake for all roles/tiers.** Simple and predictable. Rejected as the sole mechanism:
   it under-secures the exit role (which sees destination traffic) while over-taxing entry/middle
   relays whose harm potential is lower — mispriced risk on both sides. Tiered candidate values
   retained as policy inside a uniform floor.
2. **Unlimited entry (no stake).** Maximizes provider supply. Rejected: near-zero Sybil cost
   enables coordinated route capture — an adversary operating all three hops of a circuit
   defeats multi-hop privacy entirely.
3. **Reputation-only admission (no collateral).** Bootstraps cold-start operators. Rejected
   alone: reputation is trivially farmed by fresh identities; only stake makes identity
   fabrication costly. Reputation remains a routing signal, not an admission gate.
4. **Allegation-based or uptime-threshold slashing.** Cheap enforcement. Rejected: allegations
   are abusable as a denial-of-service tool against honest operators, and raw uptime misses
   "up but malicious" nodes; the spec explicitly forbids both (`../SPEC.md` §22).

## Decision

**Tiered provider stakes (candidate):** Starter **100 STV**, Verified **500 STV**, Professional
**2,500 STV**, Enterprise **10,000 STV**, locked per registered provider. **Role-based minimums
differ, with exit highest** (exit minimums at or above the Professional tier candidate; exact
role floors are candidate parameters to be set by simulation before mainnet). Higher tiers buy
greater routing eligibility and capacity advertisement, not privileges over other providers.
**Penalties:** collateral can be reduced or a provider suspended only on objective evidence
(cryptographically signed receipts, verified misrouting, protocol violations) evaluated through
a defined dispute procedure with an appeal window; allegations and raw uptime alone never slash.
**Sybil resistance:** the tier ladder makes colluding clusters expensive, and is combined with
routing diversity requirements (geography, autonomous system, ownership co-control avoidance per
`SPEC-CANON.md` §6). Stake is not a validator stake (ADR-0005) and never grants validation
privileges.

## Security consequences

Skin-in-the-game raises the cost of malicious operation and identity fabrication; evidence-based
penalties remove the "slashing as griefing" attack against honest providers. Residual risk:
wealthy adversaries can still afford clusters — mitigated by diversity-aware routing, not
eliminated (honest limitation, must be stated in user-facing docs).

## Privacy consequences

Tier, role, and stake of each provider are public settlement-plane data; no client, route, or
usage data is on-chain. Diversity-aware circuit selection uses provider metadata, not client
identity, improving route privacy.

## Performance consequences

Registry/stake data is read at circuit setup and cached with short-lived eligibility proofs —
never per packet (`SPEC-CANON.md` §4). Stake locking itself is a rare settlement-plane event.

## Economic consequences

Entry cost is bounded (Starter 100 STV candidate) so honest capacity can onboard; tier revenue
expectations must be validated by simulation against the candidate revenue split (providers 85%,
role sub-split entry 20 / middle 25 / exit 55 of the provider share) before mainnet. All tier
amounts are candidate parameters requiring governance ratification.

## Migration requirements

Registry, collateral lock, and dispute contracts must exist at genesis-compatible deployment
time before any real client traffic; tier values can start strict and be relaxed by governance —
the reverse (starting loose, then raising) would strand early operators.

### Test requirements

- Tier/role minimum enforcement tests, including exit ≥ other roles.
- Evidence-based penalty path: valid evidence → penalty; allegation-only → revert; appeal window
  and emergency-suspension authorization tests.
- Sybil-cluster simulation: routing must avoid co-controlled providers when ownership data is
  available.
- Collateral lifecycle: lock, unbond, withdraw; no commingling with validator stake paths.

## Rejected alternatives

- Uniform stake only: rejected — mispriced role risk (tier ladder adopted instead).
- Unlimited entry: rejected — zero Sybil cost enables route capture.
- Reputation-only admission: rejected — reputation is farmable; retained only as a routing
  signal.
- Allegation/uptime slashing: rejected — abusable and dishonest per spec.

## Related ADRs / documents

- [ADR-0004 — Validator management](0004-validator-management.md)
- [ADR-0005 — Native staking manager](0005-native-staking-manager.md)
- [ADR-0010 — VPN transport](0010-vpn-transport.md) ·
  [ADR-0011 — Onion routing](0011-onion-routing.md)
- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §6, §7 · [`../SPEC.md`](../SPEC.md) Parts X–XI

## Implementation status

PROPOSED — decision accepted and canonical for v0.1.0 with all amounts explicitly candidate
parameters; no registry contract exists and no stake has been locked.
