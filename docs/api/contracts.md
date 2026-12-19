# Contract ABI Surface — Inventory, Functions by Role, Native-STV Semantics, Publication

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7, §10

## 1. Purpose

Present the on-chain ABI surface as integrators consume it: the contract inventory, the key
functions grouped by calling role (clients, providers, governance), the native-STV `payable`
discipline that governs every value-moving function, and how ABIs are published and versioned.

## 2. Scope

Interface-level map only. Per-contract design, invariants, and event catalogs live in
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
| `ProviderStaking` | stake tiers, role floors (exit highest), lock/unbond/withdraw, evidence-based slash entry | [../contracts/provider-staking.md](../contracts/provider-staking.md) |
| `Marketplace` | eligibility views, route quotation composition, policy filters (read-mostly) | [../contracts/marketplace.md](../contracts/marketplace.md) |
| `EscrowVault` (working name `Escrow`) | session escrow lock/activate/refund/hold lifecycle | [../contracts/escrow.md](../contracts/escrow.md) |
| `Vouchers` | verification standard for incrementally signed client vouchers (candidate: library, not standalone) | [../contracts/micropayments.md](../contracts/micropayments.md) |
| `Settlement` | idempotent batch verification, split, dispute window, finalization | [../contracts/settlement.md](../contracts/settlement.md) |
| `RewardsDistributor` (implements `ProviderRewards`) | claimable balances, pull-based `claim`, pool shares | [../contracts/rewards.md](../contracts/rewards.md) |
| `Treasury` | genesis pool + fee share, timelocked releases and spends | [../contracts/treasury.md](../contracts/treasury.md) |
| `StarsGovernor` (+ timelock) | versioned parameter registry, multisig administration, scoped pause | [../contracts/governance.md](../contracts/governance.md) |
| `ERC1271Adapter` (`ISignatureGate`) | EOA ECDSA + ERC-1271 smart-account signature verification | [../contracts/quill-integration.md](../contracts/quill-integration.md) |
| `IZKVerifierRegistry` | statement-type → verifier binding, governed rotation | [../contracts/zk-verification.md](../contracts/zk-verification.md) |

The upstream ValidatorManager / native staking manager (ACP-99, pinned `icm-contracts`) is on the
chain but is upstream software with its own interface — out of scope here
([../contracts/validator-manager.md](../contracts/validator-manager.md)). The dispute procedure
layer ([../contracts/disputes.md](../contracts/disputes.md)) completes the settlement path; its
surface is finalized at implementation review alongside those contracts.

### 4.2 Key functions by role (candidate names)

**Clients** — wallet in hand, paying for service:

| Function (candidate name) | Contract | Notes |
|---|---|---|
| quote views (`eligibleByRole`, `filterByCountry/City/ExitIp/Capacity`, quote composition) | Marketplace | pure, paginated reads; no per-request state ([../contracts/marketplace.md](../contracts/marketplace.md) §4.3) |
| `lock(...)` — `payable` | EscrowVault | budget in STV; binds quote hash + circuit hash; reverts on zero/duplicate/ineligible |
| `refund()` | EscrowVault | permissionless after the applicable timeout |
| voucher signing | off-chain (EIP-712) | never a transaction on the happy path |
| `claim()` | RewardsDistributor | pull-based payout |
| dispute filing (evidence classes) | Settlement/Disputes path | client of a session may dispute ([../contracts/disputes.md](../contracts/disputes.md) §4.1) |

**Providers** — registered identity, serving circuits:

| Function | Contract | Notes |
|---|---|---|
| `register` / role updates / endpoint commitment / capacity / prices / geo tags / payout address | ProviderRegistry | self-gated (`msg.sender`), rate-limited |
| `lock(uint256 tier)` — `payable`, tier top-up, `requestUnbond()`, `withdraw()` | ProviderStaking | exact-tier value; two-step unbonding |
| `submitBatch(claims)` / finalize | Settlement | own claims only; idempotent per batch ID |
| `claim()` | RewardsDistributor | role-sub-split balances |
| receipts | off-chain | ML-DSA-65 node identity; never an on-chain write |

**Governance / multisig + timelock** — candidate 3-of-5 at launch:

| Function | Contract | Notes |
|---|---|---|
| parameter queue/cancel/execute | StarsGovernor | versioned registry; consumers record the version used |
| scoped pause (`MARKETPLACE`/`ESCROW`/`SETTLEMENT`) | StarsGovernor | bounded, auto-lapses; refunds stay permissionless |
| verifier `register(statementType, verifier)` | IZKVerifierRegistry | timelocked rotation |
| release/spend scheduling and execution | Treasury | propose → delay → execute |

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
the timelocked multisig changes parameters. Function names above are candidate signatures from the
design documents — the audited ABI is authoritative once `contracts/` implements it.

## 7. Limitations

Nothing is implemented, audited, or deployed; `contracts/` holds interface-level skeletons only.
Economic parameters (tiers, splits, windows) are candidates pending simulation and governance.

## 8. Test requirements

Per-contract suites in [../contracts/security.md](../contracts/security.md) §4.3; ABI-diff checks
in CI (artifact drift vs. recorded deployment); cross-checks that every state transition listed
here emits its catalogued event ([events.md](events.md)).

## 9. Implementation status

**PROPOSED** — inventory and function map exist at design level only; the Foundry project is a
scaffold. ERC-1271 PQ activation: **UPSTREAM DEPENDENCY**
([SPEC-CANON.md](../../SPEC-CANON.md) §0, §3).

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
