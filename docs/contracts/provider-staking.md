# ProviderStaking — Tiers, Role Minimums, and Evidence-Based Penalties

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 (all
amounts candidate) · **Decision record:** [ADR-0006](../adr/0006-provider-staking.md)

## 1. Purpose

Specify the `ProviderStaking` contract: the tier constants, role-based minimums (exit highest),
stake locking, the two-step unbonding and withdrawal delay, the penalties policy (objective
evidence plus appeal — never allegation-based slashing), emergency suspension, the accounting
invariants, and the event catalog.

## 2. Scope

VPN provider collateral only. Validator stake is [native-staking.md](native-staking.md); registry
data and lifecycle are [provider-registry.md](provider-registry.md); the evidence evaluation and
appeal machinery is [disputes.md](disputes.md); economics are
[../tokenomics/provider-incentives.md](../tokenomics/provider-incentives.md).

## 3. Background & research

ADR-0006 fixes the design: tiered stakes create Sybil cost without pricing out honest small
operators; role minimums reflect differing harm potential (exit sees destination traffic);
penalties require objective evidence (signed receipts, verified misrouting, protocol violations)
plus an appeal process — allegations and raw uptime never slash. Stake is deliberately a separate
ledger from validator stake so the two Sybil/economic games stay independent.

## 4. Design

### 4.1 Tier constants (candidate)

| Tier | Stake (candidate) |
|---|---|
| Starter | 100 STV |
| Verified | 500 STV |
| Professional | 2,500 STV |
| Enterprise | 10,000 STV |

Tier values ship as `immutable` constructor arguments (immutable-first: changing them means
deploying a new contract and a governed migration — start strict, relax later, never the reverse,
per ADR-0006). Higher tiers buy routing-eligibility headroom and larger capacity advertisement,
never privileges over other providers.

### 4.2 Role-based minimums (candidate, exit highest)

| Role | Floor (candidate, pending simulation) |
|---|---|
| ENTRY | Starter (100 STV) |
| MIDDLE | Verified (500 STV) |
| EXIT | Professional (2,500 STV) — "at or above Professional" per ADR-0006 |

Exact floors are candidate parameters to be set by simulation and governance before mainnet; the
invariant that ships in code is only `exitFloor >= middleFloor >= entryFloor` and each floor
maps to a published tier constant. The registry enforces the coupling: role flags require the
floor to be met ([provider-registry.md](provider-registry.md) §4.2).

### 4.3 Stake locking and unbonding

- **Lock:** `lock(uint256 tier)` is `payable`; value must equal the tier constant exactly
  (candidate); the provider's balance is accounted per provider in wei. A single stake bucket
  backs all held role flags (simple, auditable accounting).
- **Top-up / tier change:** a provider may move up tiers by paying the difference; moving down
  requires dropping role flags first.
- **Two-step unbonding + withdrawal delay:** `requestUnbond()` starts a candidate delay (purpose:
  cover the open dispute window — the delay must be ≥ the dispute window candidate); after the
  delay, `withdraw()` transfers the stake to the payout address. While a request is pending, the
  stake still satisfies role floors (candidate: it does not — see open questions) and cannot be
  partially withdrawn.
- **Deregistration ordering:** a provider deregisters only after unbonding completes
  ([provider-registry.md](provider-registry.md) §4.8), so an operator cannot exit ahead of an
  open dispute.
- **Re-locking after withdrawal:** withdrawing leaves the registry identity untouched; the next
  `lock()` clears the completed-unbond marker and starts a fresh stake generation that must again
  complete unbonding before withdrawal or deregistration. `unbondingCompleted()` is therefore true
  only between `withdraw()` and the next `lock()`. `lock()` is role-agnostic (the registry owns the
  role-floor coupling): a re-lock below a held role's floor leaves the provider
  registered-but-ineligible until it tops up or drops the flag.

### 4.4 Penalties policy — evidence-based only

- Stake reduction requires a **finalized dispute outcome** from [disputes.md](disputes.md): a
  slash is executed by `slash(provider, amount, disputeRef)` callable only by the Disputes
  contract, referencing objective evidence (signed receipt contradiction, escrow-cap breach,
  verified misrouting, duplicate claims) that survived the **appeal window**.
- Allegation-only or uptime-only slash attempts will revert once the slash entry point exists
  (design intent — no slashing entry point is implemented today, so there is no
  `Staking__NotEvidenceBased` Solidity error in `contracts/src`; see
  [../api/errors.md](../api/errors.md) code `3004 RESERVED`).
