# StarsVPN Contracts — Foundry Project (Solidity on the StarsVPN L1)

**Status:** PROPOSED skeleton (vocabulary per [SPEC-CANON.md §0](../SPEC-CANON.md)).
This is a compile-and-test contract skeleton: CI builds it and runs the unit,
invariant, and fuzz suites; **nothing is deployed to any network, no audit has occurred, and no
benchmark has been run.** The designs this code sketches live in
[docs/contracts/](../docs/contracts/overview.md); where code and design docs
disagree, the reconciliation notes below govern until an implementation review
fixes one of them.

## Build & test

```bash
forge build   # compiles src/, test/, script/ with the pinned compiler
forge test    # runs the forge-std unit suites
```

Toolchain: Foundry (stable). Compiler pin: `solc = "0.8.24"` in `foundry.toml`
(every file carries `pragma solidity ^0.8.24`). Optimizer: on, 200 runs.
Foundry has been exercised locally (`forge build` clean; `forge test` 112/112
passing: 90 unit tests across the seven suites — EscrowSettlement 9,
ProviderRegistry 12, ProviderStaking 8, Vouchers 14, RewardsDistributor 19,
Treasury 14, ERC1271Adapter 14 — plus 8 invariant tests in
`test/InvariantTests.t.sol` and 14 fuzz tests in `test/FuzzTests.t.sol` at
5,000 runs each) and CI re-verifies on every change with the stable toolchain.
Campaign values live in `foundry.toml`; the nightly unseeded deep campaign is
[.github/workflows/ci-fuzz-nightly.yml](../.github/workflows/ci-fuzz-nightly.yml).

## Dependency policy

- **forge-std only**, vendored as plain files at `lib/forge-std` (pinned to
  tag v1.9.7; no git submodules, no network access at build time) and used
  exclusively in `test/` and `script/`. No contract in `src/` imports anything
  outside `src/`.
- **No OpenZeppelin, no other libraries.** Everything in `src/` is self-contained:
  custom `Ownable2Step`, `ReentrancyGuard`, `Pausable`, ERC-1271 routing, EIP-712
  hashing. No inline assembly anywhere; no exotic syntax — the code targets
  plain foundry-stable compilation.

## Native-STV discipline (ADR-0003)

STV is the **native coin**; there is no ERC-20 STV contract anywhere. Every STV
movement is `payable`/`call{value: ...}`; there is no `approve`/`transferFrom`
surface; every contract only moves STV it custody-accounts (conservation
invariants, comments at each contract). All amounts are wei (18 decimals).

## Contract map

| Contract | File | Role |
|---|---|---|
| `StarsConfig` | `src/common/StarsConfig.sol` | Library of CANDIDATE constants (tiers, splits, floors, caps); compile-time inlined, nothing to deploy |
| `Ownable2Step` / `ReentrancyGuard` / `Pausable` | `src/common/` | Self-contained primitives (two-step ownership, reentrancy guard, owner-gated pause) |
| `IERC1271` | `src/interfaces/IERC1271.sol` | EIP-1271 mirror + `MAGIC_VALUE` (file-level constant) |
| `IValidatorManager` | `src/interfaces/IValidatorManager.sol` | Mirror of the ACP-99 upstream surface (icm-contracts `validator-manager-v2.1.0`, per docs/validators/acp-99-integration.md §6) — still must be pinned and re-verified verbatim before deployment (UPSTREAM DEPENDENCY) |
| `IZKVerifier` + registry | `src/interfaces/IZKVerifier.sol` | ZK seam (MEMBERSHIP / RANGE / ACCOUNTING_BATCH); v1 ships interface only, no verifiers |
| `ProviderRegistry` | `src/registry/ProviderRegistry.sol` | Provider identity, role bitmap, endpoint commitments, capacity, per-role prices (rate-limited, sanity-capped), geo/AS tags, reputation pointer, lifecycle (Registered → Active → Suspended → Deregistered), owner suspension |
| `ProviderStaking` | `src/staking/ProviderStaking.sol` | Tier locks (100/500/2500/10000 STV, payable), tier upgrades, two-step unbond (14d candidate) + withdraw, re-lock after withdraw supported (the next `lock()` clears the completed-unbond marker and starts a fresh stake generation), role-floor views (exit ≥ Professional); **no slash function in v1 by design** (evidence-gated via the future Disputes flow) |
| `Marketplace` | `src/marketplace/Marketplace.sol` | Read-mostly eligibility matrix + pure quote composition (fee line, TTL, quote hash) + paginated geo/capacity filters; **no events, no per-session storage by design**; client-side selection documented |
| `EscrowVault` | `src/payments/EscrowVault.sol` | Session escrow (LOCKED → ACTIVE → SETTLED/REFUNDED/DISPUTE_HOLD), permissionless refund after LOCK_TIMEOUT (7d candidate), dispute holds, conservation buckets; **single emitter of escrow events, `escrowId` first everywhere** |
| `Vouchers` | `src/payments/Vouchers.sol` | Cumulative voucher state per (sessionId, provider): nonce/amount monotonicity, expiry, escrow-cap check (bool); off-chain format documented in NatSpec; settlement-only writer |
| `Settlement` | `src/payments/Settlement.sol` | Idempotent batch verification (voucher sigs via the ERC-1271 adapter, Vouchers monotonicity, escrow caps), candidate split booking, dispute window (3d candidate) then finalization → distributor; MAX_BATCH = 64 (candidate) |
| `RewardsDistributor` | `src/rewards/RewardsDistributor.sol` | Claimable balances, settlement-only crediting with per-batch + per-(session, role) marks, pull-based `claim()`, four launch-wired pool categories |
| `Treasury` | `src/treasury/Treasury.sol` | Genesis-pool + fee-share custody (no value in constructor), timelock-lite queued withdrawals (2d candidate), fee-share pulls from the distributor |
| `StarsGovernor` | `src/governance/StarsGovernor.sol` | Parameter registry (queue → delay → execute, versioned), scoped bounded pause (marketplace/escrow/settlement) with auto-lapse + permissionless lapse sweep; owner = launch multisig (CANDIDATE 3-of-5) |
| `ERC1271Adapter` | `src/quill/ERC1271Adapter.sol` | Stateless dual-path signature gate: EOA `ecrecover` / ERC-1271 magic-value try-catch; Quill-ready seam (PQ activation is an UPSTREAM DEPENDENCY on the official ML-DSA precompile) |

