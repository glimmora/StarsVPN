# Blockchain Testing — Test Layers, Commands, and M1 Exit-Criteria Status

**Status:** genesis and devnet layers (1, 5) PROPOSED; Foundry unit, fuzz, invariant suites and the
contract CI gate (layers 2–4, 6) IMPLEMENTED (unaudited) · **Canonical:**
[SPEC-CANON.md](../../SPEC-CANON.md) §2, §0 · **Spec:** [../SPEC.md](../SPEC.md) §48 ·
**Milestone:** [../ROADMAP.md](../ROADMAP.md) M1

## 1. Purpose

Define the blockchain-level test program for the sovereign StarsVPN L1: per layer, what it
proves, what it cannot prove, its command, its honest status, and the M1 exit criterion it serves.
It gates milestone M1 — Chain & STV. No chain has ever been run; the suites under `contracts/` are
the only blockchain-adjacent tests executing today.

## 2. Scope

The L1 as a system (genesis artifact, devnet, RPC, validator lifecycle, upgrades, recovery) and the
Foundry suites in `contracts/`. Contract behavior is [contract-testing.md](contract-testing.md);
the validator state machine is [validator-testing.md](validator-testing.md); the Rust node is
[node-testing.md](node-testing.md).

## 3. Background and current state

### 3.1 What M1 requires

[../ROADMAP.md](../ROADMAP.md) M1 requires all of:

1. A reproducible, validated genesis: chain ID finalized (candidate 42661) before any public
   deployment; allocations summing to 21,000,000 STV exactly, with the supply invariant test
   enforced in CI; no minting precompile; STV-denominated gas configuration.
2. The L1 runs on a local AvalancheGo + Subnet-EVM development network with standard JSON-RPC.
3. The ACP-99 `ValidatorManager` deploys and two-phase registration/removal round-trips with the
   P-Chain via Warp on the devnet; the staking manager is selected against the actual upstream
   interface (candidate: `NativeTokenStakingManager`).
4. Tokenomics parameters finalized through simulation and recorded via accepted ADR updates.
5. CI includes genesis and blockchain tests; `docs/blockchain/` and `docs/validators/` move from
   `PROPOSED` to dev-network status labels honestly.

"Explicitly not required for exit: any public deployment, any Fuji deployment, any audit."

### 3.2 What exists today

- No AvalancheGo, Subnet-EVM, or icm-contracts release is pinned
  ([../blockchain/genesis-config.md](../blockchain/genesis-config.md) §4.3); no genesis artifact
  exists; no devnet script, harness, or CI job exists.
- `contracts/` holds 9 committed Foundry test files — 115 tests per `forge test` at commit 1601502
  (an invariant campaign counts as one) — run by
  [ci-contracts.yml](../../.github/workflows/ci-contracts.yml) and
  [ci-fuzz-nightly.yml](../../.github/workflows/ci-fuzz-nightly.yml).
- `contracts/src/interfaces/IValidatorManager.sol` mirrors the doc-verified ACP-99 upstream surface
  ([../validators/acp-99-integration.md](../validators/acp-99-integration.md) §6; UPSTREAM
  DEPENDENCY — pin verification still pending); only an interface-conformance scaffold
  (`contracts/test/ValidatorManagerInterface.t.sol`) exercises it and no manager is deployed.

## 4. Design — the six test layers

Each subsection states what the layer proves, what it cannot prove, its command, and its status.

### 4.1 Local devnet integration — procedure (layer 5)

The devnet is a candidate five-node AvalancheGo network running the StarsVPN Subnet-EVM against a
local P-Chain simulation, rebuilt on every run. The runbook is
[../operations/local-l1.md](../operations/local-l1.md) §4.2: pin the release triplet, build the
genesis, boot through scripted configuration (never manual state), deploy the ACP-99
`ValidatorManager` and the staking-manager candidate
([../blockchain/validator-manager.md](../blockchain/validator-manager.md)), and record addresses
and checksums only.

- **Proves, once run:** the genesis boots real software; JSON-RPC answers on every node; the
  two-phase validator lifecycle completes through Warp.
- **Cannot prove:** Fuji or mainnet behavior, real P-Chain fees, geographic distribution,
  adversarial partitions, or production load.
- **Command:** none exists; the runbook records commands only once the triplet and deployment tool
  are pinned. Future probes, with flags confirmed in the installed toolchain:
  `cast chain-id --rpc-url <devnet-rpc-url>` and `forge test --fork-url <devnet-rpc-url>`.
- **Status:** PROPOSED — no devnet has ever been launched.

### 4.2 Genesis and static checks (layer 1)

Per [../blockchain/genesis.md](../blockchain/genesis.md) §8, the built artifact must show `alloc`
balances summing to exactly `21000000000000000000000000` wei (21,000,000 STV), pool by pool as in
the candidate table; native-minter precompile sections absent or disabled; the chain ID recorded
(`42661` is a candidate); STV-denominated fee fields
([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)); and an identical checksum from
identical inputs on independent machines.

