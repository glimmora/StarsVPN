# Security Boundaries — Trust Zones, Knowledge Matrix, Residual Risks

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §6, §10

## 1. Purpose

Enumerate the trust boundaries of StarsVPN, state what each actor can and cannot see or do, describe
which protections cross each boundary, and record residual risks honestly.

## 2. Scope

Trust analysis across system zones. The full threat catalog (attack capabilities, conditions, impact,
detection, mitigation, residual risk) lives in [../security/threat-model.md](../security/threat-model.md);
this document owns the boundary map and the per-role knowledge matrix.

## 3. Background & research

Multi-hop systems distribute trust across relays but never eliminate it: Tor's documented
limitations (exit exposure, traffic correlation, relay collusion) and the master spec's threat list
(global passive/active adversaries, sybil providers, eclipse attacks, endpoint compromise, quantum
adversaries) frame this analysis. StarsVPN's design goal is **knowledge minimization per role plus
contract-enforced economics**, with claims kept honest about what survives adversary collusion.

## 4. Design

### 4.1 Boundary map

```mermaid
flowchart LR
    C["Client device"] -->|onion packets| E["Entry node"]
    E -->|layer 2| M["Middle node"]
    M -->|layer 3| X["Exit node"]
    X -->|destination only| N["Public internet"]
    D["Directory service"] -.->|signed snapshots| C
    R["Registry on L1"] -.->|anchor| D
    W["Wallet / RPC"] -->|STV txs| R
```

### 4.2 Per-role knowledge matrix

| Actor | Client IP | Destination / content | Route | Client identity | Usage amounts | Can do |
|---|---|---|---|---|---|---|
| Entry node | **yes** | no | next hop only | no | own hop counters | forward; misbehave visibly |
| Middle node | no | no | adjacent hops only | no | own hop counters | forward |
| Exit node | no | **destination; plaintext for non-E2E client traffic** | previous hop only | no | own hop counters | forward to internet |
| Colluding entry + exit | yes | yes | — | no | partial | correlate timing/volume |
| Directory service | no | no | announced endpoints | provider identities | capacity claims | serve snapshots; withhold freshness |
| Accounting / settlement | no | no | no | wallet addresses (payer side) | **aggregate amounts** | submit batches; cannot move funds without contract verification |
| L1 validators | no | no | no | on-chain addresses | on-chain amounts | order/censor transactions |
| RPC provider | **client IP (of RPC caller)** | no | no | queried addresses | queried state | log and profile chain usage |

Design goal, not unconditional guarantee: role separation assumes non-collusion and no global
passive observer; both assumptions can fail.

### 4.3 Boundary-by-boundary protections

- **Client → entry:** onion layers ensure the entry learns only the client endpoint and next hop;
  circuit nonces + replay windows stop injection; kill switch and DNS/IPv4/IPv6 leak protection are
  mandatory client-side. Client compromise defeats everything — the device is the root of trust.
- **Hop → hop:** each node authenticates only its own layer (ChaCha20-Poly1305, hop keys from hybrid
  X25519 + ML-KEM-768 at setup); a relay cannot read outer or inner layers of others.
- **Exit → internet:** the exit is an honest-but-curious boundary: it must see destinations; clients
  should layer end-to-end encryption (for example TLS) for content confidentiality — the design never
  claims the exit protects plaintext.
- **Control plane (directory signing):** v1 snapshots are signed (ML-DSA-65) and anchored on-chain;
  the signer is a trust point for *freshness and completeness*, not provider authenticity. Compromise
  consequences: stale/incomplete directories, not fake providers (registry anchoring rejects them).
- **Settlement:** escrow is contract custody; settlement batches are verified on-chain (idempotent,
  duplicate-proof); refunds are contract-enforced; disputes require objective evidence plus appeal —
  allegations or raw uptime never trigger penalties. Trust concentrates in contract correctness
  (audit-gated before mainnet) and in the timelock/multisig administration (documented authorization).
