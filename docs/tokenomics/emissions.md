# Emissions — Scheduled Pool Releases as the Only Emission Path

**Status:** PROPOSED (emission-curve selection: RESEARCH REQUIRED) ·
**Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose

Define what an emission is in StarsVPN, why scheduled pool releases are the **only** emission
path, which curve options are on the table and why none is selected yet, the absolute
no-inflation-beyond-21M rule, and the accounting of emitted versus remaining supply.

## 2. Scope

Emission mechanics and accounting. Bucket composition is [allocation.md](allocation.md);
schedule specifics are [vesting.md](vesting.md); the validator tranche question is
[validator-rewards.md](validator-rewards.md).

## 3. Background & research

Because all 21,000,000 STV exist at genesis and no minting precompile is enabled
([supply.md](supply.md) §4.1), StarsVPN cannot create tokens after genesis — it can only
*distribute* them. "Emission" therefore means a governed, scheduled transfer from a genesis pool
into circulation, and the emission design reduces to a schedule design. Master spec Part III §6
requires emission schedules and inflation to be analyzed by simulation before finalization; no
such simulation has been run, so this document presents options and open questions, not
outcomes.

## 4. Design

### 4.1 Scheduled releases are the only emission path

- Every STV that ever circulates comes from a pool release under a published schedule
  ([vesting.md](vesting.md)).
- Release transactions are ordinary transfers from pool contracts; they are bounded by the
  pool's genesis balance and are publicly reconcilable against the published schedule
  ([supply.md](supply.md) §4.4).
- There is no other path: no mint precompile, no reward-printing contract, no subsidy function
  in consensus. A contract that pays rewards can only pay from what it holds.

### 4.2 Emission curve design options (open questions)

| Option | Mechanism | Strengths | Weaknesses | Status |
|---|---|---|---|---|
| Declining schedule | fixed, front-loaded taper over a defined horizon | fully predictable; verifiable; mirrors bootstrap needs | unresponsive to actual network demand | candidate default ([vesting.md](vesting.md) §4.3) |
| Needs-based release | releases gated on demand metrics (e.g., fee-revenue coverage of provider incentives) | responsive; avoids overpaying in mature phases | metric is gameable; harder to verify; adds governance surface | RESEARCH REQUIRED |
| Hybrid | declining floor plus governance review gates at checkpoints | bounded predictability with scheduled recalibration | checkpoint abuse must be constrained | candidate structure |

Selection criteria (all open questions): bootstrapping adequacy, resistance to fake-demand
gaming ([provider-incentives.md](provider-incentives.md) §4.3), schedule verifiability, and
interaction with the fee-share revenue split. The curve must be selected by simulation plus
governance **before mainnet**; today no curve is selected beyond the candidate declining
structure for the provider pool.

### 4.3 No inflation beyond 21M — ever

Traditional inflation (growth of the monetary base) is structurally impossible: the base is
created once at genesis and no path can extend it ([supply.md](supply.md) §4.5). What can change
is only the **circulating ratio** (released versus pool-held). Nothing in the emission design can
ever produce a 21,000,001st STV, and any future proposal that appears to do so is a consensus-rule
change, not a tokenomics parameter change.

### 4.4 Accounting of emitted versus remaining supply

- Identity at all times: `emitted(t) + remaining_pools(t) + approved_burns(t) = 21,000,000 STV`
  ([supply.md](supply.md) §4.4).
- `emitted(t)` is defined as cumulative pool releases — recomputable by any read-only node.
- The **circulating-supply metric** (emitted minus locked stakes, escrow, and undrawn
  claims) is a candidate metric-definition question to be fixed before public dashboards;
  emitted and circulating must never be conflated in reporting.
- Reporting requirement (candidate cadence): emitted, remaining per pool, and burns published
  as public time series, reconciled against schedule.

### 4.5 The validator emission tranche

Validator rewards may include a governance-defined tranche of genesis STV
([validator-rewards.md](validator-rewards.md)). The candidate allocation names **no dedicated
validator pool**, so the tranche's source pool, size, and schedule are all open questions — any
tranche draws down an existing pool and must be visible in that pool's schedule accounting. The
tranche must never be double-counted with the 3% fee share (`SPEC-CANON.md` §7).

### 4.6 Double-counting guard

No address may receive both a pool emission and a fee-share payment for the same underlying
service in a way that sums above the intended incentive. The provider pool's taper rule and the
validator tranche's design must both be simulated against this guard before ratification; the
guard itself (sum of emission-funded and fee-funded incentives per unit of service, bounded per
the ratified design) is a required invariant test.

## 5. Dependencies

Pool contracts and schedules ([vesting.md](vesting.md)); reward distributors
([../contracts/rewards.md](../contracts/rewards.md)); governance parameter control
([governance.md](governance.md)); the tokenomics simulation suite (future work).

## 6. Security assumptions

Schedules are enforced by immutable-first contracts; deviations are public anomalies. The
no-mint structure means emission misdesign can waste or starve incentives — an economic risk —
but can never inflate the base.

## 7. Limitations

No curve is selected; no simulation has been run; the needs-based option carries a
metric-manipulation risk that is currently unquantified. The validator tranche source pool is
unidentified in the candidate allocation.

## 8. Test requirements

Pool-balance conservation across full schedule replay; emitted + remaining + burns = 21,000,000
at every step; release-conformance (actual versus published schedule); taper-trigger tests once
the interaction rule is ratified; double-counting-guard invariant tests
([../testing/invariant-testing.md](../testing/invariant-testing.md)).

## 9. Implementation status

**PROPOSED**, with emission-curve selection and the validator tranche explicitly
`RESEARCH REQUIRED` (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — the emission
architecture is decided; no schedule is ratified, no distributor exists, no simulation has run.

## 10. Related documents

- [overview.md](overview.md) · [supply.md](supply.md) · [allocation.md](allocation.md) ·
  [vesting.md](vesting.md) · [validator-rewards.md](validator-rewards.md) ·
  [provider-incentives.md](provider-incentives.md) · [governance.md](governance.md)
- [../blockchain/genesis.md](../blockchain/genesis.md) ·
  [../blockchain/native-stv.md](../blockchain/native-stv.md)
- [../contracts/rewards.md](../contracts/rewards.md)
- [ADR-0003](../adr/0003-native-stv-architecture.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §7 · [../SPEC.md](../SPEC.md) Part III §6

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- VPN0 paper — https://arxiv.org/abs/1910.00159
- Loopix — https://arxiv.org/abs/1703.00536
