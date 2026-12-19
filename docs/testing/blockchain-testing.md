# Blockchain Testing — Local Devnet, Genesis Validation, RPC, Upgrades, State Recovery

**Status:** PROPOSED (no chain has been run) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §2 · **Spec:** [../SPEC.md](../SPEC.md) §48

## 1. Purpose

Define the blockchain-level test program for the sovereign StarsVPN L1: the local devnet procedure
(design-level — multi-node AvalancheGo + Subnet-EVM with the StarsVPN genesis), genesis validation
including the 21,000,000 STV allocation sum, chain ID and native-STV gas checks, RPC conformance,
validator registration/removal flows against the pinned icm-contracts, network-upgrade rehearsal,
and state recovery drills. These tests gate milestone M1 exit criteria
([../ROADMAP.md](../ROADMAP.md) M1).

## 2. Scope

The L1 as a system: genesis artifact, node operation, consensus basics, RPC, upgrade mechanics.
Contract behavior is [contract-testing.md](contract-testing.md); the validator lifecycle state
machine is [validator-testing.md](validator-testing.md); node/VPN recovery is [recovery.md](recovery.md).

## 3. Background & research

Master spec §48 lists the mandatory chain-level test areas (genesis, chain ID, native STV, gas,
supply invariant, validator registration/removal, stake locking, rewards, consensus, RPC, state
recovery, network upgrades). The genesis content decisions are fixed in
[../blockchain/genesis.md](../blockchain/genesis.md); exact JSON keys and procedures are
release-dependent and must be read from the pinned Subnet-EVM release — nothing below hardcodes
them. No network has been run; this is the procedure the M1 team must execute.

## 4. Design

### 4.1 Local devnet procedure (design-level)

1. Pin the AvalancheGo + Subnet-EVM release triplet ([../blockchain/upgrades.md](../blockchain/upgrades.md)).
2. Generate the StarsVPN genesis from the versioned inputs of
   [../blockchain/genesis.md](../blockchain/genesis.md) §4 (reproducible, checksummed —
   [../blockchain/l1-deployment.md](../blockchain/l1-deployment.md)).
3. Launch a multi-node local network (candidate: 5 AvalancheGo validators running the StarsVPN
   Subnet-EVM with the P-Chain available for lifecycle transactions) via scripted configuration —
   never manual state.
4. Deploy the ACP-99 ValidatorManager and staking-manager candidate
   ([../blockchain/validator-manager.md](../blockchain/validator-manager.md)) and record addresses.
5. The network is disposable: every CI run rebuilds it from artifacts; no persistent state.

### 4.2 Genesis validation (CI-enforced, per [../blockchain/genesis.md](../blockchain/genesis.md) §8)

- **Alloc-sum test:** `alloc` balances sum to exactly `21000000000000000000000000` wei
  (21,000,000 STV); each pool amount matches the candidate allocation table wei-for-wei.
- **Chain-ID test:** `eth_chainId` returns the candidate chain ID `42661` (once finalized).
- **Mint-negative tests:** native-minter precompile sections absent/disabled in the built
  artifact; any supply-increasing call reverts.
- **Reproducibility test:** identical inputs produce identical checksums on independent machines.
- **Gas-config test:** fee fields present and STV-denominated ([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)).

### 4.3 Runtime tests on the devnet

| Area | Test |
|---|---|
| Native STV gas | transactions pay fees in STV; balance decrements exactly by fee; base-fee behavior matches the pinned release's fee config |
| RPC conformance | the JSON-RPC method matrix of [../blockchain/rpc.md](../blockchain/rpc.md) / [../api/rpc.md](../api/rpc.md) responds correctly on every node; consistent views across nodes |
| Consensus | block production across the candidate multi-node set; finality observed on all nodes; quorum-loss halt behavior rehearsed (subset — chain-liveness handling is [../blockchain/recovery.md](../blockchain/recovery.md)) |
| Validator flows | registration and removal round-trips against the pinned icm-contracts (detailed state-machine cases: [validator-testing.md](validator-testing.md)); stake locking and rewards accrual recorded ([../tokenomics/validator-rewards.md](../tokenomics/validator-rewards.md)) |

### 4.4 Network-upgrade rehearsal

Per [../blockchain/upgrades.md](../blockchain/upgrades.md): on the devnet, take a pre-upgrade
snapshot, schedule an upgrade activation window at genesis-recorded timestamps, run the network
across activation, verify post-upgrade semantics (new rules active, old blocks verify), and
rehearse the coordinated-restart procedure. Every mainnet upgrade is rehearsed here first.

### 4.5 State recovery drills

Restore a node from a checksummed snapshot and catch up from peers; discard corrupt local state and
re-sync; verify archival-node restore against chain checkpoints (procedures:
[../blockchain/recovery.md](../blockchain/recovery.md) §4.1–§4.2). Candidate cadence: monthly drill.

## 5. Dependencies

Pinned AvalancheGo/Subnet-EVM/icm-contracts releases; genesis build tooling (official upstream);
Foundry fork tests consuming the devnet endpoint ([contract-testing.md](contract-testing.md) §4.1);
CI genesis-validation workflow ([../SPEC.md](../SPEC.md) §47).

## 6. Security assumptions

Devnet artifacts are generated, never hand-edited; test network keys are test-only and never
reused; the devnet is isolated from any public network.

## 7. Limitations

A local devnet cannot exercise true geographic distribution, adversarial network partitions, or
production-scale load ([performance.md](performance.md)); genesis JSON key names are
release-dependent; the chain ID and allocations remain candidates until governance finalizes them.
No devnet has run; all procedures are unexecuted designs.

## 8. Test requirements

Self-referential: §4.2–§4.5 are the requirement set; M1 exit criteria cite them
([../ROADMAP.md](../ROADMAP.md) M1).

## 9. Implementation status

**PROPOSED** — procedures and assertions defined; no chain has been launched, validated, or upgraded.

## 10. Related documents

- [validator-testing.md](validator-testing.md) · [contract-testing.md](contract-testing.md) · [invariant-testing.md](invariant-testing.md) · [recovery.md](recovery.md) · [../README.md](../README.md) §testing
- [../blockchain/genesis.md](../blockchain/genesis.md) · [../blockchain/l1-deployment.md](../blockchain/l1-deployment.md) · [../blockchain/upgrades.md](../blockchain/upgrades.md) · [../blockchain/recovery.md](../blockchain/recovery.md) · [../blockchain/rpc.md](../blockchain/rpc.md) · [../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)
- [../adr/0002-subnet-evm-selection.md](../adr/0002-subnet-evm-selection.md) · [../adr/0004-validator-management.md](../adr/0004-validator-management.md)

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
