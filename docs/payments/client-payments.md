# Client Payments — Quote, Authorization, Escrow, Spending Visibility, Refund

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decisions:** [ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Specify the client's payment experience end to end: what the client sees and signs before
connecting, how money is locked, what spending visibility exists while the session runs, how the
unused remainder returns, what the client can audit afterwards, and the UX requirements per wallet
security tier.

## 2. Scope

Client-facing behavior and guarantees. Contract internals:
[../contracts/escrow.md](../contracts/escrow.md), [../contracts/settlement.md](../contracts/settlement.md);
quote and price rules: [../contracts/pricing.md](../contracts/pricing.md),
[../contracts/marketplace.md](../contracts/marketplace.md); wallet mechanics:
[../clients/wallet-integration.md](../clients/wallet-integration.md).

## 3. Background & research

Master spec §24 requires transparent quotations before connection; §25 fixes the 17-step flow.
ADR-0017 makes the escrow lock the binding commitment (quotes are informational); ADR-0016 makes
client-signed cumulative vouchers the in-session authorization. All amounts are native STV
(SPEC-CANON §2) — the client never performs an ERC-20 approval.

## 4. Design

### 4.1 Quotation before connect

Before anything is signed, the client receives a quote showing:

- **route composition:** hop identities and roles (entry / middle / exit; 2-hop permitted by policy);
- **per-hop prices:** each hop's per-GB and per-minute price with its published version;
- **circuit totals:** summed per-GB and per-minute prices;
- **fee-split line:** an explicit platform fee (candidate 15%: treasury 7%, validator rewards 3%,
  security reserve 3%, ecosystem 2%) — labeled as a fee, never presented as a provider price;
- **budget estimate:** `maxCharge = budgetGB × perGbTotal + budgetMin × perMinTotal`, the amount
  that sizes the escrow ([../contracts/pricing.md](../contracts/pricing.md) §4.3);
- **TTL and quote hash** over (hop identities, price versions, fee-split version, TTL).

Quotes are informational and recomputable; the binding commitment is the escrow lock, which must
occur before the TTL expires. Mid-session price changes never apply to an open session — amounts
were fixed by the quote hash at lock time.

### 4.2 Authorization

The client signs the payment authorization with its wallet credential:
`CLASSICAL` (ECDSA EOA — must be labeled quantum-vulnerable), `HYBRID` (classical key plus PQ
authorization policy), or `POST-QUANTUM SMART ACCOUNT` (ERC-1271 through the Quill-ready adapter;
activation is an upstream dependency). Because STV is native, authorization is one signature plus
one payable transfer — there is no token-approval step.

### 4.3 Escrow lock

The lock transaction moves the budget (plus an optional candidate buffer) into the escrow contract,
binding the quote hash and the circuit hash, and re-checking hop eligibility at lock time
([escrow.md](escrow.md)). The circuit starts only after the lock. Buffer STV is never forfeited
([refunds.md](refunds.md)); duplicate locks for the same circuit hash revert.

### 4.4 Spending visibility during the session

The wallet displays, live: bytes and seconds metered (client-side tunnel statistics); the latest
cumulative voucher issued per provider; escrow drawn vs remaining; a projected-exhaustion estimate
at the current rate; and a low-balance warning as usage approaches the escrow cap. Vouchers are
signed at candidate intervals, so both the client's prepaid tail and the provider's unpaid tail are
bounded and known. Near cap exhaustion, providers gracefully degrade forwarding and the session
renegotiates — the client is never charged beyond escrow, and providers never extend unpaid debt
(ADR-0017).

### 4.5 Automatic refund of unused escrow

After the session's claims settle and the dispute window closes, the remainder is refundable
permissionlessly. The guarantee is contract-level (no provider cooperation required, no consent, no
censoring); execution is a client transaction that wallet software submits automatically — the
protocol deliberately has no push transfers (gas-discipline rule,
[../contracts/rewards.md](../contracts/rewards.md) §4.2). Full details and math:
[refunds.md](refunds.md).

### 4.6 Receipts the client can audit

The client holds its complete voucher chain and every provider receipt delivered during the
session. Because each settlement claim carries the client's final voucher signature, the client can
recompute any batch and verify it against its own records
([../contracts/settlement.md](../contracts/settlement.md) §4.1): amounts, session binding,
escrow-cap compliance. This local evidence is exactly what a dispute requires
([disputes.md](disputes.md)); without it the client would be trusting the provider instead of the
cryptography.

### 4.7 UX requirements per wallet tier

| Tier | Authorization path | Required UX honesty |
|---|---|---|
| `CLASSICAL` | EOA ECDSA signature (`ecrecover` path) | label the credential quantum-vulnerable; offer migration guidance ([../quill/wallet-migration.md](../quill/wallet-migration.md)) |
| `HYBRID` | classical key + PQ authorization policy | show which payment actions the PQ policy gates and what falls back |
| `POST-QUANTUM SMART ACCOUNT` | ERC-1271 via the Quill-ready adapter | available only once upstream ships; surface account policies and recovery options |

Tier labels must follow SPEC-CANON §3: never show a PQ badge merely because a wallet uses an EVM
address. Platform-specific wallet flows are specified in
[../clients/wallet-integration.md](../clients/wallet-integration.md).

## 5. Dependencies

Marketplace/quote composition, escrow, voucher chains, settlement verification (all in
[../contracts/](../contracts/overview.md)); wallet-tier credential mechanics
([../clients/wallet-integration.md](../clients/wallet-integration.md)); native STV payable flows.

## 6. Security assumptions

The authorization credential is uncompromised; escrow amounts and session binding are
contract-enforced; client-side metering is display-only — payment truth is the signed
voucher/receipt record, so a corrupted local counter cannot overcharge the client.

## 7. Limitations

Escrow lockup is a real capital cost for the client (honest product tradeoff, ADR-0017). Buffer,
voucher interval, TTL, and dispute-window values are candidates pending simulation. ERC-1271
smart-account authorization is blocked on the upstream precompile release. Payment privacy is
limited by design — see [privacy.md](privacy.md) before making any UX claim.

## 8. Test requirements

Quote display against [../contracts/pricing.md](../contracts/pricing.md) fixtures; authorization
across all three wallet tiers (ERC-1271 once activated); lock-before-TTL and expired-quote
rejection; spend-visibility reconciliation against voucher/receipt records; automatic refund
claim; client-side batch recomputation equality with on-chain events
([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** — no client payment flow is implemented; all screens and flows described here are
design targets. `POST-QUANTUM SMART ACCOUNT` authorization: **UPSTREAM DEPENDENCY**
([SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [escrow.md](escrow.md) · [micropayments.md](micropayments.md) ·
  [bandwidth-accounting.md](bandwidth-accounting.md) · [refunds.md](refunds.md) ·
  [disputes.md](disputes.md) · [privacy.md](privacy.md)
- [../contracts/pricing.md](../contracts/pricing.md) ·
  [../contracts/marketplace.md](../contracts/marketplace.md) ·
  [../contracts/escrow.md](../contracts/escrow.md) ·
  [../contracts/settlement.md](../contracts/settlement.md)
- [../clients/wallet-integration.md](../clients/wallet-integration.md) ·
  [../quill/wallet-migration.md](../quill/wallet-migration.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/payment-flow.md](../diagrams/payment-flow.md) ·
  [../diagrams/wallet-authorization.md](../diagrams/wallet-authorization.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../SPEC.md](../SPEC.md) §24–§25 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §3, §7

## 11. References

- VPN0 paper (transparent metered-payment context) — https://arxiv.org/abs/1910.00159
- EIP-1271 (smart-account signature validation) — https://eips.ethereum.org/EIPS/eip-1271
- Quill (smart-account wallet tiers) — https://www.avalanche.com/quill
- Subnet-EVM (native-coin payable flows) — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
