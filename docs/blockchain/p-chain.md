# P-Chain Relationship — Registration, Operational AVAX Fees, Edge Cases

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2 ·
**Fee amounts:** read from live parameters at runtime — never hardcoded

## 1. Purpose

Define the StarsVPN L1's relationship to the Avalanche P-Chain: what the P-Chain is used for, the
registration transactions, the **continuous operational AVAX fees** L1 validators must pay (with
runway monitoring, alert thresholds, and the top-up procedure), the explicit non-requirement of the
2,000 AVAX Primary Network stake, and the edge cases of fee exhaustion.

## 2. Scope

The P-Chain as external infrastructure for the L1. The validator lifecycle mechanism is
[validator-manager.md](validator-manager.md); the Warp transport is [warp-messaging.md](warp-messaging.md);
operator procedures are [../validators/avax-fees.md](../validators/avax-fees.md).

## 3. Background & research

Under ACP-77, an L1 registers with the P-Chain and coordinates its validator set through the
ACP-99 pattern: the P-Chain is the source of truth that the P-Chain side of registration points
at, while the L1's own ValidatorManager tracks membership on-chain. L1 validators pay **continuous
P-Chain operational fees in AVAX** — the Avalanche staking and validator-management material
describes this as an ongoing, fee-based cost of operating an L1 validator, in contrast to the
large up-front stake of Primary Network validation. Fee parameters live on the P-Chain and change
there; **amounts are read from live parameters at runtime and are never hardcoded in StarsVPN
documentation, dashboards, or code** (`SPEC-CANON.md` §2).

## 4. Design

### 4.1 What the P-Chain is used for

| Use | Mechanism | Owner |
|---|---|---|
| L1/chain registration | P-Chain registration transactions per the pinned tooling | deployment role, authorization-gated ([l1-deployment.md](l1-deployment.md)) |
| Validator registration/removal | the two-phase ACP-99 flow; P-Chain-side transactions per the pinned AvalancheGo release | validator operator + L1 ValidatorManager ([validator-manager.md](validator-manager.md)) |
| Warp message anchoring | P-Chain-tracked validator sets make cross-chain attestations verifiable ([warp-messaging.md](warp-messaging.md)) | upstream machinery |
| Continuous operational fees | ongoing AVAX fees charged to the L1's validator registrations | validator operators (below) |

The P-Chain is **external infrastructure**: StarsVPN does not operate it, and its liveness is a
dependency for validator-set *changes* only — never for VPN packet forwarding
(`SPEC-CANON.md` §4).

### 4.2 Continuous operational AVAX fees

- **Who pays:** each L1 validator operator maintains an AVAX balance on the P-Chain from which
  ongoing validation fees are drawn. This is a third, distinct asset flow — separate from STV
  validator stake and STV provider collateral (ADR-0004/ADR-0005 separation).
- **How much:** read from live fee parameters at deployment and continuously re-read at runtime.
  StarsVPN never publishes a fixed "monthly fee" number, because the parameters are P-Chain
  properties, not StarsVPN decisions.
- **Runway monitoring:** every validator operator (and the shared operations dashboard) computes
  `operational runway = current AVAX balance / current live fee rate` and tracks it continuously
  ([../validators/avax-fees.md](../validators/avax-fees.md)).
- **Alert thresholds (candidate parameters, marked as such):** warn when runway falls below 90
  days; critical alert below 30 days; both thresholds are candidates to be ratified per-operator
  before mainnet. Alerts page the operator on-call, not just a dashboard color.
- **Top-up procedure:** (1) operator acknowledges the alert; (2) top-up from the operator's
  AVAX-funded P-Chain wallet under the documented authorization policy — top-ups are fund
  movements and therefore require explicit authorization per master-spec Part XXIII; (3) runway
  recomputation is confirmed on the dashboard. Top-up wallets are environment-specific and never
  shared with application or provider key material ([recovery.md](recovery.md)).

### 4.3 Non-requirement: the 2,000 AVAX Primary Network stake

The 2,000 AVAX minimum applies to **Primary Network validators** (validating the P/C/X chains of
the Primary Network). **It does not apply to L1 validators.** L1 validators pay the ongoing
operational fees above instead of the Primary Network staking requirement. Documentation, onboarding
guides, and economics spreadsheets must never impose, assume, or budget for a 2,000 AVAX stake for
L1 validation. (Conversely, L1 validators are not Primary Network validators and gain no
Primary Network validation rights.)

### 4.4 Edge cases

| Case | Behavior | Handling |
|---|---|---|
| Fee exhaustion (runway hits zero) | the validator's registration lapses on the P-Chain side and the L1 completes the removal flow; the chain continues finalizing with the remaining validators as long as consensus weight remains sufficient | on-call runbook: top up immediately, then re-register through the standard two-phase flow ([validator-manager.md](validator-manager.md)); investigate why alerts were missed |
| Insufficient remaining validators | liveness is lost; the chain halts pending re-registration — a liveness incident, not a fund-safety incident | escalation per [recovery.md](recovery.md); communication per incident-response policy |
| P-Chain unavailability | registration/removal/uptime messages stall; the existing validator set keeps finaling blocks | monitor P-Chain status; queue lifecycle operations; never attempt bypasses of the two-phase protocol |
| Fee-parameter change upstream | runway math changes silently | fee parameters are re-read at runtime, so dashboards self-correct; a parameter-change alert from upstream release tracking ([upgrades.md](upgrades.md)) triggers a runway review |

## 5. Dependencies

P-Chain accessibility; pinned AvalancheGo release (P-Chain transaction formats); AVAX acquisition
for operators (testnet faucets on Fuji; explicit budgeting for mainnet); monitoring stack.

## 6. Security assumptions

- The P-Chain honestly tracks L1 validator registrations and fee accounting (Primary Network
  security assumption — external).
- Operational wallets are isolated from application and provider keys and are never stored in the
  repository or on public RPC infrastructure (`SPEC-CANON.md` §10).

## 7. Limitations

- Fee amounts are runtime-dependent: this document deliberately states no amounts, and any numbers
  appearing in ops tooling must be live-read.
- Alert thresholds are candidates; the real cadence of P-Chain fee dynamics is observed only after
  Fuji/staging deployments.
- P-Chain liveness is outside StarsVPN's control; only the operational response is in scope.

## 8. Test requirements

Runway computation tests against a simulated P-Chain fee-parameter feed (including mid-test
parameter changes); alert-threshold firing tests with a deliberately drained wallet on staging;
top-up and re-registration drill end-to-end; fee-exhaustion drill (validation lapse → removal
completion → re-registration); separation tests (no path touches STV stake or provider collateral).

## 9. Implementation status

**PROPOSED** — no P-Chain registration has been performed by StarsVPN in any environment; runway
monitoring and alert thresholds exist only as this design.

## 10. Related documents

- [overview.md](overview.md) · [validator-manager.md](validator-manager.md) · [warp-messaging.md](warp-messaging.md) ·
  [l1-deployment.md](l1-deployment.md) · [recovery.md](recovery.md)
- [../validators/avax-fees.md](../validators/avax-fees.md) · [../validators/monitoring.md](../validators/monitoring.md) ·
  [../validators/registration.md](../validators/registration.md)
- [ADR-0004 — Validator management](../adr/0004-validator-management.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2 · [../SPEC.md](../SPEC.md) §4.1, Part XXIII

## 11. References

- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
