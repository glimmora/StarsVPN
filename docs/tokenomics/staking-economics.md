# Staking Economics — Two Separate Staking Systems and Tier Sybil Costs

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose

Distinguish the two staking systems in StarsVPN — **L1 validator staking** and **VPN provider
staking** — by purpose, stake source, and risk profile; quantify the Sybil cost of the candidate
provider tiers (how expensive it is to attack entry, middle, and exit); and record why uniform
stakes are rejected. All amounts are candidate parameters.

## 2. Scope

Economic analysis of both staking systems. Operational staking mechanics:
[../validators/staking.md](../validators/staking.md) (validators) and
[../nodes/provider-staking.md](../nodes/provider-staking.md) (providers). Reward flows:
[validator-rewards.md](validator-rewards.md) and [provider-incentives.md](provider-incentives.md).

## 3. Background & research

[ADR-0004](../adr/0004-validator-management.md) separates validator identity from provider
identity with no automatic cross-privileges; [ADR-0005](../adr/0005-native-staking-manager.md)
keeps validator stake inside the upstream staking manager; [ADR-0006](../adr/0006-provider-staking.md)
fixes tiered provider stakes with exit-highest role minimums, on the research finding (Tor
specifications; Loopix) that Sybil clusters and colluding relays are the standard attack against
route diversity — defended by making coordinated multi-node operation expensive and detectable.
The tier ladder (100 / 500 / 2,500 / 10,000 STV) encodes order-of-magnitude steps so cluster cost
grows linearly to superlinear in cluster size while honest small operators can still enter.

## 4. Design

### 4.1 Two systems, never commingled

| Dimension | L1 validator staking | VPN provider staking |
|---|---|---|
| Purpose | economic backing of block validation and Warp-verified lifecycle | marketplace admission, Sybil cost, and service accountability |
| Stake source & holder | native STV locked via the upstream staking manager (`NativeTokenStakingManager` candidate, [ADR-0005](../adr/0005-native-staking-manager.md)) | STV locked in the provider registry/collateral contracts (settlement plane, [ADR-0006](../adr/0006-provider-staking.md)) |
| What it secures | consensus integrity, chain liveness, validator-set admission | honest forwarding, route diversity, capacity claims, penalty collateral |
| Risk profile | invalid blocks, liveness failure, Warp-message abuse — low-frequency, high-severity | route capture, metadata abuse, fake capacity, service abandonment — continuous, market-shaped |
| Penalty basis | upstream manager semantics; StarsVPN adds reward reduction only with objective evidence + appeal ([../validators/uptime.md](../validators/uptime.md)) | evidence-based collateral reduction/suspension + appeal; never allegations or raw uptime alone |
| Rewards | 3% of service fees + open emission tranche ([validator-rewards.md](validator-rewards.md)) | 85% of service fees, role sub-split + bootstrap pool ([provider-incentives.md](provider-incentives.md)) |
| Amounts | minimum stake: open candidate, governance-set after simulation | tiers candidate 100 / 500 / 2,500 / 10,000 STV |

A combined operator holds two isolated positions; neither stake grants the other side's
privileges ([../validators/overview.md](../validators/overview.md)).

### 4.2 Provider tier ladder and per-tier attack relevance (candidate arithmetic)

| Tier | Stake (candidate) | Marketplace meaning | Attack relevance |
|---|---|---|---|
| Starter | 100 STV | entry-level eligibility | entry/middle-role presence; many-node clusters cost 100 × N |
| Verified | 500 STV | standard eligibility | mid-tier routing capacity; cluster cost 500 × N |
| Professional | 2,500 STV | high-eligibility tier; candidate exit floor ([ADR-0006](../adr/0006-provider-staking.md)) | exit-role operation; full-circuit capture at 3 × 2,500 if run at this tier |
| Enterprise | 10,000 STV | highest advertisement/eligibility | high-trust, high-visibility operation; also a candidate exit-floor setting (open question) |

Role floors (candidate, exit highest): entry and middle at or above Starter (100 STV); exit at
or above Professional (2,500 STV); exact floors to be set by simulation before mainnet
([ADR-0006](../adr/0006-provider-staking.md)).

**Cost to attack one 3-hop circuit** (capital locked, candidate floors):

| Attack | Minimum locked stake |
|---|---|
| Compromise all three hops of one circuit | ≥ 2,700 STV (100 + 100 + 2,500) |
| Compromise entry + exit of one circuit | ≥ 2,600 STV |
| Compromise middle + exit of one circuit | ≥ 2,600 STV |
| All three hops operated at Professional floor | 7,500 STV |

