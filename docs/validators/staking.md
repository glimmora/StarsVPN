# Validator Staking — Native STV Design

**Status:** PROPOSED (with an `UPSTREAM DEPENDENCY` element) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose

Define how StarsVPN L1 validators stake **native STV** as the economic backing of validation, which
parameters remain open candidates, and how validator stake stays separate from every other asset
flow in the system.

## 2. Scope

Validator staking design only: minimum stake, locking, slashing scope, and the separation from VPN
provider collateral. Reward flows are [rewards.md](rewards.md); delegation is
[delegation.md](delegation.md); provider collateral is
[ADR-0006](../adr/0006-provider-staking.md).

## 3. Background & research

The upstream icm-contracts family pairs the ACP-99 `ValidatorManager` with staking-manager variants.
StarsVPN's requirement matrix — native coin (STV), sovereign L1, ACP-99 two-phase lifecycle —
matches the **`NativeTokenStakingManager`**, recorded as the *preferred candidate* in
[SPEC-CANON.md](../../SPEC-CANON.md) §2 and accepted (contingently) in
[ADR-0005](../adr/0005-native-staking-manager.md). The decisive caveat: the exact interface
(minimums, weights, locking, accrual, delegation, per-message costs) must be read from the actual
pinned release — documentation summaries are not sufficient, and StarsVPN never invents unsupported
interfaces.

## 4. Design

### 4.1 What is staked, by whom, through what

Validators stake **native STV** — the L1's own gas asset, not an ERC-20 and not wrapped STV
([ADR-0003](../adr/0003-native-stv-architecture.md)). The stake is locked through the staking
manager at registration initialization ([registration.md](registration.md)), held through the
Active period, and released after removal completes and unbonding elapses ([lifecycle.md](lifecycle.md)).

### 4.2 Three flows, never commingled

| Flow | Asset | Held by | Never used for |
|---|---|---|---|
| Validator stake | STV | staking manager (upstream) | provider collateral, AVAX fees, marketplace operations |
| VPN provider collateral | STV | provider staking contracts | validator admission — provider tiers are not validator tiers |
| P-Chain operational fees | AVAX | P-Chain fee balance | stake of any kind; read from live parameters at runtime ([avax-fees.md](avax-fees.md)) |

### 4.3 Minimum stake — an explicit open candidate

The minimum validator stake in STV is a **candidate parameter**. No value is fixed for v0.1.0: it is
explicitly pending tokenomics simulation and a governance decision
([ADR-0005](../adr/0005-native-staking-manager.md); [../tokenomics/staking-economics.md](../tokenomics/staking-economics.md)).
Upstream defaults are AVAX-denominated; any conversion to STV is part of the same open question.
Until governance sets it, documents must not present any number as decided.

### 4.4 Provider tiers are NOT validator tiers

The candidate provider tiers — **Starter 100 STV, Verified 500 STV, Professional 2,500 STV,
Enterprise 10,000 STV** ([SPEC-CANON.md](../../SPEC-CANON.md) §7) — are **VPN provider collateral
tiers**. They gate marketplace participation for providers and have no validator-side meaning: a
Professional provider gets zero validator privileges, and staking 10,000 STV as provider collateral
does not qualify anyone as a validator. Validator admission has exactly one stake path: the validator
minimum stake through the staking manager.

### 4.5 Slashing and penalty scope — decided by the chosen manager

The locking, unlocking, and any slashing/penalty semantics of validator stake are **whatever the
actual chosen upstream staking manager implements** — StarsVPN does not graft home-rolled penalty
math onto upstream state ([ADR-0005](../adr/0005-native-staking-manager.md)). Any StarsVPN-side
consequence beyond upstream semantics (for example, reward reduction) requires objective evidence
plus an appeal process; allegations or raw uptime alone never trigger penalties
([SPEC-CANON.md](../../SPEC-CANON.md) §7).

### 4.6 Where rewards come from

Staked validators earn from two sources, both defined in [rewards.md](rewards.md): 3% of VPN
service-fee revenue, plus a governance-defined emission tranche from genesis STV pools (an open
tokenomics question). Yields are **not guaranteed** — reward amounts depend on actual fee revenue
and on a governance decision not yet made.

## 5. Dependencies

- Pinned icm-contracts release with the `NativeTokenStakingManager` variant, verified for native-STV
  configuration ([ADR-0005](../adr/0005-native-staking-manager.md) open questions).
- Compatible AvalancheGo / Subnet-EVM / icm-contracts release triplet at genesis; switching manager
  variants after public deployment would require a network upgrade.

## 6. Security assumptions

- Upstream staking-manager code is audited; StarsVPN adds at most policy wrappers in front of it.
- Native-STV locking follows the Warp-verified lifecycle, so stake exists only in manager-controlled
  states ([lifecycle.md](lifecycle.md)).

## 7. Limitations

- The preferred candidate is blocked, not merely unverified: the pinned release mints rewards on
  every withdrawal, so [ADR-0005](../adr/0005-native-staking-manager.md) §Conflict resolution
  (2026-12-25) ships the upstream PoA manager plus the transfer-only `ValidatorRewardsDistributor`
  for v0.1.0 and unblocks native staking only when a non-minting reward path exists.
- Economic security is STV-denominated and correlates with the same asset as fees and collateral —
  a concentration risk simulation must quantify ([../tokenomics/staking-economics.md](../tokenomics/staking-economics.md)).

## 8. Test requirements

Interface conformance against the pinned release; stake lock/unbond/withdraw paths with native STV
on a local network with P-Chain simulator; separation tests (no path moves provider collateral or
AVAX fee budgets through the staking manager); minimum-stake enforcement
([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** with an `UPSTREAM DEPENDENCY` element (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)) — the design commits only to the extent the real
`NativeTokenStakingManager` interface supports it; no staking manager is deployed and no STV has
ever been locked for validation.

## 10. Related documents

- [overview.md](overview.md) · [lifecycle.md](lifecycle.md) · [registration.md](registration.md) ·
  [delegation.md](delegation.md) · [rewards.md](rewards.md)
- [../contracts/native-staking.md](../contracts/native-staking.md) ·
  [../tokenomics/staking-economics.md](../tokenomics/staking-economics.md)
- [ADR-0003](../adr/0003-native-stv-architecture.md) ·
  [ADR-0005](../adr/0005-native-staking-manager.md) ·
  [ADR-0006](../adr/0006-provider-staking.md)

## 11. References

- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
