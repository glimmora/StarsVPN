# Session Escrow — Lifecycle, Overpayment, Timeouts, Conservation, Why Escrow

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decision:** [ADR-0017](../adr/0017-escrow-and-settlement.md)

## 1. Purpose

Describe the session escrow in payment-system terms: its lifecycle states, what locking means for
the client and providers, how overpayment is handled, how timeout refunds protect clients, the
conservation invariants, and why escrow — not payment channels or custodial billing — was chosen.
The Solidity-level specification is [../contracts/escrow.md](../contracts/escrow.md); this file must
never contradict it.

## 2. Scope

The escrow lifecycle and its economic rationale. Locking UX is [client-payments.md](client-payments.md);
settlement draws are [provider-settlement.md](provider-settlement.md); refund math and edge cases
are [refunds.md](refunds.md); dispute holds are [disputes.md](disputes.md).

## 3. Background & research

ADR-0017 fixes escrow as custody-by-contract in **native STV**: a plain value transfer into the
`EscrowVault` contract (working name `Escrow`), sized from the quote plus a candidate buffer, bound
to the circuit nonce, with permissionless refunds after timeout so provider non-cooperation cannot
strand funds. Escrow is the enforcement mechanism against pseudonymous clients — no trust-based
postpaid invoicing is possible (ADR-0017 rejected alternatives).

## 4. Design

### 4.1 Lifecycle

```mermaid
stateDiagram-v2
  [*] --> Locked: client authorizes, STV locked (quote hash + circuit hash)
  Locked --> Active: circuit started
  Active --> Settled: verified settlement claims drawn
  Active --> Refunded: timeout, no claims - client reclaims
  Active --> DisputeHold: dispute freezes the disputed slice
  DisputeHold --> Settled: ruling releases to provider
  DisputeHold --> Refunded: ruling returns STV to client
```

- **Locked:** the payable `lockEscrow(circuitHash, quoteHash, providers)` stores the stated budget
  (one amount per escrow — per-hop allocations are not recorded), the quote hash as given, the three
  hop addresses, and the circuit-hash session binding, and returns the `escrowId`. It reverts on zero
  amount (`Escrow__ZeroAmount`), a zero-address hop (`Escrow__ZeroProvider`), or a duplicate lock for
  the same circuit hash (`Escrow__SessionAlreadyFunded`). NOT IMPLEMENTED at lock time: the
  quote-hash version check and the eligibility re-check — eligibility is enforced at settlement
  ([provider-settlement.md](provider-settlement.md)).
- **Active:** the circuit runs under the budget; per-hop usage consumes allocations via vouchers
  ([micropayments.md](micropayments.md)) — entirely off-chain until settlement.
- **Settled:** verified claims are drawn ([provider-settlement.md](provider-settlement.md)).
- **Refunded:** the remainder returns to the locking wallet ([refunds.md](refunds.md)).
- **DisputeHold:** an accepted dispute freezes the disputed slice; the undisputed remainder follows
  its normal path ([disputes.md](disputes.md)).

### 4.2 Overpayment handling

Locking more than the quote's `maxCharge` is allowed (buffer, candidate) but **never forfeited**.
Only `settled + held` is retained; every wei above that is refundable to the client without
provider consent. The buffer exists so near-cap renegotiation has headroom — it is the client's
money the whole time.

### 4.3 Timeout refunds (permissionless)

- If **no claims are ever submitted**, the client reclaims the full amount after a candidate
  `LOCK_TIMEOUT` from lock time.
- If claims settled, the remainder is claimable after the dispute window (candidate duration)
  following the last settlement that touched the escrow.
- **Permissionless invariant:** after the applicable timeout, the refund succeeds regardless of
  provider behavior — a hostile, absent, or censoring provider cannot strand funds. The emergency
  pause may stop new locks and claims but is designed never to block a timed-out refund (candidate
  policy, [../contracts/security.md](../contracts/security.md)).
- **Implemented gate (deviation):** the contract applies a single gate — `refund(escrowId)` is
  callable `LOCK_TIMEOUT` (7 days, candidate) after lock time for every escrow; the dispute window
  gates batch finalization, not refund eligibility. Already-booked claims and held slices are excluded
  from the refundable remainder, so no legitimate claim can be refunded away
  ([../contracts/escrow.md](../contracts/escrow.md) §4.4).

