# Private Accounting — Usage Commitments, Batch Proofs, Nullifiers, Honest Residuals

**Status:** PROPOSED (mechanisms RESEARCH REQUIRED) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7, §8 · **Decisions:** [ADR-0015](../adr/0015-zk-proof-system.md), [ADR-0016](../adr/0016-micropayments.md), [ADR-0017](../adr/0017-escrow-and-settlement.md) · Master spec Part IX §20

## 1. Purpose

Sketch the privacy-preserving provider accounting layer of master spec Part IX §20: commitments to
usage, batch proofs that commitments are consistent with claimed totals, duplicate-claim prevention
via nullifiers, what stays off-chain — and the residual correlation risks, stated honestly.

## 2. Scope

The optional ZK layer over the accounting base. The base pipeline — receipts, vouchers, batches,
cap checks — is [../contracts/accounting.md](../contracts/accounting.md); escrow and settlement
mechanics are [../contracts/escrow.md](../contracts/escrow.md) and
[../contracts/settlement.md](../contracts/settlement.md); usage bounds are
[range-proofs.md](range-proofs.md).

## 3. Background & research

Master spec §20 requires providers to prove valid session, valid provider, authorized service,
measured contribution, valid payment entitlement, and no duplicate claim — while avoiding public
records of user IPs, destinations, DNS, browsing history, routes, packet contents, and session
correlation identifiers. ADR-0017 already keeps settlement aggregate-only; VPN0 motivates keeping
usage and authorization data off public ledgers; the zkproof.org evaluation criteria frame the
commitment-and-proof design (ADR-0015). §4.5 maps each §20 requirement to a mechanism and its status.

## 4. Design

### 4.1 Usage commitments (per session)

Each provider publishes, per settled session, a salted hash commitment
`c_i = H(salt_i ‖ session_id ‖ bytes_i ‖ minutes_i)` where `salt_i` is a fresh random value known
only to the provider (and shared with the client/dispute path as needed). Requirements: salt
entropy, domain separation from other hash uses in the suite registry (ADR-0018). What the
commitment publishes: that the provider has bound itself to *some* measured usage for that session.
What it hides: the values.

### 4.2 Batch commitment and consistency proof (design sketch)

A settlement batch publishes: the per-session commitments, the claimed aggregate totals
(`B`, `M`), and one proof (statement type `ACCOUNTING_BATCH`,
[../contracts/zk-verification.md](../contracts/zk-verification.md) §4.3) proving knowledge of all
openings such that:

- each opening matches its published commitment;
- `Σ bytes_i = B` and `Σ minutes_i = M` (sum consistency);
- each per-session value lies within its escrow caps (composes with
  [range-proofs.md](range-proofs.md));
- each committed session is one the provider actually served — candidate mechanisms bind the
  commitment to session identifiers covered by countersigned receipts; **binding ML-DSA receipts
  into the circuit without revealing them is unresearched and is the largest open design risk**.

**Public inputs:** the commitment set (or its Merkle root), `B`, `M`, batch/settlement ID.
**Private witnesses:** openings (values, salts), session identifiers. **Proof system:** candidate
STARK-family, transparent (ADR-0015); prover/verifier cost, memory, proof size, and circuit —
**RESEARCH REQUIRED**; the ADR-0015 cost table must be completed before any activation.

### 4.3 Duplicate-claim prevention via nullifiers

With commitments instead of per-session rows, the ZK-native duplicate guard is a nullifier:
`n_i = H(nullifier_secret ‖ session_id ‖ provider)`, published alongside the batch. Claiming the
same session twice produces the same nullifier and is rejected on-chain. Relationship to v1: the
Settlement contract's per-session marks already prevent duplicates whenever session rows are
published ([../contracts/accounting.md](../contracts/accounting.md) §4.6); nullifiers are the
equivalent mechanism when only commitments are published. A batch uses one discipline or the
other — candidate policy per batch type, never both layered redundantly.

### 4.4 What stays off-chain

Per-session usage rows and their openings, salts, receipt payloads and signatures, voucher chains,
and any session-to-batch membership beyond the published commitments. Off-chain stores follow the
retention and logging policy ([../payments/privacy.md](../payments/privacy.md)).

### 4.5 Mapping to master spec §20 (all mechanisms PROPOSED / RESEARCH REQUIRED)

