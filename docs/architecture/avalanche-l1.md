# StarsVPN L1 — The Sovereign Chain Within the System

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2

## 1. Purpose

Define what the StarsVPN L1 *is* within the whole system: which AvalancheGo node roles operate it, how
it relates to the P-Chain, what lives on the L1, and — equally important — what must **never** live on
it. This is the reference for all L1-scoped architecture decisions.

## 2. Scope

The single sovereign Avalanche L1: node roles, chain/P-Chain relationship, on-chain vs off-chain
placement of system state, and pointers to the detailed blockchain documents. Not in scope: the
execution-model details of Subnet-EVM ([evm.md](evm.md)) and the settlement flows that run on top
([settlement-plane.md](settlement-plane.md)).

## 3. Background & research

StarsVPN uses exactly one sovereign Avalanche L1 built on **AvalancheGo + Subnet-EVM** under the
ACP-77 architecture (subnets as sovereign L1s that pay P-Chain operational fees in AVAX). Validator
set management follows the official **ACP-99 `ValidatorManager`** pattern from `icm-contracts`, with
the **`NativeTokenStakingManager`** (native STV staking) as the preferred staking-manager candidate,
subject to the actual upstream interface. Two-phase registration/removal is coordinated with the
P-Chain via **Warp messaging**. No custom VM, no second StarsVPN chain; the Primary Network and
P-Chain are external infrastructure, not StarsVPN chains.

## 4. Design

### 4.1 Position in the system

The L1 is the **settlement and coordination spine** of StarsVPN. It never carries VPN traffic. All
application contracts (registry, staking, marketplace, escrow, settlement, rewards, treasury,
governance, ZK verifier interface) live on this one chain.

```mermaid
flowchart TB
    subgraph PN["Primary Network - external"]
        PCH["P-Chain"]
    end
    subgraph L1N["StarsVPN L1 nodes"]
        AG["AvalancheGo validator - tracks P-Chain"]
        NR["Non-validator RPC and archive nodes"]
    end
    SEVM["Subnet-EVM - only VM"]
    subgraph APPS["On-chain applications"]
        REG["Registry, staking, marketplace"]
        SET["Escrow, settlement, rewards, treasury, governance"]
        VMR["ValidatorManager"]
    end
    PCH -->|L1 and validator registration| AG
    AG -->|executes| SEVM
    SEVM --> APPS
    NR -->|JSON-RPC| SEVM
    VMR -.->|two-phase via Warp| PCH
```

### 4.2 AvalancheGo node roles for the L1

- **L1 validator node:** runs AvalancheGo with the StarsVPN Subnet-EVM as its (only) VM. It
  participates in L1 consensus, and — as required by the L1 architecture — tracks the Primary Network
  (in particular the P-Chain) so it can validate Warp messages involved in validator-set management.
- **RPC / archive node:** a non-validating AvalancheGo node serving JSON-RPC (`eth` namespace via
  Subnet-EVM). Clients, directories, and explorers talk to these endpoints; private keys never live on
  public RPC infrastructure.
- **P-Chain side:** the P-Chain itself is maintained by Primary Network validators — external
  infrastructure. StarsVPN does not operate the P-Chain; it registers into it.

### 4.3 P-Chain relationship (external infrastructure)

The L1 is registered on the P-Chain and pays continuous P-Chain operational fees in **AVAX**. Amounts
are read from live fee parameters at runtime — never hardcoded, and L1 validators are *not* subject
to the 2,000-AVAX Primary Network validator stake requirement. Validator-set changes flow through
the ACP-99 contract pair: the L1-side `ValidatorManager` and the P-Chain-side counterpart coordinate
**two-phase registration and removal via Warp messages** (pending → validated on both chains).
See [../blockchain/p-chain.md](../blockchain/p-chain.md) and
[../blockchain/warp-messaging.md](../blockchain/warp-messaging.md).

### 4.4 What lives on the L1 vs what does not

