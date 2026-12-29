# StarsVPN System Overview — Canonical Architecture Reference

**Status:** PROPOSED (design corpus) · **Stage:** Foundation · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md)

## 1. Purpose

This is the flagship entry point into the StarsVPN architecture. It defines the system at whole-network
level: the three network planes, the component inventory, the key invariants, the trust and threat
boundaries, and the canonical constants. Every deeper architectural question is delegated to the
documents linked in §4.7. If a detail here conflicts with [SPEC-CANON.md](../../SPEC-CANON.md), the
canon file wins until superseded by an accepted ADR ([architecture-decisions.md](architecture-decisions.md)).

## 2. Scope

Whole-system architecture: clients, data plane, control plane, settlement plane, StarsVPN L1, and the
external Avalanche infrastructure the L1 depends on. Not in scope: wire formats and packet layout
(see [../routing/packet-format.md](../routing/packet-format.md)), contract ABIs (see [../api/contracts.md](../api/contracts.md)),
and operational procedures (see [../operations/installation.md](../operations/installation.md)).

## 3. Background & research

StarsVPN is one sovereign Avalanche L1 (ACP-77 architecture) plus a post-quantum, multi-hop,
onion-encrypted decentralized VPN. Design foundations:

- **Avalanche L1 + Subnet-EVM as the only execution VM** (no custom VM, no second StarsVPN chain).
- **Post-quantum cryptography (PQC)** per NIST FIPS 203/204/205; Avalanche Quill for smart-account
  authorization is an **UPSTREAM DEPENDENCY**, while VPN transport uses an independent PQC suite.
- **Privacy research:** VPN0, Sphinx, Loopix, Outfox, Tor, WireGuard. Per ADR-0012, per-packet
  Diffie–Hellman designs are economically incompatible with KEMs, so StarsVPN establishes per-hop
  keys at circuit setup and applies symmetric onion layers per packet (ADR-0011; §4.4).

Honest stage: nothing is deployed, audited, or benchmarked. Every economic or cryptographic number not
fixed by the master spec is a **candidate parameter** and is labeled as such. Multi-hop VPN does **not**
guarantee anonymity against a global passive adversary.

## 4. Design

### 4.1 Layered system diagram

```mermaid
flowchart TB
    subgraph CL["Clients - one shared client protocol"]
        C1["Android - Kotlin"]
        C2["Windows - Rust"]
        C3["Linux - Rust"]
        C4["iOS - Swift"]
    end
    subgraph DP["Data plane - onion traffic, never on-chain"]
        EN["Entry nodes"]
        MN["Middle nodes"]
        EX["Exit nodes"]
        INET["Public internet"]
    end
    subgraph CP["Control plane"]
        DIR["Signed provider directory"]
        HLT["Health, capacity, config feeds"]
    end
    subgraph SP["Settlement plane"]
        VCH["Vouchers and receipts"]
        ACC["Off-chain accounting"]
    end
    subgraph L1["StarsVPN L1 - AvalancheGo with Subnet-EVM"]
        REG["Registry, staking, marketplace"]
        ESC["Escrow, settlement, rewards"]
        VMR["ValidatorManager"]
    end
    PCH["P-Chain - external Avalanche infrastructure"]

    C1 --> EN
    C2 --> EN
    C3 --> EN
    C4 --> EN
    EN --> MN
    MN --> EX
    EX --> INET
    C1 -.->|signed snapshots| DIR
    DIR -.->|anchor| REG
    EN -.->|liveness and capacity| HLT
    C1 -.->|quote and authorize| ESC
    VCH --> ACC
    ACC -->|batches| ESC
    VMR -.->|two-phase via Warp| PCH
    PCH -.->|validator set updates| VMR
```

Solid arrows show primary flows (data traffic and settlement batches); dashed arrows show
control/coordination interactions. The P-Chain is
external Avalanche infrastructure, not a StarsVPN chain ([avalanche-l1.md](avalanche-l1.md)).

### 4.2 The three planes

| Plane | Carries | Hard rules |
|---|---|---|
| **Data** | Onion-encrypted VPN packets | Never on-chain; forwarding never requires a per-packet blockchain RPC; no browsing metadata on-chain |
| **Control** | Node identity (ML-DSA-65), discovery, circuit setup, health checks, configuration | Directory snapshots are signed and anchored by the on-chain registry ([control-plane.md](control-plane.md)) |
| **Settlement** | Quotes, STV escrow, vouchers, receipts, batch settlement, refunds, disputes | Never one on-chain transaction per packet; settlement is batched and idempotent ([settlement-plane.md](settlement-plane.md)) |

### 4.3 Component inventory

