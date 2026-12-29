# Discovery — Signed Directory v1

**Status:** PROPOSED (decentralization RESEARCH REQUIRED) · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4

## 1. Purpose

Describe discovery design v1: the signed directory service that lists provider-announced
candidates honestly, how it is anchored by on-chain `ProviderRegistry` data, how clients fetch
and verify directory snapshots, its eclipse-resistance properties, and the decentralization
roadmap.

## 2. Scope

Discovery only. Registration ([provider-registration.md](provider-registration.md)) produces the
announcements; capacity claims consumed by route selection are [capacity.md](capacity.md). The
control-plane contract for this design is
[../architecture/control-plane.md](../architecture/control-plane.md) §4.2.

## 3. Background & research

A fully peer-to-peer, chain-queried discovery on every connection would put chain latency in
the path and violate the no-per-packet-RPC invariant ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)).
Tor's directory authorities are the deployed precedent for a signed, aggregated view of relays —
with the honest lesson that a small signer set is a trust point. StarsVPN v1 therefore makes the
directory a **service whose outputs are anchored on-chain**, not a source of truth: the registry
remains authoritative for stake and eligibility, and every provider entry is individually signed
by the provider.

## 4. Design

### 4.1 Architecture

```mermaid
flowchart LR
    P["Providers - ML-DSA-65 signed announcements"] --> D["Directory service"]
    D -->|"signed snapshot + hash anchored in ProviderRegistry"| C["Clients"]
    C -->|"eligibility cross-check via RPC"| R["On-chain registry"]
```

1. **Announce:** providers sign announcements (identity key): endpoints, roles, capacity,
   prices, liveness, abuse contact.
2. **Aggregate:** the directory aggregates signed announcements into a **snapshot**, listing
   operator-set data as announced — no editorializing, no fabricated capacity, self-declared
   metadata presented as self-declared.
3. **Anchor:** the snapshot hash is **anchored in the on-chain registry**, which stays
   authoritative for stake, tier, roles, and suspension.

### 4.2 How clients fetch and verify

1. Fetch the snapshot (from configured directory endpoints, TLS).
2. Verify the **snapshot signature** against the directory's pinned ML-DSA-65 key (key
   material distributed via authenticated configuration; long-lived anchors may additionally
   use SLH-DSA — FIPS 205).
3. **Cross-check the anchor:** compare the snapshot hash against the registry via RPC — a
   snapshot that does not match on-chain state is discarded.
4. Verify **per-entry provider signatures** and check **eligibility** (tier, role, not
   suspended) against the anchored/registry view.
5. Refresh on a staleness bound (operational parameter); snapshots are stale-by-design, never
   real-time.

### 4.3 Honesty of listings

The directory's integrity statement is narrow and honest: it guarantees that listed entries
are provider-signed and consistent with the anchored view. It does **not** vouch for capacity
truth ([capacity.md](capacity.md)) or jurisdiction claims (self-declared in v1). Route quality
ranking is computed client-side from the snapshot, never dictated by the directory.

### 4.4 Eclipse-resistance notes

- **Forged directories fail:** a snapshot without a valid signature or matching anchor hash is
  rejected — an attacker cannot substitute a fabricated provider set.
- **Fake providers fail eligibility:** entries must be provider-signed and eligible in the
  registry, so a directory cannot invent usable nodes out of nothing.
- **Eclipse by omission remains:** a hostile or compromised directory can withhold providers.
  Mitigations: multi-endpoint fetch with comparison, anchor-hash equality checks across
  sources, and diversity-aware routing that treats route-quality degradation as a signal. In a
  small early network, achievable diversity is limited — an honest limitation
  ([network-topology.md](../architecture/network-topology.md) §7).
- Clients select entry/middle randomly among eligible providers and exits per policy, so even
  a partially eclipsed view cannot force one specific provider onto every circuit.

### 4.5 Decentralization roadmap

v1's signed service is an interim design (accepted in
[../architecture/architecture-decisions.md](../architecture/architecture-decisions.md)).
Roadmap candidates, each requiring its own review before adoption: gossip distribution of
snapshots between clients; rotating multi-signer directories; direct registry-query discovery
for high-trust modes. Current status of all three: **RESEARCH REQUIRED**.

## 5. Dependencies

`ProviderRegistry` (anchor, eligibility); ML-DSA-65 identity keys; authenticated configuration
distribution ([../architecture/control-plane.md](../architecture/control-plane.md) §4.6);
client-side route selection.

## 6. Security assumptions

Snapshot signatures are unforgeable; registry state is the honest root of eligibility; clients
refuse unsigned or unanchored snapshots rather than warn about them.

## 7. Limitations

The directory signer is a v1 trust point for **freshness and completeness** (not authenticity of
individual providers — those are individually signed). Snapshot staleness bounds mean
recent suspensions propagate at most one authorization TTL late
([ADR-0019](../adr/0019-blockchain-vpn-separation.md)). Directory decentralization is unsolved
(RESEARCH REQUIRED) and must not be claimed otherwise.

## 8. Test requirements

Snapshot signature and anchor-mismatch rejection; fabricated-entry rejection; omission/eclipse
simulations with degraded route quality reporting; stale-snapshot handling; multi-source fetch
consistency; heartbeat-to-snapshot freshness bounds
([../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — no directory service
exists. Decentralization beyond the signed-directory v1: **RESEARCH REQUIRED**.

## 10. Related documents

- [overview.md](overview.md) · [provider-registration.md](provider-registration.md) ·
  [capacity.md](capacity.md) · [pricing.md](pricing.md) · [node-identity.md](node-identity.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/network-topology.md](../architecture/network-topology.md)
- [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Tor specifications (directory authority precedent) — https://spec.torproject.org/
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- Avalanche L1s (registry anchoring context) — https://build.avax.network/docs/avalanche-l1s
- Loopix (provider population context) — https://arxiv.org/abs/1703.00536
