# Settlement Plane — STV Payment Flow, Accounting, and Settlement

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose

Specify how STV moves through the system end-to-end: quoting, client authorization, escrow, usage
measurement, receipts, off-chain accounting, batch settlement, refunds, and disputes — and to be
explicit about what is on-chain, what is off-chain, and what the privacy properties and limits of
this split are.

## 2. Scope

The settlement plane only. Circuit establishment mechanics are [control-plane.md](control-plane.md);
packet forwarding is [data-plane.md](data-plane.md); per-contract internals live in
[../payments/](../payments/overview.md) and [../contracts/](../contracts/overview.md).

## 3. Background & research

Per ADR-0016 and ADR-0017, StarsVPN uses **escrow + incrementally signed vouchers + off-chain
accounting + batch settlement**. One on-chain transaction per packet (or per tiny bandwidth event) is
prohibited by the master spec. Batch settlement is verified on-chain and **idempotent**; unused
escrow is refundable; disputes follow a defined challenge procedure. ZK is used selectively — for
example range proofs on usage and private accounting commitments — never as a blanket replacement for
the escrow flow (per [SPEC-CANON.md](../../SPEC-CANON.md) §8).

## 4. Design

### 4.1 End-to-end payment flow

```mermaid
sequenceDiagram
    participant Cl as Client wallet
    participant Mk as Marketplace quote
    participant Es as Escrow contract
    participant Nd as Circuit nodes
    participant Ac as Off-chain accounting
    participant St as Settlement contract
    Cl->>Mk: Request quote for route and duration
    Mk-->>Cl: Per-GB and per-minute price with TTL
    Cl->>Es: Lock STV into escrow
    Es-->>Cl: Escrow lock event
    Cl->>Nd: Start circuit under budget
    Nd->>Nd: Count bytes and minutes locally
    Nd->>Ac: Signed usage receipts plus client vouchers
    Ac->>Ac: Accumulate, check duplicate receipts
    Ac->>St: Submit settlement batch
    St->>Es: Verify signatures, split, release
    Es-->>Cl: Refund unused escrow
```

Stage definitions:

1. **Quote:** the marketplace (contract + advertised provider prices) returns a per-GB and per-minute
   quote bound to the selected route and a time-to-live. Quotes are informational; the binding
   commitment is the escrow lock the client chooses based on the quote.
2. **Authorization:** the client signs a payment authorization with its wallet. Wallet tier applies:
   `CLASSICAL` (ECDSA EOA — quantum-vulnerable, labeled), `HYBRID`, or `POST-QUANTUM SMART ACCOUNT`
   (ERC-1271 via the Quill-ready adapter, activation UPSTREAM DEPENDENCY).
3. **Escrow lock:** STV moves into the `Escrow` contract for the session budget. The circuit may start.
4. **Usage:** nodes count bytes and minutes per circuit locally — no per-packet RPC, no on-chain
   usage records. Clients issue **incrementally signed vouchers** (running total counters); providers
   emit **signed receipts** at teardown (or periodic checkpoints) committing to measured usage.
5. **Off-chain accounting:** an accounting step aggregates receipt chains, validates signatures and
   incremental voucher monotonicity, rejects duplicates, and builds settlement batches.
6. **Batch settlement:** batches are submitted on-chain; the `Settlement` contract verifies
   signatures/commitments, is **idempotent** per batch and per receipt, splits revenue, and releases
   provider payouts. Fee split (candidate): providers 85% (entry 20% / middle 25% / exit 55% of the
   provider share), treasury 7%, validator rewards 3%, security reserve 3%, ecosystem 2%.
7. **Refund:** unused escrow is refundable to the client without dispute after the settlement window.
8. **Dispute:** defined challenge window with **objective evidence plus an appeal process**; slashing
   never follows allegations or raw uptime alone.

### 4.2 On-chain vs off-chain

| On-chain (StarsVPN L1) | Off-chain |
|---|---|
| Escrow locks, refunds, settlement batches, fee split | Vouchers, receipts, incremental counters |
| Provider registry, stakes, eligibility, penalties (evidence-gated) | Usage measurement per circuit |
| Anchors (directory snapshots, accounting commitments) | Accounting aggregation and duplicate filtering |
| Dispute outcomes and appeals | Negotiated quotes between client and marketplace view |
| Rewards/treasury/emission-schedule releases | Per-session metadata (never published on-chain) |

