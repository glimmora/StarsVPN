# Tokenomics Overview — STV Roles, Supply, Allocation, and Reading Map

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose

Give the complete map of StarsVPN tokenomics in one page: every role STV plays, the supply model,
the candidate genesis allocation, and the index of the tokenomics corpus. Every economic number
here is a **candidate parameter** pending governance ratification
([SPEC-CANON.md](../../SPEC-CANON.md) §0, §7); none is a commitment, a price prediction, or a
yield promise.

## 2. Scope

The `docs/tokenomics/` directory as a whole. Chain-level monetary mechanics are
[../blockchain/native-stv.md](../blockchain/native-stv.md) and
[../blockchain/genesis.md](../blockchain/genesis.md); settlement machinery is
[../architecture/settlement-plane.md](../architecture/settlement-plane.md). In any conflict,
[SPEC-CANON.md](../../SPEC-CANON.md) wins.

## 3. Background & research

STV is the native coin of the single StarsVPN L1: 18 decimals, maximum supply 21,000,000 STV, all
created at genesis into on-chain pools, no minting precompile
([ADR-0003](../adr/0003-native-stv-architecture.md)). Because gas, validator stake, provider
collateral, and client payment are the same asset, one economic design must serve consensus
security, marketplace admission, and payments simultaneously. That is why this corpus carries
candidate values and explicit open questions rather than forecasts: no economic simulation has
been run, and anything marked future work stays future work until it is actually performed.

## 4. Design

### 4.1 STV role inventory

| Role | Who uses it | Detailed in |
|---|---|---|
| Gas for every L1 transaction | all users | [../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md) |
| Validator staking | L1 validators | [staking-economics.md](staking-economics.md) |
| Provider collateral, tiered | VPN providers | [staking-economics.md](staking-economics.md) |
| Client service payments | VPN clients | [fee-distribution.md](fee-distribution.md) |
| Session escrow | clients and circuit providers | [fee-distribution.md](fee-distribution.md) |
| Marketplace operation | capacity and price advertisement | [../contracts/marketplace.md](../contracts/marketplace.md) |
| Provider settlement and rewards | providers | [provider-incentives.md](provider-incentives.md) |
| Validator rewards | validators | [validator-rewards.md](validator-rewards.md) |
| Governance | parameter control | [governance.md](governance.md) |
| Treasury operations | funded public work | [treasury.md](treasury.md) |

### 4.2 Supply model

- **21,000,000 STV hard cap**, all created at genesis; no mint path exists anywhere — enforcement
  is structural, not policy ([supply.md](supply.md)).
- Emissions are scheduled releases from the genesis pools only; circulating supply at any time is
  a pure function of published schedules ([emissions.md](emissions.md)).
- Burns: none at genesis; only governance-defined mechanisms may ever destroy STV
  ([supply.md](supply.md) §4.3).
- Binding honesty rules: no guaranteed yields, no hidden inflation, no double-counting of
  emission and fee rewards ([SPEC-CANON.md](../../SPEC-CANON.md) §7).

### 4.3 Allocation summary (candidate)

| Pool | Share | STV | Detailed in |
|---|---|---|---|
| Provider rewards | 40% | 8,400,000 | [provider-incentives.md](provider-incentives.md) |
| Ecosystem & community | 15% | 3,150,000 | [allocation.md](allocation.md) |
| Treasury | 15% | 3,150,000 | [treasury.md](treasury.md) |
| Team & contributors | 12% | 2,520,000 | [vesting.md](vesting.md) |
| Early community | 10% | 2,100,000 | [vesting.md](vesting.md) |
| Liquidity | 5% | 1,050,000 | [allocation.md](allocation.md) |
| Security & research | 3% | 630,000 | [allocation.md](allocation.md) |
| **Total** | **100%** | **21,000,000** | [../blockchain/genesis.md](../blockchain/genesis.md) §4.2 |

The wei-exact table is fixed in [../blockchain/genesis.md](../blockchain/genesis.md) §4.2; this
directory stays consistent with it.

### 4.4 Service-fee flow at a glance

