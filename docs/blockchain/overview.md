# Blockchain Layer Overview — The StarsVPN L1 at a Glance

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2

## 1. Purpose

Give the one-page picture of the StarsVPN blockchain layer: exactly one sovereign Avalanche L1, its
execution VM, its native coin, its validator management model, and its relationship to Avalanche
external infrastructure. This file is also the index of the `docs/blockchain/` directory.

## 2. Scope

The L1 as a whole and the directory index. Each topic is owned by its own file below; this overview
never overrides them. VPN-plane rules (what may never go on-chain) are owned by
[ADR-0019](../adr/0019-blockchain-vpn-separation.md) and
[../architecture/avalanche-l1.md](../architecture/avalanche-l1.md).

## 3. Background & research

StarsVPN uses the ACP-77 sovereign-L1 architecture: one application chain run by AvalancheGo with
Subnet-EVM as its only VM, its own validator set and economics, its own native gas asset, and
validator-set coordination with the Avalanche P-Chain through the official ACP-99
`ValidatorManager` pattern and Warp messaging. The Primary Network and P-Chain are external
infrastructure that StarsVPN registers into — they are not StarsVPN chains. This design is fixed by
[ADR-0001](../adr/0001-avalanche-l1-selection.md) (L1 model),
[ADR-0002](../adr/0002-subnet-evm-selection.md) (VM) and
[ADR-0003](../adr/0003-native-stv-architecture.md) (native coin).

## 4. Design

### 4.1 Quick facts

| Property | Value | Status |
|---|---|---|
| Chain model | Exactly one sovereign Avalanche L1 (no second StarsVPN chain) | fixed by master spec |
| Execution VM | Subnet-EVM — the only VM; no custom VM | fixed by master spec |
| Native coin | STV, 18 decimals, gas asset of the chain | fixed by master spec |
| Maximum supply | 21,000,000 STV, all created at genesis in on-chain pools | hard invariant |
| Genesis allocation | 7 pool allocation (percentages in [genesis.md](genesis.md)) | candidate |
| Chain ID | `42661` (`0xa6a5`) | **candidate** — final in genesis before any public deployment |
| Minting precompile | Not enabled — no mint authority anywhere | fixed by master spec |
| Validator management | Official ACP-99 `ValidatorManager` (icm-contracts), two-phase lifecycle, Warp coordination | PROPOSED |
| Staking manager | `NativeTokenStakingManager` — native STV staking | candidate, gated on the actual pinned upstream interface ([ADR-0005](../adr/0005-native-staking-manager.md)) |
| Consensus | Avalanche Snowman consensus as implemented by the pinned AvalancheGo release | PROPOSED |
| Gas | Subnet-EVM fee configuration, STV-denominated, defined in genesis | candidate values in [gas-and-fees.md](gas-and-fees.md) |
| P-Chain fees | Continuous AVAX operational fees; amounts read from live parameters at runtime | runtime-dependent |
| Primary Network stake | The 2,000 AVAX requirement does **not** apply to L1 validators | fixed by master spec |

### 4.2 System placement

```mermaid
flowchart LR
    C["VPN clients and nodes"] -->|"settlement only: escrow, stakes, settlement batches"| L1["StarsVPN L1 - AvalancheGo + Subnet-EVM"]
    L1 -->|"ValidatorManager - two-phase registration and removal"| W["Warp messages"]
    W <-->|"external infrastructure"| P["Avalanche P-Chain"]
```

The L1 is the settlement and coordination spine. VPN traffic, per-packet metadata, client IPs and
routes never go on-chain; packet forwarding never requires a per-packet RPC call.

### 4.3 Directory index

