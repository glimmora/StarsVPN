# Payment Disputes — Triggers, Evidence, Challenge Window, Resolution, Bonds

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decisions:** [ADR-0017](../adr/0017-escrow-and-settlement.md), [ADR-0006](../adr/0006-provider-staking.md)

## 1. Purpose

Describe the dispute procedure layered on batch settlement: who may dispute, the triggers, the
evidence (signed vouchers plus signed receipts), the challenge window, the resolution paths, the
anti-griefing bond candidates, the governance appeal, and the evidence-only slashing rule. The
contract specification is [../contracts/disputes.md](../contracts/disputes.md); this file must never
contradict it.

## 2. Scope

The dispute procedure and the parties' experience. Batch mechanics: [provider-settlement.md](provider-settlement.md);
frozen-funds handling: [refunds.md](refunds.md) §4.6; stake penalties:
[../contracts/provider-staking.md](../contracts/provider-staking.md); abuse economics:
[../security/economic-attacks.md](../security/economic-attacks.md).

## 3. Background & research

ADR-0017 requires challenges with **objective evidence** plus an appeal path, and that frivolous
challenges cost the challenger. ADR-0006 fixes the penalty policy: stake reduction requires
objective evidence plus appeal — allegations and raw uptime never slash. Both constraints are
repeated verbatim in SPEC-CANON §7.

## 4. Design

### 4.1 Who may dispute, and when

In v1 exactly two parties may dispute a settled session: the session's **client** (the wallet that
authorized the escrow) or a **provider that served in that circuit** — no third-party disputes in
v1 (candidate policy bounding the griefing surface; bounty programs are a future governance
question). The challenge window opens when the batch settles (`BatchSettled`) and runs a candidate
duration set in the parameter registry. A session under active dispute stays in escrow past window
close; undisputed sessions finalize normally.

### 4.2 Triggers and evidence (cryptographic only)

A dispute must attach evidence of one of the enumerated classes:

1. **Voucher–receipt contradiction** — the signed voucher and the signed receipt disagree about
   usage or amount ([bandwidth-accounting.md](bandwidth-accounting.md) §4.6);
2. **Escrow-cap breach** — claimed amounts exceed the session's escrow cap;
3. **Duplicate or replayed claim** — the same (session, provider) settled twice or a replayed batch
   executed;
4. **Signature-invalid claim** — a voucher signature that does not verify to the escrow wallet.

The client's evidence is its voucher chain and its client-held receipt copies; the provider's is
its receipts and the vouchers it holds. On-chain verifiable today: voucher signatures
(`ecrecover`/ERC-1271), monotonicity, cap arithmetic, duplicate marks. Provider receipts are signed
with ML-DSA-65, whose on-chain verification is **UPSTREAM DEPENDENCY** on the official precompile —
in v1 receipt authenticity is verified off-chain inside the dispute process (both parties hold
copies) and only the outcome is recorded on-chain: an honestly stated trust distribution
([../contracts/disputes.md](../contracts/disputes.md) §4.2).

### 4.3 Challenge window behavior

The window is enforced by the contract, not by convention. Filing places the disputed slice in
`DisputeHold` ([escrow.md](escrow.md) §4.1); the undisputed remainder of the session follows its
normal refund path ([refunds.md](refunds.md)). Dispute storage never becomes a browsing-adjacent
database: evidence hashes and amounts only.

### 4.4 Resolution paths

| Path | Trigger | Effect |
|---|---|---|
| **Split** | evidence shows partial over-claim | corrected amount booked for payout; excess stays refundable to the client |
| **Refund** | claim fails the evidence bar entirely | disputed amount returns to the session's refundable escrow |
| **Full release** | challenge fails | disputed amount finalizes to the provider as if undisputed |

Deterministic classes (2–4) resolve by contract logic; class 1 partially relies on off-chain receipt
verification in v1. Resolutions affect only the disputed sessions — undisputed sessions in the same
batch are untouched, and no resolution rewrites settled history outside the disputed slices.

### 4.5 Dispute bonds (anti-griefing candidates)

