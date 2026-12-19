# Node API — Control-Plane Protocol Surface

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4–§6

## 1. Purpose

Map the control-plane wire surface between VPN clients, provider nodes, and the directory service:
discovery snapshot fetch and verification, the versioned circuit-setup handshake messages with
their KEM payloads, the health-check exchange, and the capacity-advertisement format. Field
sizes and offsets are deliberately **not** defined here — they belong to the wire-level client
protocol specification (planned `../clients/client-protocol.md`).

## 2. Scope

Control-plane messages only. Architecture and trust analysis:
[../architecture/control-plane.md](../architecture/control-plane.md); data-plane packets:
[../architecture/data-plane.md](../architecture/data-plane.md); operator management:
[provider-api.md](provider-api.md); version-negotiation policy:
[../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md).

## 3. Background & research

The control plane is post-quantum independent of Quill: node and directory identities are
ML-DSA-65 (FIPS 204), hop keys come from hybrid X25519 + ML-KEM-768 (FIPS 203) combined via
HKDF-SHA-256 over the full transcript. Discovery is a signed directory anchored on-chain
([../nodes/discovery.md](../nodes/discovery.md)) so the no-per-packet-RPC invariant holds
(ADR-0019). Nothing below is running — this is the surface the future `node/` workspace and the
one shared client protocol must implement identically on all platforms (SPEC-CANON §9).

## 4. Design

### 4.1 Message inventory

| Message | Direction | Auth | Purpose |
|---|---|---|---|
| `SNAPSHOT_FETCH` / `SNAPSHOT` | client ↔ directory | snapshot signed with the directory ML-DSA-65 key | discovery view distribution |
| `ANNOUNCE` (announcement) | node → directory | signed per announcement (identity key) | endpoints, capacity, prices, liveness |
| `HEARTBEAT` | node → directory | signed | liveness + load aggregates |
| `SETUP_INIT` | client → hop | inside handshake transcript | per-hop key establishment |
| `SETUP_RELAY` | hop → next hop | relayed under the circuit transcript | chain the circuit |
| `SETUP_ACK` | hop → client (via onion) | signed by the node | setup acceptance |
| `TEARDOWN` | client → circuit | session-bound | end the circuit |
| signed error messages | node → client | signed by the node | failure with a registry code ([errors.md](errors.md)) |

### 4.2 Discovery snapshot fetch + verification

1. Fetch the latest snapshot over TLS from **configured** directory endpoints (multi-source fetch
   with comparison is the eclipse-by-omission mitigation).
2. Verify the snapshot signature against the directory's **pinned** ML-DSA-65 public key (key
   material comes from authenticated configuration; long-lived anchors may add SLH-DSA).
3. Cross-check the snapshot hash against the on-chain anchor in `ProviderRegistry` via RPC; a
   mismatch discards the snapshot.
4. Verify per-entry provider signatures and eligibility (tier, role, not suspended) against the
   anchored view; refresh on a staleness bound — snapshots are stale-by-design, never real-time.
5. Snapshot fields: format version, epoch, provider entries (identity address, roles, ML-DSA-65
   key, endpoint descriptor hash, capacity, price versions, geo/AS tags, health aggregate), anchor
   hash, signature.

### 4.3 Circuit setup handshake (versioned, hybrid KEM)

- `SETUP_INIT` carries the **protocol version** (v1), the offered **suite list**, the circuit
  nonce, the hop index, and the KEM payloads for that hop: an X25519 ephemeral public key plus an
  ML-KEM-768 encapsulation. Node identity is authenticated against the registry-bound ML-DSA-65 key.
- Each relay wraps the next hop's `SETUP_INIT` (`SETUP_RELAY`) under the circuit transcript;
  `SETUP_ACK` is signed by the accepting node.
- The negotiated version, suite selection, hop identities, and circuit nonce are **all** bound
  into HKDF-SHA-256 over the full transcript, yielding independent per-hop AEAD keys — flipping
  any version byte changes derived keys, so downgrades fail rather than degrade.
- One circuit runs one negotiated suite set end-to-end; mixed versions across hops are forbidden.
  PQ-required clients silently refuse classical-only fallback
  ([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §4.5).

### 4.4 Health-check exchange

Nodes send signed `HEARTBEAT`s (liveness plus aggregate load vs. declared headroom) to the
directory at a candidate cadence; the directory publishes health aggregates in each snapshot.
Clients probe their entry node at setup; sustained failures feed the node's health score, which
influences route selection only — penalties always require objective evidence plus appeal
([../architecture/control-plane.md](../architecture/control-plane.md) §4.4).

### 4.5 Capacity advertisement format

Signed `ANNOUNCE` fields (self-declared, stake-tier-gated): declared up/down bandwidth,
concurrent-session headroom relative to the resource profile (`LIGHT`/`STANDARD`/`HIGH-CAPACITY`),
capacity epoch/timestamp, price publication version, endpoint descriptor (whose hash must match
the registry commitment), and abuse contact. The directory aggregates and rate-limits updates
(candidate cadence). Route selection **consumes** capacity — nodes with exhausted headroom are
skipped ([../nodes/capacity.md](../nodes/capacity.md) §4.4).

## 5. Dependencies

Pinned PQC libraries (ML-DSA-65, ML-KEM-768, X25519, HKDF-SHA-256 — never hand-rolled); the on-chain
`ProviderRegistry` anchor; the directory service (planned); the shared error registry
([errors.md](errors.md)); signed configuration manifests.

## 6. Security assumptions

ML-DSA-65 unforgeability; hybrid-KEM confidentiality under FIPS 203; transcript binding prevents
route manipulation and cross-circuit contamination; version fields are authenticated so parsers
can fail closed on unknown versions/suites.

## 7. Limitations

The directory is a signed trust point for freshness/completeness in v1 (decentralization:
RESEARCH REQUIRED); snapshots are stale-by-design with operational staleness bounds; wire-format
constants (field order, sizes, encodings) are frozen in the planned client protocol document, not
here; capacity figures are declarations, not measurements
([../nodes/capacity.md](../nodes/capacity.md) §4.2).

## 8. Test requirements

Version-negotiation and downgrade-refusal vectors; KEM interop across libraries and platforms;
invalid-signature, wrong-key, and replayed-setup rejection; snapshot–anchor consistency;
heartbeat/health aggregation; per-hop key independence under transcript tampering
([../architecture/control-plane.md](../architecture/control-plane.md) §8).

## 9. Implementation status

**PROPOSED** — no node software, directory service, or client speaks any of these messages today;
the `node/` workspace and `clients/` platforms are scaffolds ([SPEC-CANON.md](../../SPEC-CANON.md) §0).

## 10. Related documents

- [overview.md](overview.md) · [client-api.md](client-api.md) · [provider-api.md](provider-api.md) · [errors.md](errors.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) · [../architecture/data-plane.md](../architecture/data-plane.md)
- [../nodes/discovery.md](../nodes/discovery.md) · [../nodes/capacity.md](../nodes/capacity.md) · [../nodes/node-identity.md](../nodes/node-identity.md)
- [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) ·
  [../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md)
- `../clients/client-protocol.md` (planned — wire-level constants)
- [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md) ·
  [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA anchors) — https://csrc.nist.gov/pubs/fips/205/final
- Tor specifications (directory and handshake precedent) — https://spec.torproject.org/
- Sphinx (circuit-setup analysis context) — https://arxiv.org/abs/2312.08028
