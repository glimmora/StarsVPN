# Pricing — Per-GB + Per-Minute Model, Publication, and Quote Rules

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 (fee
split and all numeric limits candidate)

## 1. Purpose

Specify the pricing model: the per-GB + per-minute composition, the provider price-publication
format, the quotation structure shown to clients before authorization, the price-change policy
(rate-limited updates, tolerance windows), where the fee split is applied at settlement, and the
anti-gaming rules (bait-and-switch prevention).

## 2. Scope

Price semantics and publication rules. Quote composition mechanics are
[marketplace.md](marketplace.md); fee-split *execution* is [settlement.md](settlement.md);
client UX of quotes is [../payments/client-payments.md](../payments/client-payments.md).

## 3. Background & research

Master spec §24 requires pay-as-you-go, per-GB billing with per-MB accounting, duration-based
pricing, transparent quotations before connection, and optional fixed packages (subscriptions
later, candidate). `SPEC-CANON.md` §7 fixes the candidate revenue split — providers 85% (role
sub-split entry 20 / middle 25 / exit 55 of the provider share), treasury 7%, validator rewards
3%, security reserve 3%, ecosystem 2% — pending simulation and governance. Prices are
provider-set (market discovery), not protocol-set; the protocol's job is honest publication,
binding quotes, and idempotent split arithmetic.

## 4. Design

### 4.1 Composition: per-GB + per-minute

A session's charge is `usage(GB) × perGbPrice + usage(minutes) × perMinutePrice`, computed per
hop from measured usage and summed over the circuit. Accounting granularity is per-MB (and
per-second, candidate) with 18-decimal wei math; rounding residue favors the client (candidate
rule: floor provider amounts, remainder to refund) and must be fixed before settlement tests.

### 4.2 Provider price publication format (implemented)

Published per role in [ProviderRegistry](provider-registry.md) §4.5 through
`publishPrices(uint8 roleBit, uint256 perGbWei, uint256 perMinuteWei)` (provider-self, role must be
held), which stores a `RolePrice` record:

`(perGbWei, perMinuteWei, version, updatedAt)` in wei. `version` increments strictly on every
publication (starting at 1) and `updatedAt` anchors the rate limit and the eligibility freshness
window; an `effectiveBlock` field is not recorded (prices take effect at `updatedAt`). Constraints
enforced by the publication path: both prices ≤ candidate sanity caps (griefing bounds:
1 STV/GB and 0.01 STV/min, `StarsConfig.PRICE_SANITY_CAP_*`), no zero-minute-plus-zero-GB
free-service combination (`Pricing__FreeServiceForbidden`), version strictly increasing. Every
publication emits `ProviderUpdated(provider, UpdateKind.Prices)`.

### 4.3 Quotation structure (shown before authorization)

The client sees, before authorizing anything: hop identities and roles; each hop's per-GB and
per-minute prices with their versions; the summed per-GB and per-minute totals; the fee-share
line (candidate: explicit, labeled "platform fee 15%" split per §3 — never called a provider
price); a declared-budget estimate (`maxCharge = budgetGB × perGbTotal + budgetMin × perMinTotal`
used to size escrow, [escrow.md](escrow.md)); the TTL; and the quote hash. Quotes are
recomputable, informational, and carry no per-session on-chain footprint
([marketplace.md](marketplace.md) §4.2).

### 4.4 Price-change policy

- **Rate-limited updates (implemented):** a provider may change each role's prices at most once per
  candidate interval (`ProviderRegistry.PRICE_UPDATE_COOLDOWN`, 1 hour, compile-time); more
  frequent updates revert (`Pricing__RateLimited`, [../api/errors.md](../api/errors.md) code 3005).
- **Tolerance windows / TTL binding:** a quote is honored for computation against the price
  versions it contains, for sessions whose escrow lock occurs before the quote's TTL expiry;
  mid-session price changes never apply to an open session — the session's amounts were fixed by
  its quote hash at escrow lock time. **Skeleton:** `Marketplace.composeQuote` binds each hop's
  price version, the platform-fee basis points, `FEE_SPLIT_VERSION`, and `validUntil` into the quote
  hash, but EscrowVault stores the quote hash without re-deriving amounts from it (claims come from
  vouchers), so the binding is recorded rather than enforced at lock time.
- **Step bounds (candidate, NOT IMPLEMENTED):** maximum per-update increase factor and a per-window
  moving bound — neither is enforced in the skeleton; the shipped v1 minimum is the rate limit, the
  sanity caps, and the no-free-service rule above.

### 4.5 Fee-split application at settlement

