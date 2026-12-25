# Local L1 Devnet Runbook — Local-Only Bootstrap Skeleton

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §13 ·
**Chain-level design:** [../blockchain/l1-deployment.md](../blockchain/l1-deployment.md) §4.2 ·
**Test program:** [../testing/blockchain-testing.md](../testing/blockchain-testing.md) §4.1

## 1. Purpose

Define the operator-level runbook skeleton for the **local-only** StarsVPN L1 devnet: a candidate
five-node AvalancheGo network running the StarsVPN Subnet-EVM against a local P-Chain simulation.
The procedure deploys the ACP-99 `ValidatorManager` and the staking-manager candidate on that
network, records their addresses, and applies a post-boot verification checklist that proves the
genesis works before anything reaches Fuji. It is the first executable environment of the
progression in [l1-deployment.md](l1-deployment.md) and the place where the open-decisions
register of [../blockchain/genesis-config.md](../blockchain/genesis-config.md) begins to close.

## 2. Scope

The local devnet environment only: pre-conditions, the procedural steps, the post-boot
verification checklist, and teardown. Fuji testnet, StarsVPN staging, and production mainnet stay
in [l1-deployment.md](l1-deployment.md); the chain-level design rationale is
[../blockchain/l1-deployment.md](../blockchain/l1-deployment.md); the full chain-level test program
is [../testing/blockchain-testing.md](../testing/blockchain-testing.md). Exact commands and flags
are **not** in this file: they are recorded when the release triplet and the deployment tool are
pinned (§4.5), consistent with [l1-deployment.md](l1-deployment.md).

## 3. Background & research

The official Avalanche L1 documentation and the `avalanche-deploy` tooling define the supported
path: prepare the chain's genesis configuration, register the chain with the P-Chain, deploy the
ACP-99 validator-manager contracts on the L1, and register validators through P-Chain transactions
coordinated by Warp messaging. The earlier `avalanche-cli` is recognized upstream material;
StarsVPN pins one official tool at M1 and records it in the deployment artifacts
([l1-deployment.md](l1-deployment.md) §3). The local devnet is that path executed against a local
P-Chain simulation with throwaway keys and scripted configuration — never manual state
([../testing/blockchain-testing.md](../testing/blockchain-testing.md) §4.1). No devnet has been
run; this file is the skeleton the M1 team executes once the triplet is pinned.

## 4. Design

### 4.1 Pre-conditions

| # | Pre-condition | Pass criterion | Source |
|---|---|---|---|
| 1 | Release triplet recorded | AvalancheGo, Subnet-EVM, and icm-contracts tag, commit, provenance, and compatibility source are filled in the triplet table | [../blockchain/genesis-config.md](../blockchain/genesis-config.md) §4.3 |
| 2 | Deployment tool pinned | one official tool (`avalanche-deploy` or `avalanche-cli`) is recorded in the deployment artifacts | [l1-deployment.md](l1-deployment.md) §3 |
| 3 | Checksummed genesis | the artifact rebuilt from the versioned inputs matches the recorded checksum; the allocation sums to `21000000000000000000000000` wei | [../blockchain/genesis-config.md](../blockchain/genesis-config.md) §4.4 |
| 4 | Throwaway keys | devnet-only node identity keys, BLS keys, and local P-Chain wallets are generated for this run; no key from any other environment is imported | [../validators/key-management.md](../validators/key-management.md) · [l1-deployment.md](l1-deployment.md) §4.2 |
| 5 | Devnet funding decision recorded | how local test actors obtain STV for gas is written down under the open decision's candidate posture | [../blockchain/genesis-config.md](../blockchain/genesis-config.md) §4.2 |

If any pre-condition fails, the run does not start: the artifact or environment is rebuilt from the
source of truth, never fixed in place ([l1-deployment.md](l1-deployment.md) §4.2).

### 4.2 Procedure

Each step mirrors a design step of [../blockchain/l1-deployment.md](../blockchain/l1-deployment.md)
§4.2 and [../testing/blockchain-testing.md](../testing/blockchain-testing.md) §4.1. Where a
literal command line belongs, the step says so; the command itself is written when the triplet is
pinned (§4.5).

