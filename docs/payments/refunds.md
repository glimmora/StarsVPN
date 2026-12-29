# Refunds — Unused Escrow, Timeouts, Failed Circuits, Client Verification

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decision:** [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Specify every refund path: the unused-escrow remainder after settlement, the timeout refund when
settlement never arrives, failed-circuit refunds, the partial-refund math, the client-side
verification that a refund is correct, and the edge cases (including disputed sessions holding
funds until resolution). The contract-level refund policy is
[../contracts/escrow.md](../contracts/escrow.md) §4.3–§4.4; this file must never contradict it.

## 2. Scope

Refund behavior and client verification. Escrow lifecycle: [escrow.md](escrow.md); dispute holds:
[disputes.md](disputes.md); the client-side refund UX: [client-payments.md](client-payments.md) §4.5.

## 3. Background & research

ADR-0017 fixes the refund path: unused escrow is claimable after settlement of the session's claims
or expiry of the dispute window, whichever applies, and refunds are **permissionless after expiry**
so provider non-cooperation cannot strand funds. The master spec §25 makes unused escrow refundable
(step 16). Refunds move native STV back to the exact wallet that locked.

## 4. Design

### 4.1 Path A — unused escrow after session end (the normal remainder)

Once the session's claims settle and the dispute window closes, the remainder is refundable:

```
refund = locked − Σ settled claims − Σ held (disputed slices)
```

The client (or its wallet software, automatically) submits the refund; the contract pays the
current refundable balance without any provider consent, signature, or cooperation. Execution is
pull-based — the protocol has no push transfers (gas-discipline rule). This is what "automatic"
means here: guaranteed available, wallet-executed.

### 4.2 Path B — timeout refund when settlement never arrives

If **no claims are ever submitted**, the client reclaims the **full** locked amount after a
candidate `LOCK_TIMEOUT` from lock time. This is the permissionless invariant: a hostile, absent,
or censoring provider — or a dead accounting pipeline — cannot strand funds. If claims were
settled, the remainder follows Path A after the dispute window following the last settlement that
touched the escrow. The emergency pause may stop new locks and claims but is designed never to
block a timed-out refund (candidate policy, [../contracts/security.md](../contracts/security.md)).

**Implemented gate (deviation):** the contract applies one gate — `EscrowVault.refund(escrowId)`
reverts with `Escrow__RefundLocked` until `LOCK_TIMEOUT` (7 days, candidate) after lock time, for
every escrow; there is no second, dispute-window-based timer. Booked claims and held slices are
subtracted from the refundable remainder, so Path A amounts are protected by the claim marks rather
than by a window ([../contracts/escrow.md](../contracts/escrow.md) §4.4). The refund path carries no
pause guard (`test_refundNeverPausable`).

### 4.3 Path C — failed circuits

- **Circuit never started:** no usage, no claims → Path B applies (full timeout refund).
- **Circuit died mid-session:** each provider claims its measured partial usage through the normal
  voucher/receipt path; the remainder refunds per Path A.
- **Escrow exhausted near cap:** providers gracefully degrade forwarding and the session
  renegotiates; usage beyond escrow is never an unpaid client debt (ADR-0017). A killed session
  (kill switch, client teardown) follows the same partial-claim path.

### 4.4 Partial refund math

Worked example (candidate values; STV, 18-decimal wei in code): lock = 1.000 STV; settled claims =
0.230 STV; an upheld dispute moved 0.020 STV back to the refundable side; held = 0. Then
`refund = 1.000 − 0.230 − 0.020 = 0.750 STV`. Rounding at charge computation favors the client
(provider amounts floored, per [../contracts/pricing.md](../contracts/pricing.md) §4.1); the
separate split-application residue credited to the treasury does not touch the client's refund.

### 4.5 Client-side verification that the refund is correct

The client recomputes, from its own records — no provider or explorer data required:

1. expected claim per provider = its own final voucher (the ceiling it signed);
2. compare against the on-chain per-session claim marks and the `BatchSettled` events
   ([provider-settlement.md](provider-settlement.md) §4.2);
3. recompute `locked − settled − held` and compare with the executed
   `EscrowRefunded(escrowId, client, amountWei)` event emitted by `EscrowVault.refund()`;
4. if the refund is short, file a dispute within the window with the local voucher/receipt
   evidence ([disputes.md](disputes.md)).

Wallets must present this breakdown in the refund screen, not just a final number
([client-payments.md](client-payments.md) §4.6).

### 4.6 Edge cases

- **Disputed sessions hold funds:** an accepted dispute moves the disputed slice to `held`; the
  undisputed remainder refunds normally; the held slice follows the ruling (to provider payout or
  back to the client) ([disputes.md](disputes.md) §4.4).
- **Refund destination is fixed:** refunds go only to the exact wallet that locked — no redirect;
  wallet migration is an explicit client action ([../quill/wallet-migration.md](../quill/wallet-migration.md)).
- **Duplicate locks** for the same circuit hash revert (`Escrow__SessionAlreadyFunded`) — there is
  no double-refund surface.
- **Overpayment/buffer:** every wei above `settled + held` returns; buffers are never forfeited
  ([escrow.md](escrow.md) §4.2).
- **Two-hop sessions:** fewer claims, same paths; the unattributed middle sub-share is a separate
  open governance question ([provider-settlement.md](provider-settlement.md) §4.4).

## 5. Dependencies

Escrow contract refund logic ([../contracts/escrow.md](../contracts/escrow.md)); settlement marks
([../contracts/settlement.md](../contracts/settlement.md)); dispute holds
([../contracts/disputes.md](../contracts/disputes.md)); parameter registry for `LOCK_TIMEOUT` and
window durations ([../contracts/governance.md](../contracts/governance.md)).

## 6. Security assumptions

The refund path needs no authorization beyond the lock record; state updates precede value
transfer (checks-effects-interactions); per-escrow conservation
(`locked == claimed + refunded + held + remaining`) holds through every refund; the timeout
cannot be extended by provider inaction.

## 7. Limitations

`LOCK_TIMEOUT` and window durations are candidates pending simulation and governance — too short
strands honest providers' claims, too long locks client capital. Path A requires the client (or
its wallet) to remain active enough to submit one transaction; an abandoned wallet's refund waits
indefinitely (there is no push by design).

