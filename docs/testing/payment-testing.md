# Payment Testing — Escrow, Vouchers, Settlement, Refunds, Fraud Cases

**Status:** PROPOSED (no payment path exists or has been tested) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 · **Spec:** [../SPEC.md](../SPEC.md) §51 · **Decision:** [ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Specify the full payment-system test program: escrow lock/refund/settle behavior, voucher
signature verification (EOA `ecrecover` and ERC-1271), voucher replay, duplicate receipts, batch
settlement idempotency, the candidate revenue-split arithmetic, dispute-window flow, refund paths,
and the provider-fraud and client-fraud scenarios required by spec §51. This suite proves the
money moves exactly as [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
designs it — and never any other way.

## 2. Scope

The payment flow end to end at the contract and integration level. Per-contract unit rows are
[contract-testing.md](contract-testing.md) §4.2; conservation invariants are
[invariant-testing.md](invariant-testing.md) (INV-2/INV-4/INV-5); voucher primitive details are
[../payments/micropayments.md](../payments/micropayments.md).

## 3. Background & research

ADR-0017 fixes the flow — quote → escrow lock → circuit → measured usage → signed receipts →
off-chain accounting → idempotent on-chain batch settlement → permissionless refunds; ADR-0016
fixes cumulative, incrementally signed vouchers with last-valid-wins semantics. The candidate
split is 85/7/3/3/2 (providers/treasury/validator rewards/security/ecosystem) with the provider
role sub-split 20/25/55 (entry/middle/exit) and rounding residue to treasury
([../contracts/settlement.md](../contracts/settlement.md) §4.4). Nothing below has run.

## 4. Design

### 4.1 Core path tests

| Area | Cases |
|---|---|
| Escrow lock/refund/settle | lock for a session with the quote hash recorded; settle against locked escrow; refund the unused remainder after the window; per-session amounts reconcile ([../contracts/escrow.md](../contracts/escrow.md)) |
| Voucher signature verification | valid EOA voucher verifies via `ecrecover` on the EIP-712 digest; smart-account voucher verifies via ERC-1271 `isValidSignature` through the adapter ([../contracts/quill-integration.md](../contracts/quill-integration.md)); wrong session binding, forged signature, and expired voucher all fail ([../payments/micropayments.md](../payments/micropayments.md) §4.4) |
| Voucher replay | stale nonce, reordered vouchers, and cross-session replays all rejected; a higher nonce replaces — never adds to — lower ones (last-valid-wins) |
| Duplicate receipts | duplicate or superseded provider receipts never increase a claim; the final client voucher caps every claim |
| Batch settlement idempotency | re-submitting an executed `batchId` reverts; replayed/reordered/cross-batch duplicate (session, provider) claims revert with reason codes ([../contracts/settlement.md](../contracts/settlement.md) §4.3) |
| Revenue split math | for arbitrary batch totals: shares sum exactly to the total under the candidate 85/7/3/3/2 with role sub-split 20/25/55, residue to treasury; parameter version recorded on the event; settled history never recomputed |
| Dispute window flow | execution is credit-only; an upheld dispute blocks the affected sessions' payout; unaffected sessions finalize; finalization moves STV to the distributor ([../contracts/disputes.md](../contracts/disputes.md)) |
| Refund paths | permissionless refund after window expiry **against a hostile provider** (no cooperation needed); refund during pause still works ([../contracts/security.md](../contracts/security.md) §4.5); dispute corrections adjust the refund |

### 4.2 Fraud scenarios (spec §51: provider fraud, client fraud)

| Scenario | Required outcome |
|---|---|
| Provider claims beyond the highest client-signed voucher | rejected — the voucher, not the receipt, is the claim bound |
| Provider inflates receipts without voucher support | claim capped at the final voucher; over-cap reverts (`Settlement__VoucherOverCap`) |
| Provider submits fabricated sessions | signature and escrow-record checks fail atomically |
| Provider withholds cooperation to strand escrow | permissionless refund path returns the unused balance |
| Client stops signing vouchers mid-session | provider claims only up to its last countersigned voucher — bounded unpaid tail (provider's risk, by design) |
| Client attempts forged/replayed vouchers | fails signature verification / nonce monotonicity |
| Client double-spends via duplicate escrow claims | per-session accounting prevents double settlement/refund (INV-4) |
| Malicious batch submitter (non-provider) | only a registered provider's own claims are accepted ([../contracts/settlement.md](../contracts/settlement.md) §4.1) |

### 4.3 Environments and honesty rules

Foundry unit for arithmetic and gates; forked local L1 ([contract-testing.md](contract-testing.md)
§4.1) for native-STV flows and gas; end-to-end with nodes and clients later, against the devnet of
[blockchain-testing.md](blockchain-testing.md). Per spec §51: **results are recorded, never
fabricated**; gas for maximal batches is measured on the pinned release, not estimated
([../contracts/security.md](../contracts/security.md) §4.6).

## 5. Dependencies

Escrow, Vouchers, Settlement, Rewards, Disputes, and Treasury contracts; the ERC-1271 adapter
seam; candidate parameters pending simulation ([../security/economic-attacks.md](../security/economic-attacks.md)).

## 6. Security assumptions

Voucher signatures are unforgeable under the wallet's credential; escrow balances are
authoritative; all value-moving entry points are non-reentrant with checked arithmetic
([../contracts/settlement.md](../contracts/settlement.md) §6).

## 7. Limitations

ML-DSA provider receipts are off-chain evidence in v1 and not on-chain-verifiable until the
upstream precompile ships ([quill-testing.md](quill-testing.md) §4.1); economic parameters
(voucher intervals, windows, bonds) are candidates whose abuse-resistance requires simulation
beyond functional tests; on-chain aggregate flows remain publicly linkable
([../payments/privacy.md](../payments/privacy.md)).

## 8. Test requirements

Self-referential: §4.1–§4.2 are the requirements; M3 exit cites this suite
([../ROADMAP.md](../ROADMAP.md) M3).

## 9. Implementation status

**PROPOSED** — the suite is fully specified; no test exists, no payment has been executed on any
network, and no result has been recorded.

## 10. Related documents

- [contract-testing.md](contract-testing.md) · [invariant-testing.md](invariant-testing.md) · [fuzzing.md](fuzzing.md) · [blockchain-testing.md](blockchain-testing.md) · [quill-testing.md](quill-testing.md) · [recovery.md](recovery.md)
- [../payments/escrow.md](../payments/escrow.md) · [../payments/micropayments.md](../payments/micropayments.md) · [../payments/bandwidth-accounting.md](../payments/bandwidth-accounting.md) · [../payments/provider-settlement.md](../payments/provider-settlement.md) · [../payments/refunds.md](../payments/refunds.md) · [../payments/disputes.md](../payments/disputes.md) · [../payments/client-payments.md](../payments/client-payments.md)
- [../contracts/escrow.md](../contracts/escrow.md) · [../contracts/settlement.md](../contracts/settlement.md) · [../contracts/rewards.md](../contracts/rewards.md) · [../contracts/disputes.md](../contracts/disputes.md) · [../contracts/pricing.md](../contracts/pricing.md)
- [../tokenomics/fee-distribution.md](../tokenomics/fee-distribution.md) · [../adr/0016-micropayments.md](../adr/0016-micropayments.md) · [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- VPN0 paper (off-ledger payment authorization) — https://arxiv.org/abs/1910.00159
- Foundry book — https://getfoundry.sh/
