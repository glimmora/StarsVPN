# Micropayments — The Client Voucher System

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decision:** [ADR-0016](../adr/0016-micropayments.md)

## 1. Purpose

Explain the voucher system that meters payment without on-chain per-event transactions: how
incrementally signed cumulative vouchers work, their format, last-valid-wins semantics, replay
protection, session binding, the provider trust model, and the fee/gas economics. The verification
standard is [../contracts/micropayments.md](../contracts/micropayments.md); this file must never
contradict it.

## 2. Scope

The voucher primitive and its operational meaning for clients and providers. Escrow caps:
[escrow.md](escrow.md); receipt pairing: [bandwidth-accounting.md](bandwidth-accounting.md);
consumption at settlement: [provider-settlement.md](provider-settlement.md).

## 3. Background & research

ADR-0016 fixed signed incremental vouchers after rejecting payment channels per hop, per-packet
on-chain payments, subscription-only billing, and probabilistic payments. Vouchers travel on the
control plane; the data plane never touches them (SPEC-CANON §4; ADR-0019). The provider's
countersigned receipts pair with the final voucher as settlement evidence.

## 4. Design

### 4.1 How vouchers work

Per session and per provider hop, the client periodically signs a voucher authorizing a
**cumulative amount** — the running total it is willing to owe that provider for this session.
Vouchers are delivered to the provider over the control plane at candidate intervals; the client
can always raise its authorization, never lower it. The happy path has **zero on-chain voucher
transactions**: vouchers are verified on-chain only when consumed as settlement or dispute
evidence.

### 4.2 Voucher format (implemented tuple)

The client signs the EIP-712 typed digest of a six-field `Voucher(...)` struct
(`Settlement.voucherDigest()`); the implemented fields are:

| Field | Meaning |
|---|---|
| `sessionId` | circuit hash stored in the escrow record — the session binding |
| `provider` | the provider hop's identity address |
| `cumulativeAmountWei` | wei, monotonically non-decreasing per (session, provider) |
| `nonce` | strictly increasing sequence per (session, provider) — the "version" of the running total |
| `expiry` | deadline after which an unclaimed voucher is dead |
| `pricingVersion` | compile-time constant (`Settlement.PRICING_VERSION = 1`) bound into the digest — fixes the encoding shape, not a client-chosen value |
| signature | the client's credential over the EIP-712 digest: 65-byte ECDSA for EOAs, or ERC-1271 for smart-account wallets |

**NOT in the implemented tuple:** the candidate `suiteId` field (cryptographic suite identifier per
ADR-0018, for signature migration without redesign). Wallet-tier routing happens at verification time
— `ecrecover` or the ERC-1271 adapter — rather than through a signed suite identifier; adding
`suiteId` would change the digest shape and require a new contract generation.

### 4.3 Last-valid-wins

Settlement consumes **exactly one voucher per (session, provider): the valid one with the highest
nonce**. Because amounts are cumulative, a higher-nonce voucher *replaces* earlier ones — it never
adds to them, so double counting is impossible. A client can raise its authorization but cannot
revoke below an already-possessed voucher; revocation happens by session teardown and the refund
timeout, not by signing a smaller number.

### 4.4 Replay protection

