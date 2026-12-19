# Provider Pricing

**Status:** PROPOSED (all figures candidate where given) · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose

Describe how providers publish per-GB and per-minute STV prices on-chain, the rate limits on
price updates, competitive-positioning guidance for operators, and how prices reach clients
inside quotations.

## 2. Scope

Provider-side pricing only. Client-side payment flows are
[../payments/client-payments.md](../payments/client-payments.md) (design corpus); escrow and
settlement mechanics are [settlement-plane.md](../architecture/settlement-plane.md); quote
arithmetic is defined there and summarized here.

## 3. Background & research

Pricing is per-GB plus per-minute accounting (master spec §24) — usage measured locally by
nodes, committed via signed receipts, and settled in idempotent batches
([ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md)).
Prices must therefore be published where quotes can be computed without asking anyone's
permission: **on-chain in the provider registry**, signed by nothing but the wallet that
controls the provider entry, and versioned so that live circuits stay on the price they were
quoted.

## 4. Design

### 4.1 Publishing prices on-chain

- Each provider registers **two STV prices**: per-GB and per-minute, per role it serves, plus a
  **pricing version** identifier.
- Prices live in the on-chain registry next to stake and eligibility, so quotation has a
  tamper-evident source and requires no trust in the directory (the directory mirrors them for
  convenience).
- Live circuits bill at the **pricing version bound into their vouchers and receipts**;
  mid-session price changes affect only future circuits
  ([ADR-0016](../adr/0016-micropayments.md)).

### 4.2 Update rate limits

- The registry enforces a **candidate minimum interval** between price updates (governance
  parameter); gas cost is the natural second brake.
- Updates propagate to directories on the next snapshot and to client quotes on the next
  refresh — stale-by-design, bounded by snapshot cadence
  ([discovery.md](discovery.md) §4.2).
- Operators should batch repricing into rare, planned events: quote stability is part of the
  client experience, and thrash signals instability to route selection.

### 4.3 Competitive positioning guidance

- **Price discovery, not promises:** with providers earning the candidate role sub-split
  (entry 20% / middle 25% / exit 55% of the 85% provider share), the exit premium reflects
  destination visibility, abuse exposure, and the highest stake floor
  ([exit.md](exit.md) §4.5). **No yield is guaranteed** — revenue follows actual settled
  service ([capacity.md](capacity.md)).
- **Underpricing risks:** settlement arrives per batch after the dispute window; prices below
  operating cost simply lose money at scale. Model costs on the resource profile, capacity
  delivered, and batch cadence ([provider-staking.md](provider-staking.md) §4.3).
- **Overpricing limits selection:** route selection weighs cost alongside capacity,
  reputation, latency, and diversity — expensive nodes are chosen less, by policy, not by
  punishment ([../routing/route-selection.md](../routing/route-selection.md)).
- **Quality signals travel with the quote:** health aggregates and reputation from settlement
  history let an operator charge for reliability once earned — but only after it is earned.

### 4.4 Price display in client quotes

1. The client's marketplace view computes a quote for a candidate route: **sum of per-hop
   per-GB and per-minute prices** at the published pricing versions, shown with a quote TTL.
2. Quotes are **informational**; the binding commitment is the **escrow lock** the client
   makes based on the quote (quote + candidate buffer, [settlement-plane.md](../architecture/settlement-plane.md)).
3. The client sees per-hop prices before authorizing — transparent quotation before connection
   is a master-spec requirement (§24), and providers cannot retroactively change a live
   circuit's price (pricing-version binding).

## 5. Dependencies

On-chain registry price fields; pricing-version binding in vouchers/receipts
(`stars-proto`); directory snapshots mirroring prices; escrow and batch settlement.

## 6. Security assumptions

Price integrity comes from the registry transaction itself (wallet-signed, gas-charged); voucher
and receipt formats bind pricing version so disputes over price are resolvable from signed
artifacts ([ADR-0016](../adr/0016-micropayments.md)).

## 7. Limitations

No price floors or ceilings are proposed in v1 — governance may add them later; a race-to-zero
could thin the provider population, and a price-fixing cluster could raise quotes — both are
market risks watched by simulation before mainnet, not protocol guarantees. Update cadence and
quote TTLs are candidates.

## 8. Test requirements

Price update cadence enforcement; pricing-version binding across a mid-session reprice; quote
arithmetic over multi-hop routes; escrow-buffer sizing vs. realized usage; dispute resolution
using signed pricing versions ([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — no pricing fields,
quotes, or settlements exist; every number referenced is a candidate parameter.

## 10. Related documents

- [overview.md](overview.md) · [provider-registration.md](provider-registration.md) ·
  [provider-staking.md](provider-staking.md) · [capacity.md](capacity.md) · [discovery.md](discovery.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Avalanche L1s (native STV, gas) — https://build.avax.network/docs/avalanche-l1s
- VPN0 paper (verifiable service accounting context) — https://arxiv.org/abs/1910.00159
- Tor specifications (relay operation economics precedent) — https://spec.torproject.org/
- Subnet-EVM (on-chain settlement capacity) — https://github.com/ava-labs/subnet-evm
