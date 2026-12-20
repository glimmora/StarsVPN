# Provider Settlement — Batch Claims, Verification, Idempotency, Payout Cadence

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decision:** [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Describe batch settlement from the provider's perspective: how claims are assembled from vouchers
and receipts, which verification gates the chain applies, how idempotency prevents double claims,
how the revenue split is applied, why payout waits for the dispute window, and the cadence/gas
economics. The contract specification is [../contracts/settlement.md](../contracts/settlement.md);
this file must never contradict it.

## 2. Scope

The provider's settlement procedure. Escrow mechanics: [escrow.md](escrow.md); evidence assembly:
[bandwidth-accounting.md](bandwidth-accounting.md); dispute lifecycle: [disputes.md](disputes.md);
share booking and claiming: [../contracts/rewards.md](../contracts/rewards.md).

## 3. Background & research

ADR-0017 fixes off-chain accounting producing settlement claims — (provider, session set, aggregate
usage, amount, unique settlement ID) — verified idempotently on-chain. Submission is open to any
registered provider **for its own claims**: settlement must never become a single privileged role
(censorship vector). Every claim carries the client's final voucher signature, so any client can
recompute and independently verify a batch against its own vouchers.

## 4. Design

### 4.1 Assembling claims

Per candidate cadence, the provider assembles from its records: the client's **final voucher**
(highest nonce) per (session, provider) — exactly one signature verification per claim, never per
incremental voucher; the provider's own highest-nonce receipts (evidence, off-chain in v1); the
aggregate usage and claim amount (never above the escrow allocation for the hop); and a unique
settlement ID — the `batchId`, a hash of the batch contents. Claims are grouped into bounded
batches whose size caps are shared with accounting ([../contracts/accounting.md](../contracts/accounting.md)
§4.3). Out-of-order, gapped, or over-cap material is quarantined before assembly
([bandwidth-accounting.md](bandwidth-accounting.md) §4.6).

### 4.2 On-chain verification gates (all must pass; rejection is atomic)

1. **Client voucher signature per claim:** `ecrecover` for EOAs, ERC-1271 `isValidSignature`
   through the adapter for smart accounts; the recovered signer must be the session's
   escrow-authorizing wallet.
2. **Cumulative-amount monotonicity:** the claimed amount must equal the final (highest-nonce)
   voucher of that (session, provider) chain — last-valid-wins
   ([micropayments.md](micropayments.md) §4.3); per-session totals across providers must not exceed
   the escrow cap.
3. **Escrow balance checks:** per-session claim totals covered by the session's locked escrow; the
   batch total covered by aggregate escrow.

Rejection reverts atomically — there is **no `BatchRejected` event** (the candidate event is NOT
IMPLEMENTED); the `Settlement__*` custom-error selector in the reverted transaction is the reason
code ([../api/errors.md](../api/errors.md)), so a rejected batch moves no funds and marks nothing,
and a corrected batch is a new submission.

### 4.3 Idempotency

Per batch: each `batchId` executes at most once; re-submission reverts. Per session: each
(session, provider) pair settles at most once; replayed, reordered, or cross-batch duplicate claims
revert with explicit reason codes. This is the on-chain guarantee that duplicates surviving
off-chain accounting are worthless.

### 4.4 Payout split application (candidate)

Each settled batch total splits: providers **85%** (role sub-split from the receipts: entry 20% /
middle 25% / exit 55% of the provider share), treasury **7%**, validator rewards **3%**, security
reserve **3%**, ecosystem **2%** — computed in wei, with each split's rounding residue credited to
the treasury (candidate policy, chosen for determinism). The candidate split version
(`splitVersion`, the compile-time `StarsConfig.FEE_SPLIT_VERSION` — not a Governor parameter
version) is recorded on every batch event; settled history is never recomputed. Two-hop circuits
leave a middle share unattributed — its redistribution or refund is an open question for governance
before mainnet ([../contracts/rewards.md](../contracts/rewards.md) §7).

### 4.5 Dispute window before payout

Batch execution is **credit-only**: `BatchSettled` books shares and anchors the window; `BatchFinalized`
— after the candidate window closes without an upheld dispute — moves the settled STV to the
RewardsDistributor, where claims become pull-based. Sessions under active dispute stay in escrow
until resolution ([disputes.md](disputes.md)). No provider STV leaves escrow before the window
closes.

### 4.6 Cadence candidates

Candidate cadences: hourly, daily, or size-triggered at N sessions or a gas budget — the parameter
trades provider working capital (payout latency) against gas amortization. Exits carry the highest
sub-share and the highest abuse exposure (ADR-0006); cadence, window, and caps must come from
economic simulation before mainnet (ADR-0017).

### 4.7 Gas cost framework

Batch gas is bounded by the size caps (sessions per batch, calldata bytes); gas for the maximal
batch is measured in tests and recorded before deployment
([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)). The provider pays submission gas
and its own claim gas; the client pays lock and refund gas. Per-session amortized cost =
batch gas / session count — a bounded, plannable STV cost (ADR-0017 economic consequences).

### 4.8 Batching economics

Larger batches amortize gas better but delay payout and increase single-transaction exposure; size
caps bound both. Working capital scales with cadence × average unsettled claims. The split means a
provider nets 85% of its claim (candidate) minus its share of gas — providers must model both when
setting prices ([../contracts/pricing.md](../contracts/pricing.md)).

## 5. Dependencies

Escrow ([../contracts/escrow.md](../contracts/escrow.md)); voucher chains
([../contracts/micropayments.md](../contracts/micropayments.md)); ERC-1271 adapter
([../contracts/quill-integration.md](../contracts/quill-integration.md)); RewardsDistributor
([../contracts/rewards.md](../contracts/rewards.md)); parameter registry
([../contracts/governance.md](../contracts/governance.md)); native STV (no ERC-20 flows).

## 6. Security assumptions

Voucher signatures are unforgeable under the wallet's credential; escrow balances are authoritative;
all STV-moving entry points are `nonReentrant` with checked arithmetic; bounded loops mean batch
gas is predictable, not estimated optimistically.

## 7. Limitations

All durations, caps, splits, and cadences are candidates pending simulation and governance.
On-chain state necessarily reveals escrow existence and aggregate per-provider flows; repeat
client–provider patterns remain visible in aggregate statistics ([privacy.md](privacy.md)). ML-DSA
receipts are dispute evidence until the upstream precompile ships (**UPSTREAM DEPENDENCY**).

## 8. Test requirements

Idempotent replay of executed batches; duplicate-claim rejection; cap-breach handling; malformed
batches; split arithmetic including role sub-split and rounding residue; two-phase finalization with
disputes blocking affected sessions; gas per maximal batch
([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/contract-testing.md](../testing/contract-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — batch settlement is implemented at skeleton depth in
`contracts/src/payments/Settlement.sol` (with `Vouchers` and `EscrowVault`), exercised by the 12-test
`EscrowSettlement.t.sol` unit suite plus the shared invariant (8) and fuzz (14) campaigns
([SPEC-CANON.md §0](../../SPEC-CANON.md)); it is unaudited and not deployed. NOT IMPLEMENTED: a
`BatchRejected` event (atomic revert instead), Governor-sourced split/window parameters, and the
Disputes contract that would block finalization. ERC-1271 PQ activation: **UPSTREAM DEPENDENCY**.

## 10. Related documents

- [overview.md](overview.md) · [bandwidth-accounting.md](bandwidth-accounting.md) ·
  [micropayments.md](micropayments.md) · [escrow.md](escrow.md) ·
  [disputes.md](disputes.md) · [refunds.md](refunds.md) · [privacy.md](privacy.md)
- [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/accounting.md](../contracts/accounting.md) ·
  [../contracts/rewards.md](../contracts/rewards.md) ·
  [../contracts/governance.md](../contracts/governance.md) ·
  [../contracts/quill-integration.md](../contracts/quill-integration.md)
- [../tokenomics/fee-distribution.md](../tokenomics/fee-distribution.md) ·
  [../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/settlement.md](../diagrams/settlement.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../SPEC.md](../SPEC.md) §25–§27 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §7

## 11. References

- Subnet-EVM (batch gas and idempotent verification context) — https://github.com/ava-labs/subnet-evm
- Avalanche L1s (single-chain settlement) — https://build.avax.network/docs/avalanche-l1s
- EIP-1271 (smart-account claim verification) — https://eips.ethereum.org/EIPS/eip-1271
- VPN0 paper (verifiable service accounting) — https://arxiv.org/abs/1910.00159
- ZK reference (optional batch commitments) — https://zkproof.org/
