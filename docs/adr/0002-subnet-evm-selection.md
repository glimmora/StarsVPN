# ADR-0002: Subnet-EVM as the Only Execution VM

**Status:** Accepted, canonical for v0.1.0
**Date:** 2026-12-19
**Supersedes:** none

## Problem

The StarsVPN L1 (ADR-0001) needs an execution environment. This ADR fixes which VM executes the
chain, the version-pinning policy for that VM, and the upstream tracking procedure. The choice
determines contract language, wallet/toolchain compatibility, audit surface, and how upstream
security fixes reach StarsVPN. Scope: execution VM selection and lifecycle only; gas parameters
are defined separately in `../blockchain/gas-and-fees.md`.

## Requirements

- Subnet-EVM is the **only** execution VM; no custom VM (`SPEC-CANON.md` §2).
- Solidity, standard JSON-RPC, receipts, event logs, standard ABIs, contract deployment.
- Support Foundry, Hardhat, ethers.js, viem, MetaMask, and standard EVM wallets — verified by
  actual compatibility tests, not claims.
- Configurable chain ID (42661 candidate) and STV-denominated gas parameters, defined in a
  reproducible genesis.
- Minimal audit surface and a maintained upstream with a security patch cadence.
- Honest labels: do not claim full Ethereum equivalence without compatibility testing.

## Research

Subnet-EVM is Ava Labs' maintained EVM execution VM for Avalanche L1s: a fork of go-ethereum
customized for subnet/L1 operation with configurable genesis (chain ID, fee manager, native
token, precompiles). It is developed against AvalancheGo and is the reference execution VM used
by the official L1 deployment tooling. Because it is an upstream-maintained EVM, StarsVPN gets
EVM tooling compatibility and inherits upstream bug fixes, while its L1-specific configuration
(native asset, fee schedules, Warp precompile) matches the requirements of `SPEC-CANON.md` §2.
The Avalanche L1 documentation confirms the Subnet-EVM/AvalancheGo pairing for L1s. The master
spec (§3) mandates Subnet-EVM and forbids a custom VM.

### References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1

## Alternatives considered

1. **Custom VM (AvalancheGo VM interface from scratch).** Full freedom over state model and
   throughput. Rejected: StarsVPN would have to design and audit its own account model,
   transaction format, RPC, indexing, and developer tooling — an unjustifiable audit surface and
   maintenance burden for a 25-agent project that also builds VPN nodes, PQ crypto, and four
   client platforms.
2. **Other EVM forks / third-party EVM chains.** Superficially equivalent; rejected: smaller
   maintenance teams, uncertain security-patch cadence, fork drift, and no official
   AvalancheGo/L1 tooling integration.
3. **Rollup stacks (optimistic or ZK rollups).** Rejected: settlement on a host L1 contradicts
   ADR-0001's sovereignty requirement; sequencer centralization and host-contract upgrade
   dependency create trust points the spec forbids; STV-as-gas requires custom fee machinery on
   a foreign settlement layer.
4. **Non-EVM VMs (Solana-style, Move-based).** Rejected: forfeits the entire EVM wallet and
   tooling ecosystem, and forfeits the ERC-1271/Safe path required for Quill (ADR-0007).

## Decision

**Subnet-EVM is the only execution VM of the StarsVPN L1.** Version-pinning policy: the exact
upstream Subnet-EVM release (repository, tag, and commit hash) is pinned in the deployment
artifacts and recorded at genesis; no unofficial forks, no local consensus-affecting patches.
Upstream tracking follows the master-spec pipeline (`../SPEC.md` §8.1): monitor releases and
security advisories, verify release provenance, run compatibility tests on a local network, then
Fuji where applicable, then staging; consensus-changing upgrades are only activated through the
coordinated network upgrade procedure with validator notification and governance approval — never
automatically. Tool support claims require a passing compatibility suite per tool.

## Security consequences

Inherited upstream hardening from go-ethereum/Subnet-EVM; a smaller project-maintained patch
surface (configuration only). Residual risk: StarsVPN must actively track upstream advisories —
a stale pin is a known vulnerability window, so the pipeline above is mandatory.

## Privacy consequences

Standard EVM semantics; no custom VM extensions that could leak extra metadata. All on-chain
data remains settlement-plane data (ADR-0001).

## Performance consequences

Subnet-EVM fee manager allows STV-denominated gas configured at genesis; throughput/latency
figures are not claimed until benchmarked on the pinned release (honest status: no benchmarks
have been run). EVM execution is adequate for the settlement-plane workload (batches, not
per-packet settlement — `../SPEC.md` §10).

## Economic consequences

STV is the native gas asset directly through Subnet-EVM native configuration — no wrapped-gas
token, no dual-fee accounting. Gas parameters are governance-visible genesis values; changing
them later is a network upgrade, not a contract admin call.

## Migration requirements

Nothing is deployed; the first deployment happens directly on the pinned release with the final
genesis. Any future VM upgrade is a coordinated network upgrade with artifact reproducibility,
staging rehearsal, and rollback plans (`../SPEC.md` §8.1).

### Test requirements

- Genesis reproducibility for the pinned release (chain ID 42661 candidate, STV config).
- Tool compatibility suite: Foundry, Hardhat, ethers.js, viem, MetaMask add-chain flow.
- RPC conformance suite (receipts, logs, estimates) on the pinned release.
- Upgrade rehearsal on a staging network before any coordinated upgrade.

## Rejected alternatives

- Custom VM: rejected for maintenance, tooling, and audit-surface reasons.
- Third-party EVM forks: rejected for maintenance and provenance reasons.
- Rollup stacks: rejected — foreign settlement and sequencer trust contradict ADR-0001.
- Non-EVM VMs: rejected — incompatible with the EVM wallet/Quill strategy.
- Vendoring Subnet-EVM with local modifications: rejected — only configuration-level changes;
  consensus-affecting local patches are forbidden.

## Related ADRs / documents

- [ADR-0001 — Sovereign Avalanche L1 selection](0001-avalanche-l1-selection.md)
- [ADR-0003 — Native STV architecture](0003-native-stv-architecture.md)
- [ADR-0007 — Quill integration](0007-quill-integration.md) (precompile compatibility)
- `../blockchain/gas-and-fees.md` (planned) · [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §2

## Implementation status

PROPOSED — decision accepted and canonical for v0.1.0; no Subnet-EVM release has been pinned for
a public deployment yet and no network exists.
