# Disputes — Evidence-Gated Challenges, Bonds, Resolution Paths

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 · **Decisions:** [ADR-0017](../adr/0017-escrow-and-settlement.md), [ADR-0006](../adr/0006-provider-staking.md)

## 1. Purpose

Specify the dispute procedure layered on batch settlement: who may dispute, what evidence is
required, how the challenge window runs, the resolution paths, the governance appeal for edge
cases, and the anti-griefing economics — with an explicit no-slashing-on-allegations policy.

## 2. Scope

The dispute procedure over settlement claims. Batch mechanics: [settlement.md](settlement.md);
provider stake penalties: [provider-staking.md](provider-staking.md); client-facing dispute view:
[../payments/disputes.md](../payments/disputes.md); abuse economics:
[../security/economic-attacks.md](../security/economic-attacks.md).

## 3. Background & research

ADR-0017 requires challenges with objective evidence — a signed-receipt contradiction, an
escrow-cap breach, or a duplicate claim — plus an appeal path, and notes that frivolous
challenges must cost the challenger. ADR-0006 fixes the penalty policy: stake reduction requires
objective evidence plus an appeal process; allegations and raw uptime never slash. SPEC-CANON §7
repeats both constraints verbatim.

## 4. Design

### 4.1 Who can dispute

In v1, exactly two parties may raise a dispute on a settled session: the session's **client**
(the wallet that authorized the escrow) or a **provider that served in that session's circuit**.
No third-party disputes in v1 (candidate policy — it bounds the griefing surface; bounty programs
are a future governance question).

### 4.2 Evidence requirements (objective and cryptographic only)

A dispute must attach evidence of one of the enumerated classes:

1. **Voucher–receipt contradiction:** the signed voucher and the signed receipt disagree about
   usage or amount for the session.
2. **Escrow-cap breach:** claimed amounts exceed the session's escrow cap.
3. **Duplicate or replayed claim:** the same (session, provider) was settled twice or a replayed
   batch executed.
4. **Signature-invalid claim:** a claim whose voucher signature does not verify to the escrow
   wallet.

The contract verifies directly what is on-chain verifiable today: client voucher signatures via
`ecrecover` or ERC-1271, cumulative-amount monotonicity, cap arithmetic, and duplicate marks
([settlement.md](settlement.md) §4.2). Provider receipts are signed with ML-DSA-65, whose on-chain
verification is **not available until the official ML-DSA precompile ships (UPSTREAM
DEPENDENCY)**; in v1 receipt authenticity is verified off-chain inside the dispute process
(accounting cross-checks and client-held copies), and only the outcome is recorded on-chain. When
the precompile ships, direct on-chain receipt verification slots into the same adapter seam
without changing dispute flows ([quill-integration.md](quill-integration.md)).

### 4.3 Challenge window

The window opens when a batch settles (`BatchSettled`, [settlement.md](settlement.md) §4.8) and
has a candidate duration set in the parameter registry ([governance.md](governance.md)). A session
under an active dispute stays in escrow past window close; undisputed sessions finalize normally
([settlement.md](settlement.md) §4.5).

### 4.4 Resolution paths

| Path | Trigger | Effect |
|---|---|---|
| **Split** | evidence shows partial over-claim | corrected amount is booked for payout; the excess stays refundable to the client |
| **Refund** | claim fails the evidence bar entirely | full disputed amount returns to the session's refundable escrow |
| **Full release** | challenge fails | disputed amount finalizes to the provider as if undisputed |

Deterministic classes (2, 3, 4 above) resolve by contract logic; class 1 partially relies on
off-chain receipt verification in v1 (4.2) with the outcome recorded by the resolution path.
Resolutions affect only the disputed sessions; undisputed sessions in the same batch are untouched.

### 4.5 Appeal to governance/timelock for edge cases

Either party may appeal within a candidate appeal window. Ambiguous, novel, or cross-system cases
(circuit rekeying mid-session, receipt gaps, suite-version disputes) escalate to the governance
multisig acting through the timelock ([governance.md](governance.md)) with the full evidence
published in events. Appeals are collective decisions — no single signer resolves a dispute, and
no resolution may rewrite settled history outside the disputed sessions.

### 4.6 Anti-griefing measures (dispute bonds — candidate)

A challenger posts a **dispute bond** (candidate amount, parameter-registry-controlled) locked
until resolution. The candidate rule is loser-pays (ADR-0017): a failed challenge forfeits the
bond to the challenged provider; a failed provider-side defense forfeits the bond to the client.
Bond sizing is an explicit open question — mispriced bonds either enable spam or deter honest
disputes; the value must come from economic simulation before mainnet. Submissions failing the
evidence-class format revert immediately without locking funds.

### 4.7 Explicit policy — no allegation-based slashing

Provider stake is never reduced, and no provider is suspended, on allegations, on raw uptime, or
on dispute filings alone. Stake penalties require objective cryptographic evidence evaluated
through this procedure plus the appeal process (ADR-0006). A dispute and a stake penalty are
separate actions: resolving a payment dispute never automatically slashes; a slash is its own
evidence-gated procedure ([provider-staking.md](provider-staking.md)). The abuse analysis lives in
[../security/economic-attacks.md](../security/economic-attacks.md).

## 5. Dependencies

Settlement marks and windows ([settlement.md](settlement.md)); receipt/voucher formats
([accounting.md](accounting.md), [micropayments.md](micropayments.md)); ERC-1271 seam
([quill-integration.md](quill-integration.md)); parameter registry ([governance.md](governance.md)).

## 6. Security assumptions

Dispute storage never becomes a browsing-adjacent database: evidence hashes and amounts only. The
challenge window is enforced by the contract, not by off-chain convention; bonds are escrowed in
the contract, not tracked informally.

## 7. Limitations

Window durations, bond amounts, and appeal rules are candidates pending simulation and governance.
ML-DSA receipt verification on-chain is blocked on the upstream precompile; until then the
procedure's integrity for class-1 evidence relies on the off-chain verification step being
performed by both client and accounting — an honestly stated v1 trust distribution.

## 8. Test requirements

Evidence-class acceptance and malformed-evidence reversion; bond lock, forfeiture, and refund;
window expiry with hostile non-cooperation; resolution paths with exact conservation of disputed
amounts (split + refund = original); appeal escalation through the timelock; allegation-only
submissions never touching stake ([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/contract-testing.md](../testing/contract-testing.md)).

## 9. Implementation status

**PROPOSED** — procedure designed, no contract exists, nothing audited or deployed; bonds, windows,
and resolution thresholds are candidate parameters.

## 10. Related documents

- [settlement.md](settlement.md) · [accounting.md](accounting.md) · [micropayments.md](micropayments.md) ·
  [provider-staking.md](provider-staking.md) · [governance.md](governance.md) ·
  [quill-integration.md](quill-integration.md) · [security.md](security.md)
- [../payments/disputes.md](../payments/disputes.md) · [../payments/refunds.md](../payments/refunds.md)
- [../security/economic-attacks.md](../security/economic-attacks.md)
- [../diagrams/settlement.md](../diagrams/settlement.md)
- [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md)

## 11. References

- Tor specifications (comparative dispute/abuse handling) — https://spec.torproject.org/
- VPN0 paper (verifiable service context) — https://arxiv.org/abs/1910.00159
- Loopix (adversary-behavior context) — https://arxiv.org/abs/1703.00536
- EIP-1271 (voucher-signature verification) — https://eips.ethereum.org/EIPS/eip-1271
- FIPS 204 (ML-DSA receipts) — https://csrc.nist.gov/pubs/fips/204/final
