# Contract ABI Surface — Inventory, Functions by Role, Native-STV Semantics, Publication

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7, §10

## 1. Purpose

Present the on-chain ABI surface as integrators consume it: the contract inventory, the key
functions grouped by calling role (clients, providers, governance), the native-STV `payable`
discipline that governs every value-moving function, and how ABIs are published and versioned.

## 2. Scope

ABI-level map only. Per-contract design, invariants, and event catalogs live in
[../contracts/](../contracts/overview.md); events are tabulated in [events.md](events.md);
transport is [rpc.md](rpc.md).

## 3. Background & research

The contract system is fixed by the master spec Part XII §28 inventory and the ADRs referenced
from [../contracts/overview.md](../contracts/overview.md) §3. STV is native (ADR-0003): there is
no ERC-20 STV, hence **no `approve`/`transferFrom` surface anywhere** — every STV movement is a
`payable` value transfer. Contracts are immutable-first (no proxies in v1), so an ABI is stable for
the lifetime of its deployment.

## 4. Design

### 4.1 Contract inventory

| Contract | Responsibility | Design doc |
|---|---|---|
| `ProviderRegistry` | provider identity, roles, endpoint commitments, capacity, prices, geo/AS tags, lifecycle | [../contracts/provider-registry.md](../contracts/provider-registry.md) |
| `ProviderStaking` | stake tiers, role floors (exit highest), lock/unbond/withdraw; no slashing entry point exists (error code 3004 is RESERVED) | [../contracts/provider-staking.md](../contracts/provider-staking.md) |
| `Marketplace` | eligibility views, route quotation composition, policy filters (read-mostly) | [../contracts/marketplace.md](../contracts/marketplace.md) |
| `EscrowVault` (working name `Escrow`) | session escrow lock/activate/refund/hold lifecycle | [../contracts/escrow.md](../contracts/escrow.md) |
| `Vouchers` | state contract recording the final voucher per (session, provider) during settlement (Settlement-only writer) | [../contracts/micropayments.md](../contracts/micropayments.md) |
| `Settlement` | idempotent batch verification, split, dispute window, finalization | [../contracts/settlement.md](../contracts/settlement.md) |
| `RewardsDistributor` (implements `ProviderRewards`) | claimable balances, pull-based `claim`, pool shares | [../contracts/rewards.md](../contracts/rewards.md) |
| `Treasury` | genesis pool + fee share, owner-queued timelocked withdrawals; no release schedule and no pause surface | [../contracts/treasury.md](../contracts/treasury.md) |
| `StarsGovernor` | versioned parameter registry (queue → delay → execute), scoped pause flags, lapse; single owner stands in for the multisig; no consumer reads it yet | [../contracts/governance.md](../contracts/governance.md) |
| `ERC1271Adapter` (`ISignatureGate`) | EOA ECDSA + ERC-1271 smart-account signature verification (magic-value exact) | [../contracts/quill-integration.md](../contracts/quill-integration.md) |
| `IZKVerifierRegistry` / `IZKVerifier` | **interface only** (`contracts/src/interfaces/IZKVerifier.sol`): statement-type → verifier binding is a declared shape; no registry contract exists | [../contracts/zk-verification.md](../contracts/zk-verification.md) |

Also declared and not in the candidate inventory: the `StarsConfig` constant library, the `Pausable`
and `Ownable2Step`/`ReentrancyGuard` primitives (each `Pausable` contract emits `Paused`/`Unpaused`),
and the one-time wiring events each contract emits (`StakingWired`, `SettlementWired`,
`RewardsWired`, `AdapterWired`, `RewardsDistributorWired`, `PoolWired`) — see [events.md](events.md).

The upstream ValidatorManager / native staking manager (ACP-99, pinned `icm-contracts`) is on the
chain but is upstream software with its own interface — out of scope here
([../contracts/validator-manager.md](../contracts/validator-manager.md)). The dispute procedure
layer ([../contracts/disputes.md](../contracts/disputes.md)) completes the settlement path; its
surface is finalized at implementation review alongside those contracts.

### 4.2 Key functions by role (implemented names)

**Clients** — wallet in hand, paying for service:

| Function | Contract | Notes |
|---|---|---|
| quote views (`isEligible`, `eligibleByRole`, `filterByCountry`, `filterByCapacity`, `quote`, `composeQuote`) | Marketplace | pure, paginated reads (`MAX_PAGE` = 100); no per-request state; the candidate city and exact-exit-IP filters are NOT IMPLEMENTED ([../contracts/marketplace.md](../contracts/marketplace.md) §4.3) |
| `lockEscrow(bytes32 circuitHash, bytes32 quoteHash, address[3] calldata providers) returns (uint256 escrowId)` — `payable` | EscrowVault | budget in STV; binds quote hash + circuit hash + the three hops; reverts `Escrow__ZeroAmount`, `Escrow__ZeroProvider(index)`, `Escrow__SessionAlreadyFunded` (code 3001); no lock-time eligibility re-check |
| `activate(escrowId)` / `refund(escrowId)` | EscrowVault | client-only activation; permissionless refund `LOCK_TIMEOUT` (7 days) after lock, never pausable |
| voucher signing | off-chain (EIP-712) | never a transaction on the happy path |
| `claim()` | RewardsDistributor | pull-based payout |
| dispute filing (evidence classes) | Settlement/Disputes path | client of a session may dispute ([../contracts/disputes.md](../contracts/disputes.md) §4.1) |

**Providers** — registered identity, serving circuits:

