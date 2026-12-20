# StarsGovernor (v1) — Parameter Registry, Timelock, Multisig, Emergency Controls

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §10 · **Spec:** [../SPEC.md](../SPEC.md) Part XII §28

## 1. Purpose

Specify `StarsGovernor`, the v1-minimal governance contract: a parameter registry with
timelock-delayed changes, multisig administration at launch, scoped emergency pause controls, and
the progressive-decentralization path — with honest scope limits on every power.

## 2. Scope

Governance machinery only. Economic rationale of parameters: [../tokenomics/governance.md](../tokenomics/governance.md);
treasury operations: [treasury.md](treasury.md); dispute parameters:
[disputes.md](disputes.md); network-level upgrades (chain upgrades are a different mechanism,
[../blockchain/upgrades.md](../blockchain/upgrades.md)) are out of scope.

## 3. Background & research

SPEC-CANON §10 fixes the launch posture: multisig + timelock over parameter changes, progressive
decentralization, immutable-first contracts, documented authorization for every administrative
operation, and an emergency pause with a documented procedure. Master spec Part XII §28 mandates
timelocks, multisig administration, and emergency controls as contract-system requirements. v1 is
deliberately minimal: no token voting exists at launch, and none is claimed.

## 4. Design

### 4.1 Parameter registry

StarsGovernor stores typed parameters, each versioned: fee split (provider share, role sub-split
entry/middle/exit, treasury/validator/security/ecosystem shares), provider stake tiers and
role minimums ([provider-staking.md](provider-staking.md)), dispute window and appeal window
durations ([disputes.md](disputes.md)), dispute bond defaults, batch size caps
([settlement.md](settlement.md)), pause flags and pause max duration, and the timelock delay
itself. Consumers read values at execution time and **record the parameter version used** in their
events — settled history is never recomputed when parameters change (ADR-0017).

### 4.2 Timelock-delayed parameter changes

Every change follows: `ParameterQueued(key, newValue, executableAfter)` → delay (candidate
duration) → `ParameterExecuted(key, oldValue, newValue, version)`. Cancellation is possible until
execution. The timelock has no emergency bypass for parameter changes; only the scoped pause
(4.5) has a faster path, and the pause changes no parameters.

### 4.3 Multisig administration at launch (candidate 3-of-5)

The launch administration is a **candidate 3-of-5 multisig** (threshold and signer set are
candidate parameters, published at launch). Multisig members are the only addresses that can
queue parameter changes, treasury spends ([treasury.md](treasury.md) §4.3), verifier registrations
([zk-verification.md](zk-verification.md)), and trigger the pause. All multisig actions still pass
through the timelock except the pause itself. Signer key hygiene follows
[../validators/key-management.md](../validators/key-management.md) practices.

### 4.4 Progressive decentralization plan

1. **v1 (launch):** candidate 3-of-5 multisig + timelock over parameters; no token voting.
2. **Widening:** larger multisig and more signers — a parameter change, not a redesign.
3. **On-chain parameter governance:** any token-voting stage requires economic simulation results,
   an accepted ADR, and an explicit governance decision. No date, threshold, or token mechanism is
   claimed today; nothing in v1 architecture assumes it arrives.

### 4.5 Emergency controls (pause) with clear scope limits

The guardian role (at launch: the same multisig, candidate) can pause exactly three scopes:

| Scope | Paused operation |
|---|---|
| `MARKETPLACE` | new quote acceptance |
| `ESCROW` | new escrow locks |
| `SETTLEMENT` | new batch submission and finalization |

Explicitly **never in scope**: moving funds; blocking permissionless refunds after window expiry;
altering settled marks or claimable balances; changing parameters without the timelock; pausing
claims of already-booked rewards; pausing anything outside the contract system. A pause is
**bounded** (candidate max duration) and auto-lapses unless re-asserted — a stuck pause cannot
become a permanent freeze. Every pause action emits scope and expiry.

### 4.6 Events catalog

| Event | Payload | Purpose |
|---|---|---|
| `ParameterQueued` | key, new value, executable after | change proposal |
| `ParameterCanceled` | key | cancellation inside the delay |
| `ParameterExecuted` | key, old value, new value, version | change execution |
| `MultisigChanged` | threshold, signer set | administration change (candidate stage) |
| `PauseSet` | scope, expiry | emergency pause |
| `PauseLapsed` | scope | automatic expiry (honest default) |
| `TimelockDelayChanged` | new delay | self-governing delay change |

## 5. Dependencies

All parameter-consuming contracts ([settlement.md](settlement.md), [rewards.md](rewards.md),
[disputes.md](disputes.md), [treasury.md](treasury.md), [provider-staking.md](provider-staking.md),
[zk-verification.md](zk-verification.md)); timelock delay candidate values; multisig signing
infrastructure.

## 6. Security assumptions

Multisig signers are distinct, independently secured, and above candidate threshold; the timelock
delay gives all users an observation window; the registry is append-oriented (old versions remain
readable) so every historical action stays interpretable.

## 7. Limitations

v1 is centralized by design — the multisig can change any listed parameter after the timelock;
this is stated plainly, not hidden ([SPEC-CANON.md](../../SPEC-CANON.md) §10 launch posture).
Threshold, signer set, delay, and pause durations are candidates pending ratification. Progressive
decentralization is a plan, not a scheduled feature.

## 8. Test requirements

Timelock ordering (early execution reverts; cancellation works); parameter-version recording
across consumers; pause scope matrix (paused scopes halt; refunds, claims, and finalized sessions
proceed); pause auto-lapse; multisig threshold enforcement;
([../testing/contract-testing.md](../testing/contract-testing.md),
[../testing/invariant-testing.md](../testing/invariant-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — `StarsGovernor` is implemented at skeleton depth in `contracts/`,
with the parameter queue exercised by the invariant campaign; it is unaudited and undeployed, and
the multisig threshold and all durations remain candidate parameters.

## 10. Related documents

- [treasury.md](treasury.md) · [rewards.md](rewards.md) · [settlement.md](settlement.md) ·
  [disputes.md](disputes.md) · [provider-staking.md](provider-staking.md) ·
  [zk-verification.md](zk-verification.md) · [quill-integration.md](quill-integration.md) ·
  [security.md](security.md)
- [../tokenomics/governance.md](../tokenomics/governance.md) ·
  [../security/smart-contract-security.md](../security/smart-contract-security.md)
- [../blockchain/upgrades.md](../blockchain/upgrades.md) ·
  [../diagrams/upgrade-process.md](../diagrams/upgrade-process.md)

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ACP-77 (sovereign-chain governance context) — https://build.avax.network/docs/acps/77-reinventing-subnets
- Safe (multisig account infrastructure) — https://safe.global
