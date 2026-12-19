# Economic Attacks — Fraud, Sybil Economics, Griefing, Manipulation, Capture

**Status:** PROPOSED (frameworks only; no simulation, no deployed market) · **Spec:** [../SPEC.md](../SPEC.md) §22, §26 · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose

Map the economic attack surface of the StarsVPN marketplace: what each attack tries, how it would
be detected, what mitigates it, and what the evidence-based-slashing rule permits as a response.
**No attack-cost numbers are fabricated here** — every amount in this system is a candidate
parameter, and only the economic simulation required before mainnet may produce figures
([SPEC-CANON.md](../../SPEC-CANON.md) §7). This file supplies frameworks, not prices.

## 2. Scope

Economic abuse of the marketplace, settlement, staking, and governance. Contract-level mechanics:
[smart-contract-security.md](smart-contract-security.md); Sybil routing consequences:
[routing-security.md](routing-security.md) §4.7; staking design: [ADR-0006](../adr/0006-provider-staking.md).

## 3. Background & research

The payment design (escrow → signed vouchers → receipts → idempotent batch settlement,
[ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md)) defines
the fraud surface: every value flow is signature-bound and escrow-capped. VPN0
(https://arxiv.org/abs/1910.00159) frames verifiable service delivery; Tor's Sybil literature frames
route-capture economics (https://spec.torproject.org/).

## 4. Design — attack register

| Attack | What it tries | Detection | Mitigation | Residual |
|---|---|---|---|---|
| **Fake bandwidth claims** | Advertise capacity beyond real capability to attract selection, then degrade service | Usage-vs-advertised anomalies; client-side route-quality monitoring; health scoring ([../nodes/monitoring.md](../nodes/monitoring.md)) | Capacity claims are self-declared and the directory does **not** vouch for them ([../nodes/capacity.md](../nodes/capacity.md)); reputation as a routing signal; evidence-based penalties for provable protocol violations | Over-advertisement per se is not slashable without objective evidence of misbehavior — honest gap; reputation degrades it only |
| **Voucher fraud (client side)** | Forge or inflate payment vouchers; overspend escrow | Voucher signature verification fails; escrow-cap invariant breach attempts revert at settlement | Client's payment credential signs every voucher (monotonic, cumulative, escrow-capped); malicious client's maximum loss = escrowed amount ([ADR-0016](../adr/0016-micropayments.md)) | None material beyond the designed bound, *if* the contract invariants hold (audit-gated) |
| **Receipt fraud (provider side)** | Inflate usage receipts; claim beyond the highest countersigned voucher; duplicate claims | Client holds counter-signed evidence; settlement rejects duplicates and out-of-sequence claims; dispute window flags contradictions | Provider can claim at most the highest valid voucher and never more than escrowed STV; receipts signed under node identity (ML-DSA-65) distinct from the client credential; disputes require objective evidence ([ADR-0017](../adr/0017-escrow-and-settlement.md)) | Honest clients who fail to retain evidence are weaker in disputes — documented user guidance |
| **Self-dealing stake games** | Operate both client and provider; run wash circuits to route revenue to oneself; stake to farm rewards | Settlement-pattern analysis (self-referential flows are visible on-chain); monitoring | Revenue split ensures self-dealing still pays the non-provider shares (treasury/validator/security/ecosystem candidates); no guaranteed yields exist to farm ([SPEC-CANON.md](../../SPEC-CANON.md) §7); economics simulation must price the residual gain | A self-dealer keeps the provider share of its own spend minus fees — bounded but nonzero; an open simulation question |
| **Sybil providers at tier floors** | Many minimum-tier identities for route capture, reputation farming, or directory flooding | Stake-weighted directory share analysis; ownership clustering; diversity anomalies ([routing-security.md](routing-security.md) §4.7) | Tier ladder (candidate 100/500/2,500/10,000 STV; exit floors highest); co-controlled nodes grouped as one ownership unit; randomized selection | Cost-raising only; floors are candidates; hidden co-control via under-declared ownership remains |
| **Griefing: dispute spam** | Flood the dispute system with frivolous challenges to burn operator time and stall settlements | Dispute-volume monitoring; challenge-quality metrics | **Challenger bonds as candidate countermeasure**: frivolous challenges cost the challenger (candidate loser-pays rule); dispute windows are bounded; bonds/amounts governed before mainnet ([ADR-0017](../adr/0017-escrow-and-settlement.md)) | Mispriced bonds either enable spam or deter honest disputes — the pricing question is explicitly open until simulation |
| **Escrow drainage attempts** | Any path that pays out more than escrowed, or refunds beyond locks | Escrow conservation invariant (Σ payouts + Σ refunds ≤ Σ escrowed) in standing tests and monitors ([../contracts/security.md](../contracts/security.md) §4.1.2) | Contract-enforced caps; permissionless refunds only after window expiry; no custodian exists to conspire with | Contract-bug dependent; this is exactly why the audit pipeline gates mainnet |
| **Marketplace price manipulation** | Quote baiting, sudden price parameter games, front-running price changes | Parameter changes are timelocked and observable; quote/pricing-version binding | Quotes bind a pricing version; price/split changes governance-timelocked ([../tokenomics/governance.md](../tokenomics/governance.md) §4.3); batch settlement is not mempool-sensitive per packet | Timelocks give observation windows, not prevention; sub-window games remain possible and are monitored |
| **Treasury/governance capture** | Acquire enough multisig/vote weight to redirect treasury flows or hostile parameters | Timelock observation; queued-change monitoring | Multisig + timelock; treasury policy within ratified envelopes; immutable vesting; governance can never mint, rewrite genesis, or slash on allegations ([../tokenomics/governance.md](../tokenomics/governance.md) §4.2) | Vote-buying and participation failure are unsolved (open questions); the launch multisig is itself a trust point |

### 4.1 The evidence-based-slashing rule (binding across every row)

No stake is ever reduced and no provider suspended on allegations or raw uptime alone. Penalties
require **objective evidence** (cryptographically signed receipts, verified misrouting, protocol
violations) evaluated through a **defined dispute procedure with an appeal window**
([SPEC-CANON.md](../../SPEC-CANON.md) §7, [ADR-0006](../adr/0006-provider-staking.md)). Emergency
suspension exists but follows its own documented authorization procedure
([incident-response.md](incident-response.md) §4.4). This rule deliberately sacrifices cheap
enforcement to prevent "slashing as griefing" against honest operators.

### 4.2 What must be simulated before mainnet

Attack-cost curves for: Sybil cluster vs capture rate; bond pricing vs dispute-spam and
honest-dispute deterrence; self-dealing residual gain; escrow buffer vs renegotiation churn
([ADR-0017](../adr/0017-escrow-and-settlement.md)). No candidate parameter may be promoted to
final without these simulations — and their results, favorable or not, get published.

## 5. Dependencies

The settlement contract set; provider staking registry; dispute procedure; governance parameters;
the monitoring stack; the economic simulation effort (pre-mainnet gate).

## 6. Security assumptions

Signature schemes hold (forgery infeasible); contracts behave as audited; the dispute process
includes honest adjudication capacity during the launch phase.

## 7. Limitations

No marketplace exists; no attack has been simulated or observed; every figure is candidate. The
register covers known attack classes — novel combinations (e.g., cross-plane attacks chaining RPC
profiling with settlement timing) are expected and belong back into [threat-model.md](threat-model.md)
when found.

## 8. Test requirements

Escrow-cap breach attempts; duplicate/reordered settlement rejection; dispute lifecycle including
frivolous-challenge cost; self-dealing split arithmetic; tier-floor enforcement; evidence-only
penalty paths (allegation-only must revert) ([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/invariant-testing.md](../testing/invariant-testing.md)).

## 9. Implementation status

**PROPOSED** — attack frameworks only; no contracts, no simulation results, no observed economics
(vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)). All monetary values: candidate.

## 10. Related documents

- [threat-model.md](threat-model.md) · [smart-contract-security.md](smart-contract-security.md) ·
  [routing-security.md](routing-security.md) · [incident-response.md](incident-response.md)
- [../contracts/escrow.md](../contracts/escrow.md) · [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/disputes.md](../contracts/disputes.md) · [../contracts/provider-staking.md](../contracts/provider-staking.md) ·
  [../contracts/marketplace.md](../contracts/marketplace.md)
- [../tokenomics/staking-economics.md](../tokenomics/staking-economics.md) ·
  [../tokenomics/provider-incentives.md](../tokenomics/provider-incentives.md) ·
  [../tokenomics/governance.md](../tokenomics/governance.md)
- [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md) ·
  [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- Tor specifications (Sybil/route-capture literature) — https://spec.torproject.org/
- Loopix (Sybil pressure in mix networks) — https://arxiv.org/abs/1703.00536
- Subnet-EVM (fee mechanics behind settlement costs) — https://github.com/ava-labs/subnet-evm
- ACP-99 (validator-set economics context) — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
