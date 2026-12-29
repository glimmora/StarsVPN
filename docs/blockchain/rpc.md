# RPC Infrastructure — Endpoints, Policy, and Wallet Onboarding

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2

## 1. Purpose

Define the JSON-RPC infrastructure of the StarsVPN L1: the standard endpoint set Subnet-EVM
serves, the public-endpoint policy (rate limiting, key isolation), the archival-versus-pruned node
strategy, private RPC for node operators, and the wallet onboarding parameters
(`wallet_addEthereumChain`) that clients and dapps use.

## 2. Scope

The RPC service layer. The execution VM is [subnet-evm.md](subnet-evm.md); the API surface
consumed by applications is catalogued in [../api/rpc.md](../api/rpc.md); client integration is
[../clients/wallet-integration.md](../clients/wallet-integration.md).

## 3. Background & research

Subnet-EVM serves the standard EVM JSON-RPC surface (`eth_*` methods plus the usual `net`/`web3`
helpers), exposed by AvalancheGo through its API server for the L1's chain. This is what makes
Foundry, Hardhat, ethers.js, viem, MetaMask and standard EVM wallets usable against the chain —
with the honest caveat that compatibility is demonstrated by recorded test runs, not claimed from
documentation ([subnet-evm.md](subnet-evm.md) §4.5). RPC URLs, endpoint aliases, and admin/debug
API exposure follow the pinned AvalancheGo release's configuration model.

## 4. Design

### 4.1 Standard endpoint set

| Surface | Exposure | Notes |
|---|---|---|
| `eth_*` (block, transaction, call, logs, receipts, gas estimation, chain ID) | public | the settlement-plane surface used by wallets, explorers, dapps |
| `net_version`, `web3_clientVersion` | public | wallet onboarding and connectivity checks |
| `eth_sendRawTransaction` | public | transaction submission; standard replay-protection rules of the pinned release apply |
| admin/debug/miner-style node APIs | **not public** | operator-only, on the private management interface; never exposed on public endpoints |

The exact method list conforms to the pinned Subnet-EVM release; StarsVPN documents the
demonstrated-passing subset in the compatibility matrix rather than claiming a full Ethereum L1
surface.

### 4.2 Public endpoint policy

1. **No keys on public infrastructure.** Public RPC nodes hold no validator keys, no provider
   keys, no application secrets (`SPEC-CANON.md` §10).
2. **Rate limiting** on every public endpoint: per-IP and per-method quotas, plus transaction-size
   and log-scan bounds. Initial quota values are **candidate parameters**, read from live service
   configuration at deployment; they are tuned on staging under load tests and are never presented
   as fixed policy in documentation.
3. **Abuse handling:** clear HTTP error semantics for throttled requests; no silent drops beyond
   documented limits.
4. **DoS posture:** public endpoints are fronted by standard layer-4/layer-7 protection; the node
   process itself is never directly internet-exposed.
5. **Published endpoints** (RPC URL, explorer) are recorded in the deployment artifacts and
   published only when the corresponding environment goes live — never guessed in advance.

### 4.3 Archival vs pruned nodes

- **Archival nodes** retain full state history and serve settlement verification, explorer queries,
  and audit/monitoring jobs. StarsVPN operates at least the minimum archival set required for
  settlement verification and rewards accounting (exact count: candidate ops decision, set for
  mainnet readiness).
- **Pruned/default nodes** keep the state needed for current consensus and recent queries; they are
  the cheaper base for validator-adjacent and public-query deployments. Pruning behavior and
  options are properties of the pinned AvalancheGo/Subnet-EVM releases — StarsVPN selects among the
  options the pinned release actually offers, read at deployment.
- Wallets and light consumers never need archival access; settlement verification jobs may
  ([../architecture/settlement-plane.md](../architecture/settlement-plane.md)).

### 4.4 Private RPC for node operators

Operators (validators, providers, internal services) use dedicated private endpoints:
authentication at the infrastructure layer, separate from public infrastructure, with their own
rate classes. VPN data-plane forwarding must never depend on any public RPC endpoint
(`SPEC-CANON.md` §4: no per-packet blockchain RPC) — control-plane reads are cached, and the data
plane keeps running through RPC outages.

### 4.5 Wallet onboarding parameters (chain add)

| Field | Value | Status |
|---|---|---|
| Chain name | StarsVPN | fixed |
| Chain ID | `42661` (`0xa6a5`) | **candidate** — must be finalized in genesis before any public deployment ([genesis.md](genesis.md)) |
| Native currency name / symbol | StarsVPN / **STV** | fixed |
| Decimals | **18** | fixed |
| RPC URL | from the deployment artifacts of the live environment | defined at deployment |
| Block explorer URL | from the deployment artifacts | defined at deployment |

Wallets display the security tier (`CLASSICAL` / `HYBRID` / `POST-QUANTUM SMART ACCOUNT`)
independently of the chain; adding the chain to a classical wallet does not make its accounts
post-quantum (`SPEC-CANON.md` §3, [../clients/wallet-integration.md](../clients/wallet-integration.md)).

## 5. Dependencies

Pinned AvalancheGo + Subnet-EVM releases (API server, method set, pruning options); monitoring and
load-balancing stack; deployment artifacts for published URLs.

## 6. Security assumptions

- Public RPC is treated as hostile-input infrastructure: standard input validation, resource
  limits, and no privileged APIs.
- Private operator endpoints are reachable only over authenticated operator networks.

## 7. Limitations

- No endpoint exists in any environment; all quotas are candidates and all URLs are
  deployment-time values.
- The compatibility matrix is empty until recorded runs happen on the pinned release
  ([subnet-evm.md](subnet-evm.md)).
- Archival-node count and pruning selections are open operational questions (candidate values to be
  fixed for mainnet readiness).

## 8. Test requirements

RPC conformance suite against the pinned release (methods, receipts, logs, estimation, error
codes); `eth_chainId` returns the finalized chain ID; rate-limit enforcement tests (throttle,
error semantics, no silent drop beyond documented behavior); archival-node history queries vs
pruned-node rejection cases; wallet onboarding drill on staging (MetaMask add-chain flow and at
least two additional standard wallets); private-endpoint isolation tests (public interface cannot
reach operator APIs).

## 9. Implementation status

**PROPOSED** — the RPC layer is designed; no endpoint is deployed in any environment, no quota is
ratified, and no compatibility run has been recorded.

## 10. Related documents

- [overview.md](overview.md) · [subnet-evm.md](subnet-evm.md) · [genesis.md](genesis.md) ·
  [l1-deployment.md](l1-deployment.md) · [upgrades.md](upgrades.md)
- [../api/rpc.md](../api/rpc.md) · [../clients/wallet-integration.md](../clients/wallet-integration.md)
- [../operations/monitoring.md](../operations/monitoring.md) · [../operations/configuration.md](../operations/configuration.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [ADR-0002 — Subnet-EVM selection](../adr/0002-subnet-evm-selection.md) ·
  [ADR-0008 — EVM wallet compatibility](../adr/0008-evm-wallet-compatibility.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §3, §4

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