- **Proves, once implemented:** the chain's most permanent artifact encodes the supply policy of
  SPEC-CANON §2.
- **Cannot prove:** runtime behavior, pool release schedules, or how the pinned Subnet-EVM release
  interprets the artifact (genesis keys are release-dependent).
- **Command:** none exists — no artifact, no checker. Candidate wiring (PROPOSED): a Foundry test
  under `contracts/test/` that parses the artifact, enforced by the existing `forge test` gate.
  Interim manual check of the candidate allocation table (verified, prints `21000000`):
  `python3 -c "print(8400000 + 3150000 + 3150000 + 2520000 + 2100000 + 1050000 + 630000)"`.
- **Status:** PROPOSED.

### 4.3 Runtime tests on the devnet (layer 5)

| Area | Test once the devnet exists |
|---|---|
| Native STV gas | fees are paid in STV and the sender balance decrements exactly by the fee |
| RPC conformance | the method matrix of [../blockchain/rpc.md](../blockchain/rpc.md) responds identically on every node |
| Consensus | block production and finality agree across the five nodes |
| Warp validator lifecycle | register → pending → P-Chain transaction → Warp attestation → active; then removal → unbonding → withdrawal, with forgery, replay, and phase-abuse cases ([validator-testing.md](validator-testing.md)) |

- **Proves:** the ACP-99 lifecycle round-trips through real Warp messaging (criterion 3); the chain
  serves standard JSON-RPC (criterion 2).
- **Cannot prove:** upstream-interface correctness beyond the pinned release, or behavior under
  relayer failure on a public network.
- **Command:** none exists.
- **Status:** PROPOSED — no Warp message has ever been sent or attested for StarsVPN.

### 4.4 Upgrade rehearsal and state recovery (layer 5)

The upgrade rehearsal follows [../blockchain/upgrades.md](../blockchain/upgrades.md); the recovery
drills follow [../blockchain/recovery.md](../blockchain/recovery.md). Both are PROPOSED and have no
command; nothing is proven until the devnet exists.

### 4.5 Foundry unit tests (layer 2)

Committed suites: ProviderRegistry (12), ProviderStaking (15), EscrowSettlement (12), Vouchers (14),
RewardsDistributor (19), Treasury (14), ERC1271Adapter (14), on the shared fixture
[StarsFixture.sol](../../contracts/test/StarsFixture.sol).

- **Proves:** per-contract wiring, access control, state transitions, custom errors, and events on
  an EVM simulation whose balances come from `vm.deal`.
- **Cannot prove:** anything about the StarsVPN L1 — the tests run on the Foundry EVM, not
  Subnet-EVM, with no genesis, precompiles, or native-coin fee logic.
- **Command:** `cd contracts && forge build && forge test -vvv`; one suite:
  `forge test --match-contract VouchersTest -vvv`; inventory: `forge test --list`.
- **Status:** IMPLEMENTED (unaudited). All 115 committed tests passed locally with the CI seed at
  PR-gate settings (5000 fuzz runs, 200 invariant runs at depth 50).

### 4.6 Fuzz campaign (layer 3)

14 stateless harnesses in [FuzzTests.t.sol](../../contracts/test/FuzzTests.t.sol): split closure,
voucher nonce and expiry rules, escrow cap atomicity and conservation, registry floors, batch-id
content hashing.

- **Proves:** each property holds for bounded random inputs; the PR gate is reproducible through a
  fixed seed.
- **Cannot prove:** absence of bugs beyond the bounded input space, stateful sequences (layer 4), or
  any chain-level property.
- **Command (PR gate, `runs = 5000` per property):**
  `cd contracts && forge test -vvv --fuzz-seed 0x0000000000000000000000000000000000000000000000000000000000000001`.
  Nightly deep campaign (`runs = 50000`, unseeded): `FOUNDRY_PROFILE=nightly forge test -vvv`.
- **Status:** IMPLEMENTED (unaudited).

### 4.7 Invariant campaign (layer 4)

8 invariant assertions in [InvariantTests.t.sol](../../contracts/test/InvariantTests.t.sol)
(INV-1 to INV-7; INV-2 in two forms) run through the bounded handler `StarsSystemHandler`. The
default profile uses `runs = 200` and `depth = 50`; the nightly profile `runs = 50000` and
`depth = 500`.

- **Proves:** the contract system neither creates nor burns value across random action sequences
  (INV-1, an in-memory conservation proxy).
- **Cannot prove:** the chain-level 21,000,000 STV cap — total native supply is observable only on a
  running L1, and the Foundry EVM starts from `vm.deal` balances. The forked-devnet form remains
  PROPOSED ([invariant-testing.md](invariant-testing.md) §4.1).
