# Native STV — The L1's Native Coin

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose

Define STV as the **native coin** of the StarsVPN L1: why it is not an ERC-20, the supply
invariant, pool-based emissions, the burn policy, the governance gate on wrapped STV, and what a
native asset means for client UX.

## 2. Scope

The monetary architecture of STV at the chain level. The decision record is
[ADR-0003](../adr/0003-native-stv-architecture.md); the wei-exact allocation is
[genesis.md](genesis.md); economic modeling (vesting curves, emission rates, splits) lives in
[../tokenomics/supply.md](../tokenomics/supply.md) and siblings.

## 3. Background & research

On any EVM chain, gas must be paid in the native asset class. If STV were only an ERC-20, the chain
would need a *different* native asset for gas — a dual-asset design with conversion friction,
split liquidity, and an approval surface between validators, providers, and clients and their
stakes, collateral, escrow, and fees. The master spec therefore forbids implementing STV "merely
as an ERC-20", and fixes the supply policy instead: all 21,000,000 STV exist at genesis in on-chain
pools; no minting precompile is enabled; emissions are scheduled releases from those pools; a
supply invariant test is mandatory. Native-token staking managers on Avalanche L1s operate on the
chain's own native asset, which keeps validator stake in the same asset as fees and collateral
([ADR-0005](../adr/0005-native-staking-manager.md)).

## 4. Design

### 4.1 Why native coin, not ERC-20

| Aspect | Native STV | ERC-20 STV (rejected) |
|---|---|---|
| Gas | STV pays gas directly — one asset | second asset needed for gas + permanent conversion friction |
| Staking/collateral | value transfers, no approvals | `approve`/`transferFrom` surface on every stake, escrow, and settlement |
| Escrow funding | direct balance operations | extra token-layer round trips per session |
| Audit surface | chain-level (upstream Subnet-EVM) | token contract + allowance logic must be audited forever |
| Supply accounting | genesis alloc + balances — verifiable with a read-only node | token state + native gas asset must be reasoned about separately |

### 4.2 Supply invariant (hard)

- Maximum supply: **21,000,000 STV = 21,000,000 × 10^18 wei**, all created at genesis.
- **No minting precompile is enabled** — no mint authority exists anywhere in the system.
- Invariant: `sum(all balances, including pools) + sum(explicitly burned amounts) ≤
  21,000,000 × 10^18 wei`, with total-ever-created equal to the genesis amount. Circulating supply
  at any future time is a pure function of the published pool release schedules — verifiable by
  anyone with a read-only RPC node ([genesis.md](genesis.md)).
- A mandatory invariant test runs in CI against the built genesis and across the full emission
  schedule ([../testing/invariant-testing.md](../testing/invariant-testing.md)).

### 4.3 Pool-based emissions

Emissions are **scheduled releases from genesis pools**, never mints:

| Pool (candidate share) | Mechanism |
|---|---|
| Provider rewards 40% | released per the published reward schedule to the provider reward distributor |
| Ecosystem & community 15% | grants/programs under documented authorization |
| Treasury 15% | parameter-controlled drawdowns via governance timelock |
| Team & contributors 12% | vesting contracts with published cliff/linear schedule |
| Early community 10% | distribution schedule fixed in the pool contract |
| Liquidity 5% | released per the liquidity plan |
| Security & research 3% | bug bounty and research funding schedule |

Release transactions are ordinary transactions from pool contracts under the immutable-first,
documented-authorization policy of `SPEC-CANON.md` §10. Validator rewards (3% of service fees plus a
governance-defined emission tranche) flow from these pools; no emission is double-counted with fee
rewards, and no guaranteed yield is promised (`SPEC-CANON.md` §7).

### 4.4 Burns

- No burn mechanism is configured at genesis.
- Only **defined mechanisms** may ever remove STV from existence: a governance-approved,
  timelocked change to fee handling (e.g., a fee-burn direction), or an explicitly designed
  contract-level burn path ratified by governance. Sending STV to an address without a known key is
  *loss*, not burn, and is not counted as one.
- Any burn policy change is a governance decision — never an operator action.

### 4.5 Wrapped STV

A wrapped-STV representation (WSTV or similar) is **out of scope until separately proposed through
governance** (`SPEC-CANON.md` §2). Until such a proposal exists, documentation must not describe
wrapped STV as part of the design, and staking managers must not assume an ERC-20 interface.

### 4.6 Client UX of a native asset

- One balance is both gas and payment money: a client with STV can pay for VPN service and the
  transaction fees with the same asset — no approve flow to fund escrow
  ([../payments/escrow.md](../payments/escrow.md)).
- Wallets display STV as the native currency of chain `42661` (candidate): name StarsVPN, symbol
  STV, 18 decimals ([rpc.md](rpc.md)).
- Wallet security tiers (`CLASSICAL` / `HYBRID` / `POST-QUANTUM SMART ACCOUNT`) are displayed
  independently of the asset and never inferred from address usage (`SPEC-CANON.md` §3);
  a classical EOA holding STV is **not** post-quantum secure and is labeled as such.

## 5. Dependencies

Subnet-EVM native-asset configuration ([subnet-evm.md](subnet-evm.md)); pool/vesting contract
design ([../tokenomics/](../tokenomics/overview.md)); staking manager
([validator-manager.md](validator-manager.md)); payments plane ([../payments/overview.md](../payments/overview.md)).

## 6. Security assumptions

- No key compromise short of chain takeover can increase supply: minting simply does not exist.
- Pool *release* logic is privileged code and follows the multisig + timelock launch posture of
  `SPEC-CANON.md` §10.

## 7. Limitations

- Allocation percentages and release schedules are candidate parameters pending governance
  ratification and tokenomics simulation.
- The validator emission tranche remains an open tokenomics question to be resolved by simulation
  before mainnet (`SPEC-CANON.md` §7).

## 8. Test requirements

Genesis alloc-sum = exactly 21,000,000 × 10^18 wei; supply invariant across the full vesting
schedule; negative tests (every mint-style path reverts); pool release tests against the published
schedules; escrow funding without token approvals; burn-accounting consistency (loss is not burn).

## 9. Implementation status

**PROPOSED** — the monetary architecture is decided ([ADR-0003](../adr/0003-native-stv-architecture.md),
accepted for v0.1.0) but nothing exists on a network: no genesis, no pools, no invariant test run.

## 10. Related documents

- [overview.md](overview.md) · [genesis.md](genesis.md) · [gas-and-fees.md](gas-and-fees.md) ·
  [validator-manager.md](validator-manager.md)
- [../tokenomics/supply.md](../tokenomics/supply.md) · [../tokenomics/vesting.md](../tokenomics/vesting.md) ·
  [../tokenomics/emissions.md](../tokenomics/emissions.md) · [../tokenomics/treasury.md](../tokenomics/treasury.md)
- [../payments/escrow.md](../payments/escrow.md) · [../clients/wallet-integration.md](../clients/wallet-integration.md)
- [ADR-0003 — Native STV architecture](../adr/0003-native-stv-architecture.md) ·
  [ADR-0005 — Native staking manager](../adr/0005-native-staking-manager.md) ·
  [ADR-0006 — Provider staking](../adr/0006-provider-staking.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §7 · [../SPEC.md](../SPEC.md) Part III

## 11. References

- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
