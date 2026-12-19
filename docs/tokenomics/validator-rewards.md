# Validator Rewards — Fee Share, Open Emission Tranche, Sustainability Framework

**Status:** PROPOSED (emission tranche: RESEARCH REQUIRED) ·
**Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose

Specify the validator reward design: the two sources (3% of service fees plus a
governance-defined emission tranche that is an explicit open question), uptime-based accrual,
the no-double-counting rules, and the sustainability analysis framework that must be executed
before mainnet. No guaranteed yields — anywhere.

## 2. Scope

Validator reward economics. The validator-side sibling of this document is
[../validators/rewards.md](../validators/rewards.md) (accrual mechanics and distributor
design); staking mechanics are [../validators/staking.md](../validators/staking.md); uptime
semantics are [../validators/uptime.md](../validators/uptime.md). Provider rewards are
[provider-incentives.md](provider-incentives.md) — a separate ledger.

## 3. Background & research

`SPEC-CANON.md` §7 fixes the candidate rule: *validator rewards are 3% of service fees plus a
governance-defined emission tranche — an open tokenomics question that must be resolved by
simulation before mainnet — with no guaranteed yields, no hidden inflation, and no
double-counting of emission and fee rewards.* [ADR-0005](../adr/0005-native-staking-manager.md)
adds the integration constraint: reward math inside the staking manager is upstream math;
StarsVPN-side reward flows live in a separate, explicitly authorized distributor reading
upstream stake state. The candidate genesis allocation contains **no dedicated validator
pool**, which is why the tranche is an open question rather than a schedule.

## 4. Design

### 4.1 The two sources

| Source | Definition | Status |
|---|---|---|
| Service-fee share | 3% of settled VPN service-fee revenue, routed from batch settlement into the validator rewards pool | candidate split, PROPOSED |
| Emission tranche | a governance-defined scheduled release of existing genesis STV to validators | **open question — RESEARCH REQUIRED** |

The tranche, if defined, is a release from an **existing** pool of the 21,000,000 STV
allocation — no minting precompile exists ([supply.md](supply.md) §4.1). Because the candidate
allocation names no validator pool, the tranche's **source pool, size, and schedule** are all
open questions; every candidate answer must be simulated and ratified before mainnet
([emissions.md](emissions.md) §4.5). Note: this 3% share is of **VPN service fees**, not of gas
fees — gas-revenue direction is a separate open governance question
([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md) §4.3).

### 4.2 Uptime-based accrual

- Per-validator accrual is proportional to **stake weight × measured validation uptime**,
  using upstream-recorded state verbatim ([../validators/uptime.md](../validators/uptime.md)
  §4.1; [ADR-0005](../adr/0005-native-staking-manager.md) open questions).
- Low uptime reduces **discretionary rewards only** — it is never a stake penalty; slashing on
  raw uptime alone is forbidden everywhere in StarsVPN (`SPEC-CANON.md` §7).
- Thresholds and the accrual cadence (per epoch, per claim, or hybrid) are candidate
  parameters, fixed only after upstream semantics are verified at the pinned release.

### 4.3 No double counting with provider rewards

- The 3% validator share and the 85% provider share are distinct, non-overlapping slices of the
  candidate split; together with treasury, security, and ecosystem shares they must always sum
  to exactly 100% of distributed fees (test invariant).
- Emission-tranche STV enters only the validator ledger, never provider reward accounting
  ([emissions.md](emissions.md) §4.5).
- A combined operator (validator and provider) legitimately earns both roles' rewards — from
  separate flows, with no cross-subsidy, per the no-cross-privileges rule
  ([../validators/overview.md](../validators/overview.md)).

### 4.4 Sustainability analysis framework (methodology — results are future work)

The required pre-mainnet simulation computes, per period t:

1. `pool_income(t) = 0.03 × R(t) + tranche(t)`, where `R(t)` is settled service-fee revenue and
   `tranche(t)` is the candidate tranche schedule under test.
2. Per-validator accrual `= pool_income(t) × stake_weight_i × uptime_i / Σ_j(stake_weight_j × uptime_j)`
   (candidate formula; final form pinned to upstream semantics).
3. Metrics: reward per staked STV; coverage of P-Chain AVAX operating costs
   ([../validators/avax-fees.md](../validators/avax-fees.md)); break-even fee revenue versus
   validator count; tranche pool longevity.
4. Scenarios: zero-demand stagnation; demand ramp; validator-set growth; STV-value volatility
   (reported as sensitivity ranges, never predictions).
5. Required output: whether the 3% share alone sustains validation, and what tranche — if any —
   is justified, with its source pool. **No such simulation has been run; no outcome is claimed
   here.** Until it is, every validator-reward figure anywhere is a candidate.

### 4.5 Honesty rules

Fee share varies with actual revenue; the tranche does not exist until governance defines it.
Documentation and any user-facing material must never present validator rewards as a fixed APR,
and simulation outputs must be labeled as estimates.

## 5. Dependencies

Batch settlement fee routing ([ADR-0017](../adr/0017-escrow-and-settlement.md)); upstream
staking-manager state (weights, uptime); the rewards distributor design
([../contracts/rewards.md](../contracts/rewards.md)); genesis pool configuration; the
tokenomics simulation suite; governance ([governance.md](governance.md)).

## 6. Security assumptions

The distributor is authorization-gated, timelocked for parameter changes, and cannot mint
(no mint path exists). Pool balances and per-validator accrual are public settlement-plane
data, independently checkable.

## 7. Limitations

The tranche is unresolved; any number quoted before the simulation plus governance decision is a
candidate, not a commitment. Upstream uptime semantics are unverified at the pinned release, so
the accrual formula cannot be finalized ([ADR-0005](../adr/0005-native-staking-manager.md)).

## 8. Test requirements

Split-sum invariant (100%); no-double-counting invariants (validator pool + provider pool +
others = settled fees; emission enters only the validator ledger); idempotent distribution;
uptime-weighted accrual equality; reverts on unauthorized parameter changes
([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED**, with the governance-defined emission tranche explicitly `RESEARCH REQUIRED`
(vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — no rewards contract is deployed, no
fee has been distributed, no tranche has been defined, and no sustainability simulation has run.

## 10. Related documents

- [overview.md](overview.md) · [emissions.md](emissions.md) ·
  [staking-economics.md](staking-economics.md) · [fee-distribution.md](fee-distribution.md) ·
  [treasury.md](treasury.md) · [governance.md](governance.md)
- [../validators/rewards.md](../validators/rewards.md) ·
  [../validators/staking.md](../validators/staking.md) ·
  [../validators/uptime.md](../validators/uptime.md) ·
  [../validators/avax-fees.md](../validators/avax-fees.md)
- [../contracts/rewards.md](../contracts/rewards.md)
- [ADR-0005](../adr/0005-native-staking-manager.md) ·
  [ADR-0017](../adr/0017-escrow-and-settlement.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §7 · [../SPEC.md](../SPEC.md) Part XI §27

## 11. References

- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
