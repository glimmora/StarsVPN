# Validator Delegation — Constraints, Risks, and the Honest Fallback

**Status:** PROPOSED, contingent on upstream support · **Decision:** [ADR-0005](../adr/0005-native-staking-manager.md)

## 1. Purpose

State StarsVPN's position on STV delegation to validators: it exists **only if** the chosen upstream
staking-manager implementation supports it, what constraints apply if it is enabled, what risks it
creates, and the honest fallback if upstream support is absent.

## 2. Scope

Delegation to L1 validators only. Provider-side arrangements (users renting capacity, provider
collateral) are unrelated; the STV a provider posts as collateral is not delegable to a validator,
and vice versa ([staking.md](staking.md) §4.2). Client staking products do not exist in v1 scope.

## 3. Background & research

[ADR-0005](../adr/0005-native-staking-manager.md) accepts `NativeTokenStakingManager` as the
preferred candidate with the explicit rule: **delegation is enabled only if the upstream
implementation supports it, and its parameters (delegation fee, delegation limits) are taken from
upstream semantics, not invented.** Whether the pinned release supports delegation at all is an open
question recorded in that ADR, with the candidate answer "disabled until confirmed."

## 4. Design

### 4.1 The gating rule

| Condition | StarsVPN behavior |
|---|---|
| Pinned upstream manager supports delegation | delegation may be enabled, using upstream parameters verbatim; a governance decision records it |
| Pinned upstream manager does not support delegation, or support is unverifiable | **delegation is disabled in v1** — no delegation contracts, no delegation flows, no advertised delegation features |

StarsVPN never builds a bespoke delegation layer beside the staking manager: that would be an
invented interface grafted onto upstream stake state, rejected by
[ADR-0005](../adr/0005-native-staking-manager.md) for the same audit-drift reasons as a forked
manager.

### 4.2 Design constraints if enabled

- All mechanics (who can delegate, caps, fee split to the validator, unlock timing, weight effect)
  come from the pinned upstream release verbatim.
- Delegation must respect the three-flow separation: delegated STV flows only through the staking
  manager, never through provider collateral or AVAX fee paths ([staking.md](staking.md)).
- Delegated STV follows the same lifecycle states as validator stake: locked while delegated,
  released through the manager's own unlock path ([lifecycle.md](lifecycle.md)).
- A delegation enablement decision requires governance action and must land before genesis (manager
  configuration is fixed at genesis; [ADR-0005](../adr/0005-native-staking-manager.md)).

### 4.3 Risks (why the default is disabled)

- **Concentration:** delegation lets a few popular validators absorb outsized STV weight, raising
  collusion and censorship risk on a chain whose security is already only its own validator set
  ([overview.md](overview.md) §4.3).
- **Governance concentration:** large delegated weight can translate into outsized influence over
  any weight-correlated decision surface.
- **Reward dilution:** validators' own-stake returns are diluted by delegation economics defined
  upstream; StarsVPN does not promise delegation yields.
- **Surface area:** delegation code paths are additional upstream attack surface that StarsVPN
  would inherit but not control; disabling it shrinks the audit surface for v1
  ([../security/validator-security.md](../security/validator-security.md)).

### 4.4 The honest fallback, stated plainly

If upstream support is absent, **delegation is disabled in v1**: STV holders cannot delegate to
validators, documents must not describe delegation as a feature, and the question is revisited only
when a future pinned upstream release (or an accepted ADR) changes the condition. This fallback is
the default state of the corpus today.

## 5. Dependencies

The pinned icm-contracts release and its actual delegation support (or absence); the governance
process for any enablement decision ([../tokenomics/governance.md](../tokenomics/governance.md)).

## 6. Security assumptions

- Upstream delegation code, if enabled, is audited upstream and used unmodified.
- If disabled, there is no delegation attack surface at all — the safest posture for v1.

## 7. Limitations

- No verification against a pinned release has occurred, so today the only honest statement is the
  conditional one above.
- Even if enabled later, concentration risk mitigation (caps, monitoring) must come from upstream
  parameters plus simulation-informed governance — StarsVPN does not invent cap numbers outside
  upstream semantics.

## 8. Test requirements

If enabled at pin time: delegation lifecycle tests (delegate, undelegate, unlock, weight updates)
against the pinned release; concentration metrics wired into monitoring ([monitoring.md](monitoring.md));
three-flow separation tests extended to delegated STV. If disabled: negative tests proving no
delegation path exists through the deployed manager configuration
([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** with an `UPSTREAM DEPENDENCY` element (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)) — delegation is contingent on the actual upstream
`NativeTokenStakingManager` interface; the honest default is **disabled in v1** until support is
confirmed. Nothing delegation-related is deployed, and no delegable STV path exists.

## 10. Related documents

- [overview.md](overview.md) · [staking.md](staking.md) · [rewards.md](rewards.md) ·
  [lifecycle.md](lifecycle.md)
- [../tokenomics/staking-economics.md](../tokenomics/staking-economics.md) ·
  [../security/economic-attacks.md](../security/economic-attacks.md)
- [ADR-0005](../adr/0005-native-staking-manager.md) ·
  [ADR-0006](../adr/0006-provider-staking.md)

## 11. References

- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