### 4.4 Conservation invariants

Per escrow: `locked == claimed + refunded + held + remaining` (remaining = still refundable;
claimed splits into booked vs paid-out). Globally:
`Σ locked == Σ claimed + Σ refunded + Σ held + Σ remaining` at every block. Transitions move
exactly one bucket (state-machine construction), are `nonReentrant` with
checks-effects-interactions discipline, and are enforced as Foundry invariant tests
([../contracts/escrow.md](../contracts/escrow.md) §4.5, §8). The escrow can only move STV — it
can never create it.

### 4.5 Why escrow (not payment channels, not custodial billing)

- **Payment channels per hop:** a 3-hop circuit needs a channel per role per session; multi-hop
  liquidity and capacity management is heavy; force-close/dispute machinery per hop adds a large
  state-attack surface — rejected for v0.1.0 (ADR-0016 alternatives).
- **Per-packet on-chain payment:** forbidden by the master spec and economically absurd at STV gas
  prices ([micropayments.md](micropayments.md) §4.7).
- **Trust-based postpaid invoicing:** no recourse against pseudonymous clients; escrow *is* the
  recourse (ADR-0017).
- **Custodial processor:** a central custodian contradicts decentralized settlement and is a single
  point of failure and censorship (ADR-0017).

Escrow gives both sides bounded exposure in one plain value transfer: the client's maximum loss is
the locked amount; the provider's maximum claim is bounded by the escrow allocation for its hop.

## 5. Dependencies

Quote hash and eligibility re-check ([../contracts/marketplace.md](../contracts/marketplace.md));
voucher draw-downs ([../contracts/micropayments.md](../contracts/micropayments.md)); settlement
claims ([../contracts/settlement.md](../contracts/settlement.md)); dispute holds
([../contracts/disputes.md](../contracts/disputes.md)); governance timelock for timeout and window
parameters ([../contracts/governance.md](../contracts/governance.md)).

## 6. Security assumptions

Value-moving entry points are `nonReentrant` with CEI ordering; settlement and dispute callers are
construction-time fixed contracts; the refund path needs no authorization beyond the lock record;
no anonymity is claimed — an escrow lock links a wallet to an amount and a time
([privacy.md](privacy.md)).

## 7. Limitations

Timeout, buffer, and dispute-window durations are candidates pending simulation and governance.
Client capital lockup is an honest product cost. No slashing power lives in escrow — penalties are
evidence-gated and separate ([disputes.md](disputes.md) §4.7).

## 8. Test requirements

Full lifecycle lock → activate → settle/refund; timeout refund against a hostile/absent provider;
partial-claim remainder refund; duplicate-lock revert; hold placement/release arithmetic;
conservation fuzzing per-escrow and global; reentrancy simulations; pause policy that never blocks
timed-out refunds ([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — `EscrowVault` is implemented at skeleton depth in
`contracts/src/payments/EscrowVault.sol`, exercised by the 12-test `EscrowSettlement.t.sol` unit suite
plus the shared invariant (8: per-escrow and global conservation) and fuzz (14: partial-claim/refund
conservation, refund never pausable) campaigns; it is unaudited and undeployed
([SPEC-CANON.md §0](../../SPEC-CANON.md)). NOT IMPLEMENTED: lock-time eligibility and quote-hash
checks, per-hop allocations, and the two-timer refund policy (§4.3).

## 10. Related documents

- [overview.md](overview.md) · [client-payments.md](client-payments.md) ·
  [micropayments.md](micropayments.md) · [provider-settlement.md](provider-settlement.md) ·
  [refunds.md](refunds.md) · [disputes.md](disputes.md) · [privacy.md](privacy.md)
- [../contracts/escrow.md](../contracts/escrow.md) ·
  [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/security.md](../contracts/security.md) ·
  [../contracts/governance.md](../contracts/governance.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/payment-flow.md](../diagrams/payment-flow.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../SPEC.md](../SPEC.md) §25–§26 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §7

## 11. References

- Subnet-EVM (native-value escrow context) — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- VPN0 (escrowed authorization context) — https://arxiv.org/abs/1910.00159
- WireGuard (data plane free of payment work) — https://www.wireguard.com/
- ZK reference (optional accounting commitments) — https://zkproof.org/
