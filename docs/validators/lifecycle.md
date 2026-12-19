# Validator Lifecycle — States, Transitions, and Stake Flow

**Status:** PROPOSED · **Pattern:** ACP-99 two-phase lifecycle via Warp ([ADR-0004](../adr/0004-validator-management.md))

## 1. Purpose

Define the complete StarsVPN L1 validator lifecycle: every state, every legal transition, who or what
triggers each transition (manager contract, P-Chain transaction, or Warp message), and when STV
stake is locked, unbonded, and withdrawn.

## 2. Scope

The state machine and its ownership rules. Step-by-step registration operations are in
[registration.md](registration.md); stake amounts and staking-manager locking mechanics are in
[staking.md](staking.md); VPN provider lifecycles are out of scope
([../nodes/provider-registration.md](../nodes/provider-registration.md)).

## 3. Background & research

Under ACP-99, an L1-side `ValidatorManager` contract tracks the validator set, and a membership
change completes only after the corresponding P-Chain transaction is attested back to the L1 by a
Warp message verified by the node. A registration begins as a pending record on the L1, is accepted
on the P-Chain by the validator-addition transaction, and is finalized on the L1 only when the Warp
completion message verifies. Removal mirrors this: L1-side initiation, P-Chain removal transaction,
Warp attestation, then completion, unbonding, and withdrawal
([ADR-0004](../adr/0004-validator-management.md)). Churn limits and uptime semantics follow the
pinned icm-contracts release. State names below are the StarsVPN operations vocabulary; the pinned
upstream release is authoritative for exact event and function names.

## 4. Design

### 4.1 State machine

```mermaid
stateDiagram-v2
    state "Unregistered" as UNREG
    state "Registered (L1 pending record, stake locked)" as REG
    state "Pending (P-Chain phase)" as PEND
    state "Active (weight set, uptime tracked)" as ACT
    state "Removal initialized (L1 pending removal)" as REMI
    state "Removal complete (Warp verified)" as REMC
    state "Unbonding" as UNB
    state "Withdrawn" as WD
    [*] --> UNREG
    UNREG --> REG : phase 1 - manager records pending registration on the L1
    REG --> PEND : phase 2 - operator submits P-Chain add-validator transaction
    PEND --> ACT : Warp completion message verified by the manager
    PEND --> UNREG : deadline expires or Warp message fails verification
    ACT --> REMI : removal phase 1 - manager records pending removal on the L1
    REMI --> REMC : P-Chain remove-validator transaction + Warp message verified
    REMI --> ACT : pending removal deadline expires, removal aborted
    REMC --> UNB : stake unlock begins per staking-manager semantics
    UNB --> WD : owner withdraws stake and accrued rewards
    WD --> [*]
```

### 4.2 Who triggers what

| Transition | What triggers it | Who/what performs it |
|---|---|---|
| → Registered | initialization call on the manager; prerequisites validated; STV stake locked | validator operator, via the L1 (through any StarsVPN policy wrapper) |
| → Pending | P-Chain add-validator transaction | validator operator, from the P-Chain owner wallet (AVAX fees at live parameters) |
| → Active | Warp completion message verified on the L1 | anyone may relay the completion call; the manager accepts only a valid Warp attestation |
| → Removal initialized | removal initialization on the manager | validator operator or an authorized policy path; honest operators remove before the AVAX fee runway runs out ([avax-fees.md](avax-fees.md)) |
| → Removal complete | P-Chain remove-validator transaction, then its Warp message | operator submits the P-Chain transaction; the completion call is relayed and verified on the L1 |
| → Unbonding → Withdrawn | stake unlock elapses; owner claims | staking-manager semantics; the owner address withdraws |

Pending lifecycle records carry a deadline per upstream semantics: an operation not completed on the
P-Chain in time simply expires and must be re-initialized. It is never force-completed without a
valid Warp message.

### 4.3 Weight and uptime

On activation the manager assigns the validator's consensus weight per upstream rules (the
native-staking variant derives weight from stake; the exact formula is read from the pinned
release), and the validation uptime window begins ([uptime.md](uptime.md)).

### 4.4 Churn limits

Membership and weight changes are bounded by the upstream churn limits; StarsVPN follows them
rather than inventing its own ([../GLOSSARY.md](../GLOSSARY.md), "Churn"). Churn limits keep
consensus steady and cap the blast radius of any single lifecycle failure
([ADR-0004](../adr/0004-validator-management.md)).

## 5. Dependencies

- Pinned icm-contracts release (ACP-99 manager plus staking manager), AvalancheGo, Subnet-EVM, the
  Warp precompile, and P-Chain transaction formats
  ([../blockchain/warp-messaging.md](../blockchain/warp-messaging.md)).
- P-Chain liveness for every phase-2 completion — an external dependency monitored in
  [monitoring.md](monitoring.md).

## 6. Security assumptions

- Warp verification is correct per upstream code: forged or replayed membership changes fail.
- Both phases must agree before membership changes; neither the L1 nor the P-Chain side can
  unilaterally rewrite the validator set.
- Operator key compromise is contained to that operator's own lifecycle operations
  ([key-management.md](key-management.md)).

## 7. Limitations

- Nothing is deployed; the state machine exists only as design over upstream code not yet pinned.
- Exact deadlines, weight formulas, and unbonding durations are upstream-defined and must be read
  from the pinned release before this document can state concrete values.

## 8. Test requirements

Full state-machine tests on a local network with a P-Chain simulator: register → pending → Warp →
active → initialize removal → P-Chain removal → completed → unbonding → withdrawal; Warp
forgery/replay cases; deadline expiry and retry; churn-limit enforcement
([../testing/validator-testing.md](../testing/validator-testing.md),
[ADR-0004](../adr/0004-validator-management.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)), with an `UPSTREAM DEPENDENCY`
element — the lifecycle is defined entirely by the official ACP-99 pattern and executes only
against the pinned icm-contracts release. No manager is deployed and no lifecycle transition has
been executed on any network.

## 10. Related documents

- [overview.md](overview.md) · [registration.md](registration.md) · [staking.md](staking.md) ·
  [rewards.md](rewards.md) · [uptime.md](uptime.md)
- [../blockchain/validator-manager.md](../blockchain/validator-manager.md) ·
  [../blockchain/p-chain.md](../blockchain/p-chain.md)
- [ADR-0004](../adr/0004-validator-management.md) ·
  [ADR-0005](../adr/0005-native-staking-manager.md)

## 11. References

- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
