# Client API — SDK Surface for VPN Sessions and Payments

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §6, §7, §9

## 1. Purpose

Define the client-facing SDK surface shared by all four platform clients (Android/Kotlin,
Windows/Rust, Linux/Rust, iOS/Swift): quote request, route-selection parameters, payment
authorization (which builds the escrow-lock transaction), session control, voucher signing,
receipt collection for audit, and event subscriptions for escrow, settlement, and refunds.

## 2. Scope

The SDK-level API, not platform UI. Contract ABIs: [contracts.md](contracts.md); control-plane
messages underneath: [node-api.md](node-api.md); SDK packaging and versioning: [sdk.md](sdk.md);
wire-level protocol: [client-protocol.md](client-protocol.md).

## 3. Background & research

The payment flow is fixed by [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
§4.1: quote → authorize → escrow lock → circuit → usage → receipts/vouchers → batch settlement →
refund. Quotes are informational and recomputable; the binding commitment is the escrow lock that
carries the quote hash. One protocol serves every platform — the SDK surface below is the shared
contract all four implementations expose (SPEC-CANON §9).

## 4. Design

### 4.1 Surface map

| Call group | Functions (candidate names) | Backing surface |
|---|---|---|
| Discovery | `fetchSnapshot()`, `verifySnapshot()`, `refresh()` | directory + registry anchor ([node-api.md](node-api.md) §4.2) |
| Quote | `requestQuote(routeParams, budget)` | Marketplace views ([contracts.md](contracts.md)) |
| Route selection | `buildRoute(routeParams)` | client-side selection over snapshot |
| Payment | `buildEscrowLock(quote, budgetWei)` → unsigned tx for `EscrowVault.lockEscrow(circuitHash, quoteHash, providers[3])` | wallet signs; STV `payable`; returns `escrowId` |
| Session | `connect(route, escrowId)`, `status()`, `teardown()` | circuit handshake ([node-api.md](node-api.md) §4.3) |
| Vouchers | `signVoucher(...)`, `currentOwed(provider)` | EIP-712 signing, off-chain |
| Receipts | `collectReceipts()`, `verifyReceipt(receipt)` | ML-DSA-65 verify, local storage |
| Events | `subscribe(eventFilter)` over JSON-RPC logs | [events.md](events.md) |
| Refund | `claimRefund(escrowId)` | `EscrowVault.refund()` after timeout |

### 4.2 Quote request and route-selection parameters

`requestQuote` composes per-GB and per-minute totals, the fee line, the `maxCharge` budget
estimate, a TTL, and the quote hash — all shown to the user **before** authorization
([../contracts/pricing.md](../contracts/pricing.md) §4.3). `routeParams` carries:

- **Exit policy**: `random` / `fixed` / `country` / `city` / `exactExitIp` / `rotating` /
  `sessionPinned` / `custom` (SPEC-CANON §6);
- **Privacy profile**: `LOW_LATENCY` / `BALANCED_PRIVACY` / `HIGH_ANONYMITY`;
- diversity weighting inputs (geography, AS, ownership co-control avoidance, capacity,
  reputation, latency, cost). Entry and middle hops are chosen randomly by the client from
  eligible sets using the OS CSPRNG — the chain provides no randomness
  ([../contracts/marketplace.md](../contracts/marketplace.md) §4.4).

### 4.3 Payment authorization

`buildEscrowLock` produces the unsigned `EscrowVault.lockEscrow` transaction: `payable` in native
STV (18-decimal wei), embedding the quote hash, the circuit hash, and the three hop addresses in
route order; the returned `escrowId` keys every later escrow event and the `activate(escrowId)`
call. The user's wallet tier applies:
`CLASSICAL` (ECDSA EOA — labeled quantum-vulnerable), `HYBRID`, or `POST-QUANTUM SMART ACCOUNT`
(ERC-1271 via the adapter — activation **UPSTREAM DEPENDENCY** on Quill). Multi-hop VPN never
guarantees anonymity against a global passive adversary; the SDK states this plainly.

### 4.4 Session control and vouchers

`connect` runs the per-hop versioned handshake and starts forwarding under the escrow budget;
`teardown` ends the circuit and triggers final receipts. During the session the client signs
incremental vouchers over the implemented six-field tuple `(sessionId, provider,
cumulativeAmountWei, nonce, expiry, pricingVersion)` — the EIP-712 `Voucher(...)` digest of
`Settlement.voucherDigest()`; the candidate `suiteId` field is NOT in the implemented tuple
([../contracts/micropayments.md](../contracts/micropayments.md) §4.2–§4.3). The highest-nonce
voucher is the provider's maximum claim, capped by escrow. Kill switch and DNS/IPv4/IPv6 leak
protection are platform duties layered on this surface (SPEC-CANON §9).

### 4.5 Receipt collection and audit

Every hop delivers ML-DSA-65-signed receipts (teardown plus checkpoints). The SDK verifies each
against the node's registry-bound identity key and stores the receipt chain locally for the
dispute horizon, enabling the client to (a) recompute any batch against its own vouchers and (b)
file an evidence-class dispute ([../contracts/disputes.md](../contracts/disputes.md) §4.2).

### 4.6 Event subscriptions

| Event | Contract | Client use |
|---|---|---|
| `EscrowLocked` / `EscrowActivated` | EscrowVault | confirm funding before circuit start |
| `EscrowRefunded` | EscrowVault | refund confirmation |
| `SessionSettled`, `BatchSettled`, `BatchFinalized` | Settlement | verify what was claimed for own sessions |
| `RewardsClaimed` | RewardsDistributor | payout confirmation (rare for clients; the candidate name `Claimed` is not used) |
| `ProviderSuspended` / `ContractPaused` | ProviderRegistry / StarsGovernor | route re-selection, system status (the candidate name `PauseSet` is not used; the per-contract `Paused(account)` of EscrowVault/Settlement is a separate owner-gated signal) |

## 5. Dependencies

Wallet integration (EOA today, adapter seam for smart accounts); published contract ABIs; the
directory snapshot; maintained PQC libraries for ML-DSA-65 verification; the shared error registry
([errors.md](errors.md)).

## 6. Security assumptions

Snapshot/anchor verification is performed before any route is trusted; voucher keys are the
wallet's; receipt verification keys come from the registry-anchored view, not from the network
peer. The SDK never implements cryptography itself — it wraps reviewed libraries.

## 7. Limitations

No SDK exists; every name above is a candidate. Payment-graph correlation is inherent
([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3) — the SDK
surface does not and cannot remove it. PQ smart-account payment authorization waits on Quill.

## 8. Test requirements

End-to-end quote → lock → connect → voucher → teardown → refund path per platform; voucher
monotonicity and over-cap refusal; receipt-signature verification incl. wrong-key rejection;
event-subscription correctness against the event catalog; kill-switch and leak-protection gates;
cross-platform parity of every call above ([../adr/0020-client-architecture.md](../adr/0020-client-architecture.md)).

## 9. Implementation status

**PROPOSED** — surface designed only; no client app or SDK exists (all four `clients/` platforms
are scaffolds; [SPEC-CANON.md](../../SPEC-CANON.md) §0, §9). The backing contracts and the event
names in §4.6 are implemented (unaudited, undeployed). PQ smart-account tier:
**UPSTREAM DEPENDENCY**.

## 10. Related documents

- [overview.md](overview.md) · [sdk.md](sdk.md) · [node-api.md](node-api.md) · [contracts.md](contracts.md) · [events.md](events.md) · [errors.md](errors.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../architecture/control-plane.md](../architecture/control-plane.md)
- [../contracts/escrow.md](../contracts/escrow.md) · [../contracts/micropayments.md](../contracts/micropayments.md) ·
  [../contracts/marketplace.md](../contracts/marketplace.md) · [../contracts/pricing.md](../contracts/pricing.md)
- [../routing/exit-selection.md](../routing/exit-selection.md) · [../routing/route-selection.md](../routing/route-selection.md)
- [client-protocol.md](client-protocol.md) (wire-level protocol)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md)

## 11. References

- VPN0 (off-ledger authorization context) — https://arxiv.org/abs/1910.00159
- FIPS 204 (ML-DSA receipt verification) — https://csrc.nist.gov/pubs/fips/204/final
- EIP-712 (voucher typed-data signing) — https://eips.ethereum.org/EIPS/eip-712
- EIP-1271 (smart-account authorization) — https://eips.ethereum.org/EIPS/eip-1271
- Quill — https://www.avalanche.com/quill
- WireGuard (client-surface minimalism context) — https://www.wireguard.com/
