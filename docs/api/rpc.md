# L1 JSON-RPC — Standard EVM Surface, Endpoint Policy, Subscriptions, Wallet Add

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §4 · Chain ID **candidate** `42661` (`0xa6a5`)

## 1. Purpose

Specify the JSON-RPC API of the StarsVPN L1 as integrators see it: the standard EVM method set,
which methods are public, the endpoint policy (rate limits, key isolation), WebSocket event
subscriptions, the `wallet_addEthereumChain` parameters wallets need, and archival-vs-pruned
behavior.

## 2. Scope

The application-facing RPC surface. Infrastructure posture (node counts, private operator RPC) is
[../blockchain/rpc.md](../blockchain/rpc.md); the events clients subscribe to are catalogued in
[events.md](events.md); contract functions callable through `eth_call`/transactions are
[contracts.md](contracts.md).

## 3. Background & research

The L1 runs Subnet-EVM behind AvalancheGo's API server, so the wire surface is the standard EVM
JSON-RPC (`eth_*` plus `net_*`/`web3_*` helpers) — this is what makes Foundry, ethers.js, viem, and
standard EVM wallets usable unchanged. Compatibility is demonstrated by recorded test runs
against the pinned release, never claimed from documentation
([../blockchain/subnet-evm.md](../blockchain/subnet-evm.md)).

## 4. Design

### 4.1 Public method set

| Group | Methods (representative) | Use |
|---|---|---|
| Chain / blocks | `eth_chainId`, `eth_blockNumber`, `eth_getBlockByNumber/Hash`, `eth_getBalance` | onboarding, explorers |
| Transactions | `eth_sendRawTransaction`, `eth_getTransactionByHash/Receipt`, `eth_getTransactionCount` | escrow locks, settlement batches, refunds |
| State / calls | `eth_call`, `eth_estimateGas`, `eth_getCode`, `eth_getStorageAt` | registry views, quote composition |
| Logs | `eth_getLogs` (bounded scans) | event indexing ([events.md](events.md)) |
| Helpers | `net_version`, `web3_clientVersion` | connectivity checks |

The exact list conforms to the pinned Subnet-EVM release. `admin`/`debug`/`miner`-style APIs are
**never public** — operator-only on the private management interface
([../blockchain/rpc.md](../blockchain/rpc.md) §4.1). The demonstrated-passing subset is recorded in
a compatibility matrix; the matrix is empty until runs happen on the pinned release.

### 4.2 Endpoint policy (public, rate-limited — candidate quotas)

- No validator, provider, or application keys exist on public RPC nodes
  ([SPEC-CANON.md](../../SPEC-CANON.md) §10).
- Per-IP and per-method rate limits plus transaction-size and log-scan bounds; initial values are
  **candidate parameters** read from live service configuration, tuned on staging under load tests.
- Throttled requests get explicit error semantics (candidate: HTTP 429 with a JSON-RPC error
  object carrying a registry error code from [errors.md](errors.md)) — no silent drops beyond the
  documented limits.
- Published RPC and explorer URLs come from the deployment artifacts of a live environment and
  are never guessed in advance.
- VPN data-plane forwarding never depends on any public RPC: no per-packet blockchain RPC
  ([SPEC-CANON.md](../../SPEC-CANON.md) §4, [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)).

### 4.3 WebSocket subscriptions

Standard Subnet-EVM WebSocket support (as served by the pinned AvalancheGo release; conformance to
be recorded in the compatibility matrix) enables `eth_subscribe` / `eth_unsubscribe` with the
usual topics:

| Subscription | Consumers |
|---|---|
| `newHeads` | wallets, indexers |
| `logs` by contract address and `topic0` (event catalog: [events.md](events.md)) | clients watching escrow locks/refunds, settlement finality; providers watching parameter changes |
| `eth_syncing` health probes | monitoring |

Subscription filters inherit the same rate limits; historical backfill uses `eth_getLogs` and is
subject to the log-scan bounds.

### 4.4 Wallet add (`wallet_addEthereumChain`) parameters

| Field | Value | Status |
|---|---|---|
| `chainId` | `0xa6a5` (decimal **42661**) | **candidate** — finalized in genesis before any public deployment ([../blockchain/genesis.md](../blockchain/genesis.md)) |
| `chainName` | StarsVPN | fixed |
| `nativeCurrency` | name StarsVPN, symbol **STV**, decimals **18** | fixed (STV is native, not an ERC-20) |
| `rpcUrls` | from deployment artifacts | defined at deployment |
| `blockExplorerUrls` | from deployment artifacts | defined at deployment |

Wallets display the security tier (`CLASSICAL` / `HYBRID` / `POST-QUANTUM SMART ACCOUNT`)
independently of the chain; adding the chain does not make accounts post-quantum
([SPEC-CANON.md](../../SPEC-CANON.md) §3).

### 4.5 Archival vs pruned behavior

- **Archival nodes** keep full state history and serve settlement verification, explorer queries,
  and audit jobs; StarsVPN operates at least the minimum archival set required for settlement
  verification and rewards accounting (count: candidate operations decision).
- **Pruned/default nodes** serve consensus and recent queries; old-range `eth_getLogs` and ancient
  state requests may be rejected — clients must treat deep-history queries as archival-only.
- Wallets and light consumers never need archival access
  ([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.2).

## 5. Dependencies

Pinned AvalancheGo + Subnet-EVM releases (method set, WebSocket support, pruning options);
deployment artifacts for URLs; the fee configuration in
[../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md) (gas is STV-denominated).

## 6. Security assumptions

Public RPC is treated as hostile-input infrastructure: input validation, resource limits, no
privileged APIs; private operator endpoints are reachable only over authenticated operator
networks ([../blockchain/rpc.md](../blockchain/rpc.md) §6).

## 7. Limitations

No endpoint exists in any environment; no quota is ratified; the compatibility matrix is empty
until recorded runs; chain ID and every numeric limit remain candidates.

## 8. Test requirements

RPC conformance suite on the pinned release (methods, receipts, logs, estimation, error codes);
`eth_chainId` returns the finalized chain ID; rate-limit enforcement with explicit errors;
archival-vs-pruned history-query behavior; wallet onboarding drill (MetaMask plus at least two
standard wallets) on staging; private-endpoint isolation tests
([../blockchain/rpc.md](../blockchain/rpc.md) §8).

## 9. Implementation status

**PROPOSED** — the RPC surface is designed; nothing is deployed in any environment, no quota is
ratified, and no compatibility run has been recorded. The JSON-RPC implementation itself is
upstream software (Subnet-EVM/AvalancheGo) consumed at a pinned release.

## 10. Related documents

- [overview.md](overview.md) · [events.md](events.md) · [contracts.md](contracts.md) · [errors.md](errors.md)
- [../blockchain/rpc.md](../blockchain/rpc.md) · [../blockchain/subnet-evm.md](../blockchain/subnet-evm.md) ·
  [../blockchain/genesis.md](../blockchain/genesis.md) · [../blockchain/native-stv.md](../blockchain/native-stv.md) ·
  [../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [../adr/0002-subnet-evm-selection.md](../adr/0002-subnet-evm-selection.md) ·
  [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- MetaMask `wallet_addEthereumChain` (wallet-add context) — https://eips.ethereum.org/EIPS/eip-3085