Properties of this arithmetic (design facts, not simulation results):

- Attack cost scales **linearly** in the number of captured nodes; the ladder's order-of-magnitude
  steps mean higher-visibility operation costs disproportionately more.
- Stake is **capital at risk**, not a sunk fee: it is slashable only on objective evidence plus
  appeal ([ADR-0006](../adr/0006-provider-staking.md)), and is unlockable on unbonding — the
  honest framing is "cost to sustain an attack," with lock/unbond rules (candidate, defined in
  the registry design) bounding hit-and-run behavior.
- Routing diversity (geography, autonomous system, ownership co-control avoidance —
  `SPEC-CANON.md` §6) multiplies the **topological** requirements on top of the capital cost:
  an adversary needs not only stake but many distinct operators, ASNs, and locations.
- Honest residual risk: a wealthy adversary can afford clusters; stake raises cost, it does not
  eliminate the attack. Quantifying this against STV valuation scenarios is required future work.

### 4.3 Why uniform stakes are rejected

A single stake amount for every role and tier misprices risk in both directions
([ADR-0006](../adr/0006-provider-staking.md) alternative 1): it under-secures the exit role —
which sees destination traffic and carries the highest harm potential — while over-taxing entry
and middle relays whose abuse potential is lower. Uniform stakes also flatten the admission
ladder, removing the ability to price visibility and capacity claims progressively. The tier
ladder plus role floors is the retained design; the rejected design survives only as a floor
concept beneath the tiers.

### 4.4 Validator-side economic security

Validator security is STV-denominated and therefore correlates with the same asset as fees,
collateral, and escrow — a concentration risk flagged by
[ADR-0005](../adr/0005-native-staking-manager.md). The minimum validator stake is deliberately
unset: fixing it before simulation would either over-centralize (too high) or under-secure (too
low). Delegation exists only if the pinned upstream manager supports it
([../validators/delegation.md](../validators/delegation.md)).

### 4.5 Required simulations (future work, no results claimed)

Tier revenue versus stake (provider ROI per tier), exit-floor calibration, attack-cost
sensitivity to STV valuation, STV-denominated concentration risk, and Sybil-cluster cost curves
against the diversity-aware router.

## 5. Dependencies

Upstream staking manager ([ADR-0005](../adr/0005-native-staking-manager.md)); provider registry
contracts ([../contracts/provider-staking.md](../contracts/provider-staking.md)); routing
diversity policy; tokenomics simulation suite.

## 6. Security assumptions

Both stake types are locked in audited contracts with documented authorization; neither
confers privileges over the other; penalties everywhere require objective evidence plus appeal.

## 7. Limitations

All amounts are candidates pending simulation and ratification. The linear-cost property is
arithmetic on candidate parameters, not a measured attack model; the interaction of stake
costs with STV market valuation is unmodeled until simulation.

## 8. Test requirements

Tier/role floor enforcement (exit ≥ other roles); stake lock/unbond/withdraw lifecycle;
no-commingling tests between validator and provider paths
([../validators/staking.md](../validators/staking.md) §8); diversity-aware selection avoiding
co-controlled providers when ownership data is available; penalty path tests per
[ADR-0006](../adr/0006-provider-staking.md).

## 9. Implementation status

**PROPOSED** — both staking systems are designed with candidate values; no staking manager or
registry contract is deployed, no STV is locked, and no attack-cost simulation has been run
(vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [provider-incentives.md](provider-incentives.md) ·
  [validator-rewards.md](validator-rewards.md) · [governance.md](governance.md)
- [../validators/staking.md](../validators/staking.md) ·
  [../validators/delegation.md](../validators/delegation.md) ·
  [../validators/rewards.md](../validators/rewards.md)
- [../nodes/provider-staking.md](../nodes/provider-staking.md) ·
  [../contracts/provider-staking.md](../contracts/provider-staking.md)
- [ADR-0004](../adr/0004-validator-management.md) ·
  [ADR-0005](../adr/0005-native-staking-manager.md) ·
  [ADR-0006](../adr/0006-provider-staking.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §6, §7 · [../SPEC.md](../SPEC.md) Part X §22

## 11. References

- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Tor specifications — https://spec.torproject.org/
- Loopix — https://arxiv.org/abs/1703.00536
