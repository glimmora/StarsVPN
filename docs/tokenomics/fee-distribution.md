# Fee Distribution — End-to-End Service-Fee Mechanics and Price Composition

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose

Specify the end-to-end flow of VPN service fees — from client escrow through measured usage to
the candidate revenue split and its distribution cadence — plus the per-GB / per-minute price
composition and the quotation-transparency requirements the client products must honor.

## 2. Scope

Fee flow mechanics. Vouchers and receipts are [ADR-0016](../adr/0016-micropayments.md); escrow
and settlement are [ADR-0017](../adr/0017-escrow-and-settlement.md); the plane-level view is
[../architecture/settlement-plane.md](../architecture/settlement-plane.md); provider-side
incentives are [provider-incentives.md](provider-incentives.md).

## 3. Background & research

`SPEC-CANON.md` §7 fixes the flow (quote → authorization → escrow lock → measured usage → signed
receipts → off-chain accounting → idempotent batch settlement → refunds → disputes) and the
candidate revenue split: providers 85% (role sub-split entry 20 / middle 25 / exit 55 of the
provider share), treasury 7%, validator rewards 3%, security reserve 3%, ecosystem 2%. The
design keeps per-packet costs off-chain (never one blockchain transaction per packet) while
making every fund movement verifiable on-chain in aggregate. **Service fees and gas fees are
different streams:** this document covers service fees; gas-revenue direction is an open
governance question ([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md) §4.3).

## 4. Design

### 4.1 End-to-end flow

```mermaid
sequenceDiagram
    participant Cl as Client wallet
    participant Es as Escrow contract
    participant Nd as Circuit nodes
    participant Ac as Off-chain accounting
    participant St as Settlement contract
    participant Ri as Reward and reserve pools
    Cl->>Es: Lock quoted STV budget
    Es-->>Cl: Escrow lock event
    Nd->>Nd: Measure bytes and minutes per hop
    Nd->>Ac: Signed receipts plus client vouchers
    Ac->>St: Submit settlement batch
    St->>St: Verify signatures, enforce idempotency
    St->>Ri: Split: providers 85, treasury 7, validators 3, security 3, ecosystem 2
    St->>Cl: Refund unused escrow after dispute window
```

