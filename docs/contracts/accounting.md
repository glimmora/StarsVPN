# Off-Chain Accounting — Provider Receipts, Claim Accumulation, Privacy Discipline

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §7, §8 · **Decisions:** [ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Specify the off-chain accounting layer of the settlement plane: how providers issue
ML-DSA-signed usage receipts, how receipt/voucher pairs accumulate into settlement batches, which
commitment options exist for privacy, how duplicates are prevented, and — as a hard rule — what
accounting must never record.

## 2. Scope

Off-chain accounting design only. The incremental voucher primitive is
[micropayments.md](micropayments.md); escrow mechanics are [escrow.md](escrow.md); on-chain batch
verification is [settlement.md](settlement.md); the client-facing payment view is
[../payments/overview.md](../payments/overview.md).

## 3. Background & research

ADR-0017 fixes the settlement shape: escrow lock → measured usage → signed receipts → off-chain
accounting → idempotent batch settlement. Accounting exists to keep on-chain load at one batched
transaction set per cadence per provider and to keep per-session economic metadata off the chain
([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.2). VPN0 motivates
keeping usage and authorization data off public ledgers; the zkproof.org evaluation criteria frame
the optional privacy-preserving commitment layer (ADR-0015).

## 4. Design

### 4.1 Provider receipts

Each node of a circuit (entry, middle, exit) issues usage receipts per session under its node
identity key (**ML-DSA-65**, SPEC-CANON §5) — deliberately distinct from the client's wallet
credential (ADR-0016). Receipts are emitted at circuit teardown and at periodic checkpoints, and
are delivered both to the client and to the accounting store. A receipt is a signed statement of
what the node itself measured for its own hop; nodes never sign statements about other hops.

### 4.2 Receipt format (v1)

| Field | Content |
|---|---|
| `session_id` | Circuit nonce the session is bound to (replay anchor) |
| `bytes_relayed` | Bytes the node relayed for the session (its hop only) |
| `duration` | Session seconds covered by this receipt |
| `role` | `ENTRY` / `MIDDLE` / `EXIT` |
| `nonce` | Receipt sequence number, strictly monotonic per (`session_id`, node identity) |
| `pricing_version` | Pricing table version in effect (quote provenance) |
| `suite_id` | Cryptographic suite identifier (ADR-0018) |
| signature | ML-DSA-65 signature over the domain-separated receipt digest |

The receipt contains exactly this closed set of fields (see 4.5).

### 4.3 Accumulation into settlement batches

1. **Pair check:** the client's final voucher for the (`session_id`, provider) chain is matched
   with the node's highest-nonce receipt for the same session ([micropayments.md](micropayments.md)
   defines voucher chains per session and provider).
2. **Monotonicity check:** voucher nonces and cumulative amounts must be non-decreasing along
   each (session, provider) chain; receipt nonces likewise. Out-of-order or gapped material is
   quarantined, never settled.
3. **Cap check:** a claim amount may never exceed the session's escrow cap ([escrow.md](escrow.md)).
4. **Claim assembly:** one settlement claim = (provider, session set, aggregate usage, amount,
   unique settlement ID). Claims are grouped per provider into bounded batches; size caps are
   shared with the contract ([settlement.md](settlement.md) §4.7).

A claim is a candidate until the Settlement contract verifies it on-chain. Accounting is an
efficiency layer, never a trusted payer
([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §6).

### 4.4 Commitment options

- **Plain receipts (v1 default):** the batch carries, per claim, the client's final voucher
  signature, verified on-chain via `ecrecover` or ERC-1271
  ([settlement.md](settlement.md) §4.2, [quill-integration.md](quill-integration.md)). Receipts
  stay off-chain as dispute evidence ([disputes.md](disputes.md)).
- **Privacy-preserving commitments (optional, PROPOSED):** providers publish an aggregate
  commitment to per-session usage and may prove usage bounds and batch consistency in zero
  knowledge through the [IZKVerifier registry](zk-verification.md) instead of disclosing
  per-session rows
  ([../zero-knowledge/private-accounting.md](../zero-knowledge/private-accounting.md)). This
  reduces per-session disclosure; it does **not** remove payment-graph correlation — escrow,
  settlement and refunds still link wallets to providers in aggregate
  ([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3).

### 4.5 What must never be recorded

Hard list, enforced by the closed receipt format and by review: client IP addresses, destination
IPs, domains, DNS queries, SNI, packet samples, timing-of-visit data, or any browsing-adjacent
metadata — in receipts, voucher payloads, accounting stores, or logs. Adding a receipt field is a
protocol change that must be reviewed against [../payments/privacy.md](../payments/privacy.md).
Accounting records are dispute evidence: retained only for the dispute horizon, access-controlled,
and never replicated to public systems.

### 4.6 Duplicate-receipt prevention

Two layers: (a) off-chain — accounting keys every accepted receipt by
(`session_id`, node identity, `nonce`), rejects replays, and treats re-sends idempotently;
(b) on-chain — the Settlement contract's per-session marks
([settlement.md](settlement.md) §4.3) make any duplicate that survives accounting worthless. Two
receipts with the same key but different payloads are objective dispute evidence
([disputes.md](disputes.md)).

```mermaid
flowchart LR
  N["Node usage counters"] --> R["ML-DSA receipt, one per session per node"]
  C["Client final voucher per provider chain"] --> A["Accounting: pair, order, cap, dedup"]
  R --> A
  A --> B["Bounded settlement batch, unique settlement ID"]
  B --> S["On-chain settlement verification"]
```

## 5. Dependencies

ML-DSA-65 node identity keys (SPEC-CANON §5, [../nodes/node-identity.md](../nodes/node-identity.md));
voucher chains ([micropayments.md](micropayments.md)); escrow caps ([escrow.md](escrow.md));
optional ZK seam ([zk-verification.md](zk-verification.md)).

## 6. Security assumptions

Node identity keys are hardware-protected and isolated from validator and wallet keys; receipt
signatures are unforgeable under ML-DSA-65; accounting stores authenticate counterparties before
accepting records; every accounting output is re-verified on-chain before funds move.

## 7. Limitations

Accounting is trusted for batching efficiency, not correctness — its failure can delay settlement
but cannot cause overpayment. A non-cooperating client that never signs a final voucher leaves the
provider able to claim only up to its last countersigned voucher. Receipt archival formats must
remain stable for the dispute horizon (ADR-0016).

## 8. Test requirements

Duplicate and replayed receipt rejection; out-of-order and gap quarantine; cap enforcement; batch
assembly at candidate size caps; leakage tests proving forbidden fields cannot appear in receipts,
vouchers, or accounting logs ([../payments/privacy.md](../payments/privacy.md),
[../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** — the accounting design is canonical at the decision level; no accounting software
exists and no receipt has been signed. The privacy-preserving commitment option is itself
**PROPOSED** (proof-system selection partly RESEARCH REQUIRED, ADR-0015).

## 10. Related documents

- [micropayments.md](micropayments.md) · [settlement.md](settlement.md) · [disputes.md](disputes.md) ·
  [escrow.md](escrow.md) · [rewards.md](rewards.md) · [zk-verification.md](zk-verification.md) ·
  [security.md](security.md)
- [../payments/privacy.md](../payments/privacy.md) ·
  [../payments/bandwidth-accounting.md](../payments/bandwidth-accounting.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/settlement.md](../diagrams/settlement.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 11. References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- ZK reference — https://zkproof.org/
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
