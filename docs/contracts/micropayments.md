# Micropayments — Incrementally Signed Vouchers (the `Vouchers` Standard)

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decision record:** [ADR-0016](../adr/0016-micropayments.md)

## 1. Purpose

Specify the voucher primitive and the `Vouchers` contract: incrementally signed vouchers by which
a client authorizes **cumulative** amounts per provider per session; the voucher format; the
last-valid-wins semantics; replay protection; why there is no per-packet (or per-event) on-chain
transaction; the interaction with escrow caps; and the (deliberately minimal) event catalog.

## 2. Scope

The voucher standard and its verification surface. Escrow is [escrow.md](escrow.md); receipt and
settlement consumption is [settlement.md](settlement.md) with off-chain accumulation in
[accounting.md](accounting.md); the client-side payment UX is
[../payments/micropayments.md](../payments/micropayments.md).

## 3. Background & research

ADR-0016 fixes the primitive: the client signs, at candidate intervals, a voucher over
(session id, sequence, cumulative amount, pricing version); sequences are strictly monotonic per
session; the highest valid voucher supersedes earlier ones (accumulating, not additive — double
counting is impossible); vouchers travel on the control plane and never touch the per-packet
path. Alternative architectures (payment channels per hop, per-packet on-chain payments,
probabilistic payments) were evaluated and rejected in ADR-0016 — that analysis is not repeated
here.

## 4. Design

### 4.1 The primitive

Per session and per provider hop, the client periodically signs a voucher authorizing a
**cumulative amount** — the running total it is willing to owe that provider for this session.
Vouchers are delivered to the provider over the control plane; the provider countersigns usage
receipts (ML-DSA-65 node identity) that pair with the final voucher at settlement
([accounting.md](accounting.md)). The client's signature credential follows its wallet tier —
`CLASSICAL` (EOA ECDSA, labeled quantum-vulnerable), `HYBRID`, or `POST-QUANTUM SMART ACCOUNT`
(ERC-1271 via the adapter, [quill-integration.md](quill-integration.md)).

### 4.2 Voucher format (implemented tuple; candidate v1 additions marked)

**Implemented tuple (six fields)** — the EIP-712 `Voucher(...)` struct hash that
`Settlement.voucherDigest()` encodes and the client signs:

`(sessionId, provider, cumulativeAmountWei, nonce, expiry, pricingVersion)`

- `sessionId` — the session binding: the circuit hash stored in the escrow record
  ([escrow.md](escrow.md) §4.2);
- `provider` — the provider hop's identity address;
- `cumulativeAmountWei` — wei, monotonically non-decreasing per (session, provider);
- `nonce` — strictly increasing sequence per (session, provider); the "version" of the running
  total;
- `expiry` — block timestamp after which an unclaimed voucher is dead (bounded dispute surface);
- `pricingVersion` — a compile-time constant (`Settlement.PRICING_VERSION = 1`) bound into the digest,
  **not** a client-supplied field; it fixes the signed-encoding shape, not a Governor parameter.

The digest is wrapped in the Settlement EIP-712 domain (`StarsVPN-Settlement`, chain id, verifying
contract), so a voucher is invalid cross-chain and cross-contract. **Candidate, NOT in the implemented
tuple:** a `suiteId` field for format agility per ADR-0018 (signature-suite migration without
redesign) — adding it is a digest-shape change that requires a new contract generation; wallet-tier
routing happens at verification time (EOA `ecrecover` vs ERC-1271 adapter) instead.

### 4.3 Last-valid-wins semantics

Settlement consumes **exactly one voucher per (session, provider): the valid one with the
highest nonce**. A higher-nonce voucher with a valid client signature supersedes every earlier
one; amounts are cumulative, so superseding is replacement, never addition. Consequences: a
client can always raise its authorization; it can never lower it below an already-possessed
voucher (revocation is by session teardown and refund timeout, not by voucher); the provider's
maximum claim is the highest voucher it holds.

### 4.4 Replay protection

- **Session binding:** `sessionId` (circuit hash) ties a voucher to one circuit; cross-session
  replay is impossible by construction.
- **Nonce monotonicity:** replaying or reordering older vouchers is detectable and rejected
  (`Vouchers__StaleNonce`) — earlier nonces can never re-maximize a claim.
- **Expiry:** expired vouchers are unusable, bounding the evidence window.
- **Signature freshness:** verification is via the wallet credential (EOA recover or ERC-1271
  adapter); forged vouchers require breaking the client's signature.

### 4.5 Why no per-packet on-chain transactions

- The master spec forbids it (§26); the data plane must never make per-packet RPC calls
  (`SPEC-CANON.md` §4, ADR-0019).
- Economics: every on-chain operation costs STV gas; a transaction per packet (or tiny bandwidth
  event) would exceed the value moved by orders of magnitude (estimate from gas mechanics —
  labeled as such; measured fees pending).