## 8. Test requirements

Refund after settlement and after timeout against a hostile/absent provider; partial-claim
remainder arithmetic incl. dispute corrections; conservation through every refund path; refund
blocked only for held slices; destination immutability (non-redirectable); pause policy never
blocking timed-out refunds ([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — the refund path is implemented in `EscrowVault.refund(escrowId)`
(remainder after `LOCK_TIMEOUT`, destination fixed to the locking wallet, never pausable,
`Escrow__RefundLocked` / `Escrow__NothingToRefund` reverts), covered by the `EscrowSettlement.t.sol`
unit suite (timeout refund against a hostile provider, remainder after settlement, global
conservation) and the fuzz campaigns `test_conservation_partialClaimAndRefund` and
`test_refundNeverPausable`. The refund gate is the single `LOCK_TIMEOUT` (§4.2 deviation); the
two-timer policy and the dispute-ruling releases are NOT IMPLEMENTED. All durations are candidate
parameters; unaudited, undeployed ([SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [client-payments.md](client-payments.md) ·
  [escrow.md](escrow.md) · [disputes.md](disputes.md) ·
  [provider-settlement.md](provider-settlement.md) · [micropayments.md](micropayments.md) ·
  [privacy.md](privacy.md)
- [../contracts/escrow.md](../contracts/escrow.md) ·
  [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/disputes.md](../contracts/disputes.md) ·
  [../contracts/pricing.md](../contracts/pricing.md) ·
  [../contracts/security.md](../contracts/security.md)
- [../quill/wallet-migration.md](../quill/wallet-migration.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/payment-flow.md](../diagrams/payment-flow.md)
- [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../SPEC.md](../SPEC.md) §25–§26 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §7

## 11. References

- Subnet-EVM (native-value refunds, chain-time deadlines) — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- VPN0 paper (escrowed authorization context) — https://arxiv.org/abs/1910.00159
- Quill (wallet migration on refund-destination policy) — https://www.avalanche.com/quill
- ZK reference (optional dispute-evidence compression) — https://zkproof.org/