Four independent layers: **session binding** (`sessionId` = circuit hash — cross-session replay is
impossible by construction); **nonce monotonicity** (stale or reordered vouchers are rejected,
`Vouchers__StaleNonce` — earlier nonces can never re-maximize a claim); **expiry** (dead vouchers
bound the dispute surface); **credential freshness** (verification via `ecrecover` or the ERC-1271
adapter — forging a voucher requires breaking the client's signature).

### 4.5 Session binding

Escrow record, vouchers, and receipts share the same circuit hash (`keccak256` over circuit nonce,
hop identity addresses, client wallet, quote hash). Evidence, escrow, and circuit are
cryptographically the same session — replay across sessions fails before any economic check runs.

### 4.6 Provider trust model (and client's)

- A provider can claim **at most the highest client-signed cumulative voucher** it holds — never
  more, regardless of what its receipts say.
- That claim is further capped by the session's escrow allocation for the hop; over-cap claims
  revert at settlement (`Settlement__VoucherOverCap`).
- A non-cooperating client that stops signing leaves the provider able to claim only up to its last
  countersigned voucher — the unpaid tail is the provider's bounded risk.
- A malicious client's maximum loss is the escrowed amount; a malicious provider's maximum gain is
  the highest held voucher within escrow.

### 4.7 Why this beats per-packet on-chain transactions

The master spec forbids per-packet settlement ([../SPEC.md](../SPEC.md) §26). Economically, every
on-chain operation costs STV gas: a transaction per packet (or tiny bandwidth event) would exceed
the value moved by orders of magnitude (estimate from gas mechanics — labeled as such; measured
fees pending). Architecturally, the data plane must never perform payment RPC (ADR-0019). For
privacy, per-event settlement would publish per-session economic metadata on-chain — forbidden
([privacy.md](privacy.md)).

### 4.8 Fees and gas economics

- **Per interval:** one signature and one verification — local computation, no gas
  (ADR-0016 performance consequences).
- **Per session:** gas for escrow lock and refund (client-side), amortized settlement batch gas
  (provider-side).
- **At settlement:** one final-voucher signature verification per (session, provider) claim — never
  per incremental voucher (gas discipline). ERC-1271 verification costs more than `ecrecover`; the
  one-per-claim bound keeps this predictable.
- ML-DSA provider receipts stay off-chain in v1; their on-chain verification awaits the upstream
  precompile (**UPSTREAM DEPENDENCY**).

## 5. Dependencies

Escrow caps and session binding ([../contracts/escrow.md](../contracts/escrow.md)); ERC-1271
adapter seam ([../contracts/quill-integration.md](../contracts/quill-integration.md)); accounting
pairing ([../contracts/accounting.md](../contracts/accounting.md)); suite agility (ADR-0018).

## 6. Security assumptions

Voucher forgery requires breaking the client's credential; replay and reordering are structurally
rejected; the escrow cap is enforced at settlement and invariant-tested; voucher and receipt
archival remains stable for the dispute-window horizon.

## 7. Limitations

Voucher intervals trade client prepaid-tail risk against provider unpaid-tail risk — candidates
pending simulation. Chain analysis still sees escrow locks and settlement batches; payments are not
anonymous by default ([privacy.md](privacy.md)). The client cannot claw back an issued voucher
before teardown — the defense is the cap, not revocation.

## 8. Test requirements

Replay and reordering rejection; last-valid-wins (highest nonce wins; lower amounts never
re-maximize); escrow-cap enforcement incl. over-cap revert; expiry enforcement; signature
verification across all three wallet tiers; no-storage property (voucher data written on-chain
only in the dispute path) ([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — the `Vouchers` state contract (`contracts/src/payments/Vouchers.sol`)
records the final voucher per (session, provider) during settlement and emits `VoucherAuthorized`
once per settled claim; it has a 14-test unit suite (`Vouchers.t.sol`) plus nonce-monotonicity and
expiry fuzzing in the shared campaigns. No client signs vouchers today; the `suiteId` field and the
dispute-evidence path are NOT IMPLEMENTED; unaudited, undeployed
([SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [client-payments.md](client-payments.md) · [escrow.md](escrow.md) ·
  [bandwidth-accounting.md](bandwidth-accounting.md) · [provider-settlement.md](provider-settlement.md) ·
  [refunds.md](refunds.md) · [disputes.md](disputes.md) · [privacy.md](privacy.md)
- [../contracts/micropayments.md](../contracts/micropayments.md) ·
  [../contracts/accounting.md](../contracts/accounting.md) ·
  [../contracts/escrow.md](../contracts/escrow.md) ·
  [../contracts/quill-integration.md](../contracts/quill-integration.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/payment-flow.md](../diagrams/payment-flow.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)
- [../SPEC.md](../SPEC.md) §24, §26 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §7

## 11. References

- VPN0 paper (off-ledger payment authorization) — https://arxiv.org/abs/1910.00159
- EIP-1271 (smart-account voucher signatures) — https://eips.ethereum.org/EIPS/eip-1271
- Subnet-EVM (STV gas economics) — https://github.com/ava-labs/subnet-evm
- WireGuard (data plane free of non-forwarding work) — https://www.wireguard.com/
- Quill (smart-account voucher credentials) — https://www.avalanche.com/quill
- FIPS 204 (provider receipt signatures) — https://csrc.nist.gov/pubs/fips/204/final