The candidate split is applied **only at settlement**, per verified batch, idempotently
([settlement.md](settlement.md)): 85% provider share (sub-split 20/25/55 by role across the
circuit's hops), 7% treasury, 3% validator rewards, 3% security reserve, 2% ecosystem.
Invariants: the five shares sum to exactly 100% of each settled amount (tested); the provider
role sub-split sums to 100% of the provider share; split version is pinned in the quote hash so
a migration to new splits never re-prices historical sessions.

### 4.6 Anti-gaming notes

- **Bait-and-switch prevention:** publish cheap → lock client → raise price mid-session is
  blocked by TTL binding (session amounts fixed at lock) and by rate limits; post-TTL prices
  apply only to new sessions, which the client sees and re-consents to.
- **Quote stuffing / dust pricing:** sanity caps and the no-free-combination rule bound
  pathological publications; eligibility freshness windows keep stale cheap prices from being
  advertised indefinitely ([marketplace.md](marketplace.md) §4.1).
- **Front-running:** price updates are public and mempool-visible; because quotes are
  informational and re-derived at escrow lock from current state, an attacker cannot extract
  value by manipulating a stored quote — there is none.
- **Manipulative evidence-based cases** (quote-metadata fraud, receipt/price contradictions) go
  through [disputes.md](disputes.md) — penalties are evidence-based only.

### 4.7 Where the code lives (resolved for the skeleton)

Option (a) is implemented: pricing publication lives in `ProviderRegistry.publishPrices` (registry
facet, [provider-registry.md](provider-registry.md)) and quote composition in the pure
`Marketplace.quote` / `Marketplace.composeQuote` views ([marketplace.md](marketplace.md) §4.2).
Option (b) — a dedicated `Pricing` policy contract per master spec §28 item 9 holding
rate-limit/tolerance parameters behind the timelock — is NOT IMPLEMENTED; the rate limit, sanity
caps, and fee-split basis points are compile-time constants (`ProviderRegistry` / `StarsConfig`).

## 5. Dependencies

[ProviderRegistry](provider-registry.md) (publication), [Marketplace](marketplace.md)
(composition), [escrow.md](escrow.md) (quote-hash binding), [settlement.md](settlement.md)
(split application), governance timelock for split and limit parameters
([governance.md](governance.md)).

## 6. Security assumptions

All arithmetic is Solidity ^0.8 checked; split parameters are compile-time constants in the
skeleton (Governor migration is a governance milestone, [settlement.md](settlement.md) §4.4) and
their version is committed in quote hashes; no oracle feeds prices.

## 7. Limitations

Every number (splits, TTLs, rate limits, caps, rounding rule) is a candidate pending simulation
and governance; no market-modeling of provider price equilibria exists yet (open tokenomics
question); package/subscription pricing is out of v1 scope.

## 8. Test requirements

Composition arithmetic (incl. per-MB/per-second granularity and the rounding rule); split-sum
invariants (100% and role sub-split 100%); rate-limit reverts; TTL binding (mid-session change
does not alter an open session's amounts); sanity-cap enforcement; quote-hash stability across
price versions; settlement idempotency across split migrations
([../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — pricing logic is implemented at skeleton depth in
`contracts/src/registry/ProviderRegistry.sol` (`publishPrices`: role check, sanity caps, no-free-service
rule, 1-hour rate limit, strict versioning) and `contracts/src/marketplace/Marketplace.sol`
(`quote` / `composeQuote` with the 15% platform-fee line and the versioned quote hash). It is covered
by the 12-test registry unit suite (`contracts/test/ProviderRegistry.t.sol`) and fuzzed by
`test_publishPrices_caps` and `test_splitAmounts_closure` (`FuzzTests.t.sol`) alongside the shared
invariant campaign; it is unaudited and undeployed ([SPEC-CANON.md §0](../../SPEC-CANON.md)).
**NOT IMPLEMENTED:** per-update step bounds and moving-average bounds (§4.4), an `effectiveBlock`
field, a dedicated `Pricing` contract (§4.7), Governor-sourced limits, and enforcement of quote
amounts at escrow lock.

## 10. Related documents

- [overview.md](overview.md) · [provider-registry.md](provider-registry.md) ·
  [marketplace.md](marketplace.md) · [escrow.md](escrow.md) · [settlement.md](settlement.md) ·
  [rewards.md](rewards.md) · [treasury.md](treasury.md)
- [../payments/client-payments.md](../payments/client-payments.md) ·
  [../tokenomics/fee-distribution.md](../tokenomics/fee-distribution.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/payment-flow.md](../diagrams/payment-flow.md)
- [ADR-0016](../adr/0016-micropayments.md) ·
  [ADR-0017](../adr/0017-escrow-and-settlement.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §7 · [../SPEC.md](../SPEC.md) §24, §26–§27

## 11. References

- Avalanche L1s (native-coin payment context) — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM (STV-denominated gas economics) — https://github.com/ava-labs/subnet-evm
- VPN0 (metered service payment context) — https://arxiv.org/abs/1910.00159
- ZK reference (optional range proofs on usage) — https://zkproof.org/