- Privacy: per-event settlement would publish per-session economic metadata — forbidden
  ([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.2).

### 4.6 Interaction with escrow caps

- A voucher's `cumulativeAmount` can **never exceed** the session's escrow allocation for that
  provider; the cap is a contract-level check at settlement (`Settlement__VoucherOverCap`) and a
  tested invariant (ADR-0016 security consequences).
- Providers therefore face bounded exposure: the highest voucher is claimable only within
  escrow; near-cap, providers gracefully degrade forwarding and renegotiate (ADR-0017) rather
  than extend unpaid credit.

### 4.7 Role of the contract & events catalog

The happy path has **zero on-chain voucher transactions** — vouchers live in the control plane
and are verified on-chain only when consumed as evidence. In the skeleton the `Vouchers` contract is a
deployed state contract (not a library): `recordVoucher(sessionId, provider, nonce,
cumulativeAmountWei, expiry)` is callable by Settlement only, enforces the nonce/monotonicity/expiry
rules, stores the highest voucher per (session, provider), and returns the escrow-cap check as a
bool for Settlement to police (`Settlement__VoucherOverCap`).

Events, implemented: `VoucherAuthorized(sessionId indexed, provider indexed, nonce,
cumulativeAmountWei)` — emitted by `recordVoucher` when Settlement consumes the **final** voucher of a
(session, provider) chain: exactly one emission per settled claim, never per incremental off-chain
voucher (see [../api/events.md](../api/events.md) §4.5); plus the one-time `SettlementWired(settlement)`
wiring event. The candidate `VoucherEvidenceRegistered(escrowId, provider, disputeId)` — a voucher
entered as dispute evidence — is **NOT IMPLEMENTED**; no dispute-path consumer exists, and no
per-session usage rows are written (only the highest voucher per claim).

## 5. Dependencies

[Escrow](escrow.md) caps and session binding, [accounting.md](accounting.md) accumulation,
[settlement.md](settlement.md) consumption, ERC-1271 adapter
([quill-integration.md](quill-integration.md)), ADR-0018 suite agility.

## 6. Security assumptions

Voucher forgery requires breaking the client's credential; a malicious client's loss is bounded
by escrow; a malicious provider can claim at most its highest countersigned voucher within the
escrow cap; replay and reordering are structurally rejected.

## 7. Limitations

Voucher intervals trade client risk (prepaid, unreflected usage) against provider risk (unpaid
tail usage) — candidates pending simulation; voucher/receipt archival must remain stable for the
dispute-window duration; chain-level analysis still sees escrow locks and settlement batches —
payments are not anonymous by default (ADR-0016 privacy consequences).

## 8. Test requirements

Replay and reordering rejection; last-valid-wins (highest nonce wins; lower amounts never
re-maximize); escrow-cap enforcement incl. over-cap revert; expiry enforcement; signature
verification across all three wallet tiers incl. ERC-1271 once the adapter activates; duplicate
receipt prevention in pairing ([accounting.md](accounting.md)); no-storage property (voucher
data written on-chain only in the dispute path)
([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — the `Vouchers` state contract is implemented at skeleton depth in
`contracts/src/payments/Vouchers.sol` with its own 14-test unit suite
(`contracts/test/Vouchers.t.sol`) plus the shared invariant (8) and fuzz (14) campaigns (nonce
monotonicity and expiry are fuzzed); no client signs vouchers today; the code is unaudited and
undeployed ([SPEC-CANON.md §0](../../SPEC-CANON.md)). **NOT IMPLEMENTED:** the candidate `suiteId`
voucher field (the signed tuple has six fields, §4.2) and the dispute-evidence event
`VoucherEvidenceRegistered` (§4.7).

## 10. Related documents

- [overview.md](overview.md) · [escrow.md](escrow.md) · [accounting.md](accounting.md) ·
  [settlement.md](settlement.md) · [disputes.md](disputes.md) ·
  [quill-integration.md](quill-integration.md)
- [../payments/micropayments.md](../payments/micropayments.md) ·
  [../payments/bandwidth-accounting.md](../payments/bandwidth-accounting.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/payment-flow.md](../diagrams/payment-flow.md)
- [ADR-0016](../adr/0016-micropayments.md) ·
  [ADR-0017](../adr/0017-escrow-and-settlement.md) ·
  [ADR-0018](../adr/0018-cryptographic-agility.md) ·
  [ADR-0019](../adr/0019-blockchain-vpn-separation.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §7 · [../SPEC.md](../SPEC.md) §24, §26

## 11. References

- VPN0 (off-ledger payment authorization context) — https://arxiv.org/abs/1910.00159
- Subnet-EVM (STV gas economics of on-chain writes) — https://github.com/ava-labs/subnet-evm
- WireGuard (data plane free of non-forwarding work) — https://www.wireguard.com/
- Quill (smart-account voucher credentials) — https://www.avalanche.com/quill
- FIPS 204 (provider receipt signatures) — https://csrc.nist.gov/pubs/fips/204/final
- ZK reference (optional range proofs over usage) — https://zkproof.org/