1. **Generate the genesis.** Build the StarsVPN genesis from the versioned inputs of the parameter
   register; verify the checksum and the allocation sum
   ([../blockchain/genesis-config.md](../blockchain/genesis-config.md) §4.4–§4.5). Command: recorded
   when the triplet is pinned.
2. **Boot the candidate five-node network.** Launch five AvalancheGo validators running the StarsVPN
   Subnet-EVM with the local P-Chain available for lifecycle transactions, using the pinned official
   tooling through scripted configuration — never manual state. Command: recorded when the triplet
   and the deployment tool are pinned.
3. **Deploy and pre-wire the managers.** Deploy the ACP-99 `ValidatorManager` and the v0.1.0
   validator-set manager (the upstream PoA-manager variant per
   [ADR-0005](../adr/0005-native-staking-manager.md) §Conflict resolution, 2026-12-25;
   `NativeTokenStakingManager` stays the mainnet candidate, blocked on a non-minting reward
   path) on the L1, with initialization parameters read from the pinned release. The lifecycle
   state machine must be exercisable before any registration is attempted. Command: recorded
   when the triplet is pinned.
4. **Write the run record.** Record the genesis checksum, the release triplet, the deployment tool,
   every node's endpoint and node ID, the L1 (subnet) ID, the chain ID read back from the network,
   the bootstrap validator set, and the ValidatorManager and staking-manager addresses with their
   initialization parameters. The run record holds addresses and checksums only — never keys.
5. **Exercise the two-phase lifecycle.** Register one validator through the manager: pending
   registration, P-Chain transaction on the local simulation, Warp attestation, finalized membership
   with weight; then remove it: L1-side initiation, P-Chain removal, attestation, completion,
   unbonding, withdrawal ([../blockchain/validator-manager.md](../blockchain/validator-manager.md)
   §4.2). Include the forgery/replay and non-atomic phase-abuse cases of the ADR-0005 drill
   ([../contracts/validator-manager.md](../contracts/validator-manager.md) §4.5).
6. **Run the devnet runtime checks.** Native STV gas, RPC conformance, consensus across the five
   nodes, and validator flows per [../testing/blockchain-testing.md](../testing/blockchain-testing.md)
   §4.3; the upgrade rehearsal of §4.4 there is optional on the first boot.

### 4.3 Post-boot verification checklist

Adapted from the post-deployment verification of [l1-deployment.md](l1-deployment.md) §4.4 to the
local environment; every item must pass before the environment is considered usable.

- The L1 JSON-RPC endpoint responds on every node and reports the chain ID `42661` (candidate).
- Blocks are produced and finalized consistently across the five bootstrap validators.
- The on-chain validator set matches the planned bootstrap set on **both** the manager and the
  local P-Chain view.
- Genesis balances reconcile to the 21,000,000 STV allocation, pool by pool, wei for wei.
- The ValidatorManager and staking-manager addresses match the run record, and the Warp precompile
  is reachable by the manager.
- Validator stake is locked through the staking manager in native STV; no path moves provider
  collateral or AVAX fee budgets through the manager.
- A transaction pays its fee in STV and the sender's balance decrements exactly by the fee.
- Local P-Chain operational wallets read back from the simulation; simulated balances are never
  treated as fee parameters ([SPEC-CANON.md](../../SPEC-CANON.md) §2).

### 4.4 Teardown and disposability

The devnet is disposable: every run rebuilds it from artifacts and no persistent state is kept
([../testing/blockchain-testing.md](../testing/blockchain-testing.md) §4.1).

1. Stop all node processes and the local P-Chain simulation.
2. Delete every node data directory and the simulation state.
3. Destroy the throwaway keys of this run, or regenerate them for the next run; confirm that no key
   material persists in the repository or in any shared directory.
4. Confirm that no state, key, address, or artifact from the devnet is carried into Fuji or
   staging — promotion is one-directional and rebuild-based
   ([l1-deployment.md](l1-deployment.md) §4.2).
5. A failed checklist item is resolved by rebuilding the environment, never by patching it.

### 4.5 Command recording policy

- Tool names already sanctioned in the documentation — `avalanche-deploy` and `avalanche-cli` —
  may be referenced ([l1-deployment.md](l1-deployment.md) §3); no command flags are invented here.
