# Validator Manager — ACP-99 Two-Phase Validator Lifecycle

**Status:** PROPOSED (staking-manager candidate gated on upstream interface verification) ·
**Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2

## 1. Purpose

Specify how the StarsVPN L1 manages its validator set through the official ACP-99
`ValidatorManager` pattern: the two-phase registration and removal protocol, the Warp message
lifecycle that coordinates with the P-Chain, the native-STV staking-manager candidate
(`NativeTokenStakingManager`), churn limits, uptime handling, and the security assumptions of the
whole mechanism.

## 2. Scope

The validator-set management mechanism of the L1. Decision record:
[ADR-0004](../adr/0004-validator-management.md); staking-manager decision record:
[ADR-0005](../adr/0005-native-staking-manager.md). AVAX operational fees are [p-chain.md](p-chain.md);
Warp internals are [warp-messaging.md](warp-messaging.md); operator procedures are
[../validators/](../validators/overview.md).

## 3. Background & research

ACP-99 defines the validator-set-manager contract pattern for Avalanche L1s: an on-chain manager
contract on the L1 tracks the validator set, and membership changes complete only after P-Chain
transactions are attested back to the L1 via Warp messages, and vice versa. The reference
implementations (PoA and native-token staking variants) live in the ICM contracts repository, and
the official Validator Manager documentation describes the two-phase lifecycle. The decisive
constraint: **the exact interface — function names, initialization parameters, stake minimums,
weight semantics, uptime messages, churn parameters — is that of the pinned `icm-contracts`
release**; StarsVPN never invents or assumes unsupported interfaces.

## 4. Design

### 4.1 The contract pair

- **On the L1:** the ACP-99 `ValidatorManager` (from the pinned `icm-contracts` release) plus the
  selected staking manager variant, deployed in the genesis deployment set
  ([l1-deployment.md](l1-deployment.md)).
- **On the P-Chain:** the Primary Network's L1 validation logic — external infrastructure that
  StarsVPN registers into but does not operate.

### 4.2 Two-phase registration and removal

```mermaid
sequenceDiagram
    participant OP as Validator operator
    participant L1 as L1 ValidatorManager
    participant PC as P-Chain - external
    OP->>L1: initialize registration (stake STV via staking manager)
    L1->>L1: record pending registration
    L1->>PC: registration request attested via Warp (L1 validator-set signed)
    PC->>PC: P-Chain registration transaction for the L1 validator
    PC->>L1: P-Chain attestation message via Warp
    L1->>L1: verify message, finalize: validator active with weight
    Note over OP,PC: Removal mirrors this: L1 initiation, P-Chain removal, attestation, then unbonding and withdrawal
```

Registration and removal are each **two-phase**: the L1 side records a pending intent, the
corresponding P-Chain transaction executes and is attested through Warp, and only after
verification on the receiving side does the manager finalize the membership change. This closes
the unilateral-manipulation window: neither an L1-side actor nor an off-chain actor can change the
validator set without both the L1's own state machine and the P-Chain agreeing.

### 4.3 Warp message lifecycle in validator management

1. **Emit:** the L1 manager emits a message (per the upstream interface) describing the pending
   validator operation.
2. **Sign and aggregate:** the message is signed by a quorum of the L1's current validators
   (BLS aggregation over consensus weight — see [warp-messaging.md](warp-messaging.md)); the
   quorum threshold follows the pinned upstream configuration and must never be assumed.
3. **Relay:** an untrusted off-chain relayer carries the message and its aggregate signature to
   the P-Chain (and, for the return path, from the P-Chain back to the L1).
4. **Verify:** the receiving side verifies the aggregate signature against the *registered*
   validator set of the source — the P-Chain for messages to the P-Chain; the P-Chain-tracked set
   for messages to the L1 — and only then executes.

### 4.4 PoS manager: native STV staking (candidate)

- Preferred candidate for mainnet: **`NativeTokenStakingManager`** (upstream family), so
  validators stake **native STV**, not an ERC-20 and not wrapped STV
  ([ADR-0005](../adr/0005-native-staking-manager.md)).
- Status after interface verification at the pinned release: **blocked** — the manager mints
  rewards on every withdrawal, so [ADR-0005](../adr/0005-native-staking-manager.md) §Conflict
  resolution (2026-12-25) ships the upstream PoA manager plus the transfer-only
  `ValidatorRewardsDistributor` for v0.1.0 and unblocks this candidate only when a non-minting
  reward path exists (upstream or a governed patch). Proceeding on invented interfaces remains
  forbidden.
