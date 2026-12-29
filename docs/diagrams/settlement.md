# Settlement Diagram — Batch Verification, Payout Split, Dispute Window

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7

## 1. Purpose and scope

Batch settlement in detail: receipt aggregation, batch submission, on-chain verification (EOA
`ecrecover` or ERC-1271 for smart accounts), the dispute window, and the candidate payout split — plus
the rejection paths where no funds move.

## 2. Settlement flow

```mermaid
flowchart TB
    R1["Signed usage receipts, per session and provider"]
    AG["Off-chain accounting - aggregate, filter duplicates"]
    SU["Batch submission, candidate submitter is the provider"]
    SC["Settlement contract"]
    V1["Step 1 - verify signatures, ecrecover for EOAs, ERC-1271 for smart accounts"]
    V2["Step 2 - idempotency and escrow-cap checks, each settlement ID and session-provider pair once"]
    SP["Step 3 - apply the payout split, 85 / 7 / 3 / 3 / 2, candidate"]
    PO["Provider payouts - role sub-split 20 / 25 / 55, candidate"]
    TR["Treasury, validator rewards, security reserve, ecosystem shares"]
    REJ["Batch rejected, no funds move"]
    DW["Dispute window, candidate duration"]
    DI["Challenge with objective evidence plus appeal"]
    PS["Evidence-gated penalties via provider staking"]
    RF["Unused escrow refunded to the client, permissionless after expiry"]

    R1 --> AG
    AG -->|"settlement batch"| SU
    SU --> SC
    SC --> V1
    V1 --> V2
    V2 -->|"checks pass"| SP
    V2 -->|"duplicate, replay, or cap breach"| REJ
    SP --> PO
    SP --> TR
    SC -->|"after payout"| DW
    DW -->|"challenge"| DI
    DI -->|"upheld with evidence"| PS
    DW -->|"window expires"| RF
```

## 3. What the diagram shows

Batch settlement keeps on-chain load to one batched transaction set per cadence per provider,
regardless of session count. Off-chain accounting aggregates receipt/voucher pairs into settlement
claims — (provider, session set, aggregate usage, amount, unique settlement ID). The contract then
runs three gated steps: **signature verification** (`ecrecover` for EOAs, the ERC-1271 adapter for
smart accounts — the Quill-ready seam), **idempotency and cap checks** (each settlement ID and each
(session, provider) pair is claimable exactly once; replayed and reordered claims and any escrow-cap
breach are rejected — and a rejected batch moves no funds), and only then the **payout split**
(candidate): providers 85% (role sub-split entry 20 / middle 25 / exit 55 of the provider share),
treasury 7%, validator rewards 3%, security reserve 3%, ecosystem 2%. After payout, the dispute window
runs (candidate duration); a challenge requires objective evidence — a signed-receipt contradiction, an
escrow-cap breach, or a duplicate claim — plus an appeal process; slashing never follows allegations or
raw uptime alone, and frivolous challenges cost the challenger a bond (candidate loser-pays rule, set
by governance). Unused escrow is refundable permissionless after window expiry, so provider
non-cooperation cannot strand funds. Settlement submission must not become a single privileged role (a
censorship vector) — the candidate design is provider-submitted with client-verifiable claims. The
format (v1) accepts new signature suites and pricing versions without redeployment. Standing invariant:
total payouts plus refunds never exceed total escrowed. Honest limit: on-chain state reveals escrow
existence and aggregate per-provider flows; repeat client–provider settlement patterns remain visible in
aggregate statistics.

## 4. Related documents

- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) — authoritative settlement-plane design
- [../contracts/settlement.md](../contracts/settlement.md) · [../contracts/escrow.md](../contracts/escrow.md) · [../contracts/rewards.md](../contracts/rewards.md) · [../contracts/disputes.md](../contracts/disputes.md)
- [../payments/provider-settlement.md](../payments/provider-settlement.md) · [../payments/disputes.md](../payments/disputes.md) · [../payments/refunds.md](../payments/refunds.md) · [../payments/bandwidth-accounting.md](../payments/bandwidth-accounting.md)
- [../tokenomics/fee-distribution.md](../tokenomics/fee-distribution.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) · [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) · [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md)
- Companion packs: [payment-flow.md](payment-flow.md) · [zk-accounting.md](zk-accounting.md) · [evm.md](evm.md)

## 5. Test requirements

Idempotent replay of settled batches; duplicate-claim rejection; escrow-cap breach handling; refund
after expiry against a hostile provider; malformed-batch rejection; dispute lifecycle including the
frivolous-challenge bond; split arithmetic against the candidate table; invariant: total payouts plus
refunds ≤ total escrowed ([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/contract-testing.md](../testing/contract-testing.md)).

## 6. Implementation status

**PROPOSED** — `Settlement` is a design; `contracts/` is a Foundry scaffold. Batch cadence, dispute
window, challenge bonds, and the revenue split are candidates pending economic simulation and
governance ratification ([SPEC-CANON.md](../../SPEC-CANON.md) §7).

## 7. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- VPN0 — https://arxiv.org/abs/1910.00159
- zkproof.org (optional accounting commitments) — https://zkproof.org/
- Quill (ERC-1271 verification seam) — https://www.avalanche.com/quill
