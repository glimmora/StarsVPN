# Payment Flow Diagram — Client Quote to Refund

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose and scope

The client payment path end-to-end: quote → authorization → escrow lock → circuit start → usage
metering → receipts → off-chain accounting → batch settlement → refund of unused escrow. All amounts,
intervals, and splits shown are **candidate parameters**.

## 2. Payment sequence

```mermaid
sequenceDiagram
    participant Cl as Client wallet
    participant Mk as Marketplace
    participant Es as Escrow contract
    participant Nd as Circuit nodes
    participant Ac as Off-chain accounting
    participant St as Settlement contract
    Cl->>Mk: Request quote for route and duration
    Mk-->>Cl: Per-GB and per-minute price with TTL, candidate
    Cl->>Es: Authorize and lock STV for the session budget
    Es-->>Cl: Escrow lock event
    Cl->>Nd: Start circuit under the budget
    Nd->>Nd: Count bytes and minutes locally, no per-packet RPC
    Cl->>Ac: Incremental signed vouchers, candidate interval
    Nd->>Ac: Signed usage receipts at teardown or checkpoints
    Ac->>Ac: Aggregate, check voucher monotonicity, reject duplicates
    Ac->>St: Submit settlement batch
    St->>St: Verify signatures, idempotency, escrow cap
    St-->>Nd: Provider payouts per the candidate split
    St-->>Cl: Refund unused escrow after the dispute window, candidate duration
```

## 3. What the diagram shows

Stage by stage: the **quote** from the marketplace is informational (per-GB plus per-minute, candidate
pricing, with a TTL); the binding commitment is the escrow lock the client chooses based on it. The
**authorization** signature follows the wallet tier — CLASSICAL (ECDSA, labeled quantum-vulnerable),
HYBRID (classical plus PQ policy), or POST-QUANTUM SMART ACCOUNT (ML-DSA via ERC-1271, upstream-gated);
see [wallet-authorization.md](wallet-authorization.md). The **escrow lock** moves native STV for the
session budget, bound to the circuit nonce; the circuit may start only afterward. **Usage** is metered
locally by each node — no per-packet RPC, no on-chain usage rows — while the client issues strictly
monotonic, accumulating vouchers (session_id, sequence, cumulative amount, pricing version) and
providers emit ML-DSA-65-signed receipts carrying no destination data. **Accounting** aggregates
receipt/voucher pairs, validates signatures and monotonicity, rejects duplicates, and builds settlement
claims. **Batch settlement** is verified on-chain and idempotent; the payout split is the candidate
85 / 7 / 3 / 3 / 2 (providers 85% with role sub-split entry 20 / middle 25 / exit 55 of the provider
share; treasury 7%; validator rewards 3%; security reserve 3%; ecosystem 2%). The **refund** of unused
escrow is permissionless after the dispute window, so a hostile or absent provider cannot strand
client funds. Hard invariants: never one on-chain transaction per packet; no browsing-derived data
on-chain; vouchers can never exceed the escrow cap; total payouts plus refunds never exceed total
escrowed. Honest limit: the escrow-lock transaction links a wallet to an amount and a time, so
payment-graph correlation with observed traffic is inherent — batching reduces but does not eliminate
it; blockchain payments are not anonymous by default.

## 4. Related documents

- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) — authoritative settlement design
- [../payments/overview.md](../payments/overview.md) · [../payments/client-payments.md](../payments/client-payments.md) · [../payments/escrow.md](../payments/escrow.md) · [../payments/micropayments.md](../payments/micropayments.md) · [../payments/bandwidth-accounting.md](../payments/bandwidth-accounting.md) · [../payments/refunds.md](../payments/refunds.md) · [../payments/disputes.md](../payments/disputes.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) · [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- Companion packs: [settlement.md](settlement.md) · [wallet-authorization.md](wallet-authorization.md) · [zk-accounting.md](zk-accounting.md) · [recovery.md](recovery.md)

## 5. Test requirements

Full escrow→refund path; duplicate-receipt and replayed-batch rejection; voucher monotonicity and
escrow-cap enforcement; idempotent settlement under re-submission; fee-split arithmetic including the
role sub-split ([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/contract-testing.md](../testing/contract-testing.md)).

## 6. Implementation status

**PROPOSED** — no contracts are deployed or audited; pricing, voucher intervals, dispute windows, and
splits are candidates pending simulation and governance ratification
([SPEC-CANON.md](../../SPEC-CANON.md) §7).

## 7. References

- VPN0 (payments and authorization context) — https://arxiv.org/abs/1910.00159
- Subnet-EVM (native-coin fee context) — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Quill (smart-account authorization dependency context) — https://www.avalanche.com/quill
- ZK reference (optional accounting proofs) — https://zkproof.org/