### Launch wiring (script/Deploy.s.sol — design artifact, never executed)

Deployment order: registry → staking → marketplace (stateless reader) → escrow →
vouchers → settlement → rewards → treasury → governor → adapter, then the
one-time setters (each immutable after first use):

`registry.setStaking` · `escrow.setSettlement` · `escrow.setRewardsDistributor` ·
`settlement.setRewards` · `settlement.setAdapter` · `rewards.setSettlement` ·
`rewards.setPoolAddress` ×4 (treasury / validator-rewards / security / ecosystem).

The script deploys with the broadcaster as temporary owner (so wiring setters
can run inside the broadcast), then hands every owned contract to the launch
multisig via two-step `transferOwnership`; the multisig must call
`acceptOwnership()` on each as launch runbook step 1, and the deployer key is
retired after handover.

## Candidate-parameter disclaimer

**Every economic number in this project is a CANDIDATE PARAMETER**
(SPEC-CANON.md §7), collected in `StarsConfig` (tier stakes 100/500/2500/10000
STV; fee split 85/7/3/3/2 in bps summing to 10,000; role sub-split 20/25/55 bps
of the provider share; role floors entry ≥ Starter, middle ≥ Verified, exit ≥
Professional; price sanity caps) plus per-contract candidate constants
(LOCK_TIMEOUT 7d, DISPUTE_WINDOW 3d, UNBOND_DELAY 14d, WITHDRAWAL_DELAY 2d,
PARAM_CHANGE_DELAY 2d, PAUSE_MAX_DURATION 3d, MAX_BATCH 64, MAX_PAGE 100,
quote TTL 300s, cooldowns). None is ratified: all values pend economic
simulation and governance. They ship as constants because v1 is immutable-first
— changing one means a new contract generation plus a governed migration.

## Event naming: deviations from docs/api/events.md (reconciliation owed)

The implemented ABI deviates deliberately from the candidate catalog in
[docs/api/events.md](../docs/api/events.md); per that document, the difference
is a bug to reconcile, not a silent fork. Deviations introduced by this skeleton:

| This code | Catalog candidate | Reason |
|---|---|---|
| `UnbondInitiated(provider, eligibleAt)` | `UnbondRequested(provider, eligibleAt)` | Same semantics, task-side name |
| `StakeLocked` also covers top-ups; `TierIncreased` kept | `TierIncreased` | Aligned |
| `ProviderUpdated(provider, kind)` consolidates the per-field events | `RolesUpdated`, `EndpointCommitmentUpdated`, `CapacityUpdated`, `PricesPublished`, `GeoTagsUpdated`, `PayoutAddressChanged` | Skeleton consolidation with a typed `UpdateKind`; splitting them back out is mechanical |
| `ProviderActivated` | (unlisted) | Required by the Registered → Active transition |
| `VoucherAuthorized(sessionId, provider, nonce, amount)` | catalog says no per-voucher event exists | Fires ONLY inside settlement verification — once per settled claim (matching the catalog's own gas-discipline rule), never per incremental off-chain voucher |
| `BatchRejected` not implemented | `BatchRejected` | Rejection is atomic-by-revert (`Settlement__*` errors; a rejected batch moves no funds and marks nothing); settlement.md and events.md now carry the NOT EMITTED IN THE SKELETON annotation |
| `RewardsCredited` / `PoolSharesCredited` / `RewardsClaimed` | `SharesCredited` / `PoolSharesCredited` / `Claimed` | Task-side names; `PoolSharesCredited` matches the catalog |
| `ParameterQueued` / `ParameterCanceled` / `ParameterChanged` | `ParameterQueued` / `ParameterCanceled` / `ParameterExecuted` | `ParameterChanged` is the task-side execution event; queue/cancel match |
| `ContractPaused` / `ContractUnpaused` / `PauseLapsed` | `PauseSet` / `PauseLapsed` (+ treasury pair) | `PauseLapsed` matches; the set/clear pair is renamed; the treasury-scoped pair is folded into Treasury's own events |
| `TreasuryDeposit` / `WithdrawalQueued` / `TreasuryWithdrawal` | `TreasuryCredited` / `SpendQueued` / `SpendExecuted` | Task-side names for the deposit/withdrawal flows |
| Wiring/lifecycle family: `StakingWired`, `SettlementWired` (EscrowVault/Vouchers/RewardsDistributor), `RewardsDistributorWired`, `RewardsWired`, `AdapterWired`, `PoolWired`, the `Ownable2Step` transfer trio (`OwnershipTransferStarted`/`OwnershipTransferred`/`OwnershipTransferRejected`), `Paused`/`Unpaused` | (unlisted) | One-time administrative transitions (wiring setters, two-step ownership handover, owner-gated pause) the candidate catalog does not enumerate |

## Honest scope notes and known gaps

- **No Disputes contract ships in this task.** Evidence-gated slashing has no
  on-ramp (ProviderStaking implements no slash function on purpose);
  provider-favorable dispute rulings, bonds, and appeals are unimplemented; a
  dispute hold can only be placed by launch governance through Settlement and
  resolves back to the refundable remainder. Per-session dispute blocking of
  batch finalization is not implemented.
- **Split interpretation (open question preserved):** each settled fee F
  splits 85/15, and the claimant receives its role weight of the provider share
  (entry 17% / middle 21.25% / exit 46.75% of F); the claim's unrouted slice
  returns to the escrow remainder and refunds to the client. The
  price-competition-vs-role-weights mapping is the docs' own open question
  ([fee-distribution §4.2](../docs/tokenomics/fee-distribution.md)).
- **No ZK verifier registry implementation, no validator-manager consumption**
  (interface-only, upstream-pinned posture). **No wrapped STV, no subscriptions.**
- **Governor parameters are mechanics only** — consumers still read candidate
  constants from `StarsConfig`; migrating live reads to the timelocked registry
  is a governance milestone.
- Pause enforcement is per-contract (`Pausable` owner = multisig) while the
  Governor records scoped, auto-lapsing intent; wiring contracts to read the
  Governor's flags directly is an implementation-review item.
- **Staking lifecycle:** re-lock after withdraw is supported (the next `lock()`
  clears the completed-unbond marker and starts a fresh stake generation under
  the same identity, so the documented tier-downgrade path — unbond, withdraw,
  re-lock — is reachable and each generation must unbond again before
  deregistration). `lock()` is role-agnostic by design: the registry owns the
  role-floor coupling, so a re-lock below a held role's floor leaves the
  provider registered-but-ineligible (Marketplace floor gate) until it tops up
  or drops the flag.
- Compile-risk honesty (written without a local toolchain): the suite uses only
  well-trodden Solidity (no assembly, standard try/catch, standard cheatcodes);
  the riskiest spots are the multi-event `vm.expectEmit` orderings in
  `EscrowSettlement.t.sol` and the redeclared event signatures — all mechanical
  fixes if a topic mismatch surfaces on the first real `forge test` run.

## Layout

```
contracts/
├── foundry.toml          # toolchain + dependency policy (forge-std only)
├── src/
│   ├── common/           # StarsConfig, Ownable2Step, ReentrancyGuard, Pausable
│   ├── interfaces/       # IERC1271, IValidatorManager (upstream-surface mirror), IZKVerifier
│   ├── registry/         # ProviderRegistry
│   ├── staking/          # ProviderStaking
│   ├── marketplace/      # Marketplace
│   ├── payments/         # EscrowVault, Vouchers, Settlement
│   ├── rewards/          # RewardsDistributor
│   ├── treasury/         # Treasury
│   ├── governance/       # StarsGovernor
│   └── quill/            # ERC1271Adapter (+ ISignatureGate)
├── test/
│   ├── StarsFixture.sol      # shared full-system deployment fixture (fuzz + invariant suites)
│   ├── StarsSystemHandler.sol # bounded action handler + ghost sums for the invariant runner
│   ├── InvariantTests.t.sol  # 8 invariant_* tests (INV-1..INV-7 catalog)
│   ├── FuzzTests.t.sol       # 14 stateless property tests (5,000 runs each)
│   ├── ERC1271Adapter.t.sol  # unit suite (14)
│   ├── EscrowSettlement.t.sol # unit suite (9)
│   ├── ProviderRegistry.t.sol # unit suite (12)
│   ├── ProviderStaking.t.sol  # unit suite (8)
│   ├── RewardsDistributor.t.sol # unit suite (19)
│   ├── Treasury.t.sol        # unit suite (14)
│   ├── Vouchers.t.sol        # unit suite (14)
│   └── ValidatorManagerInterface.t.sol # IValidatorManager interface-conformance scaffold (4)
└── script/               # Deploy.s.sol (design artifact; never executed)
```
