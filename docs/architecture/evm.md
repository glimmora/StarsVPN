# Execution Model — Subnet-EVM, Contracts, and Tooling

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §12

## 1. Purpose

Define the execution model of the StarsVPN L1: Subnet-EVM as the only VM, the Solidity contract
inventory, developer-tooling compatibility, and the honest policy for claiming compatibility with
anything.

## 2. Scope

Chain-level execution architecture: VM choice, contract list and responsibilities, tooling, wallet
integration parameters, and compatibility policy. Not in scope: contract internals and ABIs
([../contracts/overview.md](../contracts/overview.md)), payment logic
([settlement-plane.md](settlement-plane.md)), or genesis/fee configuration
([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)).

## 3. Background & research

The master spec mandates Avalanche Subnet-EVM as the primary and only execution environment: Solidity
compatibility, standard JSON-RPC, event logs, standard ABIs, configurable chain ID and gas
parameters, reproducible genesis. Per ADR-0002, no custom VM is built — this caps audit surface and
keeps upstream upgrades possible. STV is the native (non-ERC-20) gas asset; the Foundry project in
`contracts/` is the canonical build environment.

## 4. Design

### 4.1 Subnet-EVM as the only VM

One VM for the whole L1. All StarsVPN contracts are plain Solidity targeting Subnet-EVM semantics
with STV as the native coin. Version pinning: the Subnet-EVM and AvalancheGo versions, the chain ID,
and the fee/gas configuration are recorded together as one reproducible genesis + deployment artifact
set ([../blockchain/subnet-evm.md](../blockchain/subnet-evm.md), [../blockchain/genesis.md](../blockchain/genesis.md)).

### 4.2 Contract inventory

| Contract (working name) | Responsibility |
|---|---|
| `ProviderRegistry` + role registry | Provider identity, roles (entry/middle/exit), endpoint and geo metadata, eligibility |
| `ProviderStaking` | Stake tiers, locking, unbonding, role-based minimums (exit highest), evidence-based penalties with appeal |
| `Marketplace` | Route/price quotes, exit-selection policy inputs, capacity-facing eligibility |
| `Escrow` | STV escrow lock, per-session budgets, refunds |
| `Vouchers` | Verification standard for incrementally signed client vouchers |
| `Settlement` | Idempotent batch settlement, fee split, duplicate-claim rejection |
| `ProviderRewards` | Provider share distribution, validator/security/ecosystem shares |
| `Treasury` | Treasury pool, parameter-controlled releases |
| `Governance` + `Timelock` | Multisig + timelock over parameters; emergency pause with documented procedure |
| ERC-1271 adapter | Quill-ready smart-account signature validation; upgrade-ready, honestly labeled until the upstream precompile ships |
| ZK verifier interface | Pluggable verification of membership/range/accounting proofs (proof-system choice partly RESEARCH REQUIRED) |
| ValidatorManager integration | ACP-99 contract pair usage; staking manager per upstream `icm-contracts` |

Cross-cutting rules: immutable-first, no unnecessary upgradeability, documented authorization for every
administrative operation, reentrancy guards, bounded loops, event emission, explicit invariants
([../contracts/security.md](../contracts/security.md)).

### 4.3 Tooling compatibility

- **Foundry** — canonical for `contracts/` (build, test, fuzz, invariant tests).
- **Hardhat** — supported as a secondary environment, subject to the compatibility policy below.
- **ethers.js / viem** — client-side libraries; supported JSON-RPC surface is whatever the staging
  network demonstrably passes (logged in a compatibility matrix).
- **MetaMask / standard EVM wallets** — chain-add parameters (values final at deployment; chain ID is a
  **candidate** today):

| Field | Value | Status |
|---|---|---|
| `chainId` | `42661` | **candidate** — finalize in genesis before public deployment |
| `nativeCurrency` | StarsVPN (STV), 18 decimals | fixed by master spec |
| RPC URLs / explorer | from deployment artifacts | defined at deployment |