- **Validator set:** a small sovereign set can censor or reorder settlement transactions; protections
  are growth under churn limits, monitoring, and honest reporting — finality/censorship properties are
  the L1's own, not the Primary Network's inherited ones.
- **RPC boundary:** RPC providers see requester IPs and queries; clients may mitigate with routing
  (the VPN itself) or self-hosted RPC — a documented operational choice, not a hidden assumption.

### 4.4 Residual risks (stated honestly)

1. **Global passive adversary:** timing/volume correlation across entry and exit is not prevented;
  padding and cover traffic (optional, off by default) only raise cost. No anonymity guarantee.
2. **Collusion:** entry+exit cooperation deanonymizes; ownership metadata is self-declared, so sybil
   clusters can under-declare control.
3. **Exit sees plaintext** for traffic that is not itself end-to-end encrypted.
4. **v1 directory trust point** for freshness/completeness until decentralized discovery exists.
5. **Payment-graph correlation** between escrow/settlement activity and circuits
   ([settlement-plane.md](settlement-plane.md) §4.3).
6. **Small validator set:** censorship/finality risks during the growth phase.
7. **Smart-contract risk** before audits; emergency pause exists but is itself an administrative
   trust point (timelocked, documented).
8. **Quantum adversary:** v1 transport is PQ-capable (hybrid KEM, ML-DSA identity), but
   harvest-now-decrypt-later applies to anything recorded under classical-only cryptography
   (CLASSICAL wallet tier, pre-Quill smart-account era), and Quill itself is an upstream dependency.

## 5. Dependencies

- Cryptographic suite assumptions ([cryptographic-architecture.md](cryptographic-architecture.md)).
- Registry/escrow/settlement contract correctness; timelock/multisig governance posture.
- Isolated combined-operator deployments ([network-topology.md](network-topology.md) §4.3).

## 6. Security assumptions

- FIPS 203/204 hardness; AEAD integrity; replay-window correctness at every hop.
- Client device integrity; client software authenticity (signed releases).
- Contracts behave as audited (audits are a mainnet precondition, none exist yet).

## 7. Limitations

- This is a boundary model, not a formal proof; per-attack detail is deferred to
  [../security/threat-model.md](../security/threat-model.md).
- "Cannot see" columns assume honest protocol execution; malicious protocol deviation is detected
  only to the extent receipts, health scoring, and evidence-gated penalties allow.

## 8. Test requirements

Leak tests per client (DNS, IPv4/IPv6, kill switch); correlation experiments (timing/volume) with
results reported honestly, never as marketing; collusion simulation (co-controlled entry/exit);
directory anchor mismatch rejection; censorship drills on a staging validator set
([../testing/anonymity-testing.md](../testing/anonymity-testing.md), [../security/privacy-audit.md](../security/privacy-audit.md)).

## 9. Implementation status

**PROPOSED** — the boundary model is design-stage. No penetration test, audit, or anonymity experiment
has been run. Quill-era protections: UPSTREAM DEPENDENCY. Decentralized discovery: RESEARCH REQUIRED.

## 10. Related documents

- [system-overview.md](system-overview.md) · [data-plane.md](data-plane.md) · [control-plane.md](control-plane.md) ·
  [settlement-plane.md](settlement-plane.md) · [network-topology.md](network-topology.md)
- [../security/threat-model.md](../security/threat-model.md), [../security/smart-contract-security.md](../security/smart-contract-security.md),
  [../security/node-security.md](../security/node-security.md), [../security/privacy-audit.md](../security/privacy-audit.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md),
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Tor specifications (trust-boundary lessons) — https://spec.torproject.org/
- Loopix (adversary models for mix networks) — https://arxiv.org/abs/1703.00536
- Outfox (correlation-focused analysis) — https://arxiv.org/abs/2412.19937
- FIPS 203 — https://csrc.nist.gov/pubs/fips/203/final · FIPS 204 — https://csrc.nist.gov/pubs/fips/204/final
- Quill (upstream dependency status) — https://www.avalanche.com/quill
