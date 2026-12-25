# RewardsDistributor — Fee-Share Crediting, Claimable Balances, Double-Claim Prevention

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 · **Decisions:** [ADR-0017](../adr/0017-escrow-and-settlement.md), [ADR-0006](../adr/0006-provider-staking.md)

## 1. Purpose

Specify the `RewardsDistributor` — the contract that books and pays every settlement share: the
non-provider fee shares (treasury, validators, security reserve, ecosystem) and the provider share
distributed across entry/middle/exit roles per receipts — with claimable-balance accounting and
double-claim prevention.

## 2. Scope

The distributor only. It implements the `ProviderRewards` responsibility of the contract
inventory ([../architecture/evm.md](../architecture/evm.md) §4.2) plus the non-provider shares.
Crediting and finalization are driven by [settlement.md](settlement.md); validator-side reward
economics are [../validators/rewards.md](../validators/rewards.md); parameters are governed by
[governance.md](governance.md).

## 3. Background & research

ADR-0017 fixes the candidate revenue split: providers 85% (role sub-split entry 20% / middle 25% /
exit 55% of the provider share), treasury 7%, validator rewards 3%, security reserve 3%, ecosystem
2% — none final until economic simulation and governance. SPEC-CANON §7 additionally forbids
guaranteed yields, hidden inflation, and double counting of fee rewards with emission rewards;
the validator emission tranche is an open tokenomics question.

## 4. Design

### 4.1 What the distributor receives

At batch finalization (dispute window closed, [settlement.md](settlement.md) §4.5), the settled
STV moves from escrow to the distributor in two portions:

- **Provider 85% share (candidate):** booked as claimable balances for the entry, middle, and exit
  providers of each settled session, sub-split by role per the receipts (20/25/55 of the provider
  share, candidate).
- **Non-provider shares (candidate 7/3/3/2):** booked as claimable balances for the treasury pool
  ([treasury.md](treasury.md)), the validator rewards pool, the security reserve, and the ecosystem
  pool.

All values are native STV (18 decimals); there is no ERC-20 STV path (SPEC-CANON §2).

### 4.2 Claimable balances accounting

The distributor is **pull-based**: recipients call `claim` and receive STV only for balances
already booked. No push transfers — no unsolicited transfers, no gas griefing of recipients, and
no callback surface. Balance records are an append-only ledger: every credit and claim is
reconstructible from the `RewardsCredited`, `PoolSharesCredited`, and `RewardsClaimed` events (the
candidate names `SharesCredited` and `Claimed` are not used); the contract balance must always cover
the sum of unclaimed balances (invariant, [security.md](security.md)).

### 4.3 No double-claim (per-session settlement marks)

Three locks prevent paying twice:

1. **Authorized crediting:** only the Settlement contract may credit balances; no other caller can
   create claimable STV.
2. **Per-session marks:** crediting is keyed by (session, role); the (session, provider) settle-once
   marks of [settlement.md](settlement.md) §4.3 mean every credit corresponds to exactly one
   settled claim — a re-credited session reverts.
3. **Claim accounting:** `claim` is non-reentrant, checks-effects-interactions, and zeroes the
   caller's entire balance atomically before the transfer; a repeat claim with nothing booked reverts
   `Rewards__NothingToClaim` rather than paying a zero amount.

### 4.4 Non-provider destinations

- **Treasury 7%:** claimable by the Treasury contract ([treasury.md](treasury.md)).
- **Validator rewards 3%:** booked to the validator rewards pool; the onward distribution to
  validators is the transfer-only `ValidatorRewardsDistributor` reading validator/staking state
  and paying from the genesis-allocated rewards pool — the upstream native staking manager's
  reward interface is blocked (it mints on every withdrawal;
  [ADR-0005](../adr/0005-native-staking-manager.md) §Conflict resolution, 2026-12-25). The
  separate governance-defined emission tranche remains an open tokenomics question (SPEC-CANON §7);
  fee rewards and emissions are tracked as distinct ledger lines so no double counting can occur.
- **Security reserve 3% and ecosystem 2%:** booked to governance-designated pool contracts with
  documented spending policies.

### 4.5 Governance-controlled parameters via timelock

In the skeleton, split values are candidate compile-time constants in `StarsConfig`
(`FEE_SPLIT_VERSION`); every batch records the `splitVersion` it settled under, and already-booked
balances are never recomputed when parameters change (ADR-0017 migration rule). Migrating live
split reads to the timelocked StarsGovernor parameter registry ([governance.md](governance.md)) is
a governance milestone.