- Slashed STV routes per the dispute ruling (candidate: to the security-reserve pool; burned
  amounts are accounted as burn candidates under
  [../blockchain/native-stv.md](../blockchain/native-stv.md) §4.4) — decided by governance before
  mainnet.

### 4.5 Emergency suspension

Governance (multisig + timelock) may suspend a provider's marketplace eligibility for objective
cause with a documented procedure — a fast, reversible **eligibility** action. It is not a
funding action: suspension alone never moves stake; funds move only through the dispute path.
`SPEC-CANON.md` §10 requires the pause/suspension procedure to be documented before deployment.

### 4.6 Invariants

- `totalLocked == Σ provider stake balances` (storage-conservation; tested as a Foundry
  invariant).
- Every wei leaving the contract is exactly one of: withdrawal, dispute-executed slash, or
  migration — no admin withdrawal path exists.
- Stake is native STV only (`payable`); no token interfaces exist in the contract.

### 4.7 Events catalog (candidate signatures)

`StakeLocked(provider, tier, amount)`, `TierIncreased(provider, newTier, addedAmount)`,
`UnbondRequested(provider, eligibleAt)`, `StakeWithdrawn(provider, amount)`,
`ProviderSuspended(provider, causeRef)`, `ProviderReinstated(provider)`,
`StakeSlashed(provider, amount, disputeRef)` (Disputes-contract-only emitter).

## 5. Dependencies

[ProviderRegistry](provider-registry.md) (role coupling), [Disputes](disputes.md) (penalty
execution), [Marketplace](marketplace.md) (eligibility reads), governance timelock
([governance.md](governance.md)), treasury/security-reserve pools ([treasury.md](treasury.md)).

## 6. Security assumptions

Reentrancy guards on lock/withdraw/slash value paths; timelocked suspension authority; the
Disputes contract address is fixed at construction; tier constants are immutable. Wealthy
adversaries can still afford clusters — diversity-aware routing mitigates, does not eliminate
(honest limitation, ADR-0006).

## 7. Limitations

All amounts and delays are candidates pending simulation + governance; the unbonding-delay
interaction with the dispute window and the pending-unbond floor semantics are open questions
(candidate answers above); no simulation of tier revenue expectations exists yet. `lock()` is
role-agnostic: it does not re-check role floors, so a direct re-lock below a held role's floor is
possible and leaves the provider registered-but-ineligible (Marketplace floor gate) until it tops
up or drops the flag — the registry, not the staking contract, owns that coupling.

## 8. Test requirements

Tier/role floor enforcement (including exit ≥ middle ≥ entry); unbond → delay → withdraw
ordering; re-lock after withdrawal (the next `lock()` clears the completed-unbond marker, starts a
fresh stake generation, and re-closes deregistration until that generation unbonds); a reverting
re-lock leaves the withdrawn marker and deregistration open; tier downgrade only via
unbond → withdraw → re-lock; role-agnostic re-lock below a held role's floor leaves the provider
registered-but-ineligible; slash only via dispute reference with appeal-window expiry;
allegation-only revert paths; emergency suspension authorization and reinstatement; conservation
invariant under fuzzing; separation from validator-stake paths (no cross-call exists)
([../testing/contract-testing.md](../testing/contract-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — `ProviderStaking` is implemented at skeleton depth in `contracts/`
with 15 green unit tests plus invariant and fuzz coverage; it is unaudited and undeployed, and
every amount in it remains a candidate parameter
([SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [provider-registry.md](provider-registry.md) ·
  [marketplace.md](marketplace.md) · [disputes.md](disputes.md) · [native-staking.md](native-staking.md)
- [../validators/staking.md](../validators/staking.md) (the other, separate stake)
- [../tokenomics/provider-incentives.md](../tokenomics/provider-incentives.md) ·
  [../tokenomics/staking-economics.md](../tokenomics/staking-economics.md)
- [ADR-0004](../adr/0004-validator-management.md) ·
  [ADR-0005](../adr/0005-native-staking-manager.md) ·
  [ADR-0006](../adr/0006-provider-staking.md)
- [../SPEC.md](../SPEC.md) §21–§22, §28 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §7, §10

## 11. References

- Staking & validator management (role-parameterized staking context) — https://build.avax.network/blog/staking-and-validator-management
- Tor specifications (Sybil and route-capture context) — https://spec.torproject.org/
- Loopix (Sybil countermeasures context) — https://arxiv.org/abs/1703.00536
- VPN0 (verifiable service evidence context) — https://arxiv.org/abs/1910.00159
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