| §20 requirement | Mechanism (candidate) | Status |
|---|---|---|
| Valid session | commitment keyed to `session_id` bound to the circuit nonce | PROPOSED |
| Valid provider | optional membership/credential proof ([membership-proofs.md](membership-proofs.md)) | PROPOSED |
| Authorized service | escrow lock existence for the session (plain v1 path) | PROPOSED |
| Measured contribution | receipts bound into the proof (§4.2, open risk) | RESEARCH REQUIRED |
| Valid payment entitlement | amount = pricing(usage) within escrow caps ([range-proofs.md](range-proofs.md)) | PROPOSED |
| No duplicate claim | nullifiers (§4.3) or v1 on-chain marks | PROPOSED |

### 4.6 Residual correlation risks (honest statement)

This layer reduces per-session disclosure; it does **not** anonymize the base payment graph:

- The escrow-lock transaction links a wallet to an amount and a time; batch settlement links wallets
  and providers in aggregate; refunds link them again
  ([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3).
- A determined observer correlating chain activity with observed traffic timing and volume learns
  more than this design claims to hide ([../diagrams/zk-accounting.md](../diagrams/zk-accounting.md)
  — the `LIM` node exists to keep this visible).
- Batch timing and claim sizes are themselves metadata; small batches re-identify providers' volume
  patterns.
- Multi-hop VPN does not guarantee anonymity against a global passive adversary (SPEC-CANON §6).

Full treatment of the payment-side residual risks: [../payments/privacy.md](../payments/privacy.md).

## 5. Dependencies

[../contracts/accounting.md](../contracts/accounting.md) (pipeline, receipt/voucher pairs);
[../contracts/settlement.md](../contracts/settlement.md) (idempotency, marks);
[range-proofs.md](range-proofs.md); [proof-verification.md](proof-verification.md); ADR-0018
(hash/suite choices for commitments).

## 6. Security assumptions

Commitment binding and hiding (salt entropy, collision-resistant suite hashes); nullifier-secret
unguessability; proof-system soundness; ML-DSA-65 receipt unforgeability (node identity keys,
SPEC-CANON §5); registry/verifier integrity via governance ([proof-verification.md](proof-verification.md)).

## 7. Limitations

Receipt-to-circuit binding (§4.2) is unresearched; the dispute path may still demand raw receipts
([../contracts/disputes.md](../contracts/disputes.md)), partially re-exposing usage; proof sizes
and verification gas are unknown and may make per-batch STARK verification uneconomical without an
upstream precompile (ADR-0015); no circuit or implementation exists.

## 8. Test requirements

Duplicate-nullifier rejection; sum-consistency vectors (tampered openings rejected); commitment
binding tests; leakage tests proving no per-session rows, destinations, or salts reach calldata,
events, or logs ([../payments/privacy.md](../payments/privacy.md)); gas measurement; dispute-path
interaction with committed batches.

## 9. Implementation status

**PROPOSED** — design sketch; commitment binding, circuits, nullifier policy, and all costs are
**RESEARCH REQUIRED** (ADR-0015). Nothing is implemented, benchmarked, audited, or deployed.

## 10. Related documents

- [overview.md](overview.md) · [range-proofs.md](range-proofs.md) ·
  [membership-proofs.md](membership-proofs.md) · [proof-systems.md](proof-systems.md) ·
  [proof-verification.md](proof-verification.md) · [quantum-resistance.md](quantum-resistance.md)
- [../contracts/accounting.md](../contracts/accounting.md) ·
  [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/escrow.md](../contracts/escrow.md) ·
  [../contracts/disputes.md](../contracts/disputes.md) ·
  [../contracts/zk-verification.md](../contracts/zk-verification.md)
- [../payments/privacy.md](../payments/privacy.md) ·
  [../payments/bandwidth-accounting.md](../payments/bandwidth-accounting.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/zk-accounting.md](../diagrams/zk-accounting.md)
- [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)
- [../SPEC.md](../SPEC.md) Part IX §20 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §4, §7, §8

## 11. References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- ZK reference — https://zkproof.org/
- FIPS 204 (ML-DSA — receipt signatures) — https://csrc.nist.gov/pubs/fips/204/final
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Tor specifications — https://spec.torproject.org/ (comparative exit-privacy context)