### 4.6 Events catalog

| Event | Payload | Purpose |
|---|---|---|
| `RewardsCredited` | `batchId` indexed, `sessionId` indexed, provider indexed, roleBit, amountWei | provider credit per session and role (implemented name; the candidate `SharesCredited` is not used) |
| `PoolSharesCredited` | `batchId` indexed, pool indexed, category, amountWei | non-provider credit per batch — no parameter version is recorded; category: 0 treasury, 1 validator rewards, 2 security reserve, 3 ecosystem |
| `RewardsClaimed` | account indexed, amountWei | payout of the caller's entire booked balance; a repeat claim with nothing booked reverts `Rewards__NothingToClaim` (implemented name; the candidate `Claimed` is not used) |
| `SettlementWired` / `PoolWired` | settlement / category indexed, pool | one-time owner wiring of Settlement and of each pool address (`setSettlement` / `setPoolAddress`; lifecycle events absent from the candidate catalog) |
| `ValidatorPoolForwarded` | amountWei, destination | **NOT IMPLEMENTED** — candidate onward distribution (`ValidatorRewardsDistributor`, transfer-only, ADR-0005 conflict resolution); the validator-rewards share is booked as a claimable pool balance instead |

## 5. Dependencies

Settlement crediting ([settlement.md](settlement.md)); escrow as the fund source during the
window; parameter registry ([governance.md](governance.md)); validator/staking state readable by
the transfer-only `ValidatorRewardsDistributor` for the validator onward path
([native-staking.md](native-staking.md)).

## 6. Security assumptions

The crediting path is single-caller (Settlement) and non-reentrant; balances and contract STV are
conserved under any call sequence (invariant-tested); parameter changes cannot reach the ledger
retroactively.

## 7. Limitations

Validator onward-distribution mechanics are a candidate pending the `ValidatorRewardsDistributor`
design and tokenomics simulation (the upstream staking manager's reward path is blocked — it
mints — per ADR-0005 conflict resolution). Two-hop circuits (permitted by policy, SPEC-CANON §6) leave a
middle-role share unattributed; the candidate rule for redistributing or refunding it is an open
question to be fixed by governance before mainnet. No guaranteed yields are implied by any
balance.

## 8. Test requirements

Double-claim attempts across all paths (re-credit, replay, reentrancy); credit/claim conservation
invariant under fuzzing; split arithmetic against the candidate table including rounding residue;
timelocked parameter change with historical batches unaffected; pool-category claim isolation
([../testing/contract-testing.md](../testing/contract-testing.md),
[../testing/invariant-testing.md](../testing/invariant-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — `RewardsDistributor` is implemented at skeleton depth in
`contracts/src/rewards/RewardsDistributor.sol` with a 19-test unit suite
(`contracts/test/RewardsDistributor.t.sol`) plus the shared invariant (8, including
`invariant_rewardClaimAccounting`: credited − claimed = claimable, balance ≥ Σ claimable) and fuzz (14)
campaigns; it is unaudited and undeployed ([SPEC-CANON.md §0](../../SPEC-CANON.md)). **NOT
IMPLEMENTED:** the `ValidatorPoolForwarded` onward path (§4.6) and Governor-sourced split parameters
(`StarsConfig` constants, §4.5). All percentages remain candidate parameters.

## 10. Related documents

- [settlement.md](settlement.md) · [accounting.md](accounting.md) · [disputes.md](disputes.md) ·
  [treasury.md](treasury.md) · [governance.md](governance.md) · [security.md](security.md) ·
  [native-staking.md](native-staking.md)
- [../validators/rewards.md](../validators/rewards.md) ·
  [../tokenomics/fee-distribution.md](../tokenomics/fee-distribution.md) ·
  [../tokenomics/validator-rewards.md](../tokenomics/validator-rewards.md) ·
  [../tokenomics/provider-incentives.md](../tokenomics/provider-incentives.md)
- [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md) ·
  [../adr/0005-native-staking-manager.md](../adr/0005-native-staking-manager.md)

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ICM contracts (staking-manager context) — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Staking & validator management blog — https://build.avax.network/blog/staking-and-validator-management
- VPN0 paper (payment-privacy context) — https://arxiv.org/abs/1910.00159
