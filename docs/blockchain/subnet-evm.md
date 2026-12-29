# Subnet-EVM Integration — Pinning, Precompiles, Configuration, Compatibility

**Status:** PROPOSED (with one UPSTREAM DEPENDENCY item) ·
**Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2

## 1. Purpose

Define how StarsVPN integrates Subnet-EVM as the only execution VM of the L1: the version-pinning
policy, the upstream upgrade-tracking procedure, which precompile families are used and which are
deliberately not used, the configuration knobs StarsVPN owns, and the honest tooling-compatibility
policy.

## 2. Scope

The VM integration layer: releases, precompiles, chain configuration, compatibility testing. The L1
model is [ADR-0001](../adr/0001-avalanche-l1-selection.md); the VM *decision* is
[ADR-0002](../adr/0002-subnet-evm-selection.md); fee values live in [gas-and-fees.md](gas-and-fees.md);
upgrade mechanics in [upgrades.md](upgrades.md).

## 3. Background & research

Subnet-EVM is Ava Labs' maintained EVM execution VM for Avalanche L1s — a fork of go-ethereum
customized for L1 operation with configurable genesis (chain ID, fee configuration, native asset,
stateful precompiles, scheduled upgrades). It is the reference VM of the official L1 tooling.
Because StarsVPN uses it unmodified, upstream security fixes arrive through re-pinning, not
re-porting ([ADR-0002](../adr/0002-subnet-evm-selection.md)). Subnet-EVM exposes a family of
*stateful precompiles* at reserved addresses; their enablement and initial state are genesis
decisions. Precompile addresses are read from the pinned release — this document never invents
them.

## 4. Design

### 4.1 Version pinning policy

- The exact upstream Subnet-EVM release (repository, tag, **and commit hash**) plus the matching
  AvalancheGo release are pinned together in the deployment artifacts and recorded at genesis.
- The pinned pair must be a compatible upstream pair per the official L1 documentation; mismatches
  are rejected by tests before deployment.
- **No forks. No local consensus-affecting patches.** StarsVPN changes only configuration
  (genesis, chain config). A security fix StarsVPN needs that is not yet in a release is waited for
  upstream, never hand-patched into a consensus binary.
- A stale pin is a known vulnerability window: the release-tracking pipeline below is mandatory,
  not optional.

### 4.2 Upgrade tracking (summary of the master-spec pipeline)

For every relevant upstream release: detect → verify release provenance → inspect changes and
advisories → identify consensus/cryptographic changes → build reproducibly → automated tests →
local network → Fuji (where applicable) → StarsVPN staging → performance comparison → migration and
rollback plans → notify validators → governance approval → coordinated upgrade → verify all
validators upgraded → verify consensus, wallets, contracts, RPC, settlement. No automatic
consensus-changing activation, ever. Full procedure: [upgrades.md](upgrades.md) and
[../SPEC.md](../SPEC.md) §8.1.

### 4.3 Precompile families — used and deliberately not used

| Subnet-EVM precompile family | StarsVPN stance | Rationale |
|---|---|---|
| Warp messenger (Warp messaging support) | **used** | required by the ACP-99 ValidatorManager ([validator-manager.md](validator-manager.md), [warp-messaging.md](warp-messaging.md)) |
| Native minter (native coin minting) | **deliberately not used** | no mint authority may exist anywhere; 21,000,000 STV hard invariant ([native-stv.md](native-stv.md), ADR-0003) |
| Contract native minter (ERC-20-style minting precompile) | **deliberately not used** | same invariant; STV is not an ERC-20 |
| Transaction allow list | **not used at genesis** (candidate: may be exercised in isolated dev/test environments only) | censorship-risk surface; no production policy need identified at v0.1.0 |
| Contract deployer allow list | **not used at genesis** (candidate: same conditions) | StarsVPN does not restrict contract deployment by allow list in the current design |
| Reward manager / fee-redirection precompile | **deferred** | fee-revenue policy is deliberately undecided without governance ([gas-and-fees.md](gas-and-fees.md)); default fee handling of the pinned release applies until then |
| Quill ML-DSA precompile | **not present upstream** | UPSTREAM DEPENDENCY: must not be claimed active until an official Subnet-EVM/libevm release ships; no experimental forks ([../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)) |