| Component | Layer | Responsibility | Status |
|---|---|---|---|
| StarsVPN L1 (AvalancheGo + Subnet-EVM) | Chain | Sovereign consensus + execution for all application contracts | PROPOSED |
| STV native coin | Chain | Native gas and payment/staking asset; 21,000,000 hard cap; no minting precompile | PROPOSED |
| ValidatorManager (ACP-99) + native staking manager candidate | Chain ↔ P-Chain | L1 validator set lifecycle, two-phase registration/removal via Warp | PROPOSED (upstream interfaces govern) |
| Provider registry + role registry + staking | Settlement | Provider identity, roles, stake tiers, eligibility | PROPOSED |
| Marketplace | Settlement | Route/price quotes, exit-selection policies | PROPOSED |
| Escrow, vouchers, settlement, rewards, disputes | Settlement | Escrow lock, incremental vouchers, batch settlement, fee split, refunds | PROPOSED |
| Treasury, governance, timelock | Chain | Parameter control, emergency pause, progressive decentralization | PROPOSED |
| ERC-1271 adapter | Chain | Quill-ready smart-account signature validation | PROPOSED (activation UPSTREAM DEPENDENCY) |
| ZK verifier interface | Chain | Selective proofs: membership, range, accounting commitments | PROPOSED (proof-system choice RESEARCH REQUIRED in part) |
| Node software (entry/middle/exit, Rust) | Data + control | Onion forwarding, control endpoints, receipts | PROPOSED |
| Signed directory service | Control | Discovery snapshots anchored by the on-chain registry (v1 design) | PROPOSED |
| 4 platform clients | Client | Android (Kotlin), Windows (Rust + WinTun), Linux (Rust + systemd/nftables), iOS (Swift) | PROPOSED |
| Wallet tiers | Client + settlement | CLASSICAL / HYBRID / POST-QUANTUM SMART ACCOUNT, always displayed | PQ tier UPSTREAM DEPENDENCY (Quill) |

### 4.4 Key properties

1. **One chain, one VM, one coin.** All StarsVPN application contracts live on the single L1;
   Subnet-EVM is the only VM; STV is the native gas asset (18 decimals), maximum supply 21,000,000
   (hard invariant), all minted at genesis into pools — emissions are scheduled releases, no minting.
2. **Post-quantum v1 suite** ([cryptographic-architecture.md](cryptographic-architecture.md)):
   per-hop hybrid **X25519 + ML-KEM-768** key establishment, **ML-DSA-65** node identity and
   control-plane signatures, optional **SLH-DSA** long-lived anchors, **ChaCha20-Poly1305** AEAD
   (AES-256-GCM only where hardware AES is justified), **HKDF-SHA-256**, per-hop replay windows.
   PQ-requiring clients silently refuse classical-only fallback (no silent downgrade).
3. **Knowledge separation by role.** Entry sees the client endpoint only; middle sees adjacent hops
   only; exit sees the destination only ([security-boundaries.md](security-boundaries.md)). These are
   design goals, not unconditional guarantees.
4. **Routing.** Default 3-hop circuits (2-hop permitted by policy); exit selection policies random /
   fixed / country / city / exact IP / rotating / session-pinned / custom; privacy profiles
   `LOW_LATENCY`, `BALANCED_PRIVACY`, `HIGH_ANONYMITY` (Loopix-inspired cover traffic optional and off
   by default).
5. **Wallet security tiers**, always shown: `CLASSICAL` (quantum-vulnerable, labeled as such),
   `HYBRID`, `POST-QUANTUM SMART ACCOUNT`.

### 4.5 Trust and threat boundaries summary

- **Client device** is the root of trust; a compromised client defeats all protections.
- **Node roles** minimize knowledge per hop; relay collusion or a global passive observer can still
  correlate traffic (residual risk, see [security-boundaries.md](security-boundaries.md)).
- **Control plane:** v1's signed directory is a trust point, mitigated by on-chain anchoring and
  signature verification.
- **Settlement:** enforced by contracts with documented authorization; disputes require objective
  evidence plus an appeal process — never allegations or raw uptime alone.
- **Validator set:** a small sovereign set carries censorship/collusion/finality risks; StarsVPN does
  not inherit Primary Network security.
- **RPC providers** can observe client IP and wallet activity — a privacy boundary that is honestly
  acknowledged, not hidden.

### 4.6 Canonical constants (all candidate values marked)

| Constant | Value | Status |
|---|---|---|
| Chain ID | `42661` | **candidate** — must be finalized in genesis before any public deployment |
| STV maximum supply | 21,000,000 (18 decimals), all at genesis | fixed by master spec (hard invariant) |
| Genesis allocation | provider rewards 40% (8,400,000); ecosystem & community 15% (3,150,000); treasury 15% (3,150,000); team & contributors 12% (2,520,000); early community 10% (2,100,000); liquidity 5% (1,050,000); security & research 3% (630,000) | **candidate** (sums to 100%/21,000,000) |
| Service-fee revenue split | providers 85% (role sub-split entry 20% / middle 25% / exit 55% of the provider share); treasury 7%; validator rewards 3%; security reserve 3%; ecosystem 2% | **candidate** |
| Provider stake tiers | Starter 100 STV; Verified 500 STV; Professional 2,500 STV; Enterprise 10,000 STV; role-based minimums differ (exit highest) | **candidate** |
| Validator rewards | 3% of service fees plus a governance-defined emission tranche | tranche **open** — must be resolved by simulation before mainnet |
| Circuit default | 3-hop; 2-hop permitted by policy | v1 design |
| Gas/fees | Subnet-EVM STV-denominated fee parameters in genesis | **candidate** ([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)) |

