# Node Software Overview

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4–§7 · **Master spec:** [SPEC.md](../SPEC.md) §10–§12, §35–§36

## 1. Purpose

Give an at-a-glance view of StarsVPN's VPN node software: one binary configured by role
(entry / middle / exit / combined), the crate layout of the `node/` Rust workspace, the
isolation-first principles every operator must follow, and an index of this documentation
directory. This is the entry point for node operators; each topic has a dedicated file below.

## 2. Scope

VPN provider nodes only. L1 validators run AvalancheGo and are documented in
[../validators/overview.md](../validators/overview.md); an operator may hold both roles, but
provider and validator identities are separate populations with mandatory isolation
([network-topology.md](../architecture/network-topology.md) §4.3).

## 3. Background & research

Per [ADR-0019](../adr/0019-blockchain-vpn-separation.md) the system separates three planes:
**DATA** (onion-encrypted traffic, never on-chain, forwarding never requires a per-packet
blockchain RPC), **CONTROL** (discovery, identity, circuit setup, health), and **SETTLEMENT**
(escrow, receipts, batch settlement). Transport design follows
[ADR-0010](../adr/0010-vpn-transport.md) and [ADR-0011](../adr/0011-onion-routing.md): per-hop
keys are established once per circuit with hybrid X25519 + ML-KEM-768, then packets carry cheap
symmetric onion layers (ChaCha20-Poly1305) with per-hop replay windows and periodic rekeying.
Tor's long-operated relay model and WireGuard's symmetric-phase minimalism are the design
precedents; both are cited in the ADRs.

## 4. Design

### 4.1 One binary, configured by role

The node software is a single Rust binary (`stars-node`) built from the `node/` workspace. The
workspace is a **scaffold**: four crates with assigned design responsibilities and no functional
code yet.

| Crate | Design responsibility |
|---|---|
| `stars-crypto` | Post-quantum suite wrappers: ML-DSA-65, ML-KEM-768, AEAD, HKDF — maintained, reviewed libraries only |
| `stars-wire` | Packet encoding: onion layers, per-hop headers, replay tags, MTU handling |
| `stars-proto` | Control-plane messages: versioned handshake, announcements, vouchers, receipts |
| `stars-node` | The binary itself: role runtime, configuration, logging, metrics, lifecycle |

Role selection is configuration, not compilation. `combined` deployments run multiple roles on
one host, but **each role runs as its own process** with its own config file, identity key, and
listener (master spec §35: combined operation with strict process and key isolation). The
`VALIDATOR` resource profile exists for capacity planning of a combined operator's AvalancheGo
host; `stars-node` never performs consensus.

### 4.2 Role matrix (knowledge boundaries)

| Role | Sees | Cannot see | Detail |
|---|---|---|---|
| Entry | Client network endpoint; timing/volume toward middle | Destination, content, full route | [entry.md](entry.md) |
| Middle | Adjacent hops only | Client endpoint, destination, content | [middle.md](middle.md) |
| Exit | Destination; traffic the client does not protect end-to-end | Client endpoint, full route, other circuits | [exit.md](exit.md) |

These boundaries are **design goals, not unconditional guarantees**; collusion and a global
passive adversary degrade them
([security-boundaries.md](../architecture/security-boundaries.md)). Multi-hop VPN does not
guarantee anonymity against a global passive adversary — a mandatory honest claim.

### 4.3 Isolation-first principles

1. **Knowledge minimization:** each role stores and learns only what forwarding requires.
2. **Provider/validator separation:** processes, keys, permissions, network interfaces,
   administrative controls, and economic records stay separate; no automatic cross-privileges.
3. **Keys are isolated:** identity keys never live on public RPC, in application databases, or
   in validator infrastructure ([node-identity.md](node-identity.md)).
4. **Forwarding is off-chain:** the data plane performs zero blockchain RPC per packet
   ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)).
5. **Logs are privacy-preserving by default:** no browsing data, no DNS activity, no client
   endpoints in routine logs; no private keys or credentials ever
   ([operations.md](operations.md), master spec §42).

### 4.4 Document index

| Document | Contents |
|---|---|
| [overview.md](overview.md) | This file: node software at a glance |
| [entry.md](entry.md) | Entry role: client acceptance, PQ handshake, session state, rate limits |
| [middle.md](middle.md) | Middle role: onion relaying, adjacent-hop knowledge, replay windows |
| [exit.md](exit.md) | Exit role: internet egress, DNS policy, abuse handling, stake rationale |
| [provider-registration.md](provider-registration.md) | Becoming a provider: registry, announcement, verification, deregistration |
| [provider-staking.md](provider-staking.md) | Stake tiers, role minimums, unbonding, penalties, on-chain monitoring |
| [discovery.md](discovery.md) | Discovery v1: signed directory, registry anchor, verification, eclipse notes |
| [capacity.md](capacity.md) | Capacity declaration, measurement, honesty policy, congestion signaling |
| [pricing.md](pricing.md) | On-chain price publication, update limits, quotes |
| [node-identity.md](node-identity.md) | ML-DSA-65 identity: generation, storage, rotation, revocation |
| [operations.md](operations.md) | Installation, profiles, firewall, upgrades, logs, backup |
| [monitoring.md](monitoring.md) | Health metrics, alerting, stake/escrow watching, telemetry defaults |
| [recovery.md](recovery.md) | Crash recovery, circuit failure, safe shutdown, incident runbook |

## 5. Dependencies

Hybrid KEM handshake and per-hop AEAD from `stars-crypto`
([cryptographic-architecture.md](../architecture/cryptographic-architecture.md)); the on-chain
provider registry for identity/stake anchoring ([settlement-plane.md](../architecture/settlement-plane.md));
the directory service for discovery ([discovery.md](discovery.md)).

## 6. Security assumptions

ML-DSA-65 unforgeability and hybrid KEM confidentiality hold (FIPS 204/203); nodes are untrusted
for confidentiality and are trusted only to forward — misbehavior is met with health scoring
and evidence-based penalties, never allegations
([provider-staking.md](provider-staking.md)).

## 7. Limitations

Everything in this directory is design for software that does not exist yet: no throughput or
resource figures are claimed anywhere until benchmarked (master spec §36). Role boundaries
degrade under collusion; the v1 directory is a signed service, not a peer-to-peer protocol.

## 8. Test requirements

Role-isolation tests (each role refuses data it must not see); zero-RPC forwarding assertions;
cross-platform interop per [../testing/vpn-testing.md](../testing/vpn-testing.md) and
[../testing/pqc-interoperability.md](../testing/pqc-interoperability.md); combined-operator
separation tests per [network-topology.md](../architecture/network-topology.md) §8.

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — the `node/` workspace is
a scaffold of four empty crates; no node binary, protocol run, benchmark, or deployment exists.

## 10. Related documents

- [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/network-topology.md](../architecture/network-topology.md)
- [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md) ·
  [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)
- [../validators/overview.md](../validators/overview.md) — the other operator role

## 11. References

- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
