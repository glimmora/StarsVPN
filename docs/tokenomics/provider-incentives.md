# Provider Incentives — Fee Share, Role Sub-Split, Revenue Drivers, Anti-Gaming

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose

Define provider economics: the 85% service-fee share, the candidate role sub-split with its
risk-based reasoning, the revenue drivers that determine provider income, how the design
resists fake-bandwidth gaming, and an honest statement that yields are not guaranteed.

## 2. Scope

Provider-side economics only. Staking mechanics and tier costs are
[staking-economics.md](staking-economics.md); settlement machinery is
[ADR-0017](../adr/0017-escrow-and-settlement.md); end-to-end fee flow is
[fee-distribution.md](fee-distribution.md).

## 3. Background & research

`SPEC-CANON.md` §7 fixes the candidate revenue split — providers 85%, with a role sub-split
candidate (entry 20% / middle 25% / exit 55% of the provider share) — and the binding honesty
rules: no guaranteed yields, no double-counting of emission and fee rewards. The research basis
for role-differentiated pay is the node-role threat analysis (Tor specifications; Loopix):
entry, middle, and exit have fundamentally different exposure, liability, and cost profiles, so
uniform pay would misprice them exactly as uniform stakes would
([ADR-0006](../adr/0006-provider-staking.md)).

## 4. Design

### 4.1 The 85% provider share and role sub-split (candidate)

Of every settled service fee, providers as a class receive 85% (candidate). That share is
sub-split by role (candidate): **entry 20% / middle 25% / exit 55% of the provider share** — i.e.
17.00% / 21.25% / 46.75% of the total fee. The reasoning:

- **Exit (55%):** carries the highest risk and liability — it egresses client traffic to
  destinations, bears abuse complaints and legal exposure, needs the highest stake floor
  ([staking-economics.md](staking-economics.md) §4.2), and its misbehavior (destination
  manipulation, content tampering) directly harms clients.
- **Entry (20%):** holds a privacy-sensitive trust position — it sees the client's endpoint IP —
  but its forwarding duty and liability are narrower than exit's.
- **Middle (25%):** cheapest role to operate (sees adjacent hops only, no endpoints), but it
  carries the full per-packet forwarding load of every circuit; the candidate ordering prices it
  above entry to keep middle supply competitive. The final entry-versus-middle ordering is a
  candidate parameter that simulation must confirm before mainnet.

### 4.2 Revenue drivers

| Driver | Mechanism | Status |
|---|---|---|
| Bandwidth | per-GB accounting over measured usage (per-MB granularity) | candidate pricing model |
| Duration | per-minute accounting for circuit uptime | candidate pricing model |
| Capacity reservation | advertised capacity commitments that reserve forwarding capacity ahead of demand | candidate, open design question |
| Availability | health checks and validation eligibility feed route selection; reputation is a routing signal, never a payment multiplier | PROPOSED |
| Route policy demand | geography/exit-policy demand concentrates revenue where clients route | PROPOSED |

### 4.3 Anti-gaming: why fake bandwidth does not pay

1. **No client, no claim.** Every payable claim traces to an escrow-funded session with
   client-signed incremental vouchers capped by the escrow
   ([ADR-0016](../adr/0016-micropayments.md)); fabricated usage with no paying client has no
   escrow to settle against.
2. **Claims are bounded by countersigned vouchers and escrow caps** — a provider cannot claim
   beyond what the client authorized, and settlement is idempotent per (session, provider)
   ([ADR-0017](../adr/0017-escrow-and-settlement.md)).
3. **Self-dealing loses money by construction.** An operator paying itself a fee F recovers at
   most its role slice of the 85% provider share — at minimum a 15% round-trip loss plus gas,
   under the candidate split. The binding design rule: **pool emission top-ups must never
   exceed this loss floor**, or fake traffic becomes profitable. Quantifying the floor across
   scenarios is a mandatory simulation case ([emissions.md](emissions.md) §4.6).
4. **Penalties are evidence-gated** — objective evidence plus appeal, never allegations or raw
   uptime ([ADR-0006](../adr/0006-provider-staking.md)) — so enforcement itself cannot become a
   griefing vector that distorts provider economics.

### 4.4 Bootstrap pool interaction

While fee revenue is small, the provider-rewards pool (40% of genesis supply) tops up provider
incentives on a declining schedule ([vesting.md](vesting.md) §4.3). The interaction rule — pool
releases taper as fee revenue grows, and never pay twice for the same service — is an open
question that simulation must close ([emissions.md](emissions.md) §4.2).

### 4.5 Honest yield statement

**Provider yields are not guaranteed.** Revenue depends on actual client demand, route-selection
competition, tier eligibility, and uptime; the fee share and the pool are incentive parameters,
not income promises. Nothing in this corpus or in user-facing material may present provider
staking as a fixed APR. Candidate parameters remain unvalidated until the required simulations
are performed, and tier stake is capital at risk under the evidence-based penalty policy.

### 4.6 Working capital note

Payment arrives at batch settlement, not per session; the settlement cadence is therefore a
working-capital parameter for providers ([ADR-0017](../adr/0017-escrow-and-settlement.md)).

## 5. Dependencies

Settlement and escrow contracts ([ADR-0017](../adr/0017-escrow-and-settlement.md)); provider
registry and stakes ([../contracts/provider-staking.md](../contracts/provider-staking.md));
pricing design ([../nodes/pricing.md](../nodes/pricing.md)); tokenomics simulation.

## 6. Security assumptions

Voucher signatures bind claims to client authorization; escrow caps bound exposure; idempotent
settlement prevents re-claiming; evidence-gated penalties protect honest operators.

## 7. Limitations

The sub-split, pricing components, and reservation mechanics are candidates; the anti-gaming
loss-floor argument is arithmetic on the candidate split and must be validated (including
gas-cost variation) by simulation. Middle-versus-entry ordering is unconfirmed.

## 8. Test requirements

Sub-split arithmetic against the candidate table (shares sum to 100%); claims bounded by escrow
and vouchers; idempotency under duplicate submission; self-dealing round-trip value tests
(claimed ≤ role share of 85%, emission top-ups below the loss floor); evidence-gated penalty
paths ([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** — the incentive design is specified at the candidate level; no reward distributor
exists, no fee has been settled, and no simulation has been run (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [staking-economics.md](staking-economics.md) ·
  [fee-distribution.md](fee-distribution.md) · [emissions.md](emissions.md) ·
  [vesting.md](vesting.md)
- [../nodes/provider-staking.md](../nodes/provider-staking.md) ·
  [../nodes/pricing.md](../nodes/pricing.md) ·
  [../contracts/rewards.md](../contracts/rewards.md)
- [ADR-0006](../adr/0006-provider-staking.md) ·
  [ADR-0016](../adr/0016-micropayments.md) ·
  [ADR-0017](../adr/0017-escrow-and-settlement.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §7 · [../SPEC.md](../SPEC.md) Part X §22, Part XI §27

## 11. References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- Tor specifications — https://spec.torproject.org/
- Loopix — https://arxiv.org/abs/1703.00536
- zkproof.org — https://zkproof.org/
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