| On the L1 | Never on the L1 |
|---|---|
| Provider registry, roles, stakes, reputation anchors | VPN packet traffic of any kind |
| Marketplace quotes/eligibility state | Client IP addresses, DNS queries, browsing destinations |
| STV escrow, batch settlement, refunds, dispute outcomes | Complete routes or per-circuit session records |
| Rewards, treasury, governance, timelock, emergency pause | Node private keys or client keys |
| ValidatorManager state (L1 side), Warp message records | Directory snapshot bodies (only their anchors) |
| ZK verifier interface and verified proof results | Raw usage receipts (batched aggregates only) |

The rule "forwarding never requires a per-packet blockchain RPC" is a hard architectural invariant:
nodes cache eligibility and authorization at circuit setup and settle later in batches
([data-plane.md](data-plane.md), [settlement-plane.md](settlement-plane.md)).

### 4.5 Relation to the blockchain documentation set

Detailed, L1-specific topics live in the [../blockchain/](../blockchain/overview.md) documentation set:
[overview.md](../blockchain/overview.md) · [l1-deployment.md](../blockchain/l1-deployment.md) ·
[genesis.md](../blockchain/genesis.md) · [subnet-evm.md](../blockchain/subnet-evm.md) ·
[native-stv.md](../blockchain/native-stv.md) · [gas-and-fees.md](../blockchain/gas-and-fees.md) ·
[consensus.md](../blockchain/consensus.md) · [validator-manager.md](../blockchain/validator-manager.md) ·
[p-chain.md](../blockchain/p-chain.md) · [warp-messaging.md](../blockchain/warp-messaging.md) ·
[rpc.md](../blockchain/rpc.md) · [upgrades.md](../blockchain/upgrades.md) · [recovery.md](../blockchain/recovery.md).
This document owns the system-level placement decisions; those documents own the configuration detail.

## 5. Dependencies

- Upstream: AvalancheGo, Subnet-EVM, `icm-contracts` (ACP-99), Warp, P-Chain transaction formats.
- STV supply rules: all 21,000,000 STV exist at genesis in on-chain pools; no minting precompile;
  a supply-invariant test is mandatory ([../blockchain/genesis.md](../blockchain/genesis.md)).
- Chain ID **42661 is a candidate** and must be finalized in genesis before any public deployment.

## 6. Security assumptions

- The L1's security is its own validator set's; StarsVPN does **not** inherit Primary Network
  security properties (finality, censorship resistance, stake distribution).
- Warp message validation is assumed correct per upstream implementation; the two-phase protocol
  prevents unilateral validator-set manipulation by either side.
- Genesis and fee configuration are reproducible and reviewable before deployment.

## 7. Limitations

- ValidatorManager staking-manager choice (`NativeTokenStakingManager`) is a **candidate**, gated on
  the actual upstream interface — unsupported interfaces must not be invented.
- A small sovereign validator set carries elevated collusion/censorship risk early on.
- P-Chain availability is an external dependency for validator-set changes (not for VPN forwarding).

## 8. Test requirements

Genesis and chain-ID validation; supply invariant over full vesting schedules; two-phase validator
registration/removal against a local P-Chain simulation and Fuji; Warp message acceptance/rejection
cases; RPC compatibility matrix; P-Chain disconnection drills (see [../testing/blockchain-testing.md](../testing/blockchain-testing.md),
[../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** — the L1 is fully designed, not built or deployed. No network exists; no Fuji or
mainnet deployment has occurred; no benchmark has been run. Staking-manager integration detail is
**PROPOSED** pending upstream interface confirmation.

## 10. Related documents

- [system-overview.md](system-overview.md) · [evm.md](evm.md) · [settlement-plane.md](settlement-plane.md)
- [../validators/overview.md](../validators/overview.md) — L1 validator lifecycle and AVAX fee operations
- [../blockchain/overview.md](../blockchain/overview.md) — blockchain documentation set
- [../adr/0001-avalanche-l1-selection.md](../adr/0001-avalanche-l1-selection.md),
  [../adr/0004-validator-management.md](../adr/0004-validator-management.md),
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
