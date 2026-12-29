# Avalanche L1 Diagram — Chain Structure and P-Chain Relationship

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2

## 1. Purpose and scope

The structure of the single sovereign StarsVPN L1: AvalancheGo node roles, Subnet-EVM as the only
execution VM, native STV, the on-chain application set, and the ACP-99 validator manager's two-phase
relationship with the external P-Chain over Warp messaging.

## 2. L1 structure

```mermaid
flowchart TB
    PCH["P-Chain - external Avalanche infrastructure"]
    subgraph NODES["StarsVPN L1 nodes - AvalancheGo"]
        VAL["Validator node - L1 consensus, tracks the P-Chain"]
        RPCN["RPC and archive nodes - JSON-RPC, hold no keys"]
    end
    SEVM["Subnet-EVM - the only execution VM"]
    STV["Native STV - 21,000,000 max supply, all at genesis, no minting precompile"]
    subgraph APPS["On-chain applications"]
        VMR["ValidatorManager, ACP-99, plus native staking manager candidate"]
        CORE["Registry, staking, marketplace, escrow, vouchers, settlement, rewards, treasury, governance"]
        AGIL["ERC-1271 adapter and ZK verifier interface - the two agility seams"]
    end

    PCH -->|"L1 registration, continuous AVAX operational fees"| VAL
    VAL -->|"executes blocks"| SEVM
    RPCN -->|"serves eth namespace JSON-RPC"| SEVM
    SEVM -->|"native gas asset"| STV
    SEVM --> VMR
    SEVM --> CORE
    SEVM --> AGIL
```

## 3. P-Chain registration relationship (two-phase, Warp)

```mermaid
sequenceDiagram
    participant Op as Operator
    participant VM as ValidatorManager on the L1
    participant PC as P-Chain, external
    participant Nw as L1 validator set
    Op->>VM: initializeValidatorRegistration with stake and weight
    VM->>PC: P-Chain validator-addition transaction is submitted
    PC-->>VM: Warp message attests the confirmed P-Chain registration
    VM->>VM: Verify Warp signatures, finalize registration
    VM-->>Nw: Validator active with weight, churn limits respected
    Note over Op,Nw: Removal mirrors the pattern in reverse: L1-side initiation, P-Chain removal transaction, Warp attestation, completion, unbonding, withdrawal
```

## 4. What the diagrams show

StarsVPN runs exactly one sovereign Avalanche L1 built on AvalancheGo + Subnet-EVM (ACP-77
architecture). Validators run AvalancheGo with Subnet-EVM as the only VM and track the P-Chain so they
can validate the Warp messages involved in validator-set management; non-validating RPC and archive
nodes serve JSON-RPC and never hold private keys. STV is the native coin (18 decimals, 21,000,000
hard cap, all minted at genesis into pools, no minting precompile — emissions are scheduled releases,
and a supply-invariant test is mandatory). All application contracts (registry, staking, marketplace,
escrow, vouchers, settlement, rewards, treasury, governance) plus the ACP-99 ValidatorManager live on
this one chain; the ERC-1271 adapter and the ZK verifier interface are the only deliberately pluggable
seams. The second diagram shows the two-phase ACP-99 handshake: the L1-side manager records a pending
registration, the P-Chain transaction confirms, a Warp message attests it, and only after on-chain Warp
verification does the validator become active — forged or replayed additions fail. Removal mirrors
registration. The P-Chain is external infrastructure: StarsVPN registers into it and pays continuous
AVAX operational fees read from live parameters at runtime (never hardcoded, and the 2,000 AVAX
Primary Network stake rule does not apply to L1 validators). The staking manager shown
(`NativeTokenStakingManager`) is the preferred candidate, subject to the actual upstream icm-contracts
interface. Chain ID 42661 is a candidate to be finalized in genesis before any public deployment. The
L1 does not inherit Primary Network security; a small early validator set is a standing,
honestly-acknowledged risk.

## 5. Related documents

- [../architecture/avalanche-l1.md](../architecture/avalanche-l1.md) — authoritative L1 placement decisions
- [../blockchain/validator-manager.md](../blockchain/validator-manager.md) · [../blockchain/p-chain.md](../blockchain/p-chain.md) · [../blockchain/warp-messaging.md](../blockchain/warp-messaging.md) · [../blockchain/subnet-evm.md](../blockchain/subnet-evm.md) · [../blockchain/genesis.md](../blockchain/genesis.md) · [../blockchain/native-stv.md](../blockchain/native-stv.md)
- [../validators/lifecycle.md](../validators/lifecycle.md) · [../validators/avax-fees.md](../validators/avax-fees.md)
- [../adr/0001-avalanche-l1-selection.md](../adr/0001-avalanche-l1-selection.md) · [../adr/0002-subnet-evm-selection.md](../adr/0002-subnet-evm-selection.md) · [../adr/0004-validator-management.md](../adr/0004-validator-management.md) · [../adr/0005-native-staking-manager.md](../adr/0005-native-staking-manager.md) · [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)
- Companion packs: [validator-lifecycle.md](validator-lifecycle.md) · [evm.md](evm.md) · [upgrade-process.md](upgrade-process.md)

## 6. Test requirements

Genesis validation (chain ID, allocation sums), the STV supply invariant across vesting schedules, the
full two-phase lifecycle against a local P-Chain simulator, and Warp forgery/replay rejection —
detailed in [../testing/blockchain-testing.md](../testing/blockchain-testing.md) and
[../testing/validator-testing.md](../testing/validator-testing.md).

## 7. Implementation status

**PROPOSED** — the L1 is fully designed; no network exists, nothing is deployed, audited, or
benchmarked. Staking-manager integration is gated on the upstream icm-contracts interface; chain ID is
a candidate ([SPEC-CANON.md](../../SPEC-CANON.md) §2).

## 8. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
