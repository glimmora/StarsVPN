# Validator Lifecycle Diagram — ACP-99 Two-Phase State Machine

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose and scope

The L1 validator state machine under the official ACP-99 `ValidatorManager` pattern: two-phase
registration and two-phase removal coordinated with the external P-Chain via Warp messaging, including
the reward accrual and expiry paths.

## 2. State machine

```mermaid
stateDiagram-v2
    [*] --> RegistrationInitialized : initializeValidatorRegistration on the L1 manager
    RegistrationInitialized --> PendingOnPChain : P-Chain validator-addition transaction submitted
    PendingOnPChain --> Activated : Warp attestation verified, registration finalized
    Activated --> Activated : accrues validator rewards, 3 percent of fees plus emission tranche, candidate
    Activated --> RemovalInitialized : initiate removal on the L1 manager
    RemovalInitialized --> RemovalCompleted : P-Chain removal transaction and Warp attestation
    RemovalCompleted --> Unbonding : stake unlock begins
    Unbonding --> Withdrawn : owner withdraws stake
    Withdrawn --> [*]
    PendingOnPChain --> RegistrationExpired : P-Chain transaction never confirms, timeout path
    RegistrationExpired --> [*]
```

## 3. What the diagram shows

Registration is two-phase: the L1-side manager records a pending registration (`RegistrationInitialized`),
the P-Chain validator-addition transaction must confirm, and only after its Warp message is verified
on the L1 does membership and weight finalize (`Activated`) — forged or replayed additions fail Warp
verification, so the L1 validator set can only contain validators the P-Chain actually accepted. If
the P-Chain transaction never confirms, the registration expires harmlessly. Once active, a validator
participates in L1 consensus and accrues rewards (candidate: 3% of service fees plus a
governance-defined emission tranche — the tranche is an open tokenomics question that must be resolved
by simulation before mainnet; no guaranteed yields, no double-counting of emission and fee rewards).
Churn limits and uptime semantics follow the pinned icm-contracts release; uptime monitoring stays off
the consensus hot path. Removal mirrors registration: L1-side initiation, P-Chain removal transaction,
Warp attestation, completion; then unbonding and owner-initiated withdrawal. Three asset flows stay
distinct and are never commingled: STV validator stake, STV provider collateral (a separate economic
game), and AVAX P-Chain operational fees — the latter are continuous, read from live fee parameters at
runtime, and the 2,000 AVAX Primary Network requirement does not apply to L1 validators. L1 validator
identity is separate from VPN provider identity: combined operators must isolate processes, keys,
permissions, interfaces, and records, with no automatic cross-privileges in either direction. P-Chain
liveness is required for lifecycle events, not for VPN forwarding — a P-Chain outage pauses validator
changes, not traffic.

## 4. Related documents

- [../adr/0004-validator-management.md](../adr/0004-validator-management.md) · [../adr/0005-native-staking-manager.md](../adr/0005-native-staking-manager.md)
- [../blockchain/validator-manager.md](../blockchain/validator-manager.md) · [../blockchain/warp-messaging.md](../blockchain/warp-messaging.md) · [../blockchain/p-chain.md](../blockchain/p-chain.md)
- [../validators/lifecycle.md](../validators/lifecycle.md) · [../validators/registration.md](../validators/registration.md) · [../validators/staking.md](../validators/staking.md) · [../validators/rewards.md](../validators/rewards.md) · [../validators/uptime.md](../validators/uptime.md) · [../validators/key-management.md](../validators/key-management.md)
- [../tokenomics/validator-rewards.md](../tokenomics/validator-rewards.md)
- Companion packs: [avalanche-l1.md](avalanche-l1.md) · [recovery.md](recovery.md) · [upgrade-process.md](upgrade-process.md)

## 5. Test requirements

Full lifecycle state-machine tests on a local network with a P-Chain simulator (register → pending →
Warp → active → initiate removal → P-Chain removal → completed → unbonding → withdrawal), invalid and
stale Warp message rejection, churn-limit and weight tests, and combined-operator isolation checks
([../testing/validator-testing.md](../testing/validator-testing.md),
[../testing/blockchain-testing.md](../testing/blockchain-testing.md)).

## 6. Implementation status

**PROPOSED** — no ValidatorManager deployment exists and no P-Chain coordination has been performed.
The staking-manager integration (`NativeTokenStakingManager` candidate) is gated on the actual upstream
icm-contracts interface; the reward tranche is unresolved (open tokenomics question) per
[SPEC-CANON.md](../../SPEC-CANON.md) §2, §7.

## 7. References

- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
