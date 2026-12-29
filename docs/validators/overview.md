# L1 Validators — Overview and Directory Index

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §4, §7

## 1. Purpose

Present the StarsVPN L1 validator layer at a glance: what L1 validators do, how the validator role
is separated from the VPN provider role, which document in this directory covers which topic, and —
honestly — what security the validator layer does and does not give StarsVPN.

## 2. Scope

The `docs/validators/` documentation set as a whole: validator identity, lifecycle, registration,
staking, delegation, rewards, uptime, AVAX operational fees, key management, and monitoring.
Contract-level integration detail lives in [../blockchain/validator-manager.md](../blockchain/validator-manager.md)
and [../contracts/validator-manager.md](../contracts/validator-manager.md); VPN provider staking is a
separate subject ([../nodes/provider-staking.md](../nodes/provider-staking.md),
[ADR-0006](../adr/0006-provider-staking.md)).

## 3. Background & research

StarsVPN runs exactly one sovereign Avalanche L1 (AvalancheGo + Subnet-EVM, ACP-77 architecture).
Validator-set management follows the official **ACP-99 `ValidatorManager`** pattern from
icm-contracts, with **two-phase registration and removal** coordinated with the P-Chain via **Warp
messaging** ([ADR-0004](../adr/0004-validator-management.md)). The preferred staking-manager
candidate for mainnet is the upstream **`NativeTokenStakingManager`** — **blocked** on its
mint-on-withdrawal reward path ([ADR-0005](../adr/0005-native-staking-manager.md) §Conflict
resolution, 2026-12-25); the v0.1.0 validator set runs the upstream PoA manager, with rewards
paid by the transfer-based `ValidatorRewardsDistributor`.

## 4. Design

### 4.1 Role of L1 validators

L1 validators run unmodified AvalancheGo with the StarsVPN Subnet-EVM as their only VM. They:

- participate in consensus on the StarsVPN L1 (block production and verification);
- track the P-Chain so they can validate the Warp messages used for validator-set management;
- secure the settlement spine of the system: escrow, batch settlement, rewards, registry and
  governance state all live on the chain they validate
  ([../architecture/settlement-plane.md](../architecture/settlement-plane.md)).

Validators never carry VPN traffic and never see client packets — the data plane is off-chain by
hard rule ([../architecture/data-plane.md](../architecture/data-plane.md)). Validators also have no
marketplace role: validator admission confers zero provider privileges.

### 4.2 Separation from VPN providers

Validator identity and VPN provider identity are **separate** (SPEC-CANON §4). Provider registration
confers zero validator privileges. A combined operator must isolate processes, keys, permissions,
interfaces and records, with no automatic cross-privileges
([../architecture/security-boundaries.md](../architecture/security-boundaries.md)).

Three asset flows are never commingled:

| Flow | Asset | Purpose | Detail |
|---|---|---|---|
| Validator stake | STV | economic backing for validation | [staking.md](staking.md) |
| VPN provider collateral | STV | marketplace accountability for providers | [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md) |
| P-Chain operational fees | AVAX | continuous cost of validating the L1 | [avax-fees.md](avax-fees.md) |

### 4.3 What validator-layer security is (honest note)

The StarsVPN L1's security is only as strong as its **own** validator set. StarsVPN does **not**
inherit Primary Network security — not Primary Network finality properties, not its stake
distribution, not its censorship resistance. A small early validator set carries elevated
collusion and downtime risk; churn limits and admission policy mitigate this but do not eliminate it.
L1 validators are **not** Primary Network validators: no 2,000 AVAX Primary Network staking
requirement applies to them. Their P-Chain cost is the continuous AVAX operational fee, whose amount
is read from live parameters at runtime — never hardcoded ([avax-fees.md](avax-fees.md)).

### 4.4 Directory index

| Document | Covers |
|---|---|
| [overview.md](overview.md) | this file — role, separation, honest security posture |
| [lifecycle.md](lifecycle.md) | full state machine, transitions, stake lock/unbond/withdraw |
| [registration.md](registration.md) | two-phase registration mechanics, prerequisites, failures, retry policy |
| [staking.md](staking.md) | native STV validator staking design and its open parameters |
| [delegation.md](delegation.md) | delegation constraints, concentration risks, honest fallback |
| [rewards.md](rewards.md) | 3% fee share + governance-defined emission tranche, accrual, accounting |
| [uptime.md](uptime.md) | uptime measurement, candidate thresholds, consequences, hooks |
| [avax-fees.md](avax-fees.md) | AVAX fee runway, alerts, top-up, safe removal, lapse recovery |
| [key-management.md](key-management.md) | validation keys vs node keys, storage, rotation, recovery |
| [monitoring.md](monitoring.md) | health, consensus, runway and upgrade-readiness monitoring |

## 5. Dependencies

Upstream: AvalancheGo, Subnet-EVM, icm-contracts (ACP-99 manager and staking managers), Warp,
P-Chain transaction formats — all pinned as a compatible release triplet before genesis
([ADR-0005](../adr/0005-native-staking-manager.md)). Downstream: tokenomics simulation must close
the open staking and reward parameters ([../tokenomics/staking-economics.md](../tokenomics/staking-economics.md)).

## 6. Security assumptions

- Warp message verification is correct per upstream implementation; forged validator-set changes are
  infeasible without P-Chain signing power ([ADR-0004](../adr/0004-validator-management.md)).
- StarsVPN uses official icm-contracts unmodified; only audited policy wrappers may sit in front.
- P-Chain liveness is an external dependency for lifecycle operations, not for VPN forwarding
  ([monitoring.md](monitoring.md)).

## 7. Limitations

- Nothing is deployed, audited, or benchmarked; every number not fixed by the master spec is a
  candidate parameter.
- The staking manager stays blocked on its mint-on-withdrawal reward path (ADR-0005 §Conflict
  resolution, 2026-12-25: PoA manager + transfer-based distributor for v0.1.0); minimum stake,
  delegation support, and uptime semantics remain open for the mainnet path.
- Validator-layer economics (minimum stake, emission tranche) stay open until simulation and
  governance resolve them ([rewards.md](rewards.md)).

## 8. Test requirements

Lifecycle state-machine, Warp forgery/replay, churn-limit, separation and runway tests are defined
in the per-topic files and aggregated in
[../testing/validator-testing.md](../testing/validator-testing.md).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — the validator layer is
designed end-to-end on the official ACP-99 pattern; no ValidatorManager is deployed, no P-Chain
coordination has been performed, and no validator has been registered on any network. Files whose
content is contingent on an upstream interface carry an additional `UPSTREAM DEPENDENCY` label in
their own status sections.

## 10. Related documents

- [../architecture/avalanche-l1.md](../architecture/avalanche-l1.md) ·
  [../blockchain/overview.md](../blockchain/overview.md)
- [ADR-0004](../adr/0004-validator-management.md) · [ADR-0005](../adr/0005-native-staking-manager.md) ·
  [ADR-0006](../adr/0006-provider-staking.md)
- [../GLOSSARY.md](../GLOSSARY.md) — ACP-77, ACP-99, churn, uptime, ValidatorManager, Warp entries

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- AvalancheGo — https://github.com/ava-labs/avalanchego
