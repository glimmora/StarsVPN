# ValidatorManager Integration — ACP-99 Lifecycle on the StarsVPN L1

**Status:** PROPOSED (upstream contracts: **UPSTREAM DEPENDENCY**) ·
**Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2 ·
**Decision record:** [ADR-0004](../adr/0004-validator-management.md)

## 1. Purpose

Specify how the StarsVPN contract system integrates the official ACP-99 `ValidatorManager`:
what StarsVPN's genesis pins, the responsibilities split across the two-phase lifecycle, the Warp
verification seam, the version-pinning policy, and — honestly — the checklist of things that must
be verified against the actual pinned `icm-contracts` release before deployment. StarsVPN never
invents or modifies upstream interfaces.

## 2. Scope

The L1-side integration of validator-set management. Staking-manager selection is
[native-staking.md](native-staking.md); chain-level lifecycle and Warp internals are
[../blockchain/validator-manager.md](../blockchain/validator-manager.md) and
[../blockchain/warp-messaging.md](../blockchain/warp-messaging.md); operator procedures are
[../validators/](../validators/overview.md).

## 3. Background & research

ACP-99 defines the validator-set-manager contract pattern for Avalanche L1s: an on-chain manager
tracks the L1 validator set, and registration/removal completes only after the corresponding
P-Chain transaction is attested back via Warp. The reference implementations live in the
`icm-contracts` repository. The decisive constraint (ADR-0004): the exact interface — names,
initialization parameters, weight and churn semantics, uptime messages — is that of the pinned
release; this document describes the *integration design*, not a re-statement of upstream code.

## 4. Design

### 4.1 What genesis pins

The L1 genesis/deployment artifact set records, as one reproducible unit
([../blockchain/genesis.md](../blockchain/genesis.md),
[../blockchain/l1-deployment.md](../blockchain/l1-deployment.md)):

- the **deployed ValidatorManager (and staking manager) addresses** in the genesis deployment set —
  the manager must exist before any validator can be registered;
- the **chain ID** (candidate `42661`) and the L1's subnet ID, which identify this manager's
  messages to the P-Chain;
- the pinned **icm-contracts release tag** together with the compatible Subnet-EVM and AvalancheGo
  versions (release triplet);
- initial manager configuration (churn parameters, minimum stake, weights) exactly as read from the
  pinned release — candidate values, set once in the reproducible artifacts.

### 4.2 Two-phase lifecycle — contract responsibilities

Registration: (1) the operator initiates on the L1 through the manager; stake is locked via the
staking manager; the manager records a **pending** registration. (2) the P-Chain
validator-addition transaction confirms and its Warp message is verified on the L1; the manager
**finalizes** membership and weight. Removal mirrors this: L1-side initiation → P-Chain removal →
Warp attestation → completion → unbonding → withdrawal
([../validators/lifecycle.md](../validators/lifecycle.md)).

| Party | Responsibility |
|---|---|
| ValidatorManager (upstream, verbatim) | Pending/finalized state machine, weight bookkeeping, churn enforcement, Warp message construction and verification |
| Staking manager (upstream candidate) | Lock/unbond/withdraw of native STV per the lifecycle transitions ([native-staking.md](native-staking.md)) |
| P-Chain (external) | Source of truth for L1 validator membership; signs attestation messages |
| Relayer (untrusted) | Message transport only — can delay, never forge (needs quorum signing power) |
| StarsVPN policy wrapper (candidate) | At most admission policy in front of the manager (e.g., an operator allowlist while the validator set is small); zero lifecycle logic of its own |

### 4.3 Warp message verification seam

The seam is entirely inside the upstream manager: it calls the Subnet-EVM Warp precompile to
verify aggregate BLS signatures against the *registered* validator set of the source chain.
StarsVPN adds no second verification layer and no custom message parsing. Everything that crosses
the seam — message payloads, encoding, quorum thresholds — is pinned-release behavior and is part
of the checklist below. A forged or replayed registration fails at this seam unless the attacker
holds P-Chain quorum signing power ([../blockchain/warp-messaging.md](../blockchain/warp-messaging.md)).

### 4.4 Version pinning policy

- Pin one exact `icm-contracts` release (plus compatible Subnet-EVM/AvalancheGo) in the
  reproducible genesis artifacts; record it in the deployment manifest.
- Use the release **verbatim** — no forks, no patched copies; a security fix means re-pinning to a
  new upstream release through the release-tracking pipeline
  ([../blockchain/upgrades.md](../blockchain/upgrades.md) §4.3), not a private patch.