- Delegation: supported **only if** the pinned upstream implementation supports it, with its
  parameters taken from upstream semantics (candidate: disabled until confirmed).
- Open questions (candidate answers in parentheses): minimum validator stake in STV
  (governance-set after simulation — no value fixed for v0.1.0); reward integration via a
  separate authorized distributor reading upstream stake state (candidate: yes — avoids
  double-counting the 3% service-fee share and the emission tranche, `SPEC-CANON.md` §7).

### 4.5 Churn limits

Validator-set changes are churn-limited by the manager's configuration so that a bounded amount
of consensus weight can change per period — keeping consensus stable and preventing abrupt weight
takeover. The exact churn parameters and their semantics are read from the pinned `icm-contracts`
release and set as candidate configuration before mainnet.

### 4.6 Uptime handling

- Uptime tracking follows the pinned upstream implementation's semantics — StarsVPN does not graft
  home-rolled uptime math onto upstream state.
- Penalties for validators are **never** based on raw uptime alone: they require objective evidence
  plus an appeal process (`SPEC-CANON.md` §7, [../validators/uptime.md](../validators/uptime.md)).
- Uptime and health are monitored operationally ([../validators/monitoring.md](../validators/monitoring.md)).

### 4.7 Identity separation

L1 validator identity is separate from VPN provider identity: validator admission confers zero
marketplace privileges and vice versa; combined operators must isolate processes, keys,
permissions, interfaces, and records (`SPEC-CANON.md` §4). Three flows stay distinct: STV
validator stake, STV provider collateral, and AVAX P-Chain operational fees.

## 5. Dependencies

Pinned `icm-contracts` release; Warp messaging precompile ([warp-messaging.md](warp-messaging.md));
P-Chain registration ([p-chain.md](p-chain.md)); STV supply and pool wiring
([native-stv.md](native-stv.md)).

## 6. Security assumptions

- Forgery resistance: a forged registration cannot pass because both sides verify Warp messages
  against registered validator sets; an attacker needs P-Chain or L1 quorum signing power.
- The pinned upstream manager contracts behave as documented and tested by upstream.
- Residual risks: P-Chain liveness dependency for lifecycle operations; small early validator set;
  relayer availability (relays are untrusted but can be delayed, causing lifecycle latency).

## 7. Limitations

- No manager is deployed; the interface verification ADR-0005 requires has not been performed.
- Function names, initialization parameters, and churn/uptime semantics are intentionally not
  enumerated here — they belong to the pinned release; inventing them would violate the honesty
  rules.

## 8. Test requirements

Full lifecycle state-machine tests on a local network with P-Chain simulation:
register → pending → Warp → active → initiate removal → P-Chain removal → completed → unbonding →
withdrawal; forgery/replay tests (invalid signatures, stale messages, non-atomic phase abuse);
churn-limit and weight tests; native-STV stake lock/unbond/withdraw path tests; separation tests
(no path moves provider collateral or AVAX fee budgets through the manager).

## 9. Implementation status

**PROPOSED** — no ValidatorManager deployment exists; no P-Chain coordination has been performed.
The staking-manager selection carries an **UPSTREAM DEPENDENCY** element (verification against the
pinned `icm-contracts` interface, ADR-0005).

## 10. Related documents

- [overview.md](overview.md) · [warp-messaging.md](warp-messaging.md) · [p-chain.md](p-chain.md) ·
  [l1-deployment.md](l1-deployment.md) · [consensus.md](consensus.md)
- [../validators/lifecycle.md](../validators/lifecycle.md) · [../validators/registration.md](../validators/registration.md) ·
  [../validators/staking.md](../validators/staking.md) · [../validators/delegation.md](../validators/delegation.md)
- [../contracts/validator-manager.md](../contracts/validator-manager.md) ·
  [../contracts/native-staking.md](../contracts/native-staking.md)
- [ADR-0004 — Validator management](../adr/0004-validator-management.md) ·
  [ADR-0005 — Native staking manager](../adr/0005-native-staking-manager.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §4, §7 · [../SPEC.md](../SPEC.md) §4, §23

## 11. References

- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
