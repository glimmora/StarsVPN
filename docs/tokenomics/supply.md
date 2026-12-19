# Supply Architecture — The 21M Cap, Pools, Burns, and Monitoring

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose

Specify how STV supply is created, bounded, released, and monitored: the 21,000,000 STV cap
invariant and its on-chain enforcement, pool-based emissions, the burn policy, supply
monitoring, and the short list of things that can never change without a consensus-rule change.

## 2. Scope

Supply mechanics only. Bucket rationale is [allocation.md](allocation.md); release timing is
[vesting.md](vesting.md) and [emissions.md](emissions.md); the wei-exact genesis table is
[../blockchain/genesis.md](../blockchain/genesis.md) §4.2; the native-coin decision record is
[ADR-0003](../adr/0003-native-stv-architecture.md).

## 3. Background & research

[ADR-0003](../adr/0003-native-stv-architecture.md) fixes the supply policy: all STV exists at
genesis in on-chain pools, no minting precompile is enabled, emissions are scheduled releases,
and a supply invariant test is mandatory. The design deliberately rejects any mint authority: a
mint precompile under multisig or DAO control is a permanent honeypot and a hidden-inflation
vector, with no offsetting benefit once emissions can be expressed as pool releases. A fully
pre-allocated supply makes circulating supply at any future time a **pure function of published
schedules**, verifiable by anyone with a read-only RPC node — the smallest possible surprise
surface for a monetary base.

## 4. Design

### 4.1 The cap invariant and how it is enforced

- Total ever created: **21,000,000 STV = 21000000000000000000000000 wei**, exactly, at genesis.
- Enforcement is **structural, not policy**: the native-minter precompile sections are disabled
  in the genesis configuration ([../blockchain/genesis.md](../blockchain/genesis.md) §4.3), so
  no address, key, contract, or governance body has a callable path that increases total supply.
- Invariant: `sum(all balances, pools included) + sum(approved burns) ≤ 21,000,000 × 10^18 wei`,
  with total-ever-created equal to the genesis amount, permanently.

### 4.2 Pool-based emissions

All 21,000,000 STV are allocated at genesis to pool contracts with published release policies
(the seven pools in [allocation.md](allocation.md) §4.1). An emission is an ordinary transfer
**out of a pool** under its documented authorization — vesting streams, reward-distributor
releases, treasury drawdowns, grant executions. Nothing else can put STV into circulation, and
no release can exceed its pool's genesis balance; release logic is privileged code under the
multisig + timelock launch posture ([SPEC-CANON.md](../../SPEC-CANON.md) §10).

### 4.3 Burn policy

- No burn mechanism is configured at genesis.
- Only a **governance-defined mechanism** may ever remove STV from existence — for example a
  ratified fee-burn direction ([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)
  §4.3) or an explicitly designed, timelocked contract burn path. Never an operator action.
- Sending STV to an address without a known key is **loss, not burn**, and is accounted as such.
- Burn accounting keeps the invariant auditable at all times:
  `circulating + pools + approved burns = 21,000,000 STV`.

### 4.4 Supply monitoring

- Identities: `circulating(t) = Σ pool releases through time t`;
  `pools(t) = 21,000,000 − circulating(t) − approved burns(t)`.
- Anyone can recompute both sides from a read-only node plus the published schedules; the
  monitoring stack displays emitted, remaining, and burned series as public dashboards
  (candidate cadence, [../operations/monitoring.md](../operations/monitoring.md)).
- Every release is an on-chain transaction from a known pool address, so any divergence between
  schedule and actuals is a public, alertable anomaly rather than a silent drift.
- The precise **circulating-supply definition** (excluding pool balances, locked stakes, escrow)
  is a candidate metric-definition question to be fixed before launch dashboards ship.

### 4.5 What can never change without a consensus-rule change

| Item | Why parameter governance cannot change it |
|---|---|
| The 21,000,000 cap | no mint path exists; raising it means re-enabling minting — a Subnet-EVM network upgrade, not a parameter vote |
| The no-minting property | the precompile is disabled in genesis configuration; re-enabling is a network upgrade |
| The genesis allocation | balances are genesis state; retroactive alteration is impossible without a network upgrade |
| Burn-accounting rules | part of the invariant definition; loss is never counted as burn |

[Governance](governance.md) can change **schedules and splits inside ratified envelopes**; it
cannot touch the rules above. That separation — parameter space versus consensus space — is the
core supply guarantee.

## 5. Dependencies

Reproducible genesis build ([../blockchain/genesis.md](../blockchain/genesis.md)); pool and
vesting contracts ([vesting.md](vesting.md)); the invariant test suite
([../testing/invariant-testing.md](../testing/invariant-testing.md)).

## 6. Security assumptions

No key compromise short of chain takeover can increase supply — minting does not exist to call.
Pool *release* code is the privileged surface and is fully documented, timelocked at launch, and
progressively decentralized ([governance.md](governance.md)).

## 7. Limitations

Allocation percentages and release schedules are candidate parameters pending ratification and
simulation. No genesis artifact exists; no invariant test has been run against any network.

## 8. Test requirements

Alloc-sum test (exactly 21000000000000000000000000 wei); mint-negative tests (every
supply-increasing path reverts; native-minter sections absent from the built artifact); supply
invariant asserted across the full release schedule on a forked local network; burn-accounting
consistency (loss is not burn); pool-balance non-negativity under schedule replay.

## 9. Implementation status

**PROPOSED** — the supply architecture is decided at the ADR level
([ADR-0003](../adr/0003-native-stv-architecture.md)); no genesis has been built, no pool is
deployed, and no invariant test has run (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [allocation.md](allocation.md) · [emissions.md](emissions.md) ·
  [vesting.md](vesting.md) · [governance.md](governance.md)
- [../blockchain/genesis.md](../blockchain/genesis.md) ·
  [../blockchain/native-stv.md](../blockchain/native-stv.md) ·
  [../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)
- [../testing/invariant-testing.md](../testing/invariant-testing.md)
- [ADR-0003](../adr/0003-native-stv-architecture.md) ·
  [../../SPEC-CANON.md](../../SPEC-CANON.md) §2 · [../SPEC.md](../SPEC.md) Part III

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
