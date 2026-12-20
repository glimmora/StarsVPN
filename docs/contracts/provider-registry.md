# ProviderRegistry — Provider Identity, Roles, and On-Chain Commitments

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7 ·
**Decision records:** [ADR-0006](../adr/0006-provider-staking.md)

## 1. Purpose

Specify the `ProviderRegistry` contract: the provider's on-chain identity, its role registration
(entry/middle/exit), endpoint commitments that anchor control-plane discovery, capacity
advertisement, price publication, geographic/AS tags, the reputation pointer, and the provider
lifecycle — plus the hard privacy rule that no client-identifying data ever reaches the chain.

## 2. Scope

The registry contract and its data model. Stake amounts and tiers are
[provider-staking.md](provider-staking.md); quotation composition is
[marketplace.md](marketplace.md); node-side operations are
[../nodes/provider-registration.md](../nodes/provider-registration.md).

## 3. Background & research

Master spec §28 requires a provider registry and a role registry; ADR-0006 requires that registry
stake create Sybil cost and that reputation be a routing signal, not an admission gate. The
registry is the settlement-plane source that the marketplace reads for eligibility and policy
filters; discovery itself (endpoint resolution, health) stays in the control plane
([../architecture/control-plane.md](../architecture/control-plane.md)), so the registry stores
**commitments and metadata**, not live operational state.

## 4. Design

### 4.1 Provider identity

- A provider is identified by an **identity address** — an EOA or a smart account (Safe-style /
  Quill-compatible); signatures are verified through the ERC-1271-ready adapter
  ([quill-integration.md](quill-integration.md)) so both wallet classes register identically.
- The record also carries a **payout address** (where settlement rewards go) and, candidate, an
  **operator/metadata URI** (IPFS/HTTPS pointer to operator disclosure). Payout and identity can
  differ; changing either is a signed, rate-limited operation with a candidate security delay.
- Provider identity is **separate from L1 validator identity** — registration confers zero
  validation privileges (`SPEC-CANON.md` §4).

### 4.2 Role registration

- Roles are flags: `ENTRY`, `MIDDLE`, `EXIT` — a provider may hold any non-empty combination.
- Setting a role flag requires the role's stake minimum to be met in
  [ProviderStaking](provider-staking.md) at the time of the change (and continuously after);
  dropping a stake below a role floor forces role-flag clearing.
- Node identity keys (ML-DSA-65 control-plane keys, `SPEC-CANON.md` §5) are published per role
  and bound to the identity address; key rotation is an explicit signed update.

### 4.3 Endpoint commitments

- The registry stores a **commitment** — a hash over the endpoint descriptor (hosts/ports, transport
  version, node public keys) plus a monotonically increasing `endpointVersion` — not raw
  endpoints; the control plane serves the descriptor matching the committed hash
  ([../nodes/discovery.md](../nodes/discovery.md)).
- Consumers verify that the discovery data they received hashes to the on-chain commitment,
  making discovery tamper-evident without publishing operational details as first-class chain
  state. Commitments must be refreshed on rotation; stale ones degrade eligibility.

### 4.4 Capacity advertisement

Candidate fields: advertised bandwidth, concurrent-session slots, a capacity epoch/timestamp, and
a free-form resource-profile tag (light/standard/high-capacity per SPEC §36). Advertisements are
self-declared; freshness is required for marketplace eligibility (candidate window); dishonest
advertisement is handled by evidence-based penalties, not by on-chain policing
([provider-staking.md](provider-staking.md) §4.4).

### 4.5 Pricing publication

Per-role **per-GB** and **per-minute** prices (wei units), published through the registry record
per [pricing.md](pricing.md), including a price version and an effective block. Quotation
composition happens in the marketplace over these published values.

### 4.6 Geographic / AS tags

Country (ISO 3166-1 alpha-2), optional city tag, and autonomous-system number — used by route
policy filters ([marketplace.md](marketplace.md) §4.3). Tags are self-attested at v1 (honest
limitation, §7); a candidate verification program (attestation by operators or future oracles)
is a governance decision, never silently assumed.