### 4.7 Architecture document map

| Document | Answers |
|---|---|
| [avalanche-l1.md](avalanche-l1.md) | What the L1 is, P-Chain relationship, what never goes on-chain |
| [evm.md](evm.md) | Subnet-EVM execution model, contract inventory, tooling compatibility |
| [data-plane.md](data-plane.md) | Onion packet path, circuit lifecycle, replay/rekey, failure semantics |
| [control-plane.md](control-plane.md) | Node identity, discovery, circuit setup handshake, health, config |
| [settlement-plane.md](settlement-plane.md) | End-to-end STV payment flow, on-chain vs off-chain, privacy limits |
| [network-topology.md](network-topology.md) | Actors, topology diagram, diversity requirements, operator isolation |
| [security-boundaries.md](security-boundaries.md) | Knowledge matrix per role, per-boundary protections, residual risks |
| [cryptographic-architecture.md](cryptographic-architecture.md) | v1 suite, key hierarchy, agility, implementation policy |
| [architecture-decisions.md](architecture-decisions.md) | ADR digest, decision process, parameters needing ratification |

## 5. Dependencies

- Avalanche upstream: AvalancheGo, Subnet-EVM, icm-contracts (ACP-99 ValidatorManager),
  Warp messaging, P-Chain registration.
- Quill (ML-DSA EVM precompile, Quill Verifier contracts, Safe/ERC-1271 integration): **UPSTREAM
  DEPENDENCY** for the PQ smart-account tier only; the VPN data plane does not depend on Quill.
- NIST PQC implementations from maintained, reviewed libraries (never hand-rolled).
- Research baselines: VPN0, Sphinx, Loopix, Outfox, Tor, WireGuard.

## 6. Security assumptions

- The client device is not compromised; providers and validators may be malicious or colluding
  (partially); the network observer may be global and passive (analysis-resistant only to the limits
  stated in §4.5).
- Cryptography assumes NIST PQC hardness targets plus classical X25519/SHA-256 assumptions
  (hybrid construction: the compromise of *one* primitive does not break confidentiality of the
  combined key material).
- Contracts are immutable-first with documented authorization for every administrative operation;
  launch posture is multisig + timelock.

## 7. Limitations

- Stage Foundation: all components are PROPOSED; no audits or benchmarks exist yet.
- Multi-hop does not guarantee anonymity against a global passive adversary.
- Payment-graph correlation between escrow activity and circuits is only mitigated, not eliminated
  ([settlement-plane.md](settlement-plane.md)).
- v1 discovery relies on a signed directory service; decentralization of discovery is future work.
- Validator-set smallness is a standing risk until the set grows under governance-defined churn.

## 8. Test requirements

End-to-end tests must cover: supply invariant (21,000,000 STV), validator two-phase lifecycle,
escrow/refund/dispute paths, batch settlement idempotency, multi-hop forwarding without any
per-packet RPC, replay rejection, rekey continuity, kill switch and DNS/IPv4/IPv6 leak prevention,
and PQ interoperability across the four client platforms. Detailed plans:
[../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/anonymity-testing.md](../testing/anonymity-testing.md),
[../testing/contract-testing.md](../testing/contract-testing.md), [../testing/payment-testing.md](../testing/payment-testing.md),
and [../testing/pqc-interoperability.md](../testing/pqc-interoperability.md) carry the detailed
requirements; the full suite lives under [../testing/](../testing/).

## 9. Implementation status

**PROPOSED** for all system components (design corpus, Phase 3). Exceptions, per §0 vocabulary:
Quill-based PQ smart accounts — **UPSTREAM DEPENDENCY**; ZK proof-system final selection — **RESEARCH
REQUIRED** in part (direction: STARK-family); nothing is IMPLEMENTED, audited, or deployed.

## 10. Related documents

- [SPEC-CANON.md](../../SPEC-CANON.md) — canonical parameters; [../SPEC.md](../SPEC.md) — master spec
- [../README.md](../README.md) — documentation index
- All nine architecture documents listed in §4.7
- [../blockchain/overview.md](../blockchain/overview.md), [../nodes/overview.md](../nodes/overview.md),
  [../routing/overview.md](../routing/overview.md), [../payments/overview.md](../payments/overview.md),
  [../security/threat-model.md](../security/threat-model.md)

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 ValidatorManager — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Quill — https://www.avalanche.com/quill and https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- VPN0 — https://arxiv.org/abs/1910.00159 · Sphinx — https://arxiv.org/abs/2312.08028 ·
  Loopix — https://arxiv.org/abs/1703.00536 · Outfox — https://arxiv.org/abs/2412.19937
- Tor specifications — https://spec.torproject.org/ · WireGuard — https://www.wireguard.com/
