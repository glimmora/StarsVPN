# Payments Overview — Pricing Models, End-to-End Flow, Directory Index

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decisions:** [ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Give the one-page map of StarsVPN payments: what a payment is (native STV, escrow-backed, metered),
which pricing models exist, how money flows end to end, where every payments document lives, and the
principles every payment component must obey.

## 2. Scope

This directory is the payment-system narrative for clients, providers, and auditors.
Solidity-level contract internals live in [../contracts/](../contracts/overview.md); the
authoritative settlement-plane design is
[../architecture/settlement-plane.md](../architecture/settlement-plane.md). This file adds no
mechanics of its own — it binds the nine documents below into one flow.

## 3. Background & research

ADR-0016 and ADR-0017 fix the model: **escrow + incrementally signed vouchers + off-chain accounting
+ idempotent batch settlement**, with a dispute window and permissionless refunds. One on-chain
transaction per packet (or per tiny bandwidth event) is prohibited by the master spec
([../SPEC.md](../SPEC.md) §26); VPN0 motivates keeping per-event authorization off public ledgers.
STV is the native coin — payable escrow flows only, never an ERC-20 approval (SPEC-CANON §2).

## 4. Design

### 4.1 Pricing models supported

- **Pay-as-you-go per-GB (v1):** charge = `usage(GB) × perGbPrice`, computed per hop from measured
  usage and summed over the circuit; accounting granularity per-MB.
- **Per-minute duration accounting (v1):** charge = `usage(minutes) × perMinutePrice`; granularity
  per-second (candidate). A session pays for relayed bytes *and* connected time.
- **Fixed packages (candidate, later):** prepaid GB/duration bundles are a master-spec §24 item but
  are out of v1 scope ([../contracts/pricing.md](../contracts/pricing.md) §7).
- **Optional subscriptions (candidate, later):** deferred per SPEC-CANON §7; recurring identities
  are more linkable, so any subscription design must pass the
  [privacy.md](privacy.md) review first.

Every price is provider-set and published; every split, TTL, interval, and window in this corpus is
a **candidate parameter** pending simulation and governance.

### 4.2 End-to-end flow

```mermaid
flowchart LR
  Q["Quote: route, per-GB + per-minute, fee line, TTL"] --> A["Client authorizes with wallet signature"]
  A --> E["Escrow lock: native STV, quote hash + circuit hash"]
  E --> C["Circuit starts"]
  C --> U["Usage measured per node: bytes, seconds"]
  U --> V["Client vouchers (cumulative) + ML-DSA node receipts"]
  V --> K["Off-chain accounting: pair, dedup, cap check"]
  K --> S["Batch settlement on-chain: idempotent, dispute window"]
  S --> P["Provider payout after the window"]
  S --> F["Refund of unused escrow to the client"]
```

Stage one-liners: the quote is informational with a TTL and an explicit fee line; the binding
commitment is the escrow lock; authorization follows the wallet security tier; each node measures
its own hop; vouchers and receipts stay off-chain until consumed as settlement evidence; batches
settle idempotently; the dispute window gates payout; the unused remainder refunds permissionlessly.

### 4.3 Directory index

| Document | Contents |
|---|---|
| [overview.md](overview.md) | this file |
| [client-payments.md](client-payments.md) | quote, authorization, escrow, spending visibility, audit, wallet-tier UX |
| [escrow.md](escrow.md) | escrow lifecycle, overpayment, timeout refunds, conservation, why escrow |
| [micropayments.md](micropayments.md) | cumulative client-signed vouchers, format, replay protection, trust model |
| [bandwidth-accounting.md](bandwidth-accounting.md) | what nodes measure, signed receipts, aggregation, cross-checks, mismatch handling |
| [provider-settlement.md](provider-settlement.md) | claim assembly, verification gates, idempotency, split, cadence, gas |
| [privacy.md](privacy.md) | honest on-chain correlation analysis, mitigations, data-minimization rules |
| [disputes.md](disputes.md) | triggers, evidence, challenge window, resolution paths, bonds, appeals |
| [refunds.md](refunds.md) | refund paths, partial-refund math, client-side verification, edge cases |

### 4.4 Core principles

1. **No per-packet (or per-event) on-chain transactions** — the data plane never performs payment
   RPC; the happy path has zero on-chain voucher transactions.
2. **Client-favorable transparency** — a binding quote before connect with an explicit fee line; the
   client holds every voucher and receipt needed to recompute any claim; rounding favors the client
   at charge computation.
3. **Bounded exposure both ways** — the client can lose at most the escrowed STV; a provider can
   claim at most the highest client-signed cumulative voucher, never beyond the escrow cap.
4. **Native STV only** — payable escrow and split flows; no ERC-20 STV path exists.
5. **Refunds are permissionless** — a hostile, absent, or censoring provider cannot strand client
   funds after the applicable timeout.
6. **Payments are not anonymous by default** — wallet correlation is inherent and discussed openly
   ([privacy.md](privacy.md)).
7. **Evidence-only penalties** — no slashing or suspension on allegations; disputes require
   cryptographic evidence plus an appeal path.

## 5. Dependencies

Escrow, voucher, settlement, dispute, and rewards designs
([../contracts/overview.md](../contracts/overview.md)); native STV and the Subnet-EVM fee model
([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)); wallet tiers (SPEC-CANON §3);
ML-DSA-65 node identity for receipts (on-chain receipt verification is an upstream dependency on
the precompile).

## 6. Security assumptions

Client voucher signatures are unforgeable under the wallet's credential; node receipts are
unforgeable under ML-DSA-65 node identity; escrow and settlement enforce conservation
(`locked == claimed + refunded + held + remaining`, [escrow.md](../contracts/escrow.md) §4.5) and
idempotency; accounting is trusted only for efficiency — every claim is re-verified on-chain before
any funds move.

## 7. Limitations

The escrow → voucher → settlement → rewards path is implemented at skeleton depth but unaudited
and undeployed; dispute resolution, the two-timer refund policy, and Governor-sourced parameters are
not implemented ([../contracts/overview.md](../contracts/overview.md) §9). All durations, intervals,
splits, and caps are candidates. Payment-graph correlation is inherent (principle 6). On-chain ML-DSA
receipt verification awaits the upstream precompile. Package and subscription pricing are undesigned.

## 8. Test requirements

The cross-document path tests live in
[../testing/payment-testing.md](../testing/payment-testing.md): full quote→refund path; replay and
duplicate rejection; escrow-cap enforcement; idempotent settlement; split arithmetic including the
role sub-split; dispute lifecycle; conservation fuzzing.

## 9. Implementation status

**IMPLEMENTED (unaudited)** — the escrow → voucher → batch settlement → rewards path
(`EscrowVault`, `Vouchers`, `Settlement`, `RewardsDistributor`, `Treasury`, with `ProviderRegistry`,
`ProviderStaking`, `Marketplace`, `StarsGovernor`, and `ERC1271Adapter` around it) is implemented at
skeleton depth in `contracts/src/**` and exercised by the per-contract unit suites plus the shared
invariant (8) and fuzz (14) campaigns; nothing is audited or deployed
([SPEC-CANON.md §0](../../SPEC-CANON.md)). Per-document status: [escrow.md](escrow.md) §9,
[micropayments.md](micropayments.md) §9, [provider-settlement.md](provider-settlement.md) §9,
[refunds.md](refunds.md) §9. NOT IMPLEMENTED: the Disputes contract, a `BatchRejected` event,
 slashing, the ZK registry, and the two-timer refund policy. ERC-1271 PQ smart-account authorization
and on-chain ML-DSA receipt verification: **UPSTREAM DEPENDENCY**.

## 10. Related documents

- This directory: all nine files indexed in §4.3
- [../contracts/escrow.md](../contracts/escrow.md) ·
  [../contracts/micropayments.md](../contracts/micropayments.md) ·
  [../contracts/accounting.md](../contracts/accounting.md) ·
  [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/disputes.md](../contracts/disputes.md) ·
  [../contracts/pricing.md](../contracts/pricing.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/payment-flow.md](../diagrams/payment-flow.md) ·
  [../diagrams/settlement.md](../diagrams/settlement.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §7 · [../SPEC.md](../SPEC.md) Part XI §24–§27

## 11. References

- VPN0 paper (off-ledger payment authorization) — https://arxiv.org/abs/1910.00159
- Subnet-EVM (native STV gas) — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Quill (smart-account authorization) — https://www.avalanche.com/quill
- FIPS 204 (ML-DSA receipts) — https://csrc.nist.gov/pubs/fips/204/final
- ZK reference (optional accounting proofs) — https://zkproof.org/
