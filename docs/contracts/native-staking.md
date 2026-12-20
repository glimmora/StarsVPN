# Native STV Staking — Validator Stake Through the Upstream Manager

**Status:** PROPOSED (upstream staking manager: **UPSTREAM DEPENDENCY**) ·
**Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7 ·
**Decision record:** [ADR-0005](../adr/0005-native-staking-manager.md)

## 1. Purpose

Specify how StarsVPN L1 validators stake **native STV** through the upstream staking manager
(candidate: `NativeTokenStakingManager` from the pinned `icm-contracts` release), how the stake
moves through its lifecycle, how it stays separate from provider collateral and AVAX fees, where
rewards attach, and what happens honestly if upstream verification fails.

## 2. Scope

Validator staking only. Validator-set mechanics are
[validator-manager.md](validator-manager.md); provider collateral is
[provider-staking.md](provider-staking.md); reward economics are
[../validators/rewards.md](../validators/rewards.md); operator view is
[../validators/staking.md](../validators/staking.md).

## 3. Background & research

ADR-0005 selects `NativeTokenStakingManager` as the **preferred candidate**, contingent on
verification against the actual pinned release: StarsVPN's requirement matrix (native coin, one
sovereign L1, ACP-99 lifecycle) matches that upstream variant. The constraint is absolute — reward
and locking math inside the manager is exactly upstream math; StarsVPN never grafts home-rolled
accrual onto manager state, and never invents unsupported interfaces.

## 4. Design

### 4.1 Stake lifecycle

```mermaid
stateDiagram-v2
  [*] --> Locked: initiate registration (STV locked via manager)
  Locked --> Active: P-Chain add + Warp attestation verified
  Active --> Unbonding: removal completes (P-Chain removal + Warp)
  Unbonding --> Withdrawn: withdrawal delay elapses, operator claims
  Withdrawn --> [*]
```

- **Lock:** stake is committed at registration initialization as a native-STV value transfer into
  the manager's custody; registration stays **pending** until Warp attestation finalizes it
  ([validator-manager.md](validator-manager.md) §4.2).
- **Active:** the stake backs validation weight for the whole active period; it is not spendable,
  not transferable, and not usable for any marketplace purpose.
- **Unbonding:** after removal completes, the stake enters the unbonding delay (candidate; exact
  semantics from the pinned release).
- **Withdrawal:** the operator claims the unlocked stake; the path is idempotent (a second claim
  reverts).

### 4.2 Three flows, never commingled

| Flow | Asset | Custody | Never used for |
|---|---|---|---|
| Validator stake | STV | upstream staking manager | provider collateral, marketplace eligibility, gas budgets |
| Provider collateral | STV | ProviderStaking ([provider-staking.md](provider-staking.md)) | validator admission — provider tiers are not validator tiers |
| P-Chain operational fees | AVAX | P-Chain fee balance | stake of any kind; amounts read from live parameters at runtime ([../validators/avax-fees.md](../validators/avax-fees.md)) |

Provider tiers (candidate 100/500/2,500/10,000 STV) have **no validator-side meaning**; validator
admission has exactly one stake path — this one. Separation is enforced by test: no code path may
move provider collateral or AVAX fee budgets through the staking manager.

### 4.3 Reward distribution seam

- Upstream accrual math (if the pinned release includes any) stays untouched and is the only
  thing that touches manager state.
- StarsVPN-side rewards — the candidate **3% of service fees plus the governance-defined emission
  tranche** (`SPEC-CANON.md` §7) — flow through a **separate, explicitly authorized distributor**
  that reads upstream stake/uptime state and pays from the rewards pool
  ([rewards.md](rewards.md), [../validators/rewards.md](../validators/rewards.md) §4.3). This is
  the seam: the distributor reads manager state; nothing writes to it.
- No double-counting: fee share and emission tranche are distinct, non-overlapping slices; yields
  are never guaranteed.
- The minimum validator stake in STV is an **explicit open candidate** (upstream defaults are
  AVAX-denominated; conversion is a governance decision after simulation — no value is fixed for
  v0.1.0).

### 4.4 Delegation

Enabled **only if** the pinned release supports it, with its parameters taken verbatim from
upstream semantics (delegation fee, caps) — candidate posture: disabled until confirmed
([../validators/delegation.md](../validators/delegation.md)).

### 4.5 Honest contingency and decision gate

If verification against the pinned release reveals the manager does not support the intended
configuration (native-coin locking semantics, minimums, weights, or the reward seam assumptions):

1. **Do not proceed** — integrating an unsupported configuration would be an invented interface
   violation.
2. **Fallback for staging:** the upstream PoA manager variant for devnet/staging only — never for
   a chain settling real payments.
3. **Decision gate:** re-open [ADR-0005](../adr/0005-native-staking-manager.md) with the findings;
   the gate must close (accepted ADR revision + passing conformance tests) **before genesis**,
   because switching manager variants after public deployment is a network upgrade.

## 5. Dependencies

Pinned `icm-contracts` release (conformance: [validator-manager.md](validator-manager.md) §4.5
checklist items 1–8 apply here); Warp-verified ValidatorManager lifecycle; STV native-coin supply
([../blockchain/native-stv.md](../blockchain/native-stv.md)); rewards pool and distributor
([rewards.md](rewards.md)).

## 6. Security assumptions

The upstream manager is audited and behaves as documented at the pinned release; stake exists only
in manager-controlled states reachable through Warp-verified transitions; the distributor is
authorization-gated and cannot mint (no minting precompile exists at all).

## 7. Limitations

The candidate is unverified against a pinned release; no STV has ever been locked for validation;
the emission tranche is an open tokenomics question; STV-denominated stake concentration (same
asset as fees and collateral) is a risk that simulation must quantify.

## 8. Test requirements

Interface conformance tests against the pinned release; lock/unbond/withdraw paths with native
STV on a local network with P-Chain simulator; separation tests (no provider-collateral or
AVAX-fee path through the manager); minimum-stake enforcement; distributor seam tests (reads
upstream state, pays idempotently, no double-counting)
([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PARTIALLY IMPLEMENTED** with an **UPSTREAM DEPENDENCY** element — the design commits only to the
extent the real `NativeTokenStakingManager` interface at the pinned release supports it; the
distributor seam half is implemented in `contracts/` (invariant-tested), while staking-manager
consumption and monitoring remain unbuilt, and nothing is audited or deployed
([SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [validator-manager.md](validator-manager.md) ·
  [provider-staking.md](provider-staking.md) · [rewards.md](rewards.md)
- [../validators/staking.md](../validators/staking.md) ·
  [../validators/rewards.md](../validators/rewards.md) ·
  [../validators/delegation.md](../validators/delegation.md)
- [../blockchain/native-stv.md](../blockchain/native-stv.md) ·
  [../blockchain/validator-manager.md](../blockchain/validator-manager.md)
- [ADR-0003](../adr/0003-native-stv-architecture.md) ·
  [ADR-0005](../adr/0005-native-staking-manager.md) ·
  [ADR-0006](../adr/0006-provider-staking.md)
- [../SPEC.md](../SPEC.md) §23, §28 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 11. References

- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
