# ADR-0004: Validator Management (ACP-99, Two-Phase Lifecycle, Warp)

**Status:** Accepted, canonical for v0.1.0
**Date:** 2026-12-19
**Supersedes:** none

## Problem

The StarsVPN L1 needs a validator admission/removal mechanism that is anchored in the Avalanche
P-Chain (the source of truth for L1 validator membership), is driven by audited official
contracts rather than bespoke code, and keeps L1 validator identity separate from VPN provider
identity. This ADR fixes the validator lifecycle. Scope: validator set management only; stake
amounts and reward flows are ADR-0005, provider staking is ADR-0006.

## Requirements

- Use the official **ACP-99 `ValidatorManager`** pattern (avalanche-foundation/ACPs #99,
  icm-contracts) — the only sanctioned mechanism for L1 validator set management.
- Two-phase registration and two-phase removal, coordinated with the P-Chain via **Warp
  messaging**.
- Maintain validator lifecycle states explicitly: registration, activation, weight, uptime,
  removal, unbonding, withdrawal, key rotation, recovery, churn limits, monitoring.
- L1 validators are **separate** from VPN providers; combined operators must isolate processes,
  keys, permissions, interfaces, and records; no automatic cross-privileges.
- Distinguish three asset flows: STV validator stake, STV provider collateral, AVAX P-Chain
  operational fees (read from live fee parameters at runtime; never hardcoded; the 2,000 AVAX
  Primary Network requirement does not apply to L1 validators).
- Do not invent unsupported contract interfaces.

## Research

ACP-99 specifies the validator-set-manager contract pattern for Avalanche L1s: an on-chain
manager contract on the L1 tracks the validator set, and registration/removal completes only
after P-Chain transactions are attested back to the L1 via Warp. The Validator Manager
documentation describes the lifecycle: a validator registration starts pending on the L1, is
finalized on the L1 only after the P-Chain `RegisterL1ValidatorTx` is confirmed and its Warp
message is verified (corrected 2026-12-25 per acp-99-integration.md §8: post-ACP-77 the
transaction is `RegisterL1ValidatorTx`, not `AddValidatorTx`); removal mirrors this with an
L1-side initiation and P-Chain completion. The ICM contracts repository provides the reference
implementations (including staking manager variants, ADR-0005). The staking and validator
management material confirms that L1 validators
pay continuous P-Chain AVAX operational fees and that fee amounts must be read from live
parameters. Warp messaging provides the P-Chain→L1 message channel whose signatures are verified
by the AvalancheGo node, so forged validator-addition messages are infeasible without P-Chain
signing power.

### References

- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Staking & validator management blog — https://build.avax.network/blog/staking-and-validator-management
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets

## Alternatives considered

1. **Custom PoA validator set (admin multisig updates a whitelist).** Simple, but unaudited
   bespoke consensus-adjacent code, no P-Chain anchoring (the chain drifts from canonical
   Avalanche infrastructure), and a compromised multisig could rewrite the validator set
   arbitrarily. Rejected for audit-surface and centralization reasons.
2. **Manual validator whitelisting via off-chain coordination.** No on-chain state machine: race
   conditions between P-Chain membership and L1 perception, no Warp verification, no churn
   limits, unrecoverable operator errors. Rejected.
3. **Forked icm-contracts with modified lifecycle semantics.** Loses upstream audit history and
   security patches; every upstream fix must be re-ported. Rejected; StarsVPN uses the official
   implementations unmodified and adds only wrapper policy contracts in front of them.

## Decision

StarsVPN adopts the **official ACP-99 `ValidatorManager`** pattern from icm-contracts on the L1.
Registration is **two-phase**: (1) the manager records a pending registration on the L1;
(2) after the corresponding P-Chain validator-addition transaction confirms, a Warp message
attesting it is verified on the L1, and the manager finalizes the validator's membership and
weight. Removal mirrors this: L1-side initiation, P-Chain removal transaction, Warp attestation,
then completion, unbonding, and withdrawal. Churn limits and uptime semantics follow the pinned
icm-contracts release. **L1 validator identity is separate from VPN provider identity**:
validator admission confers zero marketplace privileges, and provider registration confers zero
validator privileges; combined operators must isolate processes, keys, permissions, interfaces,
and records (`SPEC-CANON.md` §4). Validator stake (STV), provider collateral (STV), and AVAX
P-Chain operational fees are three distinct flows, never commingled.

## Security consequences

Two-phase + Warp verification means the L1 validator set can only contain validators the P-Chain
actually accepted — forged or replayed registrations fail Warp verification. Using official,
audited icm-contracts minimizes bespoke consensus-adjacent code. Residual risks: a small early
validator set (mitigated by churn limits and admission policy); dependency on P-Chain liveness
for lifecycle operations (monitoring required).

## Privacy consequences

The validator set is public settlement-plane data. No client or VPN-usage data is involved in
validator management. Combined operators must keep records separated so provider-side and
validator-side data cannot be joined.

## Performance consequences

Churn-limited membership changes keep consensus steady; Warp verification cost is per lifecycle
event, not per block. Validator uptime monitoring stays off the hot path.

## Economic consequences

Validators pay continuous AVAX P-Chain operational fees (runtime-read; runway monitoring and
alerts are operational requirements). STV stake amounts/rewards are ADR-0005. Providers gain
nothing validator-side by staking collateral, and vice versa — the two Sybil/economic games are
deliberately independent (ADR-0006).

## Migration requirements

Nothing deployed. The ValidatorManager and any wrapper policy contracts must be deployed at
genesis and wired to the P-Chain via the official deployment tooling; validator lifecycle
documentation (states, transitions, error codes) must exist before any validator is registered.

### Test requirements

- Full lifecycle state-machine tests on a local network with a P-Chain simulator:
  register → pending → Warp → active → initiate removal → P-Chain removal → completed →
  unbonding → withdrawal.
- Forgery/replay tests: invalid Warp signatures, stale messages, non-atomic phase abuse.
- Churn-limit and weight tests; combined-operator isolation checks (no cross-privilege paths).

## Rejected alternatives

- Custom PoA whitelist: rejected — unaudited, centralized, no P-Chain anchoring.
- Manual off-chain whitelisting: rejected — no verification, race-prone.
- Modified icm-contracts fork: rejected — audit drift; upstream fixes only.
- Reusing provider collateral as validator stake: rejected — conflates two economic roles
  (ADR-0005/0006 separation).

## Related ADRs / documents

- [ADR-0001 — Sovereign Avalanche L1 selection](0001-avalanche-l1-selection.md)
- [ADR-0005 — Native staking manager](0005-native-staking-manager.md)
- [ADR-0006 — Provider staking](0006-provider-staking.md)
- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §2, §4 · [`../SPEC.md`](../SPEC.md) §4, §23

## Implementation status

PROPOSED — decision accepted and canonical for v0.1.0; no ValidatorManager deployment exists and
no P-Chain coordination has been performed.