Any precompile enablement is a genesis-recorded decision; precompile *addresses and section keys*
are verified from the pinned release at deployment — never from memory or documentation summaries
alone.

### 4.4 Configuration knobs StarsVPN owns

1. Chain ID (candidate `42661`, finalized at genesis).
2. Fee configuration (candidate values in [gas-and-fees.md](gas-and-fees.md); exact keys read from
   the pinned release).
3. Block gas limit / target (candidate values, benchmarked before mainnet).
4. Genesis `alloc` and pool wiring ([genesis.md](genesis.md)).
5. Scheduled upgrade timestamps recorded at genesis ([upgrades.md](upgrades.md)).
6. Allow-list enablement (default: off, per the table above).

### 4.5 Compatibility testing policy

"Subnet-EVM compatible" is a claim about Subnet-EVM, not about Ethereum equivalence. Every tool —
Foundry, Hardhat, ethers.js, viem, MetaMask and standard EVM wallets — must pass a recorded
compatibility run against the pinned release on the StarsVPN staging network before being listed
as supported. Known divergences (native coin is STV not ETH; custom fee configuration; chain ID
`42661` candidate; precompile set differs from Ethereum L1) are documented, not hidden. No
compatibility claim from documentation alone — only from executed test runs, logged in the
compatibility matrix owned by [../testing/contract-testing.md](../testing/contract-testing.md).

## 5. Dependencies

Pinned Subnet-EVM + AvalancheGo releases; icm-contracts (validator manager contracts, deployed as
ordinary contracts on the VM); libevm/Quill upstream work for the future PQ precompile.

## 6. Security assumptions

- The pinned upstream pair is compatible and correct per upstream release engineering; StarsVPN's
  exposure is limited to configuration.
- Upstream stateful precompiles behave per the pinned release's documentation and tests.

## 7. Limitations

- No release has been pinned for a public deployment; no compatibility matrix exists yet.
- Subnet-EVM genesis/precompile field names drift between releases — this document intentionally
  avoids hardcoding them.
- No throughput, latency, or gas-cost figures are claimed (no benchmarks have been run).

## 8. Test requirements

Genesis reproducibility on the pinned release; RPC conformance suite (receipts, logs, estimates,
chain ID); tool-by-tool compatibility matrix runs; precompile enablement checks (native minter
absent/disabled; Warp precompile reachable by the ValidatorManager); negative tests for any
mint-style call; upgrade rehearsal on staging before any coordinated upgrade
([../testing/blockchain-testing.md](../testing/blockchain-testing.md)).

## 9. Implementation status

**PROPOSED** — integration design complete; no Subnet-EVM release pinned for public deployment, no
network exists, no compatibility runs recorded. The Quill ML-DSA precompile is
**UPSTREAM DEPENDENCY** — absent from current official releases and never claimed active.

## 10. Related documents

- [overview.md](overview.md) · [genesis.md](genesis.md) · [gas-and-fees.md](gas-and-fees.md) ·
  [upgrades.md](upgrades.md) · [rpc.md](rpc.md) · [warp-messaging.md](warp-messaging.md)
- [../architecture/evm.md](../architecture/evm.md) — execution model and contract inventory
- [ADR-0002 — Subnet-EVM selection](../adr/0002-subnet-evm-selection.md) ·
  [ADR-0003 — Native STV architecture](../adr/0003-native-stv-architecture.md) ·
  [ADR-0007 — Quill integration](../adr/0007-quill-integration.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §3 · [../SPEC.md](../SPEC.md) Part II, §8.1

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- Quill — https://www.avalanche.com/quill
