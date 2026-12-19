# Validator Rewards — Fee Share, Emission Tranche, and Accounting

**Status:** PROPOSED (emission tranche: `RESEARCH REQUIRED`) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose

Define where validator rewards come from, how they accrue (uptime-based), how they are accounted
and distributed, and the hard honesty rules: no guaranteed yields, no hidden inflation, no
double-counting with provider rewards.

## 2. Scope

Validator rewards only. Provider rewards (the 85% provider share of service fees, role sub-splits,
tier mechanics) are [../tokenomics/provider-incentives.md](../tokenomics/provider-incentives.md) and
[ADR-0006](../adr/0006-provider-staking.md). Staking mechanics are [staking.md](staking.md);
uptime measurement is [uptime.md](uptime.md).

## 3. Background & research

[SPEC-CANON.md](../../SPEC-CANON.md) §7 fixes the candidate revenue split — providers 85%, treasury
7%, **validator rewards 3%**, security reserve 3%, ecosystem 2% — and states the rule under design
here: *validator rewards are 3% of service fees plus a governance-defined emission tranche, an open
tokenomics question that must be resolved by simulation before mainnet; no guaranteed yields, no
hidden inflation, no double-counting of emission and fee rewards.*
[ADR-0005](../adr/0005-native-staking-manager.md) adds the integration constraint: reward math that
lives inside the staking manager is exactly upstream math; StarsVPN-side reward flows must live in a
separate, explicitly authorized distributor reading upstream stake state — never home-rolled
accrual grafted onto manager state.

## 4. Design

### 4.1 The two sources

| Source | What it is | Status |
|---|---|---|
| Service-fee share | 3% of settled VPN service-fee revenue, routed from batch settlement into the validator rewards pool | candidate split, PROPOSED |
| Emission tranche | a governance-defined scheduled release of genesis STV to validators | **open question — `RESEARCH REQUIRED`** |

The tranche is a release from the **existing** 21,000,000 STV genesis pools (no minting precompile
exists, so no new STV can be created for rewards —
[../blockchain/genesis.md](../blockchain/genesis.md)). The candidate genesis allocation names no
dedicated validator pool, so identifying the tranche's source pool, size, and schedule is part of
the open question — every answer is a candidate until simulation plus governance close it
([../tokenomics/emissions.md](../tokenomics/emissions.md)).

### 4.2 Uptime-based accrual

Rewards accrue per validator in proportion to (upstream-recorded) stake weight **and measured
validation uptime** ([uptime.md](uptime.md)) — low uptime reduces accrual, exactly and only through
this discretionary reward path. The accrual formula must be pinned after upstream verification so
that it never contradicts manager state; the accrual cadence (per epoch, per claim, or hybrid) is a
candidate choice for the distributor design.

### 4.3 Accounting and distribution mechanics

- Service fees reach the validator rewards pool only through the verified, idempotent batch
  settlement flow ([../architecture/settlement-plane.md](../architecture/settlement-plane.md)) —
  validators never touch escrow or client payments directly.
- A separate authorized rewards distributor (candidate design per
  [ADR-0005](../adr/0005-native-staking-manager.md)) reads upstream stake/uptime state and the pool
  balance, computes per-validator shares, and pays out on claim or epoch — idempotently.
- Emission-tranche releases follow their governance-defined vesting schedule from the source pool;
  they enter the same distributor so a validator has exactly one rewards ledger.
- All parameter changes (split values, tranche, cadence) run through multisig + timelock with
  progressive decentralization ([../contracts/governance.md](../contracts/governance.md)).

### 4.4 No double-counting with provider rewards

Validator rewards and provider rewards are separate ledgers, pools, and contracts:

- the 3% validator share and the 85% provider share of the same settled fee are distinct,
  non-overlapping slices of the candidate split — their sum plus treasury/security/ecosystem shares
  must always equal 100% of distributed fees (test invariant);
- emission-tranche STV enters only the validator path, never provider reward accounting;
- a **combined operator** (validator and provider) legitimately earns both roles' rewards, but from
  separate flows with no cross-subsidy — consistent with the no-cross-privileges rule
  ([overview.md](overview.md) §4.2).

### 4.5 Honesty rules

No yield is guaranteed: fee share varies with actual revenue; the tranche does not exist until
governance defines it. Marketing or documentation must never present validator rewards as a fixed
APR, and any simulation output is an estimate labeled as such.

## 5. Dependencies

Batch settlement contracts (fee routing), upstream staking-manager state (weight, uptime), the
rewards distributor design, genesis pool configuration, tokenomics simulation, governance process.

## 6. Security assumptions

- The distributor is authorization-gated, timelocked for parameter changes, and cannot mint (no
  minting precompile exists at all).
- Pool balance and per-validator accrual are public settlement-plane data, independently checkable.

## 7. Limitations

- The emission tranche is unresolved; any number quoted anywhere before the simulation + governance
  decision is a candidate, not a commitment.
- Exact upstream uptime semantics are unverified, so the accrual formula cannot be finalized yet
  ([ADR-0005](../adr/0005-native-staking-manager.md)).

## 8. Test requirements

Split-sum invariant (shares sum to 100%); no-double-counting invariants (validator pool + provider
pool + others = settled fees; emission enters only the validator ledger); idempotent distribution;
uptime-weighted accrual equality; reverts on unauthorized parameter changes
([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** overall; the governance-defined emission tranche is explicitly `RESEARCH REQUIRED`
(vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — it is an open tokenomics question that
must be resolved by simulation before mainnet. No rewards contract is deployed, no fee has been
distributed, and no tranche has been defined.

## 10. Related documents

- [overview.md](overview.md) · [staking.md](staking.md) · [uptime.md](uptime.md) ·
  [delegation.md](delegation.md)
- [../tokenomics/validator-rewards.md](../tokenomics/validator-rewards.md) ·
  [../tokenomics/emissions.md](../tokenomics/emissions.md) ·
  [../contracts/rewards.md](../contracts/rewards.md)
- [ADR-0005](../adr/0005-native-staking-manager.md) ·
  [ADR-0006](../adr/0006-provider-staking.md)

## 11. References

- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
