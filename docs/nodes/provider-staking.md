# Provider Staking — the Node Operator's View

**Status:** PROPOSED (all amounts candidate) · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose

Explain staking from the operator's side: choosing a tier, role-based minimums, the unbonding
flow, what penalties exist (and do not exist), and how to monitor stake state on-chain. This is
the operator-facing companion to [ADR-0006](../adr/0006-provider-staking.md), which holds the
design rationale.

## 2. Scope

VPN provider collateral only. L1 validator staking is a different system
([../validators/staking.md](../validators/staking.md)); provider stake confers no validator
privileges and vice versa. Tier economics at the network level are
[../tokenomics/provider-incentives.md](../tokenomics/provider-incentives.md) (design corpus).

## 3. Background & research

Stake exists to create Sybil cost and price role risk: an adversary operating all hops of a
circuit defeats multi-hop privacy, so identity fabrication must be expensive
([ADR-0006](../adr/0006-provider-staking.md)). Tiered ladders (order-of-magnitude steps) make
colluding clusters cost superlinearly, while the lowest tier keeps honest small operators in.
Penalties are evidence-gated because allegation-based slashing is a denial-of-service tool
against honest providers, and raw uptime misses "up but malicious" nodes.

## 4. Design

### 4.1 Choosing a tier

| Tier | Stake (candidate) | What it buys |
|---|---|---|
| Starter | 100 STV | Entry-level routing eligibility; smallest capacity advertisement |
| Verified | 500 STV | Broader eligibility; standard advertisement headroom |
| Professional | 2,500 STV | High-capacity advertisement; **candidate exit-role floor** |
| Enterprise | 10,000 STV | Largest advertisement headroom |

Tiers buy **greater routing eligibility and capacity advertisement headroom — not privileges
over other providers**: no ranking boost, no fee advantages, no routing priority beyond
eligibility and declared capacity. All amounts are candidate parameters pending simulation and
governance ratification ([SPEC-CANON.md](../../SPEC-CANON.md) §7).

### 4.2 Role-based minimums

The exit role carries the **highest** minimum (candidate: at or above the Professional tier)
because exits see destinations and carry abuse exposure
([exit.md](exit.md) §4.5). Entry and middle minimums sit at or below the operator's tier choice;
a multi-role operator locks stake per registered provider, sized to the highest role declared.
Exact role floors are candidate parameters to be fixed by simulation before mainnet
([ADR-0006](../adr/0006-provider-staking.md)).

### 4.3 Unbonding flow

1. Announce deregistration and **drain** — stop accepting new circuits
   ([provider-registration.md](provider-registration.md) §4.6).
2. Request unbonding from the wallet; the registry starts the **unbonding period** (candidate
   duration, governance-controlled) sized to cover the dispute window.
3. Withdraw the stake at the end of the period. Emergency suspension (documented authorization
   procedure, [SPEC-CANON.md](../../SPEC-CANON.md) §10) can freeze this path while a dispute is
   live.

Revenue expectations are **not** guaranteed: payouts follow the candidate split (providers 85% of
service fees; within the provider share: entry 20% / middle 25% / exit 55%) settled in batches
after the dispute window, and no yield is promised. Working-capital planning must account for
the batch settlement cadence ([settlement-plane.md](../architecture/settlement-plane.md)).

### 4.4 What penalties exist

Collateral is reduced or a provider suspended **only on objective evidence**: signed-receipt
contradiction, escrow-cap breach, duplicate claims, verified misrouting, protocol violations —
evaluated through a defined dispute procedure with an appeal window
([../payments/disputes.md](../payments/disputes.md)). Explicitly **not** grounds for slashing:
allegations, and raw uptime measurements alone ([ADR-0006](../adr/0006-provider-staking.md)).
Emergency suspension exists for active harm, under a documented authorization procedure, with
the same evidence standard for any collateral loss.

### 4.5 Monitoring stake state on-chain

- **Registry events for own entries:** stake credited, tier changes, suspension, unbond
  completion — watched by the node's on-chain monitor ([monitoring.md](monitoring.md) §4.3).
- **Escrow and settlement:** batch settlements crediting the payout address; escrow locks
  touching the provider's sessions appear only in aggregate.
- **Alerting:** suspension events page the operator immediately; wallet gas balance gets a
  low-balance alert (registration, price updates, and dispute actions need gas).

## 5. Dependencies

On-chain `ProviderRegistry` and dispute machinery (settlement plane); the wallet's security
tier; the dispute window and unbonding parameters (governance-controlled).

## 6. Security assumptions

Stake locks are contract-enforced and not bypassable by the directory or by other providers;
dispute outcomes require evidence verifiable on-chain (signed artifacts). Wallet compromise can
move stake or re-bind the node identity — wallets should therefore be hardware-backed where
possible ([node-identity.md](node-identity.md) §4.5).

## 7. Limitations

All amounts, floors, windows, and cadences are candidates pending simulation; a wealthy
adversary can still afford a Sybil cluster — mitigated by diversity-aware routing and
evidence-based penalties, not eliminated. Slashing may undercompensate sophisticated harm; the
security reserve exists for residual cases (candidate allocation).

## 8. Test requirements

Tier/role minimum enforcement (exit ≥ others); lock → unbond → withdraw lifecycle; suspension
blocking eligibility and unbonding; evidence-path tests (valid evidence penalizes,
allegation-only reverts, appeal window honored); no commingling with validator stake paths
([../testing/contract-testing.md](../testing/contract-testing.md),
[../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — no registry contract
exists and no STV stake has been locked anywhere; every amount above is a candidate parameter.

## 10. Related documents

- [overview.md](overview.md) · [provider-registration.md](provider-registration.md) ·
  [exit.md](exit.md) · [monitoring.md](monitoring.md)
- [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md)
- [../validators/staking.md](../validators/staking.md) — the separate validator stake
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../payments/disputes.md](../payments/disputes.md)

## 11. References

- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Tor specifications (relay adversary and Sybil context) — https://spec.torproject.org/
- Loopix (Sybil pressure analysis) — https://arxiv.org/abs/1703.00536
- VPN0 paper (verifiable service evidence) — https://arxiv.org/abs/1910.00159
