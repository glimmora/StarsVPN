# Bandwidth Accounting — Usage Measurement, Receipts, Cross-Checks, Mismatch Handling

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decisions:** [ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Specify usage measurement: what each circuit node measures, the signed receipt each node issues,
how measurements aggregate across entry/middle/exit, dedup and cross-checks, clock-skew handling,
and what happens on measurement mismatch. The receipt format and off-chain accumulation rules are
[../contracts/accounting.md](../contracts/accounting.md); this file must never contradict them.

## 2. Scope

Measurement and evidence. Pricing semantics are [../contracts/pricing.md](../contracts/pricing.md);
voucher chains are [micropayments.md](micropayments.md); consumption is
[provider-settlement.md](provider-settlement.md); mismatch escalation is [disputes.md](disputes.md).

## 3. Background & research

Master spec §24 requires per-GB billing with per-MB accounting and duration-based pricing;
[../contracts/pricing.md](../contracts/pricing.md) fixes the composition
`usage(GB) × perGbPrice + usage(minutes) × perMinutePrice` with per-MB and per-second (candidate)
granularity and 18-decimal wei math. ADR-0017 requires providers to sign receipts over measured
usage under node identity (**ML-DSA-65**, SPEC-CANON §5) — deliberately distinct from the client's
wallet credential. No measurement ever touches the per-packet forwarding path (ADR-0019).

## 4. Design

### 4.1 What each node measures

Every node of the circuit maintains, per session, local monotonic counters:

- **bytes relayed per direction:** upstream (client → exit) and downstream (exit → client), counted
  at the node's own hop;
- **session duration:** seconds from its circuit-setup participation to teardown of its hop.

Counters advance per relayed packet in O(1) work — no on-chain calls, no per-packet signatures. The
charge computation uses per-MB byte granularity and per-second duration granularity (candidate);
rounding favors the client ([../contracts/pricing.md](../contracts/pricing.md) §4.1). The v1
receipt commits to the **sum** of both directions (`bytes_relayed`); the per-direction breakdown
stays in node-local records for cross-checks and dispute evidence — adding a receipt field is a
protocol change reviewed against [privacy.md](privacy.md) and
[../contracts/accounting.md](../contracts/accounting.md) §4.5.

### 4.2 Signed receipt format per node

Each node signs only its own hop's statement — nodes never sign claims about other hops. Emitted at
circuit teardown and at periodic checkpoints (candidate interval), delivered to the client and the
accounting store:

| Field | Content |
|---|---|
| `session_id` | circuit nonce binding (replay anchor) |
| `bytes_relayed` | bytes the node relayed for its hop (sum of directions) |
| `duration` | session seconds covered by this receipt |
| `role` | `ENTRY` / `MIDDLE` / `EXIT` |
| `nonce` | strictly monotonic per (`session_id`, node identity) |
| `pricing_version` | pricing table in effect (quote provenance) |
| `suite_id` | cryptographic suite (ADR-0018) |
| signature | ML-DSA-65 over the domain-separated receipt digest |

### 4.3 Aggregation across entry / middle / exit

Each hop produces an independent receipt chain. Accounting pairs the client's final (highest-nonce)
voucher per (`session_id`, provider) with that provider's highest-nonce receipt, checks
monotonicity along both chains, enforces the escrow cap per hop, and assembles one settlement claim
per (provider, session set) ([../contracts/accounting.md](../contracts/accounting.md) §4.3). The
client's voucher — not any single node's counter — is the binding authorization; receipts are the
evidence that a claim is honest.

### 4.4 Dedup and cross-checks

- **Dedup:** accepted receipts are keyed by (`session_id`, node identity, `nonce`); re-sends are
  idempotent, replays rejected. The on-chain settle-once marks per (session, provider) are the
  second layer — any duplicate that survives accounting is worthless
  ([../contracts/settlement.md](../contracts/settlement.md) §4.3).
- **Cross-checks:** hop-to-hop byte counts must agree within a candidate tolerance derived from
  per-packet onion-overhead differences between layers; hop durations must agree within a candidate
  clock tolerance; `pricing_version` must match the session's quote; two receipts with the same key
  but different payloads are objective dispute evidence ([disputes.md](disputes.md)).

### 4.5 Clock-skew handling

- **Node-local:** durations derive from monotonic clocks (immune to NTP steps and wall-clock
  jumps); receipt ordering depends on nonces, never on timestamps.
- **Cross-node:** agreement is enforced within the candidate tolerance of §4.4; skew beyond it
  quarantines the claim rather than corrupting it.
- **Chain-side:** the only clock that moves money is chain time — quote TTL, voucher expiry,
  escrow `LOCK_TIMEOUT`, and the dispute window are evaluated against block timestamps. Clients
  must display deadlines as chain-derived, because a skewed local clock never excuses a missed
  on-chain deadline.

### 4.6 Measurement mismatch (dispute path)

1. **Within tolerance:** settle normally — small divergences are expected protocol overhead.
2. **Beyond tolerance (voucher–receipt contradiction):** the claim is quarantined and can be
   disputed as evidence class 1; the client never owes beyond its final signed voucher, and the
   resolution paths of [disputes.md](disputes.md) (split / refund / full release) correct the
   amount.
3. **Missing or gapped receipts:** out-of-order or gapped material is quarantined, never settled
   ([../contracts/accounting.md](../contracts/accounting.md) §4.3).

A mismatch can delay or reduce a provider's claim; it can never silently overcharge the client.

## 5. Dependencies

ML-DSA-65 node identity keys ([../nodes/node-identity.md](../nodes/node-identity.md)); voucher
chains ([micropayments.md](micropayments.md)); escrow caps ([escrow.md](escrow.md)); packet-format
overhead bounds ([../routing/packet-format.md](../routing/packet-format.md)); accounting store
([../contracts/accounting.md](../contracts/accounting.md)).

## 6. Security assumptions

Receipt signatures are unforgeable under ML-DSA-65; node identity keys are isolated from validator
and wallet keys; counters are tamper-resistant node-local state; every accounting output is
re-verified on-chain before funds move — measurement errors cannot cause overpayment by
themselves.

## 7. Limitations

Tolerances, checkpoint intervals, and granularity refinements are candidates pending simulation and
measurement pilots. On-chain ML-DSA verification awaits the upstream precompile
(**UPSTREAM DEPENDENCY**) — in v1, receipt authenticity is verified off-chain and receipts serve as
dispute evidence, an honestly stated trust distribution. A node can under-report (its own loss) or
over-report (capped by the client's voucher and exposed by the client-held receipt copy).

## 8. Test requirements

Receipt dedup and replay rejection; tolerance-boundary cross-checks; skew beyond tolerance
quarantine; per-MB/per-second charge arithmetic with client-favorable rounding; pairing of final
voucher with highest-nonce receipt; forbidden-field leakage tests
([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** — no measurement code or accounting software exists; no receipt has been signed;
unimplemented, unaudited, undeployed ([SPEC-CANON.md §0](../../SPEC-CANON.md)). On-chain receipt
verification: **UPSTREAM DEPENDENCY**.

## 10. Related documents

- [overview.md](overview.md) · [micropayments.md](micropayments.md) ·
  [client-payments.md](client-payments.md) · [provider-settlement.md](provider-settlement.md) ·
  [disputes.md](disputes.md) · [refunds.md](refunds.md) · [privacy.md](privacy.md)
- [../contracts/accounting.md](../contracts/accounting.md) ·
  [../contracts/pricing.md](../contracts/pricing.md) ·
  [../contracts/micropayments.md](../contracts/micropayments.md) ·
  [../contracts/settlement.md](../contracts/settlement.md)
- [../nodes/node-identity.md](../nodes/node-identity.md) ·
  [../nodes/monitoring.md](../nodes/monitoring.md) ·
  [../routing/packet-format.md](../routing/packet-format.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/settlement.md](../diagrams/settlement.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../SPEC.md](../SPEC.md) §24–§26 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §5, §7

## 11. References

- FIPS 204 (ML-DSA receipt signatures) — https://csrc.nist.gov/pubs/fips/204/final
- VPN0 paper (metered service context) — https://arxiv.org/abs/1910.00159
- Sphinx packet format (per-hop overhead context) — https://arxiv.org/abs/2312.08028
- WireGuard (forwarding-path performance baseline) — https://www.wireguard.com/
- Subnet-EVM (chain time and gas context) — https://github.com/ava-labs/subnet-evm
- ZK reference (optional range proofs over usage) — https://zkproof.org/
