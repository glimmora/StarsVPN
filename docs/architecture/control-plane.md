# Control Plane — Identity, Discovery, Circuit Setup, Health, Configuration

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4–§6

## 1. Purpose

Specify the control plane: how nodes are identified, how clients discover and authenticate providers,
how circuits are set up, how health and capacity are advertised, and how configuration is distributed
securely.

## 2. Scope

Control-plane design: node identity, discovery (v1 signed-directory design), the versioned circuit
setup handshake, health checks, capacity advertisement, configuration distribution, and
authentication flows. Packet forwarding itself is [data-plane.md](data-plane.md); payment
authorization at setup is [settlement-plane.md](settlement-plane.md).

## 3. Background & research

The control plane must be honest about v1 trade-offs: a fully peer-to-peer, blockchain-queried
discovery on every connection would violate the no-per-packet-RPC invariant and add latency, so v1
uses a **signed directory anchored by the on-chain registry**. Node identity is ML-DSA-65 (FIPS 204)
everywhere in the VPN control plane, giving post-quantum authentication independent of Quill (which
covers smart-account authorization on-chain only). The circuit handshake is a versioned hybrid-KEM
construction per SPEC-CANON §5.

## 4. Design

### 4.1 Node identity

- Every provider node (and directory signer) holds a long-lived **ML-DSA-65 identity key**, generated
  in secure entropy, stored hardware-backed where supported, never on public RPC or in application
  databases.
- At registration, the provider records the node's ML-DSA-65 public key, role(s), endpoint metadata,
  geographic/AS metadata, and prices in the on-chain **provider registry** (settlement plane), which
  is the authoritative anchor for eligibility and stake.
- Node identity is **separate from L1 validator identity**; combined operators must isolate keys and
  processes ([network-topology.md](network-topology.md) §4.3).

### 4.2 Discovery (v1 design)

1. Providers publish signed announcements (identity key signature) of endpoints, capacity, prices,
   and liveness to the **directory service**.
2. The directory aggregates announcements into a **signed directory snapshot**, and the snapshot hash
   is **anchored in the on-chain registry** (the registry remains authoritative for stake/eligibility).
3. Clients fetch snapshots, verify the directory signature, and cross-check the anchor against L1
   state via RPC. Eligibility (stake tier, role, not suspended) is checked against the anchored view.

This v1 design is honest: the directory signer is a trust point for freshness and completeness (not
for authenticity of individual providers — their entries are individually signed). Progressive
decentralization of the directory is a roadmap item, tracked as an open question with candidate
designs (gossip distribution, multi-signer rotation).

### 4.3 Circuit setup handshake (versioned, hybrid KEM)

- The handshake carries an explicit **version** (v1) and a negotiated **suite**; clients configured to
  require PQ **silently refuse** classical-only fallback (no silent downgrade).
- Per hop, the client performs an authenticated hybrid key establishment: **X25519 + ML-KEM-768**,
  combined via **HKDF-SHA-256 over the full handshake transcript**, binding circuit nonce, hop
  identities, and the protocol version.
- Handshake messages to each node are signed with the node's ML-DSA-65 key where node authentication
  is required (setup acceptance, error messages).
- Successful setup yields independent **per-hop keys** used by the data plane; the full transcript
  binding prevents route manipulation and cross-circuit contamination.

```mermaid
sequenceDiagram
    participant Cl as Client
    participant Dir as Directory service
    participant En as Entry node
    participant Mi as Middle node
    participant Ex as Exit node
    Cl->>Dir: Fetch latest signed directory snapshot
    Dir-->>Cl: Providers, ML-DSA-65 keys, capacity, prices
    Note over Cl: Verify snapshot signature and on-chain anchor
    Cl->>En: Setup v1, hybrid X25519 + ML-KEM-768 for hop 1
    En->>Mi: Relay setup, hybrid KEM for hop 2
    Mi->>Ex: Relay setup, hybrid KEM for hop 3
    Ex-->>Mi: Signed hop ack
    Mi-->>En: Signed hop ack
    En-->>Cl: Circuit established, per-hop keys derived
    Cl->>En: Onion packets, 3 AEAD layers
    En->>Mi: 2 AEAD layers remain
    Mi->>Ex: 1 AEAD layer remains
    Ex-->>Cl: Return traffic, layered in reverse
```

### 4.4 Health checks