- Changing the pinned manager after public deployment is a network upgrade; therefore verification
  (§4.5) must complete before genesis.

### 4.5 Verification checklist against the pinned release (mandatory before deployment)

This is the honest core of the integration: nothing below may be assumed from documentation.

1. The release actually contains the manager/staking-manager contracts by the expected names, with
   the expected artifact provenance (official repository, signed release).
2. Initialization/constructor parameters for a sovereign L1 with native-coin staking are supported
   and their exact semantics recorded.
3. Every function StarsVPN's wrapper, tooling, or monitoring calls exists with the assumed
   semantics (registration/removal initiation, finalization, weight and set queries).
4. Minimum-stake, weight, and churn parameters: names, units, and defaults (upstream defaults are
   AVAX-denominated; any STV conversion is a candidate decision).
5. Uptime message semantics — what upstream records, and whether L1-side uptime meets the honesty
   bar for any consequence ([../validators/uptime.md](../validators/uptime.md)).
6. Whether delegation is supported at all in this release and its parameters
   ([../validators/delegation.md](../validators/delegation.md); candidate: disabled until
   confirmed).
7. Warp message formats and the exact precompile interaction the manager performs.
8. Event signatures the StarsVPN indexer will consume for the lifecycle dashboard.
9. Audit status and security advisories of the pinned release, reviewed and recorded.
10. Full two-phase lifecycle drill passes on a local network with P-Chain simulation, including
    forgery/replay and non-atomic phase-abuse tests.

Any checklist failure re-opens [ADR-0004](../adr/0004-validator-management.md)/
[ADR-0005](../adr/0005-native-staking-manager.md) — proceeding on an invented interface is
forbidden.

## 5. Dependencies

Pinned `icm-contracts` release; Subnet-EVM Warp precompile; P-Chain liveness for lifecycle
operations; staking manager ([native-staking.md](native-staking.md)); governance timelock for any
policy-wrapper parameters.

## 6. Security assumptions

Upstream manager code is audited and behaves as documented at the pinned release; Warp verification
is unforgeable without source-chain quorum; relays are untrusted (delay-only). Residual risks:
small early validator set (churn-limited, policy-wrapped), P-Chain liveness dependency, relayer
latency.

## 7. Limitations

No manager is deployed and no P-Chain coordination has happened; the checklist above has not been
executed; function names and message formats are deliberately not enumerated here because they
belong to the pinned release.

## 8. Test requirements

Lifecycle state-machine drills (register → pending → Warp → active → removal → unbonding →
withdrawal); forgery/replay/stale-message rejection; churn-limit and weight tests; wrapper-policy
authorization tests; indexer event tests — all on a local network with P-Chain simulation
([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** with an **UPSTREAM DEPENDENCY** element — the ValidatorManager itself is upstream
`icm-contracts` code used verbatim at a pinned release; the StarsVPN-side integration (deployment
wiring, policy wrapper, indexer) exists only as skeletons in `contracts/` and none of it is
implemented, audited, or deployed ([SPEC-CANON.md §0](../../SPEC-CANON.md)).
`contracts/src/interfaces/IValidatorManager.sol` mirrors the doc-verified upstream surface
(`validator-manager-v2.1.0`, per
[../validators/acp-99-integration.md](../validators/acp-99-integration.md) §6) — rewritten
2026-12-25 from the retired shape-only silhouette — and an interface-conformance scaffold
(`contracts/test/ValidatorManagerInterface.t.sol`) exercises it; per §4.4/§4.5 that mirror is
still not the pinned upstream import and must be re-verified verbatim before deployment.

## 10. Related documents

- [overview.md](overview.md) · [native-staking.md](native-staking.md)
- [../blockchain/validator-manager.md](../blockchain/validator-manager.md) ·
  [../blockchain/warp-messaging.md](../blockchain/warp-messaging.md) ·
  [../blockchain/genesis.md](../blockchain/genesis.md) ·
  [../blockchain/l1-deployment.md](../blockchain/l1-deployment.md)
- [../validators/lifecycle.md](../validators/lifecycle.md) ·
  [../validators/registration.md](../validators/registration.md) ·
  [../validators/monitoring.md](../validators/monitoring.md)
- [ADR-0004](../adr/0004-validator-management.md) ·
  [ADR-0005](../adr/0005-native-staking-manager.md)
- [../SPEC.md](../SPEC.md) §4, §23, §28 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §2

## 11. References

- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