### 4.7 Reputation pointer

A pointer field (URI/contract address + content hash) to an off-chain reputation record or a
future reputation contract. Reputation influences client-side selection weighting only — it is
never an admission gate (ADR-0006).

### 4.8 Lifecycle

```mermaid
stateDiagram-v2
  [*] --> Active: register (identity, roles, stake linked)
  Active --> Suspended: governance suspension (documented cause)
  Suspended --> Active: governance reinstatement
  Active --> Deregistered: deregister (stake unbonded first)
  Suspended --> Deregistered: deregister after resolution
```

Registration is permissionless once the role stake minimum is locked; suspension is a
governance/multisig action for objective cause with a documented procedure; deregistration
requires completing stake unbonding first ([provider-staking.md](provider-staking.md) §4.3) so a
departing provider cannot escape an open dispute window. Withdrawing does not change registry
state; a provider may re-lock under the same identity (the next `lock()` starts a fresh stake
generation), and deregistration ordering is evaluated against the current stake generation.

### 4.9 Events catalog (candidate signatures)

`ProviderRegistered(provider, roles)`, `RolesUpdated(provider, roles)`,
`EndpointCommitmentUpdated(provider, role, commitmentHash, version)`,
`CapacityUpdated(provider, bandwidth, slots, epoch)`,
`PricesPublished(provider, role, perGbPrice, perMinutePrice, version)`,
`GeoTagsUpdated(provider, country, city, asNumber)`,
`PayoutAddressChanged(provider, newPayout)`,
`ProviderSuspended(provider, causeRef)`, `ProviderReinstated(provider)`,
`ProviderDeregistered(provider)`.

## 5. Dependencies

[ProviderStaking](provider-staking.md) (role minimums), [Marketplace](marketplace.md) (reads
eligibility data), ERC-1271 adapter ([quill-integration.md](quill-integration.md)), governance
timelock ([governance.md](governance.md)) for suspension policy.

## 6. Security assumptions

Registry writes are authenticated to the provider identity (or, for suspension, to governed
roles); updates are rate-limited per candidate policy; reads are unbounded-safe (pagination, no
unbounded loops); the registry holds no client data at all.

## 7. Limitations

Geo/AS tags and capacity are self-attested at v1; there is no reputation system yet; freshness
windows and update rate limits are candidates pending simulation; nothing here is implemented.

## 8. Test requirements

Registration with EOA and ERC-1271 signers; role-flag/stake-floor coupling both directions;
commitment rotation and stale-commitment eligibility loss; pagination over the provider set under
large registries; suspension authorization (multisig-only, timelock-visible); deregistration
ordering with unbonding; negative tests: any attempt to write client-derived data reverts by
design review (no such field exists).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — `ProviderRegistry` is implemented at skeleton depth in `contracts/`
with 12 green unit tests plus invariant and fuzz coverage; it is unaudited and undeployed
([SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [provider-staking.md](provider-staking.md) ·
  [marketplace.md](marketplace.md) · [pricing.md](pricing.md) · [disputes.md](disputes.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../nodes/provider-registration.md](../nodes/provider-registration.md) ·
  [../nodes/discovery.md](../nodes/discovery.md)
- [ADR-0006](../adr/0006-provider-staking.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)
- [../SPEC.md](../SPEC.md) §22, §28 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §4, §6, §7

## 11. References

- Tor specifications (relay directory & Sybil context) — https://spec.torproject.org/
- Loopix (Sybil pressure in anonymity networks) — https://arxiv.org/abs/1703.00536
- VPN0 (verifiable service context) — https://arxiv.org/abs/1910.00159
- FIPS 204 (ML-DSA node identity keys) — https://csrc.nist.gov/pubs/fips/204/final
- Avalanche L1s (single-chain settlement context) — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
