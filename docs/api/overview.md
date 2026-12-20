# API Overview — The StarsVPN Interface Surface at a Glance

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §4, §7, §9 · Status vocabulary: [SPEC-CANON.md](../../SPEC-CANON.md) §0

## 1. Purpose

Map every StarsVPN interface in one place: which APIs exist, who calls them, what transport and
authentication each one assumes, and how the per-surface documents in this directory fit together.
It is the entry point for integrators; per-surface details live in the linked files.

## 2. Scope

Interface surfaces only. Design rationale for each plane is
[../architecture/system-overview.md](../architecture/system-overview.md); economic parameters are
[SPEC-CANON.md](../../SPEC-CANON.md) §7; the documentation standard itself is §12 there.

## 3. Background & research

StarsVPN deliberately separates planes ([SPEC-CANON.md](../../SPEC-CANON.md) §4): an EVM L1
(Subnet-EVM, standard JSON-RPC), a post-quantum VPN control plane (ML-DSA-65 identities, versioned
hybrid handshake), and a settlement plane reachable through contract ABIs. Nothing is deployed
today — every surface below is a design with an honest status label. The one-protocol rule
(SPEC-CANON §9) applies to interfaces as well: one client protocol, one ABI set, one error-code
registry, no per-platform forks.

## 4. Design

### 4.1 The five API surfaces

| # | Surface | Consumers | Status | Detail |
|---|---|---|---|---|
| 1 | **L1 JSON-RPC** (`eth_*`, `net_*`, `web3_*`) | wallets, explorers, SDKs, node software | PROPOSED (chain not deployed) | [rpc.md](rpc.md) |
| 2 | **Contract ABI surface** (11 contracts, native-STV `payable`) | wallets, SDKs, providers, governance multisig | PROPOSED | [contracts.md](contracts.md) + [events.md](events.md) |
| 3 | **Control-plane node/client protocol** (discovery snapshots, circuit handshake, health, capacity) | VPN clients, provider nodes, directory | PROPOSED | [node-api.md](node-api.md) |
| 4 | **Provider operator API** (local node management) | node operators | PROPOSED | [provider-api.md](provider-api.md) |
| 5 | **Client SDKs** (TypeScript + Rust candidates) | app developers, the four platform clients | PROPOSED | [client-api.md](client-api.md) + [sdk.md](sdk.md) |

A shared **error-code registry** spans surfaces 3–5 and the node: [errors.md](errors.md).

```mermaid
flowchart LR
  W[Wallets / SDKs] -- "JSON-RPC (HTTP/WS)" --> L1[StarsVPN L1 - Subnet-EVM]
  W -- "contract ABIs (payable STV)" --> L1
  C[VPN clients] -- "signed control-plane messages" --> N[Provider nodes]
  C -- "snapshot fetch (TLS)" --> D[Directory service]
  D -- "snapshot hash anchor" --> L1
  O[Operator] -- "local socket / mTLS (candidate)" --> N
  N -- "no per-packet RPC" -.-> L1
```

### 4.2 Transport and authentication assumptions

| Surface | Transport | Authentication | Notes |
|---|---|---|---|
| L1 JSON-RPC | HTTP + WebSocket, TLS at the edge | none beyond transport; rate-limited (candidate quotas) | public endpoints hold no keys ([../blockchain/rpc.md](../blockchain/rpc.md) §4.2) |
| Contract calls | EVM transactions via JSON-RPC | wallet credential: EOA ECDSA today; smart accounts via the ERC-1271 adapter; PQ tier gated on Quill (**UPSTREAM DEPENDENCY**) | all STV movement is `payable` value transfer |
| Control plane | UDP/TCP listeners + TLS for snapshot fetch | ML-DSA-65 signed messages; versioned handshake; pinned directory key | PQ-required clients refuse classical-only fallback silently |
| Provider operator API | local Unix-domain socket (candidate); optional mTLS (candidate) | filesystem permissions / client certificates | never bound to public addresses |
| SDKs | wrap all of the above | inherited from the wrapped surface | one error-code vocabulary |

### 4.3 Directory index

| File | Contents |
|---|---|
| [overview.md](overview.md) | this surface map |
| [rpc.md](rpc.md) | L1 JSON-RPC methods, endpoint policy, WebSocket subscriptions, wallet-add parameters (chain ID candidate `42661`), archival vs pruned |
| [contracts.md](contracts.md) | contract inventory, functions by role (client / provider / governance), native-STV semantics, ABI publication |
| [provider-api.md](provider-api.md) | node operator endpoints: status, aggregate sessions, stake view, key-rotation init, config reload |
| [node-api.md](node-api.md) | discovery snapshot fetch + verification, circuit-setup handshake messages, health checks, capacity advertisement |
| [client-api.md](client-api.md) | quote, route selection, payment authorization (escrow lock tx), session control, receipts, event subscriptions |
| [events.md](events.md) | per-contract event catalog matching [../contracts/](../contracts/overview.md) designs, with indexing guidance |
| [sdk.md](sdk.md) | TypeScript + Rust SDK plan, what they wrap, versioning and publishing policy |
| [errors.md](errors.md) | shared stable error-code registry (client protocol, SDKs, node responses) |

## 5. Dependencies

Pinned AvalancheGo + Subnet-EVM releases (JSON-RPC surface is upstream software);
[../contracts/](../contracts/overview.md) designs for the ABI surface;
[../architecture/control-plane.md](../architecture/control-plane.md) for the control plane;
maintained PQC libraries for ML-DSA-65 / ML-KEM-768.

## 6. Security assumptions

Public RPC is hostile-input infrastructure; operator APIs are never internet-exposed; wallet,
node-identity, and validator keys stay isolated ([SPEC-CANON.md](../../SPEC-CANON.md) §10);
provider identity is separate from L1 validator identity (§4).

## 7. Limitations

No endpoint, service, or SDK exists in any environment; all URLs, quotas, and several names below
are candidate values. The wire-level client protocol specification
([../clients/client-protocol.md](../clients/client-protocol.md)) exists; its error-code section
(§4.7) defers all numbering to the canonical registry in [errors.md](errors.md) §4.2, and
message-level details beyond the registry are sketched at surface level in
[node-api.md](node-api.md) and [client-api.md](client-api.md).

## 8. Test requirements

Per-surface test requirements are listed in each file; cross-cutting gates: RPC conformance matrix,
cross-platform interoperability matrix, error-code registry consistency tests
([../SPEC.md](../SPEC.md) §47–§52).

## 9. Implementation status

**PROPOSED** — every API surface in this directory is design-only: no chain is deployed, no node
binary or directory service runs, and no SDK is published. PQ smart-account authorization
(Quill/ERC-1271 activation) is **UPSTREAM DEPENDENCY** ([SPEC-CANON.md](../../SPEC-CANON.md) §0, §3).

## 10. Related documents

- [../README.md](../README.md) (corpus index) · [../GLOSSARY.md](../GLOSSARY.md)
- [../architecture/system-overview.md](../architecture/system-overview.md) ·
  [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [../blockchain/rpc.md](../blockchain/rpc.md) · [../contracts/overview.md](../contracts/overview.md)
- [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md) ·
  [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md)

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- AvalancheGo — https://github.com/ava-labs/avalanchego
- FIPS 204 (ML-DSA, control-plane signatures) — https://csrc.nist.gov/pubs/fips/204/final
- Quill — https://www.avalanche.com/quill
