# Validator Registration — Two-Phase Mechanics

**Status:** PROPOSED · **Pattern:** ACP-99 phase 1 on the L1, phase 2 on the P-Chain, completion via Warp ([ADR-0004](../adr/0004-validator-management.md))

## 1. Purpose

Specify how a StarsVPN L1 validator is registered: the two-phase mechanics, prerequisites, failure
modes, and retry policy. Registration is the entry point of the whole lifecycle
([lifecycle.md](lifecycle.md)).

## 2. Scope

Registration only — activation attributes (weight, uptime start) are covered in
[lifecycle.md](lifecycle.md) §4.3; staking prerequisites are detailed in [staking.md](staking.md);
AVAX fee funding is detailed in [avax-fees.md](avax-fees.md). Provider onboarding is a different
process ([../nodes/provider-registration.md](../nodes/provider-registration.md)).

## 3. Background & research

ACP-99 requires both the L1 and the P-Chain to agree before a validator joins: the L1 manager
records a pending registration, the operator completes the P-Chain validator-addition transaction,
and the L1 finalizes membership only when the Warp message attesting that transaction verifies
([ADR-0004](../adr/0004-validator-management.md)). StarsVPN does not invent any interface beyond
this: exact function names, deadlines, and parameter rules come from the pinned icm-contracts
release ([ADR-0005](../adr/0005-native-staking-manager.md)).

## 4. Design

### 4.1 The two phases

```mermaid
sequenceDiagram
    participant Op as Validator operator
    participant Mgr as ValidatorManager on StarsVPN L1
    participant PC as P-Chain (external)
    Op->>Mgr: initialize registration (STV stake locked)
    Mgr-->>Op: pending registration recorded, with deadline
    Op->>PC: add-validator transaction (AVAX fees at live parameters)
    PC-->>Op: transaction confirmed
    PC-->>Mgr: Warp completion message
    Mgr-->>Mgr: verify Warp attestation, finalize registration
    Note over Mgr: validator is now Active: weight set, uptime window starts
```

**Phase 1 (L1).** The operator calls the manager's registration-initialization function (directly
or through a StarsVPN policy wrapper). The manager validates prerequisites, locks the STV stake via
the staking manager ([staking.md](staking.md)), and records a pending registration with a deadline.

**Phase 2 (P-Chain).** The operator submits the P-Chain validator-addition transaction for the L1,
paying P-Chain operational fees per the parameters live at submission time — amounts are read at
runtime and never hardcoded ([avax-fees.md](avax-fees.md)). Once the transaction confirms, the
P-Chain-side record exists and a Warp message attesting it can be relayed to the L1.

**Completion.** The completion call may be relayed by the operator or any relayer; the manager
accepts it only with a valid Warp attestation and only inside the deadline. On success the
validator becomes **Active**: weight is set per upstream rules and the uptime window starts
([lifecycle.md](lifecycle.md)).

### 4.2 Prerequisites

- STV stake at or above the validator minimum stake — a candidate parameter pending simulation and
  governance ([staking.md](staking.md)).
- An AVAX balance with adequate runway for continuous P-Chain operational fees at the current
  runtime fee rate ([avax-fees.md](avax-fees.md)).
- Node identity and signing keys generated and installed on the validator host
  ([key-management.md](key-management.md)).
- A P-Chain owner wallet able to sign the add-validator transaction, and the L1-side owner address
  that will later withdraw stake and rewards.
- Registration headroom inside the upstream churn limits ([lifecycle.md](lifecycle.md) §4.4).

### 4.3 Failure modes

| Failure | Detection | Handling |
|---|---|---|
| Phase-1 prerequisites fail (stake below minimum, churn headroom exhausted, malformed keys) | manager reverts | correct the prerequisite, re-run phase 1 |
| P-Chain transaction never submitted or never confirms before the deadline | pending registration expires | phase-1 record lapses; locked stake is handled per staking-manager semantics; re-initialize |
| Warp message invalid, stale, or replayed | manager verification fails | completion rejected; registration can only be finalized by a valid attestation |
| AVAX balance too low to keep validating after registration | runway monitoring ([monitoring.md](monitoring.md)) | top up immediately or do not proceed ([avax-fees.md](avax-fees.md)) |

### 4.4 Retry policy

An expired or failed registration is retried by re-initializing phase 1. There is no on-chain
penalty for an honest failed attempt beyond spent transaction fees, and retries are bounded by the
upstream churn limits. Repeated failures must raise an alert in the monitoring pipeline — they
indicate an operator or tooling problem, not a protocol problem.

## 5. Dependencies

Pinned icm-contracts release, AvalancheGo, Subnet-EVM, Warp precompile, P-Chain transaction formats,
and StarsVPN deployment artifacts (chain ID, manager addresses) from
[../blockchain/l1-deployment.md](../blockchain/l1-deployment.md).

## 6. Security assumptions

- Only registrations the P-Chain actually accepted can complete; forged completions fail Warp
  verification ([ADR-0004](../adr/0004-validator-management.md)).
- The L1 owner address controls withdrawal; the P-Chain owner wallet controls the add-validator
  transaction. Compromise of either is scoped by the key-management rules
  ([key-management.md](key-management.md)).

## 7. Limitations

- Function names, deadlines, and exact parameter validation are upstream-defined; this document
  deliberately avoids asserting a Solidity interface that has not been verified against the pinned
  release (no invented interfaces).
- Nothing has been registered on any network; the flow has never been executed.

## 8. Test requirements

Registration happy path and every failure mode above on a local network with a P-Chain simulator;
deadline expiry and retry; forged/stale/replayed Warp completions; double-initialization and
re-entrancy checks; churn-limit rejection
([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)), with an `UPSTREAM DEPENDENCY`
element — registration mechanics exist only as design; the executing code is the official
icm-contracts release, not yet pinned or deployed.

## 10. Related documents

- [overview.md](overview.md) · [lifecycle.md](lifecycle.md) · [staking.md](staking.md) ·
  [avax-fees.md](avax-fees.md) · [key-management.md](key-management.md)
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
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
