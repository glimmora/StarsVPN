# Contracts Overview — The StarsVPN Solidity System at a Glance

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7, §10

## 1. Purpose

Give the complete map of the on-chain application layer in one place: the module inventory and how
they connect, the native-STV principle that governs every value flow, the immutable-first policy,
the cross-cutting security controls, and the index of the per-contract design documents in this
directory.

## 2. Scope

The Solidity contract system that runs on the single StarsVPN L1 (Subnet-EVM, chain ID candidate
`42661`). Chain configuration is [../blockchain/overview.md](../blockchain/overview.md); validator
operations are [../validators/overview.md](../validators/overview.md); the payment-flow narrative is
[../architecture/settlement-plane.md](../architecture/settlement-plane.md). Implemented (unaudited)
contract skeletons live in the `contracts/` Foundry project; each design document here carries its
own implementation status in its §9, and this document's §9 gives the system-wide picture.

## 3. Background & research

Master spec Part XII §28 fixes the contract inventory (22 build-or-integrate items plus the
cross-cutting implementation rules); ADR-0003 fixes STV as the native coin; ADR-0004/0005 fix the
upstream ACP-99 validator-manager and staking-manager posture; ADR-0006 fixes provider tiers and
evidence-based penalties; ADR-0016/0017 fix vouchers, escrow, and batch settlement. Everything runs
on one chain — there is no second StarsVPN chain and no cross-chain payment leg.

## 4. Design

### 4.1 Module map

```mermaid
flowchart LR
  PC[P-Chain - external] -- Warp --> VM[ValidatorManager - upstream, pinned]
  VM --- NSM[NativeTokenStakingManager - candidate]
  PR[ProviderRegistry] --> PS[ProviderStaking]
  PR --> MK[Marketplace]
  PS --> MK
  MK --> ES[EscrowVault]
  ES --> VO[Vouchers]
  VO --> AC[Accounting]
  ES --> SE[Settlement]
  AC --> SE
  SE --> RW[Rewards]
  SE --> TR[Treasury]
  DI[Disputes] --> PS
  SE --> DI
  GOV[Governance + Timelock] -.-> PR
  GOV -.-> PS
  GOV -.-> MK
  GOV -.-> ES
  GOV -.-> SE
  QU[ERC-1271 adapter - Quill-ready] -.-> ES
  QU -.-> VO
  ZK[ZK verifier interface] -.-> SE
  ZK -.-> MK
```

| Module | Responsibility | Design doc |
|---|---|---|
| ValidatorManager (+ staking manager) | L1 validator set, two-phase lifecycle, native-STV stake | [validator-manager.md](validator-manager.md) · [native-staking.md](native-staking.md) |
| ProviderRegistry | Provider identity, roles, endpoint commitments, capacity, prices, geo/AS tags, reputation pointer | [provider-registry.md](provider-registry.md) |
| ProviderStaking | Tier constants, role minimums, locking, unbonding, evidence-based penalties | [provider-staking.md](provider-staking.md) |
| Marketplace + Pricing | Eligibility, route quotation composition, policy hooks, price rules | [marketplace.md](marketplace.md) · [pricing.md](pricing.md) |
| EscrowVault | Session escrow lifecycle, refunds, conservation invariant | [escrow.md](escrow.md) |
| Vouchers | Verification standard for incrementally signed client vouchers | [micropayments.md](micropayments.md) |
| Accounting / Settlement | Off-chain accumulation verified by idempotent on-chain batches | [accounting.md](accounting.md) · [settlement.md](settlement.md) |
| Rewards / Disputes / Treasury | Fee-split destinations, evidence-based challenge path, pool releases | [rewards.md](rewards.md) · [disputes.md](disputes.md) · [treasury.md](treasury.md) |
| Governance + Timelock | Multisig + timelock over parameters; emergency pause | [governance.md](governance.md) |
| ERC-1271 adapter / ZK verifier | Quill-ready signature validation; pluggable proof verification | [quill-integration.md](quill-integration.md) · [zk-verification.md](zk-verification.md) |

Status by module (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)): **IMPLEMENTED (unaudited)** —
ProviderRegistry, ProviderStaking, Marketplace, EscrowVault, Vouchers, Settlement, RewardsDistributor,
Treasury, StarsGovernor, ERC1271Adapter; **PROPOSED (interface only)** — IZKVerifier /
IZKVerifierRegistry; **no contract** — Disputes (procedure only; Settlement carries owner-gated hold
primitives), Accounting (off-chain by design), ValidatorManager and staking manager (**UPSTREAM
DEPENDENCY**, pinned icm-contracts).

### 4.2 Native-STV principle

STV is the native coin, not an ERC-20 (ADR-0003). Consequences for every contract:

- Every STV movement is a `payable` value transfer — there is **no** `approve`/`transferFrom`
  surface anywhere in the application layer.
- Escrow, stakes, and settlement balances are custody-by-contract over the native coin; all
  accounting is in wei with 18 decimals.
- No contract can create STV: the 21,000,000 STV maximum exists at genesis and no minting
  precompile is enabled, so every contract invariant is a *conservation* invariant (funds only
  move).
- Gas and service payments are the same asset, so clients fund escrow with a plain transfer plus
  gas — no token round trips ([../blockchain/native-stv.md](../blockchain/native-stv.md)).

### 4.3 Immutable-first policy

- **No proxy upgradeability in v1.** No transparent/UUPS proxies, no admin upgrade functions, no
  storage-layout evolution. Contracts are deployed once; their logic never changes in place.
- **Upgrade path = deploy-new + governed migration.** A defect or feature change ships as a new
  immutable contract; adoption is a governance decision (multisig + timelock,
  `SPEC-CANON.md` §10) with a documented migration that requires explicit user/provider action —
  never automatic fund movement.
