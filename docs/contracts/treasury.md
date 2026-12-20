# Treasury — Genesis Pool, Fee Share, Controlled Releases

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7, §10 · **Decisions:** [ADR-0003](../adr/0003-native-stv-architecture.md), [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Specify the `Treasury` contract: what it holds (the 15% candidate genesis pool plus the 7%
candidate fee share), how vesting-style releases reach operating wallets, how spending is gated by
multisig and timelock, what transparency events it emits, its emergency-pause policy, and the hard
limits of what governance can ever do with it.

## 2. Scope

The Treasury contract only. Genesis allocation mechanics: [../blockchain/genesis.md](../blockchain/genesis.md);
vesting schedules: [../tokenomics/vesting.md](../tokenomics/vesting.md); the governance machinery:
[governance.md](governance.md); fee-share crediting: [rewards.md](rewards.md).

## 3. Background & research

The genesis design fixes that all 21,000,000 STV exist at genesis in on-chain pools, that no
minting precompile is enabled, and that no allocation exists as a bare EOA balance without a
published release policy ([../blockchain/genesis.md](../blockchain/genesis.md) §4.2). The
candidate treasury pool is **15% = 3,150,000 STV**. SPEC-CANON §7 adds the candidate 7% fee
share. SPEC-CANON §10 fixes the control posture: multisig + timelock, documented authorization for
every administrative operation, immutable-first contracts.

## 4. Design

### 4.1 Holdings

The Treasury holds two inflows, in native STV only (no ERC-20 STV path, SPEC-CANON §2):

- the **genesis treasury pool** — 3,150,000 STV (candidate) — preloaded in the reproducible genesis
  build and recorded in the deployment artifacts;
- the **fee share** — 7% (candidate) of every settled batch, claimable from the RewardsDistributor
  ([rewards.md](rewards.md) §4.4).

Its balance is public and fully reconstructible from events at any block.

### 4.2 Vesting-style releases to operating wallets

The genesis pool drains through a published **release schedule** (candidate, aligned with
[../tokenomics/vesting.md](../tokenomics/vesting.md)): time-based tranches to designated
**operating wallets** (candidate list fixed by governance at launch — engineering, security
response, ecosystem grants, operations). A tranche is *scheduled* (amount, destination, unlock
time) before it is *executable*; scheduling is a multisig action, execution is deterministic once
the unlock time passes. Destinations can be rotated by multisig + timelock for unexecuted tranches
only — executed history is immutable.

### 4.3 Spending gated by multisig + timelock

Every spend is a queued action: propose → timelock delay (candidate duration) → execute, with the
recipient, amount, and execution deadline recorded in the event. The launch administration is a
**candidate 3-of-5 multisig** (candidate threshold and signer set, published at launch) — the
same multisig family as [governance.md](governance.md) §4.3. The timelock gives the community an
observation window before any outflow; cancellation is possible during the delay.

### 4.4 Transparency events

| Event | Payload | Purpose |
|---|---|---|
| `TreasuryDeposit` | source indexed, amountWei | genesis top-up and fee-share receipts |
| `WithdrawalQueued` | withdrawalId indexed, to indexed, amountWei, executableAfter | timelocked withdrawal queued (propose → delay → execute) |
| `WithdrawalCanceled` | withdrawalId indexed | queued withdrawal canceled during the delay |
| `TreasuryWithdrawal` | withdrawalId indexed, to indexed, amountWei | executed outflow |
| `ReleaseScheduled` / `ReleaseExecuted`, `TreasuryPaused` / `TreasuryUnpaused` | tranche id, destination, amount wei, unlock time / scope, expiry | **NOT IMPLEMENTED** — candidate release-schedule and emergency-pause families ([../../contracts/README.md](../../contracts/README.md)); Treasury declares no such events |

Implemented surface: `requestWithdrawal(to, amountWei)` queues a timelocked withdrawal
(`WITHDRAWAL_DELAY`, 2 days candidate) → `cancelWithdrawal(id)` during the delay or permissionless
`executeWithdrawal(id)` once `executableAfter` passes; `claimFeeShare(rewardsDistributor)` pulls the
treasury pool balance booked by [rewards.md](rewards.md). A `SpendQueued` purpose field is not
recorded, and **Treasury has no pause surface** — it inherits `Ownable2Step` and `ReentrancyGuard`
only, and no Governor pause scope names it.

### 4.5 Emergency pause policy

The pause (guardian action, [governance.md](governance.md) §4.5) freezes new release scheduling,
new release executions, and new spend executions for a **bounded** period (candidate max duration,
must be re-asserted to extend). It never touches anything outside treasury outflows: client escrow
refunds, provider reward claims, and settled marks are outside treasury scope and keep working. A
pause is for incident response (a compromised operating wallet, for instance) — it delays
spending, it cannot confiscate or redirect anything.

**NOT IMPLEMENTED:** the implemented Treasury has **no pause surface** (§4.4). Its only spending
control is the owner-gated withdrawal queue plus its delay; a pause of the kind described here — and
its `TreasuryPaused`/`TreasuryUnpaused` events — is a candidate addition that would require a new
contract generation.

### 4.6 What governance can never do

- **Mint STV.** No mint path exists anywhere on the chain: no minting precompile is enabled, and no
  contract can create STV. Governance cannot change this without a coordinated network upgrade of
  the chain itself — outside the contract system's power.
- **Break the supply invariant.** Total STV is 21,000,000 forever; treasury outflows can only
  redistribute what the treasury actually holds.
- **Confiscate client escrow or provider rewards.** Those balances live in their own contracts;
  the treasury has no privilege over them.
- **Rewrite history.** Executed releases and spends are immutable records; already-credited fee
  shares cannot be "un-credited".

Standing conservation invariant: treasury outflows ≤ genesis allocation + fee-share credits, at
every block.

## 5. Dependencies

Genesis allocation and reproducible build ([../blockchain/genesis.md](../blockchain/genesis.md));
RewardsDistributor crediting ([rewards.md](rewards.md)); multisig + timelock
([governance.md](governance.md)); native STV ([../blockchain/native-stv.md](../blockchain/native-stv.md)).

## 6. Security assumptions

The multisig threshold and signer hygiene are the primary controls; the timelock guarantees
observability of every outflow before execution; contract logic is immutable-first with no
administrative transfer of the balance outside queued, timelocked actions.

## 7. Limitations

The release schedule, operating-wallet list, multisig threshold, and pause durations are candidate
parameters; none is ratified. The skeleton implements the deposit, fee-share, and withdrawal-queue
paths only; the release schedule, multisig administration, and pause are not implemented, and nothing
is deployed or audited.

## 8. Test requirements

Release-schedule arithmetic across the full candidate schedule; timelock enforcement (early
execution reverts); pause bounds and scope (refunds/claims unaffected); conservation invariant
under fuzzing; event completeness for every balance change
([../testing/contract-testing.md](../testing/contract-testing.md),
[../testing/invariant-testing.md](../testing/invariant-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — `Treasury` is implemented at skeleton depth in
`contracts/src/treasury/Treasury.sol` with a dedicated 14-test unit suite
(`contracts/test/Treasury.t.sol`: deposit accounting, fee-share pull, withdrawal queue/cancel/execute
ordering incl. early-execution and already-resolved reverts, transfer-failure rollback, and
outflows-never-exceed-deposits conservation) and is deployed in the shared invariant/fuzz fixture; it
is unaudited and undeployed ([SPEC-CANON.md §0](../../SPEC-CANON.md)). **NOT IMPLEMENTED:** the
release-schedule event family, the emergency pause (no pause surface), multisig administration
(single `Ownable2Step` owner), and the `SpendQueued` purpose field. All amounts and schedules remain
candidate parameters.

## 10. Related documents

- [rewards.md](rewards.md) · [governance.md](governance.md) · [security.md](security.md)
- [../blockchain/genesis.md](../blockchain/genesis.md) · [../blockchain/native-stv.md](../blockchain/native-stv.md)
- [../tokenomics/treasury.md](../tokenomics/treasury.md) ·
  [../tokenomics/allocation.md](../tokenomics/allocation.md) ·
  [../tokenomics/vesting.md](../tokenomics/vesting.md) ·
  [../tokenomics/fee-distribution.md](../tokenomics/fee-distribution.md)
- [../adr/0003-native-stv-architecture.md](../adr/0003-native-stv-architecture.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Subnet-EVM (native-coin contract environment) — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- ACP-77 (sovereign-chain context) — https://build.avax.network/docs/acps/77-reinventing-subnets