### 4.3 Privacy properties and their limits

Properties: no client IP, destination, DNS, or browsing history ever reaches the chain; usage appears
on-chain only as aggregate, signature-verified amounts in settlement batches; refunds go to the
authorizing wallet.

Honest limits:

- **Payment-graph correlation is inherent:** the escrow-lock transaction links a specific wallet to a
  specific time and amount; settlement and refund transactions link wallets to providers and amounts.
  A determined observer correlating chain activity with observed traffic timing/volume learns more
  than the design claims to hide. Batching, commitment aggregation, and (optionally) relayer patterns
  or ZK range proofs reduce but do not eliminate this correlation.
- Provider payout addresses are public (they must be, to be paid); provider revenue is public.
- Vouchers are unlinkable to chain identity, but only if clients do not leak linkage elsewhere
  (for example, reusing one wallet with an identifiable spending pattern).
- No claim is made that blockchain payments are anonymous by default.

## 5. Dependencies

- STV as native coin (18 decimals, 21,000,000 max, all at genesis; no minting precompile).
- `Escrow`, `Settlement`, `ProviderRewards`, `Treasury`, `Vouchers` contracts ([evm.md](evm.md) §4.2).
- ML-DSA-65 signatures for provider receipts; wallet-tier signatures for client authorizations.
- Optional ZK verifier interface for range proofs and accounting commitments (proof-system choice
  partly RESEARCH REQUIRED; STARK-family direction preferred).

## 6. Security assumptions

- Escrow is custody by contract, not by operators; refunds and splits are contract-enforced.
- Settlement verification is sound: duplicate receipts, replayed batches, and non-monotonic vouchers
  are rejected by contract checks (replay protection, settlement idempotency).
- Accounting off-chain is performed by parties whose outputs are always re-verified on-chain before
  any funds move — off-chain efficiency does not create off-chain trust in payouts.

## 7. Limitations

- All economics numbers (fee split, tier minimums, emission tranche, dispute windows) are
  **candidates** requiring simulation and governance ratification before mainnet
  ([architecture-decisions.md](architecture-decisions.md) §4.3).
- Validator reward emission tranche is an open tokenomics question.
- ZK-based settlement privacy features are PROPOSED and selective; they do not anonymize the base
  escrow/refund flow.

## 8. Test requirements

Full escrow→refund path; duplicate-receipt and replayed-batch rejection; incremental-voucher
monotonicity; settlement idempotency under re-submission; fee-split arithmetic (including role
sub-split); dispute challenge window with evidence handling; supply-invariant interaction with
emission-schedule releases ([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/contract-testing.md](../testing/contract-testing.md)).

## 9. Implementation status

**PROPOSED** — the settlement design is complete; no contracts are deployed or audited. PQ smart-account
authorization (Quill/ERC-1271 activation): **UPSTREAM DEPENDENCY**. ZK accounting/range proofs:
**PROPOSED** with proof-system selection partly RESEARCH REQUIRED.

## 10. Related documents

- [system-overview.md](system-overview.md) · [data-plane.md](data-plane.md) · [control-plane.md](control-plane.md)
- [../payments/overview.md](../payments/overview.md), [../payments/escrow.md](../payments/escrow.md),
  [../payments/micropayments.md](../payments/micropayments.md),
  [../payments/provider-settlement.md](../payments/provider-settlement.md),
  [../payments/disputes.md](../payments/disputes.md), [../payments/refunds.md](../payments/refunds.md)
- [../contracts/settlement.md](../contracts/settlement.md), [../contracts/micropayments.md](../contracts/micropayments.md)
- [../zero-knowledge/range-proofs.md](../zero-knowledge/range-proofs.md),
  [../zero-knowledge/private-accounting.md](../zero-knowledge/private-accounting.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md),
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- VPN0 (payments and authorization context) — https://arxiv.org/abs/1910.00159
- Avalanche L1s (native-coin context) — https://build.avax.network/docs/avalanche-l1s
- Quill (smart-account authorization) — https://www.avalanche.com/quill
- ZK reference — https://zkproof.org/
- ICM contracts (validator reward plumbing context) — https://build.avax.network/docs/cross-chain/icm-contracts/overview