- Providers send signed liveness heartbeats (with local load) to the directory; the directory
  publishes health aggregates in each snapshot.
- Clients probe their entry node at setup; sustained failures feed the node's health score.
- Health scoring influences route selection only; **penalties require objective evidence plus an
  appeal process — never raw uptime alone or allegations** (see [settlement-plane.md](settlement-plane.md)
  §4.1, dispute stage).

### 4.5 Capacity advertisement

Providers advertise capacity (bandwidth, concurrent-session headroom) in signed announcements;
the directory aggregates and rate-limits updates. Route selection consumes capacity to avoid
overloading nodes, alongside diversity policies (geo/AS/ownership) and exit-selection policy
(random / fixed / country / city / exact IP / rotating / session-pinned / custom).

### 4.6 Configuration distribution

- Node and client configuration manifests are **signed** (ML-DSA-65 by the config signer; long-lived
  anchors may additionally use SLH-DSA where hash-based defense-in-depth is justified).
- Software release manifests are signed; binaries are distributed with signatures and checksums;
  clients refuse unsigned or malformed updates.
- Configuration includes: protocol versions, suite identifiers, candidate runtime constants (rekey
  interval, replay window), and chain parameters (chain ID, RPC list). All values are authenticated,
  versioned, and labeled candidate until ratified.

### 4.7 Authentication flows (summary)

| Flow | Mechanism |
|---|---|
| Client → node (setup) | Versioned handshake + hybrid KEM; node authenticated via registry-anchored ML-DSA-65 key |
| Node → node (relay setup) | Same per-hop construction, relayed under the client's circuit transcript |
| Provider → directory | ML-DSA-65 signed announcements |
| Directory → client | Signed snapshot + on-chain anchor |
| Node/client → contracts | Wallet tier dependent: ECDSA EOA today; ERC-1271 adapter for smart accounts (PQ tier gated on Quill) |

## 5. Dependencies

- On-chain provider registry and staking state (eligibility anchor).
- Maintained PQC libraries for ML-DSA-65 and ML-KEM-768 (never hand-rolled).
- Data plane consumes derived hop keys; settlement consumes circuit-start authorization.

## 6. Security assumptions

- ML-DSA-65 unforgeability (FIPS 204) and hybrid X25519 + ML-KEM-768 confidentiality (FIPS 203).
- Registry state is honest for stake/eligibility; snapshot signature prevents tampering in transit.
- Downgrade is prevented by policy-refusal, not by user attention.

## 7. Limitations

- The v1 directory is a signed, service-based trust point for freshness/completeness; decentralization
  is future work (open question, candidates: gossip, rotating multi-signer directories).
- Directory snapshots give stale-by-design views; staleness bounds are operational parameters.
- PQ smart-account payment authorization is blocked on Quill upstream release (UPSTREAM DEPENDENCY);
  the VPN control plane itself is PQ-capable without Quill.

## 8. Test requirements

Handshake version negotiation and downgrade-refusal tests; KEM interoperability across libraries and
client platforms; invalid-signature, wrong-key, and replayed-setup rejection; directory anchor
consistency tests (snapshot vs registry); heartbeat/health aggregation; config manifest signature
verification ([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md),
[../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** — control plane designed; no directory service or node software is running. Directory
decentralization: RESEARCH REQUIRED (v1 signed directory is the accepted interim design per
[architecture-decisions.md](architecture-decisions.md)). PQ smart-account payment flows: UPSTREAM
DEPENDENCY (Quill).

## 10. Related documents

- [system-overview.md](system-overview.md) · [data-plane.md](data-plane.md) · [cryptographic-architecture.md](cryptographic-architecture.md)
- [../nodes/node-identity.md](../nodes/node-identity.md), [../nodes/discovery.md](../nodes/discovery.md),
  [../nodes/capacity.md](../nodes/capacity.md)
- [../clients/client-protocol.md](../clients/client-protocol.md) — wire-level negotiation constants
- [../routing/route-selection.md](../routing/route-selection.md), [../routing/exit-selection.md](../routing/exit-selection.md)
- [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md),
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 11. References

- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- Tor specifications (directory and handshake design comparisons) — https://spec.torproject.org/
- Sphinx — https://arxiv.org/abs/2312.08028 · Loopix — https://arxiv.org/abs/1703.00536
- Quill (wallet-tier dependency context) — https://www.avalanche.com/quill