| Function | Contract | Notes |
|---|---|---|
| `register` / role updates / endpoint commitment / capacity / prices / geo tags / payout address | ProviderRegistry | self-gated (`msg.sender`), rate-limited |
| `lock(uint8 tier)` — `payable` (also the tier top-up path), `initiateUnbonding()`, `withdraw()`, `setPayoutAddress(newPayout)` | ProviderStaking | exact-tier value; two-step unbonding (`UNBOND_DELAY` = 14 days); no slashing entry point |
| `submitBatch(address provider, bytes32[] calldata sessionIds, VoucherClaim[] calldata vouchers, bytes32 receiptsRoot) returns (bytes32 batchId)` / `finalizeBatch(batchId)` | Settlement | `msg.sender == provider`, own claims only, `MAX_BATCH` = 64; idempotent per content-hash batch ID; rejection reverts atomically (no `BatchRejected` event) |
| `claim()` | RewardsDistributor | role-sub-split balances |
| receipts | off-chain | ML-DSA-65 node identity; never an on-chain write |

**Governance / multisig + timelock** — candidate 3-of-5 at launch:

| Function | Contract | Notes |
|---|---|---|
| `setParameter(key, value)` / `cancelParameter(key)` (owner) → `executeParameter(key)` (permissionless after `PARAM_CHANGE_DELAY`) | StarsGovernor | versioned registry emitting `ParameterQueued`/`ParameterCanceled`/`ParameterChanged`; no consumer reads parameters yet |
| scoped pause: `pause(bool marketplace, bool escrow, bool settlement)` / `unpause(...)` (owner), `lapsePause(scope)` (permissionless) | StarsGovernor | emits `ContractPaused`/`ContractUnpaused`/`PauseLapsed`; bounded by `PAUSE_MAX_DURATION`; flags are not yet consumed — EscrowVault/Settlement enforce their own owner-gated `pause()` |
| verifier `registerVerifier(statementType, verifier)` | IZKVerifierRegistry | **interface only — NOT IMPLEMENTED** (no registry contract, no `VerifierRegistered` event) |
| `requestWithdrawal(to, amountWei)` / `cancelWithdrawal(id)` (owner) → `executeWithdrawal(id)` (permissionless after `WITHDRAWAL_DELAY`); `claimFeeShare(rewardsDistributor)` | Treasury | propose → delay → execute; no release schedule, no pause |

### 4.3 Native-STV payable semantics

Every STV movement is a `payable` transfer in wei (18 decimals); gas and service payment are the
same asset; escrow, stakes, and claimable balances are custody-by-contract with conservation
invariants — no contract can create STV (21,000,000 STV exist at genesis; no mint precompile)
([../contracts/overview.md](../contracts/overview.md) §4.2). Smart-account signers pass through
the ERC-1271 adapter; PQ activation is **UPSTREAM DEPENDENCY** (Quill).

### 4.4 ABI publication and versioning

- ABIs are produced by the pinned Foundry toolchain in `contracts/` (`forge` build artifacts +
  `build-info`); the repo is the canonical artifact store.
- Deployment artifacts record addresses, the finalized chain ID, and artifact hashes per
  environment; addresses are never hardcoded in documentation ahead of a live deployment.
- Immutable-first: an ABI never changes post-deployment; a defect fix is a **new** contract plus a
  governed migration ([../contracts/overview.md](../contracts/overview.md) §4.3), so consumers
  pin ABIs by deployment address, and version bumps are explicit redeployments.
- SDKs ([sdk.md](sdk.md)) consume the published artifacts; the event half of the ABI is
  [events.md](events.md).

## 5. Dependencies

Pinned Subnet-EVM release; Foundry toolchain; [../contracts/](../contracts/overview.md) designs;
Quill upstream release for the PQ answering path of the adapter seam.

## 6. Security assumptions

Access-control matrix of [../contracts/security.md](../contracts/security.md) §4.2 holds: clients
move only their escrow; providers only their data and stake; only Settlement credits rewards; only
the timelocked multisig changes parameters. Function names above are transcribed from the
implemented `contracts/` ABI, which is authoritative (unaudited). In the skeleton the multisig is a
single `Ownable2Step` owner and no contract consumes Governor parameters or pause flags.

## 7. Limitations

Nothing is audited or deployed; the inventory above is implemented at skeleton depth (the ZK
registry is an interface only, and the Disputes layer has no contract). Economic parameters (tiers,
splits, windows) are compile-time candidates pending simulation and governance.

## 8. Test requirements

Per-contract suites in [../contracts/security.md](../contracts/security.md) §4.3; ABI-diff checks
in CI (artifact drift vs. recorded deployment); cross-checks that every state transition listed
here emits its catalogued event ([events.md](events.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — every contract in the §4.1 inventory except the ZK registry is
implemented at skeleton depth in `contracts/src/**` and covered by the unit, invariant (8), and fuzz
(14) suites (per-contract counts in each design document's §9); `IZKVerifierRegistry` is an interface
only. Nothing is audited or deployed ([SPEC-CANON.md](../../SPEC-CANON.md) §0, §3). ERC-1271 PQ
activation: **UPSTREAM DEPENDENCY**.

## 10. Related documents

- [overview.md](overview.md) · [rpc.md](rpc.md) · [events.md](events.md) · [sdk.md](sdk.md) · [client-api.md](client-api.md)
- [../contracts/overview.md](../contracts/overview.md) and the per-contract docs linked in §4.1
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../architecture/evm.md](../architecture/evm.md)
- [../adr/0003-native-stv-architecture.md](../adr/0003-native-stv-architecture.md) ·
  [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ACP-99 (validator-manager context) — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- EIP-1271 (adapter seam) — https://eips.ethereum.org/EIPS/eip-1271
- Quill — https://www.avalanche.com/quill
