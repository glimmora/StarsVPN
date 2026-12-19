# AVAX Operational Fees — Continuous Fee Model, Runway, and Lapse Recovery

**Status:** PROPOSED · **Canonical rule:** amounts read from live parameters at runtime — never hardcoded ([SPEC-CANON.md](../../SPEC-CANON.md) §2)

## 1. Purpose

Define how StarsVPN L1 validators manage the continuous AVAX operational fees that the P-Chain
charges them: the fee model, runway monitoring and alert thresholds, top-up procedures, safe
removal when balance runs low, and incident handling when fees lapse.

## 2. Scope

The AVAX fee flow only — one of three deliberately separated flows: validator STV stake
([staking.md](staking.md)) and VPN provider STV collateral
([ADR-0006](../adr/0006-provider-staking.md)) are never used to pay AVAX fees, and AVAX is never
stake. Subnet-EVM gas (STV-denominated) is a different concept entirely
([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)).

## 3. Background & research

Under ACP-77, a sovereign L1's validators pay **continuous P-Chain operational fees in AVAX** for as
long as they validate; the amounts are set by live P-Chain parameters, and
[SPEC-CANON.md](../../SPEC-CANON.md) §2 fixes two binding rules: read amounts at runtime and never
hardcode a fee; and never treat L1 validators as Primary Network validators — **no 2,000 AVAX
Primary Network stake requirement applies to them** ([overview.md](overview.md) §4.3).

## 4. Design

### 4.1 The continuous fee model

- The P-Chain continuously deducts operational fees from the validator's registered AVAX balance
  while it validates.
- The fee **rate is read from live P-Chain parameters at runtime** by the monitoring job and the
  operator tooling. No document, configuration default, or alert threshold may embed a fee amount
  as if permanent; every displayed amount is a snapshot of a runtime read.

### 4.2 Runway monitoring

Runway = current AVAX balance ÷ current runtime fee rate, recomputed on every fee read. The
monitoring job ([monitoring.md](monitoring.md) §4.3):

1. queries the live P-Chain fee parameters and the validator's balance;
2. recomputes runway and burn rate (including trend — is the rate rising?);
3. records snapshots for capacity planning and incident review.

Refresh cadence is a candidate operations parameter (candidate: at least daily, target hourly) —
but every recomputation must come from a fresh runtime read, never a cached rate.

### 4.3 Alert thresholds

Thresholds are candidate operations-policy values, set per validator by the operator and reviewed by
governance for foundation-operated validators:

| Condition (candidate) | Severity | Required action |
|---|---|---|
| runway ≤ 90 days | warning | schedule top-up; verify funding path |
| runway ≤ 30 days | critical | top up immediately |
| runway ≤ 7 days | emergency | top up **or** initiate safe removal now ([lifecycle.md](lifecycle.md)) |
| runtime fee rate rises materially | warning | recompute runway; adjust policy |

### 4.4 Top-up procedure

1. Transfer AVAX from the operator's AVAX treasury to the validator's registered fee balance using
   standard P-Chain wallet tooling.
2. Re-run the runtime read to confirm the new balance and recompute runway.
3. Record the top-up event (amount, transaction id, resulting runway) in the operations log.

### 4.5 Safe removal when balance runs low

If the operator decides not to top up, the validator must be removed **while fees are still
covered**: initialize removal on the manager, submit the P-Chain removal transaction, complete via
Warp, then unbond and withdraw ([lifecycle.md](lifecycle.md)). Never let the balance run dry while
Active when removal could have completed in time — lapse handling below is strictly worse.

### 4.6 Incident handling when fees lapse

- **What happens:** when the fee balance is exhausted, the validator's validation pauses — per
  upstream L1 mechanics it drops out of the active set and stops participating. It does not owe a
  2,000 AVAX stake (inapplicable); its STV stake is untouched ([staking.md](staking.md)).
- **Network risk:** the L1 continues with its remaining validators; if too many lapse at once the
  chain can stall. Multi-validator redundancy and the emergency alert tier exist to prevent exactly
  this ([monitoring.md](monitoring.md)).
- **Recovery path:** fund the balance (§4.4), then re-register through the standard two-phase
  registration ([registration.md](registration.md)). Upstream mechanics may impose a re-registration
  delay after a lapse — the exact rule must be read from the pinned release at integration time.
- **Afterwards:** file an incident report and review runway policy
  ([../operations/recovery.md](../operations/recovery.md)).

## 5. Dependencies

Live P-Chain fee parameters and balance (runtime reads), P-Chain wallet tooling, the monitoring
stack, and the two-phase lifecycle for safe removal/re-registration.

## 6. Security assumptions

- Fee-parameter reads use standard P-Chain interfaces of the pinned release; nothing trusts a
  third-party rate feed.
- The AVAX treasury wallet follows the same key-management rules as other owner keys
  ([key-management.md](key-management.md)).

## 7. Limitations

- Exact fee mechanics (rate parameters, lapse behavior, re-registration delays) are upstream-owned
  and unverified at pin time; this document fixes policy, not upstream numbers.
- Foundation-operated validator thresholds are candidates until the operations policy is accepted.

## 8. Test requirements

Runway computation from live reads (no hardcoded rates); threshold alert firing at each severity;
top-up verification; lapse drill on a P-Chain simulator (validation pauses, recovery via
re-registration); no code path pays AVAX fees from STV stake or provider collateral
([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — the fee model and
procedures are designed; no monitoring job, alert policy, or top-up automation is deployed, and no
L1 validator fee has ever been paid. All amounts shown anywhere are runtime reads or clearly-labeled
candidate thresholds.

## 10. Related documents

- [overview.md](overview.md) · [lifecycle.md](lifecycle.md) · [registration.md](registration.md) ·
  [staking.md](staking.md) · [monitoring.md](monitoring.md)
- [../blockchain/p-chain.md](../blockchain/p-chain.md) ·
  [../operations/monitoring.md](../operations/monitoring.md) ·
  [../operations/recovery.md](../operations/recovery.md)
- [ADR-0004](../adr/0004-validator-management.md)

## 11. References

- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- AvalancheGo — https://github.com/ava-labs/avalanchego
