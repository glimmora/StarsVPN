# Treasury — Sources, Permitted Uses, Governance Control, Transparency

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose

Define treasury policy: its two sources (the 15% genesis allocation and 7% of service fees),
the permitted uses, launch-phase governance control (multisig + timelock), spending
transparency requirements, and the candidate no-discretionary-dumping policy.

## 2. Scope

Treasury policy only. Genesis mechanics are [../blockchain/genesis.md](../blockchain/genesis.md);
fee flow is [fee-distribution.md](fee-distribution.md); the governance process is
[governance.md](governance.md); contract-side design is
[../contracts/treasury.md](../contracts/treasury.md).

## 3. Background & research

The candidate allocation reserves 15% of genesis supply (3,150,000 STV) for the treasury — a
deliberate runway for a long-horizon security and engineering project — and the candidate
revenue split routes 7% of every settled service fee to it. The treasury exists because
sovereign-L1 operation is a recurring cost: P-Chain AVAX fees
([../validators/avax-fees.md](../validators/avax-fees.md)), audits, cryptography research, and
development. The policy problem is the classic one: enough discretion to operate, not enough to
become a slush fund. Hence multisig + timelock at launch, published budgets, and the candidate
anti-dumping rule below. All values are candidate parameters.

## 4. Design

### 4.1 Sources

| Source | Amount | Cadence |
|---|---|---|
| Genesis allocation (candidate) | 3,150,000 STV (15% of 21,000,000) | pool-locked at genesis; drawdowns per policy |
| Service-fee share (candidate) | 7% of settled service fees | continuous, via batch settlement |

The fee share makes the treasury a recurring-income entity; the reserve funds exceptional and
early-phase items. The split value itself is a candidate parameter changeable only through
governance ([governance.md](governance.md) §4.1).

### 4.2 Permitted uses (candidate list)

- **Development:** protocol, node, and client engineering.
- **Security:** incident response, monitoring infrastructure, the security-reserve complement
  ([allocation.md](allocation.md) §4.2).
- **Audits:** independent audits of contracts, staking integration, and cryptography.
- **Grants:** ecosystem grants distinct from the ecosystem & community pool — treasury grants
  fund operational public work; the pool funds community programs.
- **Operations:** infrastructure, P-Chain fee funding, legal, and compliance.

Candidate exclusions: no direct team compensation (the team & contributors bucket exists for
that), no market manipulation, no lending treasury assets, no unsecured deployments of treasury
STV. The exclusion list is part of what ratification must confirm.

### 4.3 Governance control at launch

- The treasury pool is controlled by a **multisig behind a timelock** — the launch posture of
  `SPEC-CANON.md` §10. Every drawdown is a timelocked, publicly visible transaction before it
  executes.
- Candidate launch parameters (open questions, ratified before mainnet): multisig composition
  (candidate 3-of-5 growing with decentralization stages); timelock durations (candidate 48 h
  routine operations, 7 days for sales or large drawdowns); per-transaction and per-period
  spending caps pending ratification.
- Emergency access paths, if any, follow the documented emergency-pause procedure of
  `SPEC-CANON.md` §10 — never a discretionary key.

### 4.4 Spending transparency

- The treasury address and pool balance are public on-chain; movements are reconcilable by
  anyone ([supply.md](supply.md) §4.4).
- Candidate reporting: published budget categories and periodic spending reports (candidate
  cadence: monthly reports, quarterly full reconciliation against on-chain flows), produced
  alongside the monitoring dashboards ([../operations/monitoring.md](../operations/monitoring.md)).
- Every treasury transaction must map to a documented authorization event — proposal, approval,
  timelock expiry — recorded in the governance log ([../contracts/governance.md](../contracts/governance.md)).

### 4.5 No discretionary token dumping (candidate policy)

- The treasury exists to fund operations, not to suppress the token's market or to enrich
  holders of the multisig.
- Candidate rule: **no unannounced sales.** Any sale of treasury STV happens only under a
  governance-ratified, published schedule with per-period caps (candidate parameters), executed
  after the timelock. Unannounced or out-of-schedule selling is a governance breach and must be
  treated as an incident ([../security/incident-response.md](../security/incident-response.md)).
- This is a candidate policy: it must be ratified before mainnet; until then no sale of any kind
  is authorized (nothing is deployed to sell).

### 4.6 Sustainability note

Long-run solvency depends on the 7% fee share: the reserve is finite and must be treated as
exceptional-item funding, with operations increasingly covered by recurring income as the
network matures. Whether the split achieves that is a required simulation scenario
([fee-distribution.md](fee-distribution.md) §4.6); no result is claimed here.

## 5. Dependencies

Genesis pool ([../blockchain/genesis.md](../blockchain/genesis.md)); settlement fee routing
([ADR-0017](../adr/0017-escrow-and-settlement.md)); governance timelock and multisig
([governance.md](governance.md)); monitoring and reporting stack.

## 6. Security assumptions

Treasury keys follow key-management policy ([../validators/key-management.md](../validators/key-management.md));
the timelock gives the community a visible window to react before any execution; on-chain
balances cannot be hidden.

## 7. Limitations

All caps, thresholds, and cadences are candidate values. The policy has never been exercised —
no treasury exists; the anti-dumping rule is untested governance text until ratified and,
later, observed in practice.

## 8. Test requirements

Timelock enforcement (execution reverts inside the delay window); multisig threshold
enforcement; spending-cap enforcement once ratified; schedule-cap enforcement for sales;
emission and reconciliation tests (treasury income = 7% of settled fees; drawdowns ≤ caps);
transparency-event completeness (every movement has an authorization event).

## 9. Implementation status

**PROPOSED** — the treasury is a design with candidate parameters; no treasury address exists,
no multisig is deployed, and no drawdown has occurred (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [allocation.md](allocation.md) ·
  [fee-distribution.md](fee-distribution.md) · [governance.md](governance.md) ·
  [emissions.md](emissions.md)
- [../contracts/treasury.md](../contracts/treasury.md) ·
  [../contracts/governance.md](../contracts/governance.md)
- [../validators/avax-fees.md](../validators/avax-fees.md)
- [ADR-0003](../adr/0003-native-stv-architecture.md) ·
  [ADR-0017](../adr/0017-escrow-and-settlement.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §7, §10 · [../SPEC.md](../SPEC.md) Part III §6

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
