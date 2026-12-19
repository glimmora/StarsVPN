# Governance — Parameter Control, Launch Posture, Progressive Decentralization

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §10

## 1. Purpose

Define what token governance controls and what it can never do, the launch posture (multisig +
timelock), the progressive decentralization plan, and the candidate thresholds. This is
parameter governance over economic policy — it is **not** a mechanism for changing consensus
rules.

## 2. Scope

Economic and policy governance of the token system. Contract-level governance interfaces are
[../contracts/governance.md](../contracts/governance.md); validator admission policy is
[ADR-0004](../adr/0004-validator-management.md); crypto-suite governance is
[ADR-0018](../adr/0018-cryptographic-agility.md).

## 3. Background & research

`SPEC-CANON.md` §10 fixes the launch posture: multisig + timelock over parameter changes,
progressive decentralization, immutable-first contracts, and a documented emergency-pause
procedure. Because STV's supply is structurally capped and all pools are genesis-fixed
([supply.md](supply.md)), governance's material power is confined to *schedules and parameters
inside ratified envelopes* — a deliberately narrow surface. Every threshold below is a
candidate parameter pending ratification.

## 4. Design

### 4.1 What governance controls (candidate scope)

| Parameter class | Examples | Owner document |
|---|---|---|
| Fee split | provider share, role sub-split, treasury/validator/security/ecosystem shares — with sum-to-100% invariant | [fee-distribution.md](fee-distribution.md) |
| Provider stake tiers | tier amounts, role floors (exit highest); may start strict and relax, never the reverse ([ADR-0006](../adr/0006-provider-staking.md)) | [staking-economics.md](staking-economics.md) |
| Validator minimum stake | set only after simulation ([ADR-0005](../adr/0005-native-staking-manager.md)) | [../validators/staking.md](../validators/staking.md) |
| Treasury policy | spending caps, permitted uses, sale-schedule caps | [treasury.md](treasury.md) |
| Emission envelopes | validator tranche definition (source pool, size, schedule), reward-distributor parameters — within ratified pool envelopes | [emissions.md](emissions.md) · [validator-rewards.md](validator-rewards.md) |
| Settlement parameters | dispute window, batch cadence, escrow buffer, challenger-bond rules | [fee-distribution.md](fee-distribution.md) |
| Crypto-suite policy | suite-registry admission, downgrade policy — with the binding rule that PQ-requiring clients refuse classical-only fallbacks (`SPEC-CANON.md` §5) | [ADR-0018](../adr/0018-cryptographic-agility.md) · [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) |
| Emergency controls | documented pause procedure with expiry and review (`SPEC-CANON.md` §10) | [../contracts/governance.md](../contracts/governance.md) |

### 4.2 What governance can never do

- **Mint STV or exceed the 21,000,000 cap** — no mint path exists; raising supply requires a
  network upgrade, which is a consensus-rule change, not a vote ([supply.md](supply.md) §4.5).
- **Rewrite the genesis allocation** — genesis balances are chain state.
- **Reallocate unvested funds** in immutable vesting contracts, or claw back vested tokens
  ([vesting.md](vesting.md) §4.4–4.5).
- **Slash on allegations or raw uptime alone** — objective evidence plus appeal is binding
  everywhere (`SPEC-CANON.md` §7).
- **Account loss as burn** or redefine the supply invariant.
- **Promise guaranteed yields** — the honesty rule binds governance communication itself.

### 4.3 Launch posture and candidate thresholds

| Control | Candidate value (ratification required) |
|---|---|
| Launch multisig | 3-of-5, expanding with decentralization stages |
| Timelock — routine economic parameters | 48 hours |
| Timelock — treasury sales, split changes, emission-envelope changes | 7 days |
| Vote quorum | 10% of circulating supply (candidate metric definition, [supply.md](supply.md) §4.4) |
| Vote approval | >50% of cast weight |
| Emergency pause | documented procedure only; candidate 24-hour review expiry with mandatory post-incident report |

All values in this table are candidates: none is active, and none may be presented as final in
user-facing material.

### 4.4 Progressive decentralization plan (candidate stages)

| Stage | Control model | Candidate exit criteria (open questions) |
|---|---|---|
| 0 — Launch control | foundation multisig + timelock; parameters fixed at ratified candidate values; full transparency reporting | governance process exercised end-to-end on staging; first timelock drills |
| 1 — Parameter votes | STV-weighted votes on economic parameters (fee split, tiers, cadences) behind timelock | sustained quorum participation (candidate threshold); dispute-free timelock history |
| 2 — Expanded scope | treasury policy, emission envelopes, tranche definitions; enlarged multisig (candidate 5-of-9) | audit of governance contracts; proven pause-procedure discipline |
| 3 — Steady state | on-chain parameter control; genesis-locked rules permanently locked | participation and safety metrics ratified by the then-current process |

Stage advancement is itself a timelocked decision; the immutable rules (§4.2) never enter scope
at any stage.

### 4.5 Voting mechanics (open questions, candidate approaches)

Candidate model: STV-weighted voting, with staked STV counting (without double counting across
locked positions) and off-chain signaling (snapshot-style) used to save gas while execution
remains on-chain behind the timelock. Vote-buying, flash-loan-style weight manipulation, and
participation failure are unsolved risks that the Stage-1 design must address before any live
vote; nothing here is implemented.

## 5. Dependencies

Timelock and multisig contracts ([../contracts/governance.md](../contracts/governance.md));
parameter-holding contracts across the corpus; the pool contracts
([../blockchain/genesis.md](../blockchain/genesis.md)); monitoring for quorum and timelock
visibility ([../operations/monitoring.md](../operations/monitoring.md)).

## 6. Security assumptions

Parameter authority is bounded by immutable invariants ([supply.md](supply.md) §4.5); the
timelock makes every change observable before execution; multisig keys follow key-management
policy ([../validators/key-management.md](../validators/key-management.md)).

## 7. Limitations

No governance system exists — not even the launch multisig. Thresholds are candidates; vote
mechanics carry known unresolved risks (vote-buying, low participation); progressive
decentralization timelines are deliberately unstated because they depend on observed stage
exit criteria, not dates.

## 8. Test requirements

Timelock enforcement windows; multisig threshold arithmetic; quorum/approval accounting
(including staked-weight treatment); revert tests for out-of-scope actions (any mint-like call,
vesting reallocation, cap change); emergency-pause procedure drills with expiry
([../testing/contract-testing.md](../testing/contract-testing.md)).

## 9. Implementation status

**PROPOSED** — the governance design is a candidate plan; no multisig, timelock, or voting
contract is deployed, and no vote has ever been held (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [supply.md](supply.md) · [allocation.md](allocation.md) ·
  [vesting.md](vesting.md) · [emissions.md](emissions.md) · [treasury.md](treasury.md) ·
  [fee-distribution.md](fee-distribution.md) · [staking-economics.md](staking-economics.md)
- [../contracts/governance.md](../contracts/governance.md) ·
  [../contracts/treasury.md](../contracts/treasury.md)
- [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)
- [ADR-0004](../adr/0004-validator-management.md) ·
  [ADR-0005](../adr/0005-native-staking-manager.md) ·
  [ADR-0006](../adr/0006-provider-staking.md) ·
  [ADR-0018](../adr/0018-cryptographic-agility.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §7, §10

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