Wallet security tiers (`CLASSICAL`, `HYBRID`, `POST-QUANTUM SMART ACCOUNT`) are always displayed and
never inferred from "uses an EVM address" ([../clients/wallet-integration.md](../clients/wallet-integration.md)).

### 4.4 Honest compatibility-testing policy

1. "Subnet-EVM compatible" is a claim about Subnet-EVM, not a claim of Ethereum-L1 equivalence.
2. Every tool (Foundry, Hardhat, ethers/viem, MetaMask, WalletConnect-class wallets) must pass a
   recorded compatibility run against the StarsVPN staging network before being listed as supported;
   the compatibility matrix lives in [../testing/contract-testing.md](../testing/contract-testing.md).
3. Known divergence points are documented, not hidden: native coin is STV (not ETH), custom fee
   configuration, chain ID `42661` (candidate), precompile set differs from Ethereum L1 (and the
   ML-DSA precompile is **not active** until an official Subnet-EVM/libevm release ships).
4. No compatibility claim may be made from documentation alone — only from executed test runs.

## 5. Dependencies

- Subnet-EVM and AvalancheGo releases (pinned per [../blockchain/upgrades.md](../blockchain/upgrades.md)).
- `icm-contracts` for ValidatorManager; upstream interfaces are authoritative — never invented.
- Quill / libevm PR #329 for the ML-DSA precompile: **UPSTREAM DEPENDENCY**; no unaudited forks.

## 6. Security assumptions

- Subnet-EVM consensus determinism holds across all validators (upstream guarantee, version-pinned).
- Solidity toolchain (compiler version pinned in `contracts/`) produces deterministic artifacts.
- ERC-1271 adapter and ZK verifier interface are the only "expectation-of-change" seams; everything
  else is immutable-first with timelocked parameter control.

## 7. Limitations

- No contract has been deployed or audited; the inventory above is the design corpus, not a codebase
  claim. Interface-level skeletons exist in `contracts/` as scaffolding for Phase 4+.
- Wallet UX for PQ smart accounts is blocked on the upstream Quill release.
- ZK verifier interface is intentionally abstract: proof-system finalization is partly RESEARCH
  REQUIRED (STARK-family direction preferred; elliptic-curve SNARKs are never labeled post-quantum).

## 8. Test requirements

Compilation and test runs in Foundry against a local Subnet-EVM; genesis validation (chain ID, STV
allocation sums, fee config); tool-by-tool compatibility matrix runs; fuzz and invariant suites for
escrow/settlement (idempotency, duplicate receipts, refund correctness); static analysis in CI
([../testing/contract-testing.md](../testing/contract-testing.md), [../testing/blockchain-testing.md](../testing/blockchain-testing.md)).

## 9. Implementation status

**PROPOSED** — contract set designed; `contracts/` contains a Foundry scaffold only. ERC-1271 adapter
activation: **UPSTREAM DEPENDENCY** (Quill ML-DSA precompile). ZK verification: **PROPOSED**, final
proof-system selection **RESEARCH REQUIRED** in part. Nothing deployed, audited, or benchmarked.

## 10. Related documents

- [system-overview.md](system-overview.md) · [avalanche-l1.md](avalanche-l1.md) · [settlement-plane.md](settlement-plane.md)
- [../contracts/overview.md](../contracts/overview.md) — per-contract design documents
- [../blockchain/subnet-evm.md](../blockchain/subnet-evm.md), [../blockchain/genesis.md](../blockchain/genesis.md), [../blockchain/rpc.md](../blockchain/rpc.md)
- [../quill/erc1271.md](../quill/erc1271.md), [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)
- [../adr/0002-subnet-evm-selection.md](../adr/0002-subnet-evm-selection.md),
  [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md)

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Quill — https://www.avalanche.com/quill
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- ERC-1271 context via Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- ZK reference — https://zkproof.org/