- **Parameters that must move** (fee split, windows, delays) live in small, timelocked parameter
  holders or are constructor-set `immutable` values whose change also means redeploy + migration.
  **Skeleton:** every economic number and window is a compile-time constant (`StarsConfig` library
  or per-contract `constant`s); the `StarsGovernor` parameter registry exists but no consumer reads
  it yet ([governance.md](governance.md) §4.1), so a parameter change today means redeploy +
  migration.
- **Two expectation-of-change seams only** ([../architecture/evm.md](../architecture/evm.md)
  §4.2): the ERC-1271 adapter and the ZK verifier interface — swappable by governed address
  update, never by in-place code change.

### 4.4 Security controls inventory

| Control | Application |
|---|---|
| Access control | Provider-self functions (`msg.sender`-gated); administrative functions gated to the governance multisig + timelock; every administrative operation documented |
| Reentrancy guards | Non-reentrant modifiers on all value-moving externals (EscrowVault, ProviderStaking, Settlement/Rewards payouts); checks-effects-interactions discipline |
| Replay protection | Single-consumption identifiers (escrow ids, settlement ids, voucher nonces); Warp-verified two-phase lifecycle upstream |
| Pausability | Owner-gated `Pausable` on EscrowVault (new locks) and Settlement (submit/finalize) plus StarsGovernor scope flags (`ContractPaused`/`ContractUnpaused`/`PauseLapsed`, not yet consumed); permissionless refund paths are never pausable (candidate policy, [security.md](security.md)) |
| Timelocks | All parameter changes and migrations run through the timelock; launch posture multisig + timelock, progressive decentralization |
| Bounded loops | No unbounded iteration in external calls; pagination over registries; capped settlement batches |
| Errors & events | Solidity ^0.8 custom errors (compiler pinned in `contracts/`); events for every state transition; explicit, tested invariants |

## 5. Dependencies

Pinned Subnet-EVM / AvalancheGo / icm-contracts release triplet
([../blockchain/upgrades.md](../blockchain/upgrades.md)); Foundry toolchain
([../testing/contract-testing.md](../testing/contract-testing.md)); Quill upstream release for
ERC-1271 adapter activation (**UPSTREAM DEPENDENCY**); the settlement-plane flow
([../architecture/settlement-plane.md](../architecture/settlement-plane.md)).

## 6. Security assumptions

The governance timelock is honest until progressively decentralized; upstream icm-contracts behave
as documented at the pinned release; no anonymity is claimed for the payment graph — escrow locks
and settlement batches are public settlement-plane data
([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3).

## 7. Limitations

Nothing is deployed, audited, or benchmarked. Every economic number (tier stakes, fee split,
windows, delays) is a candidate parameter pending simulation and governance ratification
(`SPEC-CANON.md` §7). The ValidatorManager and staking manager are upstream code whose exact
interface must be verified at the pinned release (ADR-0004/0005).

## 8. Test requirements

Per-contract test requirements are listed in each design document below; cross-cutting: Foundry
unit/fuzz/invariant suites ([../testing/contract-testing.md](../testing/contract-testing.md)),
payment-path tests ([../testing/payment-testing.md](../testing/payment-testing.md)), genesis and
supply invariant checks ([../blockchain/genesis.md](../blockchain/genesis.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — the `contracts/` Foundry project carries behavioral code at skeleton
depth for every module listed as implemented in §4.1: dedicated unit suites (`ProviderRegistry.t.sol`,
`ProviderStaking.t.sol`, `Vouchers.t.sol`, `EscrowSettlement.t.sol`, `RewardsDistributor.t.sol`,
`Treasury.t.sol`, `ERC1271Adapter.t.sol`) plus the shared invariant suite (`InvariantTests.t.sol`, 8
invariants) and fuzz suite (`FuzzTests.t.sol`, 14 campaigns) that drive the whole system through one
fixture. Per-document detail and the NOT IMPLEMENTED list for each contract live in that document's
§9. Every design in this directory is unaudited and undeployed, and deliberate code-versus-doc
deviations are recorded in [../../contracts/README.md](../../contracts/README.md) (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)). The validator-manager and native-staking modules keep
their **UPSTREAM DEPENDENCY** element (pinned icm-contracts release).

## 10. Related documents

- Part 1 (this directory): [validator-manager.md](validator-manager.md) ·
  [native-staking.md](native-staking.md) · [provider-registry.md](provider-registry.md) ·
  [provider-staking.md](provider-staking.md) · [marketplace.md](marketplace.md) ·
  [pricing.md](pricing.md) · [escrow.md](escrow.md) · [micropayments.md](micropayments.md)
- Part 2 (this directory): [accounting.md](accounting.md) · [settlement.md](settlement.md) ·
  [rewards.md](rewards.md) · [disputes.md](disputes.md) · [treasury.md](treasury.md) ·
  [governance.md](governance.md) · [quill-integration.md](quill-integration.md) ·
  [zk-verification.md](zk-verification.md) · [security.md](security.md)
- Context: [../architecture/evm.md](../architecture/evm.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../blockchain/native-stv.md](../blockchain/native-stv.md)
- ADRs: [0003](../adr/0003-native-stv-architecture.md) ·
  [0004](../adr/0004-validator-management.md) ·
  [0005](../adr/0005-native-staking-manager.md) ·
  [0006](../adr/0006-provider-staking.md) ·
  [0016](../adr/0016-micropayments.md) ·
  [0017](../adr/0017-escrow-and-settlement.md)

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Quill — https://www.avalanche.com/quill
- ZK reference — https://zkproof.org/