| File | Owns |
|---|---|
| [overview.md](overview.md) | This overview and directory index |
| [l1-deployment.md](l1-deployment.md) | Design-level L1 deployment runbook; environment separation |
| [genesis.md](genesis.md) | Subnet-EVM genesis structure; STV allocation (exact wei); supply invariant |
| [genesis-config.md](genesis-config.md) | Genesis parameter register, open-decisions register, release-triplet record, reproducible-build policy |
| [subnet-evm.md](subnet-evm.md) | Subnet-EVM pinning, upgrade tracking, precompile usage, compatibility policy |
| [native-stv.md](native-stv.md) | STV as native coin: supply policy, pool emissions, burns, wrapped-STV rules |
| [gas-and-fees.md](gas-and-fees.md) | Fee configuration, candidate initial values, fee revenue policy, monitoring |
| [consensus.md](consensus.md) | Snowman consensus, finality model, small-validator-set implications |
| [validator-manager.md](validator-manager.md) | ACP-99 ValidatorManager: two-phase lifecycle, Warp message flow, staking manager |
| [p-chain.md](p-chain.md) | P-Chain registration, AVAX operational fees, runway monitoring, edge cases |
| [warp-messaging.md](warp-messaging.md) | Warp message structure, lifecycle, security model |
| [rpc.md](rpc.md) | RPC endpoints, public/private policy, archival nodes, wallet onboarding parameters |
| [upgrades.md](upgrades.md) | Genesis-based upgrade configuration, coordinated upgrade process, rollback planning |
| [recovery.md](recovery.md) | Node snapshots, chain restore, validator key hygiene, incident and governance escalation |

## 5. Dependencies

- Upstream: AvalancheGo, Subnet-EVM, `icm-contracts` (ACP-99), Warp, P-Chain transaction formats.
- Canonical parameters: [SPEC-CANON.md](../../SPEC-CANON.md) §2 (chain, STV, validator management).
- Everything here is design-stage: no release triplet has been pinned for a public deployment and
  no network exists.

## 6. Security assumptions

- L1 security is its own validator set's; StarsVPN does **not** inherit Primary Network security.
- Warp verification follows the official upstream implementation; forged validator-set messages
  require P-Chain signing power.
- Genesis and fee configuration are reproducible and reviewable before deployment.

## 7. Limitations

- A small early validator set carries elevated collusion and censorship risk (see
  [consensus.md](consensus.md)).
- P-Chain liveness is an external dependency for validator-set changes (never for VPN forwarding).
- All economic values (allocation, fees, minimums) are candidate parameters pending simulation and
  governance ratification.

## 8. Test requirements

Reproducible genesis build; supply invariant (alloc sums to exactly 21,000,000 × 10^18 wei); supply
invariant over full pool release schedules; two-phase validator lifecycle against a local P-Chain
simulation and Fuji; fee-configuration sanity tests in STV units; RPC compatibility matrix;
environment-separation checks (no production keys outside production).

## 9. Implementation status

**PROPOSED** — the blockchain layer is fully designed, not built. No L1 exists, no genesis is
published, nothing is deployed, audited, or benchmarked. The staking-manager integration is
**PROPOSED** pending upstream interface verification (`NativeTokenStakingManager` is a candidate).

## 10. Related documents

- [../architecture/avalanche-l1.md](../architecture/avalanche-l1.md) · [../architecture/evm.md](../architecture/evm.md)
- [ADR-0001 — Sovereign Avalanche L1 selection](../adr/0001-avalanche-l1-selection.md) ·
  [ADR-0002 — Subnet-EVM selection](../adr/0002-subnet-evm-selection.md) ·
  [ADR-0003 — Native STV architecture](../adr/0003-native-stv-architecture.md) ·
  [ADR-0004 — Validator management](../adr/0004-validator-management.md) ·
  [ADR-0005 — Native staking manager](../adr/0005-native-staking-manager.md) ·
  [ADR-0019 — Blockchain/VPN plane separation](../adr/0019-blockchain-vpn-separation.md)
- [../validators/overview.md](../validators/overview.md) — validator lifecycle and operations detail
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2 · [../SPEC.md](../SPEC.md) Parts II–III

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
