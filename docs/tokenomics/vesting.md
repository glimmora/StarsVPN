# Vesting — Team Schedule, Early Community Policy, and Pool Release Design

**Status:** PROPOSED (all schedules are candidate modeling inputs) ·
**Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose

Define the vesting design for the three scheduled buckets — team & contributors (12%,
2,520,000 STV), early community (10%, 2,100,000 STV), and the provider-rewards pool release
schedule (40%, 8,400,000 STV) — plus the on-chain vesting contract requirements and revocation
rules. Every duration and amount below is a **candidate value**: a modeling input pending
simulation and governance ratification, not a commitment.

## 2. Scope

Schedule design only. Bucket sizes are [allocation.md](allocation.md); emission-path mechanics
are [emissions.md](emissions.md); treasury drawdowns are [treasury.md](treasury.md).

## 3. Background & research

Master spec Part III §6 requires unlock schedules to be analyzed (circulating supply, emission
curve, incentive effects) before finalization. Standard practice for early-team tokens is a
cliff followed by linear release, which (a) prevents a launch-period dump, (b) ties insider
liquidity to sustained contribution, and (c) is simple enough to verify on-chain by anyone.
Simplicity matters here: because StarsVPN's total supply is fixed at genesis
([supply.md](supply.md)), vesting is the only tool that shapes *when* supply circulates.

## 4. Design

### 4.1 Team & contributors — cliff + linear (candidate)

- **Cliff (candidate): 12 months from genesis** — no team STV is transferable or claimable
  before it.
- **Linear (candidate): 36 months after the cliff** — continuous (per-block) vesting;
  transferable amounts accrue linearly; claims are permissionless.
- **No acceleration path:** the schedule is fixed in the deployed contract; no multisig, admin
  key, or governance vote can shorten it ([allocation.md](allocation.md) §4.2).
- These numbers are **candidate modeling inputs**. Final values are set at the genesis freeze
  after ratification; any figure quoted elsewhere must match the ratified contract, not this
  document.

### 4.2 Early community — distribution policy (candidate)

- Purpose: reward participation that predates mainnet value — testnet operation, early client
  usage, bug reports, community contribution.
- **Candidate mechanism:** a governance-ratified eligibility snapshot (recorded testnet
  activity and contribution records) plus per-address claim caps, executed by the pool contract
  on a fixed claim schedule.
- **Anti-Sybil posture (open question):** per-address caps alone are weak against
  identity-farming; candidate hardening approaches (activity-anchored weighting, staged claims,
  governance-reviewed recipient lists) must be evaluated and simulated before ratification.
- **Unclaimed expiry (candidate):** after a defined claim window, unclaimed amounts return to
  the ecosystem & community pool — never to any admin wallet.

### 4.3 Provider-rewards pool release schedule (candidate)

The provider pool is an emission pool, not a personal vesting pool: it funds a
bootstrap-period top-up to provider incentives while fee revenue is small
([provider-incentives.md](provider-incentives.md) §4.4).

- **Candidate structure:** a multi-year **declining** release into the provider reward
  distributor (modeling input: on the order of ten years, front-loaded), with governance review
  gates at defined checkpoints (candidate: annual).
- **Interaction rule (open question):** the pool must never pay twice for the same service. The
  candidate principle is that pool releases taper as measured fee revenue grows; the exact
  taper trigger (fee-revenue coverage ratio) is an open question to be resolved by simulation
  ([emissions.md](emissions.md) §4.2).

### 4.4 On-chain vesting contract requirements

1. Deployed at genesis with balances already allocated; schedule constants in code.
2. **Immutable:** no upgrade path, no admin key, no pause that can redirect funds.
3. **No reallocation:** unvested amounts can only stay in the contract or follow the fixed
   return rule; no operation moves them to another address at anyone's discretion.
4. **Permissionless claims** once amounts are vested; contract events make every release
   publicly reconcilable against the published schedule.
5. Total claimable across all streams can never exceed the pool's genesis balance
   ([supply.md](supply.md) §4.2).

### 4.5 Revocation rules (candidate)

- **Departure/termination:** if a contributor relationship ends, the unvested portion of that
  stream stops accruing and remains contract-held, returning to the team pool per the fixed
  return rule. **Already-vested amounts are always claimable — vested tokens are never
  clawed back.**
- Revocation executes through the contract's fixed rules (recorded termination event), never
  through discretionary admin action, and is subject to the same dispute/evidence standards as
  other economic actions ([SPEC-CANON.md](../../SPEC-CANON.md) §7).
- Early-community and provider-pool streams have **no revocation** concept; their only terminal
  rules are expiry (§4.2) and schedule completion.

## 5. Dependencies

Genesis pool accounts ([../blockchain/genesis.md](../blockchain/genesis.md) §4.2); vesting
contracts ([../contracts/overview.md](../contracts/overview.md)); tokenomics simulation
([emissions.md](emissions.md)); governance ratification ([governance.md](governance.md)).

## 6. Security assumptions

Vesting security reduces to contract immutability plus the structural no-mint guarantee
([supply.md](supply.md) §4.1): there is no authority that can create more STV to "top up" any
stream, and no authority that can move unvested STV.

## 7. Limitations

All durations, caps, and windows are candidate values. The anti-Sybil hardening for early
community claims and the provider-pool taper trigger are unresolved open questions; neither may
be presented as decided in any user-facing material.

## 8. Test requirements

Schedule-conformance tests (claimable amount equals schedule at arbitrary block heights);
cliff-enforcement tests (zero claimable before cliff); revocation path tests (unvested stays
pooled, vested claimable); expiry-return tests (early community); no-admin-action tests (every
privilege-looking call reverts); pool-balance conservation across the full schedule
([../testing/invariant-testing.md](../testing/invariant-testing.md)).

## 9. Implementation status

**PROPOSED** — schedules and revocation rules are candidate designs; no vesting contract
exists, no simulation has been run, nothing is ratified or deployed (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [allocation.md](allocation.md) · [emissions.md](emissions.md) ·
  [supply.md](supply.md) · [governance.md](governance.md)
- [../blockchain/genesis.md](../blockchain/genesis.md)
- [../contracts/governance.md](../contracts/governance.md)
- [ADR-0003](../adr/0003-native-stv-architecture.md) ·
  [ADR-0006](../adr/0006-provider-staking.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §7 · [../SPEC.md](../SPEC.md) Part III §6

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- VPN0 paper — https://arxiv.org/abs/1910.00159
- Loopix — https://arxiv.org/abs/1703.00536
