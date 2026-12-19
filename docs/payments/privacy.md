# Payment Privacy — Honest Limits, Mitigations, Data Minimization

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7, §8 ·
**Decisions:** [ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

State, honestly, what StarsVPN payments reveal on-chain, what mitigations exist, what is *not*
provided, and the data-minimization rules that keep browsing data out of payment records. The core
honest claim, required by the master spec (Part XVI §41) and SPEC-CANON §7: **blockchain payments
are not anonymous by default**, and this project does not claim otherwise.

## 2. Scope

Payment- and settlement-related privacy only. Network-level anonymity is
[../routing/overview.md](../routing/overview.md) (with its own honesty clause — multi-hop VPN does
not guarantee anonymity against a global passive adversary); broader privacy audits are
[../security/privacy-audit.md](../security/privacy-audit.md); ZK design is
[../zero-knowledge/overview.md](../zero-knowledge/overview.md).

## 3. Background & research

[../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3 fixes the honest
limits; ADR-0016 records the privacy consequences of vouchers. VPN0 motivates keeping per-event
authorization and accounting off public ledgers; zkproof.org frames the optional commitment layer
(ADR-0015). The master spec's data-minimization rules (Part XVI §41) apply to every payment
artifact.

## 4. Design

### 4.1 What the chain necessarily reveals

- **Escrow lock:** a specific wallet locks a specific STV amount at a specific time, bound to a
  circuit hash ([escrow.md](escrow.md)).
- **Settlement marks:** per settled claim, the circuit hash, the provider, the role, and the claimed
  wei are recorded for idempotency — the marks name who served the session
  ([provider-settlement.md](provider-settlement.md) §4.3).
- **Refunds and payouts:** refunds go to the exact locking wallet; provider payout addresses are
  public because they must be to be paid; provider revenue is public.

Joining these, an observer links a client wallet to the providers that served it and the amounts
claimed — per session, via the shared circuit hash.

### 4.2 Correlation scenarios (realistic, not hypothetical)

- **Chain analysis:** wallet → circuit hash → per-provider claim amounts → payout addresses.
- **Traffic correlation:** an observer combining on-chain activity with observed traffic
  timing/volume learns more than the design claims to hide
  ([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3).
- **Wallet reuse:** one wallet with an identifiable spending pattern re-links every session's
  payment graph to that identity.

### 4.3 Mitigation options (reduce, never remove)

- **Batching:** settlement is one batched transaction set per cadence per provider — no per-session
  settlement transactions. The per-claim marks remain; repeat client–provider patterns stay visible
  in aggregate statistics.
- **Relayer submission (candidate):** a third-party relayer can submit settlement or refund
  transactions, hiding only the submitting EOA — never the escrow parties; marginal benefit,
  gas-sponsorship economics open.
- **ZK-assisted commitments (PROPOSED):** providers publish aggregate usage commitments and prove
  bounds/consistency in zero knowledge instead of disclosing per-session rows —
  [../zero-knowledge/private-accounting.md](../zero-knowledge/private-accounting.md). This reduces
  per-session disclosure; it does **not** anonymize the wallet-level escrow/refund graph
  ([../zero-knowledge/range-proofs.md](../zero-knowledge/range-proofs.md)). Proof-system selection
  is partly RESEARCH REQUIRED (ADR-0015); SNARKs on elliptic curves are not post-quantum and are
  never labeled as such (SPEC-CANON §8).
- **Wallet hygiene (client practice, candidate guidance):** fresh wallets per circuit reduce
  cross-session history linkage; they do not remove the per-session lock/claim/refund correlation
  above.

### 4.4 What is NOT provided

No default anonymity. No mixer, tumbler, ring-signature, or shielded-pool functionality — and no
claim of such. No unlinkability of the escrow graph. No claim that ZK anonymizes payments. Vouchers
are unlinkable to chain identity only if the client leaks no linkage elsewhere
([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3). Documentation
and marketing must never promise payment anonymity.

### 4.5 Data-minimization rules (hard)

**Never on-chain** — in any payment artifact, event, or contract state: client IP addresses;
destination IPs, domains, or DNS queries; SNI; full routes (hop lists are never stored — only the
circuit hash and the payment-necessary marks); packet samples; timing-of-visit data.

Enforced how: events carry amounts and hashes only
([../contracts/escrow.md](../contracts/escrow.md) §4.7); the receipt and voucher formats are closed
field sets ([../contracts/accounting.md](../contracts/accounting.md) §4.2, §4.5) — adding a field
is a protocol change reviewed against this file; usage appears on-chain only as aggregate,
signature-verified amounts in settlement batches. Accounting stores are retained only for the
dispute horizon and are never replicated to public systems.

## 5. Dependencies

Escrow/settlement event catalogs ([../contracts/](../contracts/overview.md)); ZK verifier seam
([../zero-knowledge/private-accounting.md](../zero-knowledge/private-accounting.md)); logging
policy ([../SPEC.md](../SPEC.md) §42).

## 6. Security assumptions

The minimization rules hold by construction (closed formats, event design) and by review, not by
policy statements alone; leakage tests are part of the payment test plan. No mitigation is assumed
active in v1 defaults.

## 7. Limitations

Every mitigation is partial; correlation is inherent to a public ledger with payable escrows. The
relayer and ZK options are candidates/PROPOSED with open economics and proof-system questions.
Privacy properties must be re-reviewed whenever any payment format changes.

## 8. Test requirements

Forbidden-field leakage tests over receipts, vouchers, accounting logs, events, and calldata;
on-chain state-diff audits proving no browsing-derived data; aggregation checks that batch events
carry no per-destination rows ([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/anonymity-testing.md](../testing/anonymity-testing.md)).

## 9. Implementation status

**PROPOSED** — the honest-privacy analysis is canonical for v0.1.0; no mitigation (relayer,
ZK commitments) is implemented; ZK proof-system selection is partly **RESEARCH REQUIRED**
([SPEC-CANON.md §0](../../SPEC-CANON.md), ADR-0015).

## 10. Related documents

- [overview.md](overview.md) · [client-payments.md](client-payments.md) ·
  [micropayments.md](micropayments.md) · [bandwidth-accounting.md](bandwidth-accounting.md) ·
  [provider-settlement.md](provider-settlement.md) · [escrow.md](escrow.md)
- [../contracts/accounting.md](../contracts/accounting.md) ·
  [../contracts/escrow.md](../contracts/escrow.md) ·
  [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/zk-verification.md](../contracts/zk-verification.md)
- [../zero-knowledge/private-accounting.md](../zero-knowledge/private-accounting.md) ·
  [../zero-knowledge/range-proofs.md](../zero-knowledge/range-proofs.md) ·
  [../routing/overview.md](../routing/overview.md) ·
  [../security/privacy-audit.md](../security/privacy-audit.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../SPEC.md](../SPEC.md) §41–§42 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §6, §8

## 11. References

- VPN0 paper (privacy-preserving payment authorization) — https://arxiv.org/abs/1910.00159
- zkproof.org (commitment and range-proof evaluation) — https://zkproof.org/
- Loopix (traffic-analysis adversary context) — https://arxiv.org/abs/1703.00536
- Tor specifications (comparable metadata-discipline rules) — https://spec.torproject.org/
- Avalanche L1s (public-ledger context) — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