```mermaid
flowchart LR
  Cl[Client escrow lock] --> St[Verified batch settlement]
  St --> Pr[Provider share 85 percent]
  St --> Tr[Treasury 7 percent]
  St --> Va[Validator rewards 3 percent]
  St --> Se[Security reserve 3 percent]
  St --> Ec[Ecosystem 2 percent]
  Pr --> En[Entry sub share 20]
  Pr --> Mi[Middle sub share 25]
  Pr --> Ex[Exit sub share 55]
```

The provider share is sub-split by role (candidate): entry 20% / middle 25% / exit 55% **of the
85% provider share**. End-to-end mechanics: [fee-distribution.md](fee-distribution.md).

### 4.5 Corpus index

| Document | Covers |
|---|---|
| [supply.md](supply.md) | cap invariant, pool releases, burn policy, supply monitoring |
| [allocation.md](allocation.md) | full allocation table, per-bucket rationale, ratification status |
| [vesting.md](vesting.md) | team cliff + linear schedule, early community policy, pool schedules |
| [emissions.md](emissions.md) | releases as the only emission path, curve options, accounting |
| [staking-economics.md](staking-economics.md) | validator vs provider staking, tier Sybil-cost analysis |
| [provider-incentives.md](provider-incentives.md) | 85% share, role sub-split, revenue drivers, anti-gaming |
| [validator-rewards.md](validator-rewards.md) | 3% fee share, open emission tranche, sustainability framework |
| [treasury.md](treasury.md) | treasury sources, permitted uses, transparency, sale policy |
| [fee-distribution.md](fee-distribution.md) | end-to-end fee mechanics, price composition, quote transparency |
| [governance.md](governance.md) | governed parameters, launch posture, progressive decentralization |

## 5. Dependencies

Genesis and pool contracts ([../blockchain/genesis.md](../blockchain/genesis.md)); settlement
contracts ([ADR-0017](../adr/0017-escrow-and-settlement.md)); the upstream staking manager
([ADR-0005](../adr/0005-native-staking-manager.md)); the governance process
([governance.md](governance.md)).

## 6. Security assumptions

Supply security is structural (no mint path exists); pool release logic is privileged code under
the multisig + timelock launch posture ([SPEC-CANON.md](../../SPEC-CANON.md) §10). Economic
security parameters remain candidate until simulated and ratified.

## 7. Limitations

No simulation, audit, benchmark, or deployment exists. The allocation requires governance
ratification before mainnet genesis; every schedule and split in this corpus is a modeling
input, not a commitment. Validator-reward sizing has a `RESEARCH REQUIRED` element
([validator-rewards.md](validator-rewards.md)).

## 8. Test requirements

Index-level: the authoritative invariant suites are referenced per document; the cross-cutting
supply invariant is [supply.md](supply.md) §4.4 and
[../testing/invariant-testing.md](../testing/invariant-testing.md).

## 9. Implementation status

**PROPOSED** — the tokenomics corpus is a design deliverable; nothing in it is implemented,
simulated, audited, or deployed (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [supply.md](supply.md) · [allocation.md](allocation.md) · [vesting.md](vesting.md) ·
  [emissions.md](emissions.md) · [staking-economics.md](staking-economics.md)
- [provider-incentives.md](provider-incentives.md) · [validator-rewards.md](validator-rewards.md) ·
  [treasury.md](treasury.md) · [fee-distribution.md](fee-distribution.md) ·
  [governance.md](governance.md)
- [../blockchain/native-stv.md](../blockchain/native-stv.md) ·
  [../blockchain/genesis.md](../blockchain/genesis.md) ·
  [../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)
- [ADR-0003](../adr/0003-native-stv-architecture.md) ·
  [ADR-0006](../adr/0006-provider-staking.md) ·
  [ADR-0017](../adr/0017-escrow-and-settlement.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §7 · [../SPEC.md](../SPEC.md) Part III, Part XI

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- VPN0 paper — https://arxiv.org/abs/1910.00159
- Tor specifications — https://spec.torproject.org/
