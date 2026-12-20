# Settlement Contract — Idempotent Batch Verification, Split, Dispute Window

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 · **Decision:** [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Specify the `Settlement` contract: on-chain verification of provider-submitted usage batches,
idempotent crediting of the candidate revenue split, the dispute-window gate that sits before
provider payout, and the permissionless refund path for unused escrow.

## 2. Scope

The Settlement contract only. Voucher primitive: [micropayments.md](micropayments.md); escrow lock
and refund mechanics: [escrow.md](escrow.md); off-chain batch assembly: [accounting.md](accounting.md);
share distribution after finalization: [rewards.md](rewards.md); dispute lifecycle: [disputes.md](disputes.md).

## 3. Background & research

ADR-0017 fixes the flow: off-chain accounting produces settlement claims — (provider, session set,
aggregate usage, amount, unique settlement ID) — and the contract verifies them idempotently. The
master spec (Part XII §28) requires bounded loops, replay protection, explicit invariants, event
emission, and safe arithmetic. The design keeps on-chain state aggregate-only: no per-session rows
beyond the marks idempotency requires, no browsing-derived data
([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3).

## 4. Design

### 4.1 Batch submission

Providers submit their own claim batches (candidate submitter per ADR-0017; alternate submitters
are a governance question). Submission is open to any registered provider for its own claims —
settlement must never become a single privileged role (censorship vector). Every claim carries the
client's final voucher signature, so any client can recompute and independently verify a batch
against its own vouchers.

### 4.2 Verification gates (all must pass; rejection is atomic)

1. **Client voucher signature per provider claim:** recover the signer from the EIP-712 typed
   digest of the claim's final voucher — `ecrecover` for EOA wallets; for smart-account wallets,
   ERC-1271 `isValidSignature` through the adapter ([quill-integration.md](quill-integration.md)).
   The recovered signer must be the session's escrow-authorizing wallet. One final voucher
   signature per (session, provider) claim — never per incremental voucher (gas discipline,
   [../quill/architecture.md](../quill/architecture.md) §4.3).
2. **Cumulative-amount monotonicity:** the claimed amount must equal the final
   (highest-nonce) voucher of that (session, provider) chain; lower-nonce signatures are rejected
   as claims (last-valid-wins, [micropayments.md](micropayments.md) §4.3); per-session totals
   across all providers must not exceed the escrow cap.
3. **Escrow balance checks:** per-session claim totals must be covered by the session's locked
   escrow, and the batch total by aggregate escrow ([escrow.md](escrow.md)).

A rejected batch moves no funds and marks nothing; a corrected batch is a new submission.

### 4.3 Idempotency

- **Per batch:** each settlement ID (the `batchId`, a hash of the batch contents) executes at most
  once; re-submission of an executed batch reverts.
- **Per session:** each (session, provider) pair settles at most once; replayed, reordered, or
  cross-batch duplicate claims revert with explicit reason codes.

### 4.4 Payout split (candidate)

Split of each settled batch total: providers **85%**, treasury **7%**, validator rewards **3%**,
security reserve **3%**, ecosystem **2%**; the provider share is sub-split by role from the
receipts: entry **20%** / middle **25%** / exit **55%** of the provider share (SPEC-CANON §7).
Splits are computed in wei; each split's rounding residue (bounded by the bucket count) is
credited to the treasury share (candidate policy, chosen for determinism). In the skeleton, split
values are candidate compile-time constants in `StarsConfig` (`FEE_SPLIT_VERSION`); the recorded
`splitVersion` anchors every batch event, and settled history is never recomputed (ADR-0017).
Migrating live split reads to the StarsGovernor parameter registry ([governance.md](governance.md))
is a governance milestone.

### 4.5 Dispute window before provider payout

Batch execution is **credit-only**: it marks sessions, books shares (events), and records the
dispute window. Provider payout happens only at **batch finalization**, when the window (candidate
duration, governance parameter) closes without an upheld dispute; finalization moves the settled
STV from escrow to the RewardsDistributor, where claims become pull-based
([rewards.md](rewards.md)). Sessions under an active dispute stay in escrow until resolution
([disputes.md](disputes.md)). This realizes ADR-0017: challenges are raised after batch execution,
and no provider STV leaves escrow before the window closes.

### 4.6 Refund of unused escrow

After a session's claims are settled and its window closes, the remaining escrow is refundable to
the client, permissionless: the client claims without any provider cooperation, so a hostile
provider cannot strand funds (ADR-0017). Refund = escrowed − Σ settled claims, adjusted by any
dispute corrections.

### 4.7 Bounded batch sizes

Candidate caps on sessions per batch and on calldata size, shared with off-chain accounting
([accounting.md](accounting.md) §4.3). No unbounded loops; gas per maximal batch is measured in
tests and recorded before deployment ([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)).

### 4.8 Events catalog

| Event | Payload | Purpose |
|---|---|---|
| `BatchSubmitted` | `batchId`, provider, sessionCount, splitVersion | batch arrival; window anchor; `splitVersion` is `StarsConfig.FEE_SPLIT_VERSION` (candidate split-scheme version, value 1) — not a governor parameter version |
| `BatchRejected` | `batchId`, reason code | **NOT EMITTED IN THE SKELETON** — candidate design event; rejection is atomic by revert (`Settlement__*` errors): a rejected batch moves no funds and marks nothing |
| `BatchSettled` | `batchId`, providerWei, treasuryWei, validatorWei, securityWei, ecosystemWei, splitVersion | credit booking |
| `SessionSettled` | `sessionId`, provider, roleBit, claimedWei, providerWei | per-session claim mark; roleBit: 1 = entry, 2 = middle, 4 = exit |
| `BatchFinalized` | `batchId`, movedWei, distributor | window closed; payout claimable |
| `EscrowRefunded` | `escrowId`, client, amountWei | refund execution — cross-listing only: emitted by `EscrowVault.refund()` ([escrow.md §4.7](escrow.md)); Settlement emits no refund event |

### 4.9 Conservation invariants

1. Per session: Σ payouts + refund = escrowed amount, modulo the documented rounding residue.
2. Per session: Σ claims ≤ escrow cap.
3. Global: Σ (payouts + refunds) ≤ Σ escrowed.
4. Each settlement ID and each (session, provider) pair settles exactly once.
5. Escrow holds no STV it cannot attribute: balances reconcile from events
   ([security.md](security.md)).

## 5. Dependencies

Escrow ([escrow.md](escrow.md)); voucher chains ([micropayments.md](micropayments.md)); ERC-1271
adapter seam ([quill-integration.md](quill-integration.md)); RewardsDistributor
([rewards.md](rewards.md)); parameter registry ([governance.md](governance.md)); native STV
(no ERC-20 flows anywhere, SPEC-CANON §2).

## 6. Security assumptions

Voucher signatures are unforgeable under the wallet's credential; the adapter enforces domain
separation and replay protection ([quill-integration.md](quill-integration.md) §4.4); escrow
balances are authoritative; all STV-moving entry points are non-reentrant with checked
arithmetic.

## 7. Limitations

All durations, caps, and splits are candidates pending simulation and governance. On-chain state
necessarily reveals escrow existence and aggregate per-provider flows; repeat client–provider
patterns remain visible in aggregate statistics
([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3). Provider
receipts are ML-DSA-signed and are **not** on-chain-verifiable until the official precompile ships
(UPSTREAM DEPENDENCY); v1 therefore verifies client voucher signatures on-chain and treats
receipts as dispute evidence ([disputes.md](disputes.md)).

## 8. Test requirements

Idempotent replay of executed batches; duplicate-claim rejection; cap-breach handling; refund
after expiry against a hostile provider; malformed-batch rejection; split arithmetic including
role sub-split and rounding residue; two-phase finalization with disputes blocking affected
sessions; conservation invariants under fuzzing
([../testing/contract-testing.md](../testing/contract-testing.md),
[../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** — `Settlement` is implemented at skeleton depth in `contracts/`, exercised by the
settlement unit suite plus the invariant and fuzz campaigns (112 tests green repo-wide); it is
unaudited and not deployed. ERC-1271 PQ activation is **UPSTREAM DEPENDENCY**.

## 10. Related documents

- [accounting.md](accounting.md) · [micropayments.md](micropayments.md) · [escrow.md](escrow.md) ·
  [rewards.md](rewards.md) · [disputes.md](disputes.md) · [governance.md](governance.md) ·
  [quill-integration.md](quill-integration.md) · [security.md](security.md)
- [../payments/provider-settlement.md](../payments/provider-settlement.md) ·
  [../payments/refunds.md](../payments/refunds.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/settlement.md](../diagrams/settlement.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- VPN0 paper — https://arxiv.org/abs/1910.00159
- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
- zkproof.org (optional commitments) — https://zkproof.org/
