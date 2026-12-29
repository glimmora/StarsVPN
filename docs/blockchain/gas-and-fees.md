# Gas Economy — Subnet-EVM Fees in STV

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2 ·
**Economic values:** all candidate parameters

## 1. Purpose

Define the gas economy of the StarsVPN L1: the Subnet-EVM fee-configuration model, STV-denominated
gas, the **candidate** initial values (clearly marked, pending simulation and governance
ratification), the fee-revenue policy (no burn direction decided without governance), and
monitoring requirements.

## 2. Scope

Fee mechanics and fee policy at the chain level. Genesis encoding of the fee fields is
[genesis.md](genesis.md); VM integration is [subnet-evm.md](subnet-evm.md); the settlement
workload that consumes gas is [../architecture/settlement-plane.md](../architecture/settlement-plane.md).

## 3. Background & research

Subnet-EVM ships its own fee manager: the base fee adapts dynamically to block gas usage relative
to a target, with the adjustment bounded per block, and with configurable minimum bounds (minimum
base fee / minimum gas price) — all defined in the genesis fee configuration. Unlike Ethereum,
where the fee asset is fixed, an L1's fee asset is its native token — here STV. The **exact JSON
keys, defaults, and semantics of the fee fields are release-dependent** and are read from the
pinned Subnet-EVM release at deployment; this document records StarsVPN's parameter decisions, not
upstream field names. Per `SPEC-CANON.md` §2, gas is STV-denominated and defined in genesis.

## 4. Design

### 4.1 Fee model (general)

1. **Base fee** adjusts each block according to how full the previous block was relative to the
   target block gas: sustained usage above target pushes the base fee up; below target, down. The
   per-block adjustment is bounded (upward and downward) so fees cannot spike unboundedly in one
   block.
2. **Minimum gas price / minimum base fee** set a floor: the L1 will not accept transactions below
   it, protecting the chain from fee-underflow spam even when demand is zero.
3. **Block gas limit** caps execution per block; the **target gas** is the steering point for the
   base-fee algorithm.
4. All values are **STV-denominated** (18 decimals): a gas price of 1 gwei = 10^-9 STV per gas.

### 4.2 Candidate initial values

Every value below is a **candidate parameter** — it is not an upstream default and not a decision;
each must be confirmed by simulation on the pinned release and ratified by governance before the
genesis freeze:

| Parameter | Candidate initial value | Notes |
|---|---|---|
| Minimum gas price (floor) | 25 gwei STV (`25 × 10^9` wei) | candidate; anti-spam floor; re-check against spam-cost simulation |
| Minimum base fee | 25 gwei STV | candidate |
| Target block gas | 8,000,000 gas | candidate; sized for batch settlement blocks, benchmarked before mainnet |
| Block gas limit | 15,000,000 gas | candidate; headroom above target per adjustment-bounding tests |
| Base-fee adjustment bounds | upstream default of the pinned release | read from the pinned release — not invented here |
| Target block rate | 2 seconds (configured at genesis per the pinned release) | candidate; see [consensus.md](consensus.md) |

No fee amount in this table is final; unknowns become open questions with candidate values, and
the resolved values are recorded in the reproducible genesis artifacts.

### 4.3 Fee revenue policy

- Where fee revenue accrues by default (block-building/coinbase behavior of the pinned release) is
  a property of the pinned Subnet-EVM release; StarsVPN verifies and records the observed behavior
  on the pinned release rather than assuming it.
- **No burn direction is decided without governance.** At v0.1.0 there is no fee burn: burning is
  a monetary-policy act and, together with any redirection of fee revenue (e.g., a treasury share
  or validator share), it may only be introduced as a timelocked governance decision using the
  upstream fee-redirection mechanism after interface verification — never by operator action.
- Candidate direction (open tokenomics question, to be resolved by simulation before mainnet):
  a defined share of fee revenue to the treasury pool, remainder per the upstream default. No
  guaranteed validator yield is derived from fees (`SPEC-CANON.md` §7: validator rewards are 3% of
  service fees plus a governance-defined emission tranche, which must not be double-counted with
  any fee share).

### 4.4 Settlement-plane gas budgeting

The fee configuration must keep settlement cheap relative to VPN service prices: batch settlement
is the dominant transaction class ([../architecture/settlement-plane.md](../architecture/settlement-plane.md)),
and the per-packet rule (never one on-chain transaction per packet) keeps gas demand bounded.
Client-facing products expose gas cost estimates in STV with the wallet tier labels of
`SPEC-CANON.md` §3.

### 4.5 Monitoring

From the first staging block: base fee time series vs target; block gas utilization; fee revenue
accounted per day/week in STV; mempool behavior; alert thresholds (candidate: alert when base fee
exceeds 10× the configured minimum for a sustained window). Metrics dashboards are owned by
[../operations/monitoring.md](../operations/monitoring.md).

## 5. Dependencies

Pinned Subnet-EVM release (fee field names, defaults, semantics); STV as native asset
([native-stv.md](native-stv.md)); tokenomics simulation for ratification.

## 6. Security assumptions

- The upstream fee manager's adjustment logic is correct for the pinned release; StarsVPN only
  supplies parameters.
- The minimum gas price floor is enforced node-side, so underpriced spam cannot enter blocks.

## 7. Limitations

- No fee configuration exists on any network; all values are candidates.
- Exact field keys and defaults are release-dependent — read at deployment from the pinned release,
  never from this document.
- No gas-cost benchmarks have been run; no concrete settlement-cost figures are claimed.

## 8. Test requirements

Genesis fee-config validation on the pinned release; base-fee convergence tests (overfull blocks →
rise, empty blocks → fall to floor); floor-enforcement tests (below-minimum-gas-price transactions
rejected); adjustment-bound tests (bounded change per block); fee-accounting tests in STV units;
settlement-batch gas profile on staging before mainnet.

## 9. Implementation status

**PROPOSED** — the fee economy is designed with candidate parameters only; nothing is configured,
simulated, or deployed. The fee-revenue distribution question is deliberately open pending
governance.

## 10. Related documents

- [overview.md](overview.md) · [genesis.md](genesis.md) · [subnet-evm.md](subnet-evm.md) ·
  [consensus.md](consensus.md) · [native-stv.md](native-stv.md)
- [../tokenomics/fee-distribution.md](../tokenomics/fee-distribution.md) ·
  [../tokenomics/validator-rewards.md](../tokenomics/validator-rewards.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../operations/monitoring.md](../operations/monitoring.md)
- [ADR-0002 — Subnet-EVM selection](../adr/0002-subnet-evm-selection.md) ·
  [ADR-0003 — Native STV architecture](../adr/0003-native-stv-architecture.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
