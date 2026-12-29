# Research Summary: Subnet-EVM

**Purpose / scope.** Summarizes Subnet-EVM — its EVM compatibility, genesis-configured gas and
fees, precompile families, and the version-pinning policy — and states why it is StarsVPN's only
execution VM. Execution-VM decision record: [ADR-0002](../adr/0002-subnet-evm-selection.md);
blockchain usage of the VM: [ADR-0001](../adr/0001-avalanche-l1-selection.md).

## What it is

Subnet-EVM is Ava Labs' maintained EVM execution VM for Avalanche L1s: a fork of go-ethereum
customized for L1 operation (native token, fee configuration, precompiles) and developed against
AvalancheGo. It is the reference execution VM of the official L1 deployment tooling
([avalanche-l1.md](avalanche-l1.md)). Because it is upstream-maintained, StarsVPN inherits EVM
tooling compatibility and upstream security patches while configuring L1-specific behavior at
genesis.

## Core mechanisms

- **EVM compatibility.** Solidity, standard JSON-RPC, transaction receipts, event logs, standard
  ABIs, contract deployment, and compatibility with Foundry, Hardhat, ethers.js, viem, MetaMask
  and other EVM wallets. StarsVPN never claims "full Ethereum equivalence" without a passing
  compatibility suite (master spec §3); tool support is proven by tests, not claims.
- **Genesis-configured gas/fees.** Chain ID (42661, candidate, final before any public deployment)
  and STV-denominated fee parameters are fixed in the reproducible genesis — base-fee behavior,
  gas limit, and fee recipients are genesis values, not runtime admin knobs. Gas design lives in
  `../blockchain/gas-and-fees.md` (planned); STV native-coin architecture in
  [ADR-0003](../adr/0003-native-stv-architecture.md).
- **Precompile families** (functional descriptions only):
  - *Transaction allow list* — restricts which addresses may submit transactions (candidate
    launch-policy tool).
  - *Contract deployer allow list* — restricts which addresses may deploy contracts.
  - *Native minter* — mints the native coin to addresses. **Disabled on StarsVPN**: all
    21,000,000 STV exist at genesis, no minting precompile is enabled, and a supply invariant
    test is mandatory ([`../../SPEC-CANON.md`](../../SPEC-CANON.md) §2).
  - *Reward manager* — directs or disables block rewards; candidate configuration avoids
    inflationary emission (rewards are scheduled releases from genesis pools, never new STV).
  - *Warp messenger* — sends and verifies Warp messages; required by the ACP-99
    `ValidatorManager` ([ADR-0004](../adr/0004-validator-management.md)).

  Exact precompile addresses are version-specific: they are pinned programmatically against the
  chosen Subnet-EVM release and verified in CI. This document deliberately lists no addresses, and
  no contract or document may hardcode one without that pin.
- **Version pinning policy.** The exact upstream release (repository, tag, commit hash) is pinned
  in deployment artifacts and recorded at genesis; no unofficial forks and no local
  consensus-affecting patches. Upstream releases and security advisories are monitored, provenance
  verified, and upgrades rehearsed on a local network, then staging, before any coordinated
  network upgrade — never automatically (ADR-0002).

## Security model

Inherited upstream hardening from go-ethereum/Subnet-EVM, with a configuration-only local patch
surface. Residual risks: a stale version pin is a known vulnerability window (advisory monitoring
is mandatory), and precompile misconfiguration is consensus- or supply-critical — hence the
disabled native minter, the supply invariant, and CI pinning of precompile addresses.

## What StarsVPN adopts

Subnet-EVM as the only execution VM (ADR-0002), STV as native gas, genesis-defined fees, and the
precompile families above with the stated enable/disable policy.

## What StarsVPN rejects

A custom VM; third-party EVM forks with weaker maintenance; rollup stacks (foreign settlement,
contradicts ADR-0001); non-EVM VMs (forfeit the ERC-1271/Safe path Quill needs,
[quill.md](quill.md)); local consensus-affecting modifications; an enabled native minter under any
circumstance.

## Open questions

- The exact upstream release pin is not yet chosen; no public deployment exists.
- Final reward-manager configuration (candidate: block rewards disabled; fee behavior per the
  gas-and-fees design) is a genesis-final decision.
- Whether the allow-list precompiles are enabled at launch (candidate: deployer allow list during
  early operation under multisig + timelock governance, removed as the network decentralizes).
- Quill's ML-DSA precompile: **not assumed present in any Subnet-EVM release** until officially
  shipped — see [quill.md](quill.md).

## Test requirements

Genesis reproducibility including precompile configuration; supply-invariant tests proving the
native minter is disabled; tool compatibility suite (Foundry, Hardhat, ethers.js, viem, MetaMask
add-chain); RPC conformance on the pinned release; CI check that precompile addresses match the
pinned release.

## Implementation status

PROPOSED — Subnet-EVM exists upstream, but StarsVPN's selection, configuration, and pinning are
design-only (ADR-0002); no release has been pinned for a public deployment and no network exists.
The Quill ML-DSA precompile is a separate UPSTREAM DEPENDENCY.

## Related documents

- [avalanche-l1.md](avalanche-l1.md) · [quill.md](quill.md)
- [ADR-0002](../adr/0002-subnet-evm-selection.md) · [ADR-0003](../adr/0003-native-stv-architecture.md) ·
  [ADR-0004](../adr/0004-validator-management.md) · [ADR-0007](../adr/0007-quill-integration.md)
- [../architecture/evm.md](../architecture/evm.md) ·
  `../blockchain/gas-and-fees.md` (planned)

## References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