- The exact commands and flags for each step of §4.2 are recorded in this file when the release
  triplet (§4.1, row 1) and the deployment tool (§4.1, row 2) are pinned, in the same change set
  that fills the triplet table of [../blockchain/genesis-config.md](../blockchain/genesis-config.md).
- Every recorded command cites the triplet row it was executed against; a command that only works
  against a different release is a re-pin, not an edit.
- AvalancheGo's own configuration lives in AvalancheGo's configuration surface, never in the
  stars-node TOML ([configuration.md](configuration.md) §4.2); recorded commands respect that
  boundary.

## 5. Dependencies

The pinned release triplet and the pinned official deployment tool
([../blockchain/genesis-config.md](../blockchain/genesis-config.md) §4.3); the checksummed genesis
artifact; official upstream genesis build tooling; a local machine able to run five AvalancheGo
nodes plus the P-Chain simulation; devnet-only keys
([../validators/key-management.md](../validators/key-management.md)).

## 6. Security assumptions

- All keys are throwaway and devnet-only; production keys never enter this environment.
- The devnet is isolated from any public network; its P-Chain is a simulation.
- Artifacts are generated from versioned inputs and never hand-edited; the run record contains no
  secrets.
- The pinned upstream tooling executes registration transactions correctly; StarsVPN adds no
  consensus forks or local patches.

## 7. Limitations

- No run has been executed; no release triplet or deployment tool is pinned, so no command can be
  written yet.
- A local devnet cannot exercise geographic distribution, adversarial network partitions, or
  production-scale load ([../testing/blockchain-testing.md](../testing/blockchain-testing.md) §7).
- The P-Chain is a simulation: real Warp relaying, Fuji fee behavior, and wallet onboarding are
  proven only on Fuji ([l1-deployment.md](l1-deployment.md) §4.3).
- A five-node set is a test fixture, not a security posture; small-set risk is discussed in
  [../blockchain/consensus.md](../blockchain/consensus.md).

## 8. Test requirements

- Execute the §4.3 checklist on every boot and record the result in the run record.
- Two-phase lifecycle drill with forgery/replay and non-atomic phase-abuse cases
  ([../testing/validator-testing.md](../testing/validator-testing.md)).
- Reproducibility: two builds from identical inputs produce the identical genesis checksum and an
  identical run record apart from per-run keys.
- Environment-separation audit: the devnet key inventory contains no key from any other
  environment; CI secret scanning (gitleaks) covers the run record before any commit.
- Teardown verification: no residual state or key material after §4.4.

## 9. Implementation status

**PROPOSED** — no run has been executed: no release triplet is pinned, no deployment tool is
pinned, no genesis artifact exists, and no AvalancheGo toolchain is present in the sandbox.

## 10. Related documents

- [l1-deployment.md](l1-deployment.md) — environment progression and the full deployment runbook ·
  [configuration.md](configuration.md) §4.2 — configuration boundary ·
  [validator-installation.md](validator-installation.md) · [troubleshooting.md](troubleshooting.md)
- [../blockchain/genesis-config.md](../blockchain/genesis-config.md) — parameter register,
  open decisions, release triplet · [../blockchain/genesis.md](../blockchain/genesis.md) ·
  [../blockchain/l1-deployment.md](../blockchain/l1-deployment.md) ·
  [../blockchain/validator-manager.md](../blockchain/validator-manager.md)
- [../contracts/validator-manager.md](../contracts/validator-manager.md) — release-verification
  checklist
- [../testing/blockchain-testing.md](../testing/blockchain-testing.md) ·
  [../testing/validator-testing.md](../testing/validator-testing.md)
- [../validators/key-management.md](../validators/key-management.md) ·
  [../validators/lifecycle.md](../validators/lifecycle.md)
- [ADR-0001](../adr/0001-avalanche-l1-selection.md) ·
  [ADR-0004](../adr/0004-validator-management.md) ·
  [ADR-0005](../adr/0005-native-staking-manager.md)
- [../SPEC.md](../SPEC.md) Part XXIII · [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §13

## 11. References

- L1 deployment (avalanche-deploy) — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
