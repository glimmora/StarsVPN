# ADR-0016: Micropayment Architecture — Signed Incremental Vouchers with Escrow and Batch Settlement

- **Status:** Accepted, canonical for v0.1.0
- **Date:** 2026-12-19
- **Purpose / Scope:** Defines how clients pay providers for metered VPN usage (per-GB +
  per-minute candidate pricing) without per-packet or per-session on-chain transactions. Per
  SPEC-CANON §7 and master spec Part XI §26. Settlement mechanics are detailed in
  [ADR-0017](0017-escrow-and-settlement.md).

## Problem

StarsVPN meters VPN service continuously (bandwidth and duration), but a blockchain transaction
per payment event is economically and practically impossible at packet or even per-minute scale.
The payment design must still be tamper-proof, replay-resistant, refundable, and auditable — and
must not leak browsing behavior into payment records.

## Requirements

- Pay-as-you-go with per-GB and per-minute accounting (candidate parameters); transparent quote
  before connection (master spec Part XI §24).
- **Never** one on-chain transaction per packet or tiny bandwidth event (master spec XI §26).
- Replay protection, duplicate receipt prevention, session binding, provider authentication,
  client authorization, settlement idempotency, refund logic, dispute handling.
- Vouchers must carry no browsing data: no destinations, DNS, timing-of-visit data.
- Payment authorization follows the wallet security tiers (CLASSICAL / HYBRID / PQ smart account,
  SPEC-CANON §3) with honest quantum-vulnerability labeling.

## Research

- **VPN0** (https://arxiv.org/abs/1910.00159): decentralized-VPN research context for
  privacy-preserving payment authorization; motivates keeping authorization off a public ledger
  per event.
- **zkproof.org** (https://zkproof.org/): evaluation criteria for the optional ZK-assisted
  accounting layer (ADR-0015), e.g., range proofs on usage inside settlement batches.
- **Subnet-EVM fee model** (https://github.com/ava-labs/subnet-evm): STV-denominated gas means
  every on-chain operation costs STV; per-packet settlement would exceed per-packet revenue by
  orders of magnitude (estimate from gas mechanics, to be confirmed with measured fees).
- **WireGuard** (https://www.wireguard.com/): benchmark for keeping the data plane free of
  non-forwarding work — payments must not touch the per-packet path.

## Alternatives considered

1. **Payment channels per hop** (state-channel style): micropayments inside bidirectional
   channels; rejected for v0.1.0 — three roles (entry/middle/exit) each need a channel per
   session, multi-hop liquidity/capacity management is heavy, and force-close/dispute machinery
   per hop adds a large state-attack surface; revisit only if vouchers prove insufficient.
2. **Per-packet (or per-event) on-chain transactions**: rejected — gas cost per transaction
   exceeds the value being transferred by orders of magnitude (estimate; labeled as such).
3. **Subscription-only payments**: rejected as the sole model — recurring identities are more
   linkable and pay-as-you-go accessibility is a product requirement; optional subscriptions
   remain a later candidate per SPEC-CANON §7.
4. **Probabilistic payments** (pay a jackpot occasionally): rejected — unpredictable user
   experience and unearned-revenue edge cases are hard to govern honestly.

## Decision

- **Signed incremental vouchers** are the micropayment primitive:
  - the client signs, at candidate intervals, a voucher over (session_id, sequence, cumulative
    amount, pricing version) using its payment credential (wallet tier per SPEC-CANON §3);
  - sequence numbers are strictly monotonic per session; the highest valid voucher supersedes
    all earlier ones (accumulating, not additive, to prevent double counting);
  - vouchers are delivered to providers over the control plane, never the data plane, and never
    touch the per-packet path.
- **Escrow before service:** STV is locked in the session escrow at circuit start (ADR-0017);
  vouchers can never exceed the escrow cap — providers learn their exposure is bounded.
- **Provider receipts:** providers counter-sign receipts binding observed usage to the session;
  receipts are the settlement evidence (ADR-0017), signed under node identity (ML-DSA-65,
  SPEC-CANON §5), which is deliberately distinct from the client's wallet credential.
- **Session binding and idempotent settlement:** vouchers and receipts bind to the circuit
  nonce; the settlement contract accepts each settlement ID exactly once and rejects replayed
  or out-of-sequence claims (ADR-0017).
- **Optional ZK-assisted accounting** (deferred, ADR-0015): range proofs over aggregated usage
  may compress dispute evidence without exposing per-session records.

## Security consequences

Voucher forgery requires breaking the client's signature; replay across sessions is impossible
via session binding; a malicious client's maximum loss is the escrowed amount; a malicious
provider can only claim up to the highest countersigned voucher (and no more than escrowed STV);
voucher overflow beyond escrow is a contract-level invariant that must be tested.

## Privacy consequences

Vouchers carry only amounts and session identifiers — no browsing data. Chain-level analysis
still sees escrow locking and settlement batches for the paying wallet: **blockchain payments are
not anonymous by default** (master spec Part XVI §41); batching reduces but does not remove
transaction-graph linkability. Any stronger wallet-privacy layer would be a separate future ADR.

## Performance consequences

Per-packet cost is zero; per-interval cost is one signature and one signature verification
(candidate intervals; final values from benchmarks). Control-plane voucher traffic is negligible
relative to data-plane throughput.

## Economic consequences

Gas is paid per session (escrow lock/unlock) and per settlement batch, amortized across many
sessions — a bounded, plannable cost. Providers' working capital depends on the settlement
cadence (ADR-0017). Voucher intervals trade client risk (prepaid unreflected usage) against
provider risk (unpaid tail usage) — candidate values must be simulated.

## Migration requirements

Voucher format v1 carries a pricing-version and suite identifier (ADR-0018) so signature
algorithms (e.g., migrating a CLASSICAL EOA payer to a Quill smart-account ERC-1271 credential
per [ADR-0009 — PQ wallet migration](0009-pq-wallet-migration.md)) can change without format
redesign. Receipts and vouchers must be archival-format stable for the dispute window duration.

## Rejected alternatives

- Payment channels per hop; per-packet on-chain payments; subscription-only; probabilistic
  payments (reasons above).
- On-chain per-session full statements (rejected: writes browsing-adjacent economic metadata
  on-chain per session; batches only, per ADR-0017).

## Test requirements

Voucher replay and reordering; duplicate receipt prevention; escrow-cap enforcement; idempotent
settlement under duplicate submissions; forged-signature rejection across all wallet tiers;
voucher size/perf at candidate intervals; ERC-1271 smart-account voucher signing once Quill
integration ([ADR-0007 — Quill integration](0007-quill-integration.md)) is active.

## Related ADRs/documents

- [ADR-0017 — Escrow and settlement](0017-escrow-and-settlement.md) — the settlement machinery.
- [ADR-0015 — ZK proof system](0015-zk-proof-system.md) — optional range proofs on usage.
- [ADR-0019 — Blockchain/VPN separation](0019-blockchain-vpn-separation.md) — payments never on
  the forwarding path.
- [../SPEC.md](../SPEC.md) Part XI §24–§26; [../../SPEC-CANON.md](../../SPEC-CANON.md) §7.

## Implementation status

**PROPOSED** — architecture canonical for v0.1.0; no contracts or clients implemented, voucher
intervals and pricing are candidate parameters, no benchmarks or audits exist.

## References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- zkproof.org — https://zkproof.org/
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Quill — https://www.avalanche.com/quill