Stage notes: quotes are informational — the binding commitment is the escrow lock
([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.1); usage is
measured locally by each hop; the client signs incremental vouchers capped by escrow
([ADR-0016](../adr/0016-micropayments.md)); providers counter-sign receipts under ML-DSA-65
node identity; accounting aggregates off-chain and builds batches; settlement verifies and pays
exactly once per (session, provider) claim ([ADR-0017](../adr/0017-escrow-and-settlement.md)).

### 4.2 The candidate split (of every settled fee F)

| Recipient | Share of F | Effective % of F |
|---|---|---|
| Entry provider | 20% of the 85% provider share | 17.00% |
| Middle provider | 25% of the 85% provider share | 21.25% |
| Exit provider | 55% of the 85% provider share | 46.75% |
| Treasury | 7% | 7.00% |
| Validator rewards | 3% | 3.00% |
| Security reserve | 3% | 3.00% |
| Ecosystem | 2% | 2.00% |
| **Total** | | **100.00%** |

Split-sum equality is a hard invariant ([fee tests](../testing/payment-testing.md)). The split
is applied **inside** the settled fee — recipients are paid from what the client paid for
service; there is no additional tax layered on top of the quote.

**Open design question — price competition versus role weights:** providers advertise
per-hop prices that compose the client's quote, yet payouts within a session follow the
role-fixed sub-split. The precise mapping (candidate: role weights of the provider share,
optionally usage-adjusted within role) is unresolved and must be settled with
[../nodes/pricing.md](../nodes/pricing.md), [../contracts/pricing.md](../contracts/pricing.md),
and simulation before mainnet.

### 4.3 Distribution cadence

- Providers are paid per **batch settlement** (candidate cadence — a working-capital parameter,
  [provider-incentives.md](provider-incentives.md) §4.6); treasury/validator/security/ecosystem
  shares are routed by the same settlement transactions.
- **Dispute window (candidate duration):** challenges require objective evidence and a
  challenger bond; loser-pays allocation is a candidate rule
  ([ADR-0017](../adr/0017-escrow-and-settlement.md)).
- **Refunds:** unused escrow is claimable by the client after the session's claims settle or the
  dispute window expires; refunds are permissionless after expiry so provider non-cooperation
  cannot strand funds.
- Gas for settlement batches is amortized across the sessions in each batch
  ([ADR-0016](../adr/0016-micropayments.md)).

### 4.4 Per-GB and per-minute price composition (candidate)

The quote the client authorizes is composed of:

1. **Bandwidth term:** per-GB rate (per-MB accounting granularity) × estimated volume,
   contributed per hop by provider-advertised prices.
2. **Duration term:** per-minute rate × estimated session length.
3. **Reservation term (candidate, open question):** capacity-reservation fee for providers
   holding capacity ahead of demand ([provider-incentives.md](provider-incentives.md) §4.2).
4. **Escrow buffer (candidate):** quoted headroom so normal overage does not force mid-session
   renegotiation; unused buffer is refundable.

All rates and the buffer are candidate parameters bound to a **pricing version** carried in the
quote, vouchers, and receipts, so pricing changes never retroactively affect sessions
([ADR-0018](../adr/0018-cryptographic-agility.md) format-versioning discipline).

### 4.5 Quotation transparency requirements

Before connection, the client must be shown: per-hop role and the unit rates (per-GB and
per-minute), the estimated total, the escrow amount including buffer, the time-to-live of the
quote, the pricing version, and the refund terms. The network-side split is policy applied
within the quoted price — clients are never charged a hidden fee on top. After settlement,
receipts let clients audit their own usage against what was paid; disputes follow the
evidence-based procedure ([ADR-0017](../adr/0017-escrow-and-settlement.md)).

### 4.6 Invariants and monitoring

- `total payouts + total refunds ≤ total escrowed` (per session and globally,
  [ADR-0017](../adr/0017-escrow-and-settlement.md) test requirements).
- Split-sum = 100% at every settlement; idempotency per settlement ID and per
  (session, provider).
- Monitoring (candidate dashboards): settled volume per period, split routed per bucket,
  dispute counts, refund latency — all as public STV-denominated series
  ([../operations/monitoring.md](../operations/monitoring.md)).
- Whether the split sustains all four non-provider buckets long-run is the required
  sustainability simulation ([treasury.md](treasury.md) §4.6,
  [validator-rewards.md](validator-rewards.md) §4.4) — future work, no results claimed.

## 5. Dependencies

Escrow and settlement contracts ([ADR-0017](../adr/0017-escrow-and-settlement.md)); voucher
primitives ([ADR-0016](../adr/0016-micropayments.md)); ML-DSA-65 node identity
(`SPEC-CANON.md` §5); pricing design ([../nodes/pricing.md](../nodes/pricing.md)).

## 6. Security assumptions

Signatures bind claims to sessions and clients; escrow caps bound exposure; idempotency
prevents double payment; settlement verification is sound against replay, reordering, and
malformed batches ([../architecture/settlement-plane.md](../architecture/settlement-plane.md)
§6).

## 7. Limitations

Every rate, window, and cadence here is candidate; the price-to-payout mapping is an open
question; no pricing has been simulated or benchmarked, and nothing is deployed.

## 8. Test requirements

Split arithmetic against the candidate table; payouts + refunds ≤ escrowed; idempotent replay
rejection; duplicate-claim rejection; pricing-version binding across quote/voucher/receipt;
refund after expiry with hostile provider; dispute lifecycle with bond economics
([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** — the fee flow is canonical at the design level
([ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md));
no settlement contract exists, no fee has been distributed, and no split value is final
(vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [provider-incentives.md](provider-incentives.md) ·
  [validator-rewards.md](validator-rewards.md) · [treasury.md](treasury.md) ·
  [emissions.md](emissions.md) · [governance.md](governance.md)
- [../payments/escrow.md](../payments/escrow.md) ·
  [../payments/micropayments.md](../payments/micropayments.md) ·
  [../payments/provider-settlement.md](../payments/provider-settlement.md)
- [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/pricing.md](../contracts/pricing.md) ·
  [../nodes/pricing.md](../nodes/pricing.md)
- [ADR-0016](../adr/0016-micropayments.md) ·
  [ADR-0017](../adr/0017-escrow-and-settlement.md) ·
  [ADR-0018](../adr/0018-cryptographic-agility.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §7 · [../SPEC.md](../SPEC.md) Part XI §24–§27

## 11. References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- zkproof.org — https://zkproof.org/
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- WireGuard — https://www.wireguard.com/
