# Marketplace — Eligibility, Route Quotation, and Policy Hooks

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §6, §7

## 1. Purpose

Specify the `Marketplace` contract: per-role eligibility rules, route quotation composition
(entry + middle + exit prices plus the fee split), route policy hooks (country/city/exact-IP
filters over registry data), client-side selection randomness, what deliberately stays off-chain
(discovery, health), and the event catalog.

## 2. Scope

The eligibility-and-quotation layer. Provider data lives in
[provider-registry.md](provider-registry.md); stake floors in [provider-staking.md](provider-staking.md);
price semantics in [pricing.md](pricing.md); escrow that follows authorization in
[escrow.md](escrow.md); exit-selection policy semantics in
[../routing/exit-selection.md](../routing/exit-selection.md).

## 3. Background & research

Master spec §25 fixes the flow (discover eligible providers → quote → authorize → escrow).
`SPEC-CANON.md` §6 fixes exit-selection policies (random / fixed / country / city / exact exit IP /
rotating / session-pinned / custom) and that entry and middle are selected randomly from eligible
providers. Because on-chain state is public, the marketplace is designed as a **read-mostly**
contract: it composes quotations deterministically from published registry state, is designed to
publish eligibility anchors (candidate, not implemented), and stores nothing per client request —
per-request state would publish route-composition metadata per session, which the settlement plane
forbids ([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.2).

## 4. Design

### 4.1 Eligibility rules (per role)

A provider is eligible for role `r` iff **all** hold:

1. registered and `Active` in [ProviderRegistry](provider-registry.md) (not suspended,
   not deregistered);
2. holds role flag `r`;
3. stake ≥ role floor for `r` in [ProviderStaking](provider-staking.md) (exit highest);
4. capacity advertisement is fresh within the candidate window;
5. prices for `r` are published and fresh;
6. endpoint commitment for `r` is fresh.

Eligibility is computed by contract views (registry + staking reads), so clients and tooling can
verify it independently; the marketplace never caches eligibility in storage (no stale windows).
**Implemented:** `isEligible(provider, roleBit)` evaluates all six rules with candidate freshness
windows — capacity 1 day, prices 3 days, endpoint commitment 30 days (`CAPACITY_FRESHNESS_WINDOW`,
`PRICE_FRESHNESS_WINDOW`, `ENDPOINT_FRESHNESS_WINDOW`). Freshness windows are compile-time constants,
not Governor parameters.

### 4.2 Route quotation composition

A quotation for a 3-hop route (2-hop permitted by policy) composes, per
[pricing.md](pricing.md):

- per-GB price = Σ hop `perGb` prices; per-minute price = Σ hop `perMinute` prices;
- the candidate fee split (providers 85% with role sub-split entry 20 / middle 25 / exit 55 of the
  provider share; treasury 7%; validator rewards 3%; security reserve 3%; ecosystem 2%) —
  candidate presentation: an explicit fee line in the quote, applied at settlement
  ([settlement.md](settlement.md));
- a TTL (candidate): after expiry the quote must be recomputed from current registry state;
- a **quote hash** over (hop identities, price versions, fee-split version, TTL) that the client
  binds into the escrow authorization ([escrow.md](escrow.md) §4.2).

Quotes are **informational and recomputable**; the binding commitment is the escrow lock
([../diagrams/payment-flow.md](../diagrams/payment-flow.md)). The marketplace emits no per-quote
events and stores no quotes (privacy: route composition must not leak on-chain).

### 4.3 Route policy hooks

Policy filters are **pure functions over registry data** — the contract exposes them so every
client enforces policy identically without trusting a server:

- `eligibleByRole(roleBit, offset, limit)` — the base eligible set for a role;
- `filterByCountry(roleBit, country, offset, limit)` — exit-side country filter over the registry's
  self-attested ISO 3166-1 alpha-2 tag;
- `filterByCapacity(roleBit, minBandwidth, minSlots, offset, limit)` — capacity thresholds over the
  advertised bandwidth and session slots.

**NOT IMPLEMENTED:** the candidate `filterByCity(role, city)` and `filterByExitIp(exit, ip)` filters
(city is stored in the registry but not filterable on-chain; endpoint commitments are hashes, so an
exact-IP filter cannot be evaluated from registry data). Clients that need city or exact-exit policy
apply it client-side over the registry page.

All filters return paginated windows (`MAX_PAGE` = 100 per call, bounded loops; a provider set
larger than the page cap requires paging by `offset`). `session-pinned` and `rotating` policies are
client-side behaviors over these sets, not contract state.

### 4.4 Selection randomness — client-side guidance

- Entry and middle are selected **randomly by the client** from the eligible sets
  (`SPEC-CANON.md` §6); the contract deliberately provides no on-chain randomness: on-chain
  randomness in v1 would be either biasable (block-derived) or an extra trust/complexity surface.
- Clients should use local OS CSPRNG, re-seeded per session, and apply the diversity requirements
  of `SPEC-CANON.md` §6 (geography, AS, ownership co-control avoidance, capacity, reputation,
  latency, cost) as weighting, entry/middle included.
- Selection bias is a client bug, not a chain bug; the shared client protocol must specify the
  algorithm so all platforms select identically ([../clients/client-protocol.md](../clients/client-protocol.md)).

### 4.5 What stays off-chain

Discovery (endpoint resolution against commitments), health checks, latency probing, reputation
computation, and quote caching are control-plane work
([../architecture/control-plane.md](../architecture/control-plane.md)). The marketplace contract
never reads health and never stores per-session anything.

### 4.6 Events catalog

**No events implemented.** `Marketplace` declares no events at all: quotes are informational and
recomputable, the binding commitment is the escrow lock, and no quote or session event may leak route
composition. The following are **unimplemented candidates** (none is declared by the contract):
`EligibilityAnchorPublished(merkleRoot, eligibleCount, epoch)` — a periodic anchor of the eligible
sets for light-client verification; `PolicyParameterUpdated(param, value)` — a timelocked governance
path; `MarketplaceMigrated(newMarketplace)` — a pointer to a replacement contract (immutable-first,
[overview.md](overview.md) §4.3).

## 5. Dependencies

[ProviderRegistry](provider-registry.md), [ProviderStaking](provider-staking.md),
[pricing.md](pricing.md) rules, [escrow.md](escrow.md) binding, governance timelock
([governance.md](governance.md)) for parameters.

## 6. Security assumptions

Registry and staking data are authoritative; quotation math is pure and overflow-safe (Solidity
^0.8 checked arithmetic); paginated views bound gas; no pricing oracle exists to manipulate —
prices are provider-published and rate-limited.

## 7. Limitations

Eligibility is a snapshot — between read and circuit start a provider can be suspended; escrow
authorization re-checks eligibility at lock time (candidate) and health is never guaranteed.
Fee-line presentation, TTL, and anchor cadence are candidates. The skeleton implements eligibility,
filters, and quote composition only — no anchors, no governance hooks, no city or exact-IP filters
(§4.3), and no lock-time eligibility re-check in [escrow.md](escrow.md).

## 8. Test requirements

Eligibility matrix (each of the six rules failing independently removes eligibility); filter
correctness against registry fixtures; pagination gas bounds under large sets; quote composition
arithmetic against [pricing.md](pricing.md) tables (including 20/25/55 role sub-split);
quote-hash uniqueness across price versions; no-storage property (no per-request state written —
checked by state-diff tests); governance-only parameter changes
([../testing/contract-testing.md](../testing/contract-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — `Marketplace` is implemented at skeleton depth in
`contracts/src/marketplace/Marketplace.sol` (read-only, no events by design). It has no dedicated unit
suite; it is deployed in the shared fixture, where the invariant campaign cross-checks
`marketplace.isEligible` against registry role/state consistency
(`invariant_registryRoleStateConsistency`); no test targets the filter or quote views directly.
It is unaudited and undeployed ([SPEC-CANON.md §0](../../SPEC-CANON.md)). **NOT IMPLEMENTED:** all
events (§4.6), the city and exact-exit-IP filters (§4.3), on-chain eligibility anchors, and any
Governor-driven policy parameter.

## 10. Related documents

- [overview.md](overview.md) · [provider-registry.md](provider-registry.md) ·
  [provider-staking.md](provider-staking.md) · [pricing.md](pricing.md) ·
  [escrow.md](escrow.md) · [settlement.md](settlement.md)
- [../routing/exit-selection.md](../routing/exit-selection.md) ·
  [../routing/route-selection.md](../routing/route-selection.md) ·
  [../routing/route-diversity.md](../routing/route-diversity.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../diagrams/payment-flow.md](../diagrams/payment-flow.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §6, §7 · [../SPEC.md](../SPEC.md) §25, §28

## 11. References

- Avalanche L1s (single-chain settlement context) — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Tor specifications (relay-selection policy context) — https://spec.torproject.org/
- Loopix (route diversity and weighting context) — https://arxiv.org/abs/1703.00536
- VPN0 (provider-eligibility proof context) — https://arxiv.org/abs/1910.00159
- ZK reference (membership-proof interface context) — https://zkproof.org/