The challenger posts a **dispute bond** (candidate amount, parameter-registry-controlled) locked
until resolution. Candidate rule: loser pays (ADR-0017) — a failed challenge forfeits the bond to
the challenged provider; a failed provider-side defense forfeits the bond to the client.
Submissions failing the evidence-class format revert immediately without locking funds. Bond sizing
is an explicit open question: mispriced bonds either enable spam or deter honest disputes — values
must come from economic simulation before mainnet.

### 4.6 Appeal to governance

Either party may appeal within a candidate window. Ambiguous, novel, or cross-system cases (circuit
rekeying mid-session, receipt gaps, suite-version disputes) escalate to the governance multisig
acting through the timelock, with full evidence published in events. Appeals are collective
decisions — no single signer resolves a dispute ([../contracts/governance.md](../contracts/governance.md)).

### 4.7 The evidence-only slashing rule

Provider stake is never reduced, and no provider is suspended, on allegations, raw uptime, or dispute
filings alone. A payment dispute and a stake penalty are **separate procedures**: resolving a dispute
never automatically slashes; a slash is its own evidence-gated procedure with its own appeal
([../contracts/provider-staking.md](../contracts/provider-staking.md), ADR-0006).

## 5. Dependencies

Settlement marks and windows ([../contracts/settlement.md](../contracts/settlement.md)); voucher and
receipt formats ([micropayments.md](micropayments.md), [bandwidth-accounting.md](bandwidth-accounting.md));
ERC-1271 seam ([../contracts/quill-integration.md](../contracts/quill-integration.md)); parameter
registry ([../contracts/governance.md](../contracts/governance.md)).

## 6. Security assumptions

Evidence is unforgeable under the respective credentials (client wallet, ML-DSA node identity);
bonds are escrowed in-contract, not tracked informally; the window is contract-enforced; losers
actually pay (bond forfeiture is contract logic).

## 7. Limitations

Window, appeal, and bond parameters are candidates pending simulation and governance. Until the
upstream ML-DSA precompile ships, class-1 integrity relies on the off-chain verification step being
performed by both client and accounting — a stated v1 trust distribution. Disputes cannot recover
 funds lost to a compromised client credential (that is key security, not dispute security).

## 8. Test requirements

Evidence-class acceptance and malformed-evidence reversion; bond lock, forfeiture, and refund;
window expiry with hostile non-cooperation; resolution conservation (split + refund = original);
appeal escalation through the timelock; allegation-only submissions never touching stake
([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/contract-testing.md](../testing/contract-testing.md)).

## 9. Implementation status

**PROPOSED** — procedure designed; no dispute contract exists; nothing audited or deployed; bonds,
windows, and resolution thresholds are candidate parameters ([SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [provider-settlement.md](provider-settlement.md) ·
  [bandwidth-accounting.md](bandwidth-accounting.md) · [micropayments.md](micropayments.md) ·
  [escrow.md](escrow.md) · [refunds.md](refunds.md) · [privacy.md](privacy.md)
- [../contracts/disputes.md](../contracts/disputes.md) ·
  [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/accounting.md](../contracts/accounting.md) ·
  [../contracts/provider-staking.md](../contracts/provider-staking.md) ·
  [../contracts/governance.md](../contracts/governance.md)
- [../security/economic-attacks.md](../security/economic-attacks.md)
- [../diagrams/settlement.md](../diagrams/settlement.md)
- [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md)
- [../SPEC.md](../SPEC.md) §26 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §7

## 11. References

- EIP-1271 (voucher-signature verification) — https://eips.ethereum.org/EIPS/eip-1271
- FIPS 204 (ML-DSA receipt evidence) — https://csrc.nist.gov/pubs/fips/204/final
- VPN0 paper (verifiable service context) — https://arxiv.org/abs/1910.00159
- Tor specifications (comparable dispute/abuse handling) — https://spec.torproject.org/
- Loopix (adversary-behavior context) — https://arxiv.org/abs/1703.00536
- ZK reference (optional evidence compression) — https://zkproof.org/
