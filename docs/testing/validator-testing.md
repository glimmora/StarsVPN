# Validator Testing — L1 Validator Lifecycle and Operations Tests

**Status:** PROPOSED (no lifecycle transition has ever run) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §2 · **Pattern:** ACP-99 two-phase lifecycle ([ADR-0004](../adr/0004-validator-management.md))

## 1. Purpose

Specify the validator-lifecycle test program: two-phase registration and removal with P-Chain
coordination on staging environments, AVAX fee-runway monitoring behavior, uptime accrual, churn
limit enforcement, and the edge cases (fee exhaustion, re-registration after lapse). These tests
certify that operators can run the L1 lifecycle correctly and that the monitoring stack sees what
it must ([../validators/monitoring.md](../validators/monitoring.md)).

## 2. Scope

The StarsVPN L1 validator lifecycle and its operational instrumentation. Chain-level procedure is
[blockchain-testing.md](blockchain-testing.md); VPN provider registration is out of scope
([../nodes/provider-registration.md](../nodes/provider-registration.md)); staking economics are
[../validators/staking.md](../validators/staking.md).

## 3. Background & research

The lifecycle state machine (Unregistered → Registered → Pending → Active → Removal initialized →
Removal complete → Unbonding → Withdrawn) is owned by
[../validators/lifecycle.md](../validators/lifecycle.md) §4.1 and defined by the pinned upstream
icm-contracts release — exact function and event names are read from that release, never invented
here. AVAX fee behavior follows [../validators/avax-fees.md](../validators/avax-fees.md): runway =
balance ÷ runtime fee rate, recomputed from live parameters; candidate alert thresholds 90/30/7
days. Churn limits are upstream-defined ([../validators/lifecycle.md](../validators/lifecycle.md)
§4.4). Nothing has been executed on any network.

## 4. Design

### 4.1 Two-phase registration/removal with P-Chain coordination (staging)

Environment: the multi-node local devnet of [blockchain-testing.md](blockchain-testing.md) §4.1
with its P-Chain; later, the pre-production staging network. Full happy path per test:

1. **Registration:** initialize on the manager (stake locks) → P-Chain add-validator transaction
   from the operator's owner wallet → Warp completion message verifies on the L1 → **Active**;
   weight assigned per upstream rules.
2. **Removal:** initialize removal → P-Chain remove-validator transaction → Warp verification →
   **Removal complete** → unbonding elapses → owner withdraws stake and accrued rewards.
3. **Assertions per step:** state transitions match [../validators/lifecycle.md](../validators/lifecycle.md)
   §4.1 exactly; only authorized initiators can act; the completion call is relayable by anyone
   but accepts only a valid Warp attestation.

### 4.2 Adversarial and failure cases

| Case | Expected behavior |
|---|---|
| Forged/replayed Warp message | manager rejects; no membership change |
| Registration deadline expires without the P-Chain transaction | pending record expires; re-initialization required; never force-completed |
| Removal deadline expiry | removal aborted; validator stays Active |
| Unauthorized removal initiation | rejected per upstream authorization |
| Simultaneous registration + removal attempts | only lifecycle-legal interleavings accepted |

### 4.3 AVAX fee runway monitoring behavior

Using the monitoring job of [../validators/monitoring.md](../validators/monitoring.md) §4.3 against
the staging P-Chain with candidate balances staged: runway recomputes from a **fresh runtime read**
(cached rates fail the test); warning (candidate 90 days), critical (30), emergency (7) alerts
fire in order as the staged balance drains; a runtime rate change triggers recomputation. No
hardcoded fee amount may appear in any threshold constant ([../validators/avax-fees.md](../validators/avax-fees.md) §4.1).

### 4.4 Uptime accrual and churn limits

- **Uptime:** the validation uptime window begins at activation
  ([../validators/uptime.md](../validators/uptime.md)); tests record the start, sample accrual
  over the window, and confirm queries match upstream semantics at the pinned release.
- **Churn:** attempts to change membership/weight beyond the upstream churn limits in a window are
  rejected by the manager; enforcement is upstream behavior these tests only confirm
  ([../validators/lifecycle.md](../validators/lifecycle.md) §4.4).

### 4.5 Edge cases

- **Fee exhaustion:** when the staged AVAX fee balance drains, the validator drops from the active
  set per upstream mechanics; its STV stake remains untouched; alerts had fired beforehand
  ([../validators/avax-fees.md](../validators/avax-fees.md) §4.6).
- **Re-registration after lapse:** a lapsed validator re-enters only through a fresh full
  registration; state is Unregistered, not Active; unbonding/withdrawal of the prior stake
  follows the standard path.
- **Key compromise drill:** rotation = removal + re-registration with fresh keys
  ([../validators/key-management.md](../validators/key-management.md)); validation keys never
  usable for fees, funds, or the VPN control plane (cross-privilege attempts fail).

## 5. Dependencies

Pinned icm-contracts/AvalancheGo/Subnet-EVM releases; P-Chain availability and Warp messaging
([../blockchain/warp-messaging.md](../blockchain/warp-messaging.md)); monitoring stack; the
staging environment (never public networks; [../quill/testing.md](../quill/testing.md) §4.1 rule
applies here too).

## 6. Security assumptions

Operator keys in tests are test-only; the staging P-Chain is isolated; Warp verification at the
pinned release is correct ([../validators/lifecycle.md](../validators/lifecycle.md) §6).

## 7. Limitations

Exact deadlines, weight formulas, and unbonding durations are upstream-defined and unreadable
until the release is pinned; a local P-Chain cannot reproduce production fee-rate dynamics or
geographic liveness ([performance.md](performance.md)). No lifecycle test has run; expected
behaviors are design claims.

## 8. Test requirements

Self-referential: §4.1–§4.5 is the requirement matrix; the runbook-relevant rows also feed
[recovery.md](recovery.md) §4 and [../security/validator-security.md](../security/validator-security.md).

## 9. Implementation status

**PROPOSED** — the matrix is defined against upstream code not yet pinned; no registration,
removal, or monitoring test has been executed.

## 10. Related documents

- [blockchain-testing.md](blockchain-testing.md) · [recovery.md](recovery.md) · [invariant-testing.md](invariant-testing.md) · [performance.md](performance.md)
- [../validators/lifecycle.md](../validators/lifecycle.md) · [../validators/registration.md](../validators/registration.md) · [../validators/avax-fees.md](../validators/avax-fees.md) · [../validators/uptime.md](../validators/uptime.md) · [../validators/monitoring.md](../validators/monitoring.md) · [../validators/key-management.md](../validators/key-management.md)
- [../blockchain/validator-manager.md](../blockchain/validator-manager.md) · [../security/validator-security.md](../security/validator-security.md)
- [../adr/0004-validator-management.md](../adr/0004-validator-management.md) · [../adr/0005-native-staking-manager.md](../adr/0005-native-staking-manager.md)

## 11. References

- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