- **Command:** `cd contracts && forge test --match-contract InvariantTests -vvv`; deep campaign:
  `FOUNDRY_PROFILE=nightly forge test --match-contract InvariantTests -vvv`.
- **Status:** IMPLEMENTED (unaudited) for the contract proxy; PROPOSED for the chain-level cap.

### 4.8 CI wiring (layer 6)

- [ci-contracts.yml](../../.github/workflows/ci-contracts.yml) (push to `main`, pull requests
  touching `contracts/**`): `forge build`, then the 5000-run PR gate above.
- [ci-fuzz-nightly.yml](../../.github/workflows/ci-fuzz-nightly.yml) (03:00 UTC cron, manual
  dispatch): the unseeded nightly campaign, with failure artifacts kept for 7 days.
- Neither workflow builds a genesis or starts a node. **Status:** IMPLEMENTED (unaudited) for the
  contract gate; PROPOSED for genesis and devnet tests.

### 4.9 M1 exit-criteria mapping

| M1 exit criterion | Test that will satisfy it | Status |
|---|---|---|
| Validated genesis: allocation sum, no mint precompile, chain ID, gas | §4.2 static checks in CI, plus the chain-level supply invariant on a forked devnet | Not started: no artifact, checker, or CI test |
| Local AvalancheGo + Subnet-EVM network with standard JSON-RPC | §4.1 devnet boot, §4.3 RPC conformance | Not started |
| ACP-99 two-phase Warp round-trip | §4.3 lifecycle drill, [validator-testing.md](validator-testing.md) | Not started: interface mirrors the verified upstream surface ([../validators/acp-99-integration.md](../validators/acp-99-integration.md) §6) but no upstream release is pinned yet |
| Tokenomics finalized by simulation, recorded by ADRs | Not a test (simulation under SPEC-CANON §7) | Not started |
| CI genesis and blockchain tests; honest dev-network labels | §4.2 checker in CI plus a devnet job | Not started: neither test is wired |

### 4.10 Known gaps

Layers 1 and 5 are entirely unbuilt: no genesis artifact or checker, no pinned release triplet, no
devnet harness or CI job, no Warp round-trip, no RPC conformance run, no upgrade rehearsal, no
recovery drill, no tokenomics simulation. Layers 2–4 run on the Foundry EVM rather than
Subnet-EVM, have no fork test (no fork endpoint exists) and no chain-level supply-cap test, and
their CI gate triggers only on `contracts/**` paths. `forge test --list` prints the live inventory.

## 5. Dependencies and security assumptions

Pinned AvalancheGo, Subnet-EVM, and icm-contracts releases (none recorded); a checksummed genesis
artifact; Foundry (`forge`, `cast`); a CI runner able to host five AvalancheGo nodes. Devnet
artifacts are generated, never hand-edited; devnet keys are throwaway; the devnet is isolated from
public networks; CI holds no deployment keys.

## 6. Limitations

A local devnet cannot reproduce geographic distribution, adversarial partitions, or production
load; genesis JSON keys are release-dependent; chain ID 42661 and the allocation percentages remain
candidates. **No public deployment, no Fuji deployment, no audit, and no benchmark has occurred.**

## 7. Test requirements

Once the triplet is pinned, the §4.2 checks must pass in CI, the §4.1 runbook must execute end to
end, and the §4.3 drill must complete both lifecycle directions with the forgery and replay cases.
Layers 2–4 must stay green on every pull request.

## 8. Implementation status

- Layers 1 and 5 (genesis checks, devnet, Warp round-trip, upgrade rehearsal, recovery drills):
  PROPOSED.
- Layers 2–4 (Foundry unit, fuzz, invariant suites) and the contract CI gate: IMPLEMENTED
  (unaudited); genesis and devnet CI: PROPOSED.
- Upstream manager contracts: UPSTREAM DEPENDENCY.

## 9. Related documents

- [contract-testing.md](contract-testing.md) · [fuzzing.md](fuzzing.md) ·
  [invariant-testing.md](invariant-testing.md) · [validator-testing.md](validator-testing.md) ·
  [node-testing.md](node-testing.md)
- [../blockchain/genesis.md](../blockchain/genesis.md) ·
  [../blockchain/genesis-config.md](../blockchain/genesis-config.md) ·
  [../blockchain/validator-manager.md](../blockchain/validator-manager.md) ·
  [../blockchain/warp-messaging.md](../blockchain/warp-messaging.md) ·
  [../blockchain/upgrades.md](../blockchain/upgrades.md) ·
  [../blockchain/recovery.md](../blockchain/recovery.md)
- [../operations/local-l1.md](../operations/local-l1.md) · [../ROADMAP.md](../ROADMAP.md) ·
  [../CHANGELOG.md](../CHANGELOG.md)
- [../adr/0004-validator-management.md](../adr/0004-validator-management.md) ·
  [../adr/0005-native-staking-manager.md](../adr/0005-native-staking-manager.md)

## 10. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
