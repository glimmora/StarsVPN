# EscrowVault — Session Escrow Lifecycle, Refunds, and Conservation

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decision record:** [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Specify the session escrow contract (`EscrowVault`; working name `Escrow` in the architecture
inventory): the escrow lifecycle from quote authorization to settlement, refund, or dispute-hold;
escrow-id and session binding via the circuit hash; overpayment refunds; the refund-timeout
policy (the client can always reclaim after the timeout if the session never settled); the
conservation invariant; reentrancy protection; and the event catalog.

## 2. Scope

The escrow contract only. Vouchers that draw it down are [micropayments.md](micropayments.md);
batch settlement that claims from it is [settlement.md](settlement.md); dispute holds are
[disputes.md](disputes.md); the narrative flow is
[../architecture/settlement-plane.md](../architecture/settlement-plane.md) and
[../payments/escrow.md](../payments/escrow.md).

## 3. Background & research

ADR-0017 fixes the model: escrow is sized from the quote plus a candidate buffer, locked at
circuit start, bound to the circuit nonce; forwarding beyond escrow exhaustion degrades
gracefully (renegotiation), never creating unpaid debt; refunds are permissionless after expiry
so provider non-cooperation cannot strand funds. Escrow is custody-by-contract in **native STV**
(ADR-0003) — a plain value transfer, no token approvals.

## 4. Design

### 4.1 Lifecycle

```mermaid
stateDiagram-v2
  [*] --> Locked: authorize + lock STV (payable, quote hash, circuit hash)
  Locked --> Active: circuit started
  Active --> Settled: settlement draws verified claims
  Active --> Refunded: timeout, no claims - client reclaims
  Active --> DisputeHold: dispute filed (frozen slice)
  DisputeHold --> Settled: ruling executes
  DisputeHold --> Refunded: ruling releases
```

- **Lock on quote authorization (implemented name `lockEscrow`):**
  `lockEscrow(bytes32 circuitHash, bytes32 quoteHash, address[3] calldata providers)` is `payable`
  with the client's stated budget and returns the `escrowId`; it stores the quote hash, the three hop
  addresses, and the circuit-hash session binding. **Actual revert set:** `Escrow__ZeroAmount` (value
  0), `Escrow__ZeroProvider(index)` (a zero-address hop), `Escrow__SessionAlreadyFunded` (duplicate
  circuit hash, [../api/errors.md](../api/errors.md) code 3001), plus the `Pausable` pause guard
  (pause halts new locks only). **NOT WIRED in the skeleton:** the quote-hash version check (the
  hash is bound as given, not validated against Marketplace) and the lock-time eligibility re-check
  ([marketplace.md](marketplace.md) §4.1) — eligibility is re-checked at settlement
  (`Settlement__ProviderNotActive`) and remains a candidate lock-time policy.
- **Active:** the circuit runs under the budget; per-hop usage consumes the allocation via
  vouchers ([micropayments.md](micropayments.md)) — off-chain until settlement.
- **Terminal states:** a session ends **Settled** (claims paid by [settlement.md](settlement.md)
  against verified voucher/receipt evidence), **Refunded** (remainder returned), or with slices
  in **DisputeHold** (frozen pending [disputes.md](disputes.md) ruling).

### 4.2 Escrow id and session binding (circuit hash)

- The escrow id is a contract counter (`uint256`), unique forever (single consumption).
- The record binds a **circuit hash** — `keccak256` over (circuit nonce from ADR-0011, hop
  identity addresses, client wallet, quote hash): the same binding used by vouchers and
  receipts, so settlement evidence, escrow, and circuit are cryptographically the same session
  (replay across sessions is impossible by construction).
- Refunds go to the exact wallet that locked (no redirect; migration is an explicit client
  action per [../quill/wallet-migration.md](../quill/wallet-migration.md)).

### 4.3 Overpayment refunds

If locked STV exceeds settled claims, the remainder is refundable — always, without requiring
provider consent. Locking more than the quote's `maxCharge` is allowed (buffer, candidate) but
never forfeited: only `settled + held` is retained, everything else returns to the client.
Duplicate/repeat locks for the same circuit hash revert (`Escrow__SessionAlreadyFunded`).

### 4.4 Refund timeout policy

- If **no claims are ever submitted**, the client can reclaim the full amount after a candidate
  `LOCK_TIMEOUT` from lock time.
- If claims were settled, the remainder is claimable after the dispute window (candidate
  duration) following the last settlement that touched the escrow.
- **Permissionless invariant:** after the applicable timeout, `refund()` succeeds for the client
  regardless of provider behavior — a hostile, absent, or censoring provider cannot strand
  funds. Pausing the system (emergency pause) may delay *new* locks and *new* claims but is
  designed never to block a timed-out refund (candidate policy, [security.md](security.md)).
- **Skeleton deviation (documented):** `contracts/src/payments/EscrowVault.sol` implements a
  single gate — `refund()` is callable `LOCK_TIMEOUT` (7 days, candidate) after lock time for
  every escrow, and `DISPUTE_WINDOW` gates batch finalization, not refund eligibility. Claims
  already booked are excluded from the refundable remainder, so no provider claim can be
  refunded away; the two-timer policy above remains the target design.

### 4.5 Conservation invariant

For every escrow: `locked == claimed + refunded + held + remaining` (remaining = still
refundable; claimed splits into booked vs paid-out) — and globally
`Σ locked == Σ claimed + Σ refunded + Σ held + Σ remaining` at every block. Enforced by
state-machine construction (each transition moves exactly one bucket) and tested as a Foundry
invariant; escrow can only move STV, never create it ([overview.md](overview.md) §4.2).

### 4.6 Reentrancy protection notes

All value-moving externals (`lockEscrow`, `refund`, settlement draws, `payoutToDistributor`, dispute executions) are
`nonReentrant`; state updates and events precede the value transfer
(checks-effects-interactions); the settlement/dispute callers are fixed at construction
(trusted-interface whitelist, themselves immutable); transfers use the minimum call surface with
no unbounded forwarding gas. These notes expand in [security.md](security.md).

### 4.7 Events catalog

`EscrowLocked(escrowId, client, circuitHash, amountWei, quoteHash)`,
`EscrowActivated(escrowId)`, `EscrowReleased(escrowId, batchId, amountWei)`,
`EscrowPaidOut(escrowId, distributor, amountWei)`,
`EscrowUnclaimedReturned(escrowId, batchId, amountWei)`,
`EscrowRefunded(escrowId, client, amountWei)`, `EscrowDisputed(escrowId, disputeRef, amountWei)`,
`EscrowHoldReleased(escrowId, disputeRef, amountWei)`, plus the one-time wiring events
`SettlementWired(settlement)` and `RewardsDistributorWired(distributor)` (emitted by `setSettlement`
/ `setRewardsDistributor`, lifecycle events absent from the candidate catalog) and the inherited
`Pausable` pair `Paused(account)`/`Unpaused(account)`. Every event is emitted by `EscrowVault`
itself (single-emitter rule, [events.md §4.10](../api/events.md)); events carry amounts and
hashes only — never route, destination, or usage rows.

## 5. Dependencies

[Marketplace](marketplace.md) (quote hash, eligibility re-check), [Vouchers](micropayments.md)
(draw-down evidence), [Settlement](settlement.md) (claims), [Disputes](disputes.md) (holds),
governance timelock for timeout/window parameters.

## 6. Security assumptions

Reentrancy guards plus CEI discipline hold on every value path; settlement and dispute callers
are construction-time fixed contracts; refund path needs no authorization beyond the lock
record; no anonymity claim — escrow locks link a wallet to an amount and a time
([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3).

## 7. Limitations

Timeout, buffer, and dispute-window durations are candidates pending simulation + governance;
escrow-lock UX cost (client capital lockup) is an honest product tradeoff; no slashing power
lives here — penalties are evidence-based via [disputes.md](disputes.md).

## 8. Test requirements

Full lifecycle lock → activate → settle/refund; timeout refund with hostile/absent provider;
partial-claim remainder refund; duplicate-lock revert; hold placement/release arithmetic;
conservation invariant under fuzzing (per-escrow and global); reentrancy attack simulations on
all value paths; pause policy (timed-out refunds still executable); idempotent settlement draws
([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — `EscrowVault` is implemented at skeleton depth in
`contracts/src/payments/EscrowVault.sol`, exercised by 12 unit tests
(`contracts/test/EscrowSettlement.t.sol`, shared with Settlement) plus the shared invariant (8) and
fuzz (14) campaigns (per-escrow and global conservation, refund-never-pausable); it is unaudited and
undeployed ([SPEC-CANON.md §0](../../SPEC-CANON.md)). **NOT IMPLEMENTED:** the lock-time eligibility
re-check and quote-hash validation (§4.1), the two-timer refund policy (§4.4), per-hop allocations
(the vault holds one amount per escrow), and a dispute-resolution contract (`disputeHold`/
`releaseHold` are Settlement-gated primitives).

## 10. Related documents

- [overview.md](overview.md) · [micropayments.md](micropayments.md) · [pricing.md](pricing.md) ·
  [settlement.md](settlement.md) · [disputes.md](disputes.md) · [security.md](security.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../payments/escrow.md](../payments/escrow.md) ·
  [../payments/refunds.md](../payments/refunds.md)
- [../diagrams/payment-flow.md](../diagrams/payment-flow.md) ·
  [../diagrams/settlement.md](../diagrams/settlement.md)
- [ADR-0016](../adr/0016-micropayments.md) ·
  [ADR-0017](../adr/0017-escrow-and-settlement.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §7 · [../SPEC.md](../SPEC.md) §25–§26

## 11. References

- Subnet-EVM (native-value escrow context) — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- VPN0 (escrowed authorization context) — https://arxiv.org/abs/1910.00159
- ZK reference (optional accounting commitments) — https://zkproof.org/
- Quill (client wallet credential tiers) — https://www.avalanche.com/quill
