# Routing — Overview and Directory Index

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §5–§6

## 1. Purpose

Present the StarsVPN routing subsystem at a glance: the multi-hop circuit model, route and exit
selection policies, end-to-end packet flow, the three privacy profiles, and the directory index of
this corpus. One claim is mandatory everywhere and is stated up front:

> **Multi-hop VPN does not guarantee anonymity against a global passive adversary.**
> (Mandatory honesty clause, [SPEC-CANON.md §6](../../SPEC-CANON.md); no feature described in this
> directory may be presented as absolute anonymity.)

## 2. Scope

The `docs/routing/` documentation set as a whole: circuit construction, packet format, selection
and diversity policy, research positions (Sphinx, Outfox, Loopix, VPN0), cover traffic, traffic
obfuscation, and failure recovery. Setup-handshake bytes live in
[../architecture/control-plane.md](../architecture/control-plane.md); payment for usage in the
settlement plane ([../architecture/settlement-plane.md](../architecture/settlement-plane.md)).

## 3. Background & research

The design is the settled outcome of the Part VIII research program: Tor-style onion routing with
per-hop keys negotiated at circuit-extension time is the deployed precedent; Sphinx contributes
header and replay discipline; Loopix contributes opt-in cover-traffic concepts; Outfox is deferred
research; VPN0 contributes an optional ZK-authorization pattern. The controlling decisions are
[ADR-0011](../adr/0011-onion-routing.md) (circuit-setup KEM, symmetric per-packet layers),
[ADR-0012](../adr/0012-sphinx-vs-outfox.md) (packet/header discipline),
[ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) (HIGH_ANONYMITY confinement) and
[ADR-0014](../adr/0014-vpn0-zk-authorization.md) (optional ZK authorization).

## 4. Design

### 4.1 Circuit model

- Default circuit: **3 hops — entry → middle → exit**; **2-hop permitted by policy** and weaker by
  construction ([../architecture/data-plane.md](../architecture/data-plane.md) §7).
- Role knowledge boundaries (design goals, not unconditional guarantees): **entry** sees the
  client endpoint only; **middle** sees adjacent hops only; **exit** sees the destination only.
- Per-hop keys are established **once at circuit setup** with hybrid X25519 + ML-KEM-768, combined
  via HKDF-SHA-256 over the full handshake transcript; every packet then carries **nested symmetric
  AEAD layers** (ChaCha20-Poly1305) with per-hop replay windows and periodic rekeying
  ([onion-routing.md](onion-routing.md)). Sphinx's per-packet Diffie–Hellman trick does not map to
  KEM economics and is explicitly not used ([sphinx-analysis.md](sphinx-analysis.md)).
- Forwarding never performs a per-packet blockchain RPC (hard invariant,
  [ADR-0019](../adr/0019-blockchain-vpn-separation.md)).

### 4.2 Subsystem at a glance

```mermaid
flowchart LR
    CL["Client - selects route, runs setup handshakes"] -->|"hybrid X25519 + ML-KEM-768 per hop"| EN["Entry - sees client endpoint"]
    EN -->|"hop key from setup"| MI["Middle - sees adjacent hops only"]
    MI -->|"hop key from setup"| EX["Exit - sees destination only"]
    EX -->|"forwards to destination"| NET["Public internet"]
```

### 4.3 Selection policies (summary)

| Leg | Policy | Notes |
|---|---|---|
| Entry | random eligible | staked, not suspended, spare capacity |
| Middle | random eligible, independent of entry | same filters plus diversity guards |
| Exit | random / fixed node / country / city / exact exit IP / rotating / session-pinned / custom | user-controlled |

Selection is computed **client-side** from a signed provider directory; mechanics in
[route-selection.md](route-selection.md), exit behavior in [exit-selection.md](exit-selection.md),
diversity engineering in [route-diversity.md](route-diversity.md).

### 4.4 Packet flow

1. **Setup:** the client selects a route, runs the versioned handshake with each hop, and derives
   domain-separated per-hop keys bound to a unique circuit nonce.
2. **Transfer:** the client builds nested-AEAD packets; each relay checks its replay window,
   authenticates and peels only its own layer, learns only the next hop, and forwards.
3. **Rekey:** per-hop key chains evolve on a candidate schedule; old epoch keys are erased.
4. **Teardown:** on close, budget exhaustion, expiry, or failure — keys erased, usage receipts
   emitted exactly once per circuit.

Detail: [packet-format.md](packet-format.md), [onion-routing.md](onion-routing.md),
[failure-recovery.md](failure-recovery.md).

### 4.5 Privacy profiles

| Profile | Route and rotation | Padding | Cover traffic / jitter |
|---|---|---|---|
| `LOW_LATENCY` | session-stable route | minimal | forbidden |
| `BALANCED_PRIVACY` | standard diversity + rotation | standard | forbidden |
| `HIGH_ANONYMITY` (opt-in) | strongest diversity + rotation cadence | fixed size buckets | loop/drop covers + timing jitter (candidate parameters) |

Cover traffic, timing jitter and quantized padding exist **only** in `HIGH_ANONYMITY` and are
**off by default** ([cover-traffic.md](cover-traffic.md),
[traffic-obfuscation.md](traffic-obfuscation.md), [loopix-analysis.md](loopix-analysis.md)).

### 4.6 Directory index

| Document | Covers |
|---|---|
| [overview.md](overview.md) | this file — circuit model, policies at a glance, index |
| [onion-routing.md](onion-routing.md) | layered AEAD construction, per-hop keys, replay windows, rekeying, forward secrecy |
| [packet-format.md](packet-format.md) | v1 wire format; all sizes candidate |
| [sphinx-analysis.md](sphinx-analysis.md) | what is adopted, adapted, rejected from Sphinx |
| [outfox-analysis.md](outfox-analysis.md) | adaptive unicast/mix routing, deferred as research |
| [loopix-analysis.md](loopix-analysis.md) | cover-traffic concepts confined to HIGH_ANONYMITY |
| [vpn0-analysis.md](vpn0-analysis.md) | optional ZK access authorization, deferred to Phase 9 |
| [route-selection.md](route-selection.md) | selection policies, eligibility, weighting, client-side selection |
| [exit-selection.md](exit-selection.md) | exit eligibility, metadata accuracy, exact-IP, rotation, churn |
| [route-diversity.md](route-diversity.md) | geo/AS/ownership rules, rotation cadence, correlation limits |
| [cover-traffic.md](cover-traffic.md) | loop/drop covers, rate candidates, billing interaction |
| [traffic-obfuscation.md](traffic-obfuscation.md) | padding, jitter, burst shaping, DNS uniformity, WF limits |
| [failure-recovery.md](failure-recovery.md) | teardown/rebuild, fallback, timeouts, kill switch, reputation |

## 5. Dependencies

Signed provider directory and setup handshakes
([../architecture/control-plane.md](../architecture/control-plane.md)); the VPN crypto suite
([../cryptography/overview.md](../cryptography/overview.md)); escrow-backed budgets
([../architecture/settlement-plane.md](../architecture/settlement-plane.md)); provider stake tiers
([ADR-0006](../adr/0006-provider-staking.md)); the mandatory client kill switch (SPEC-CANON §9).

## 6. Security assumptions

Per-hop AEAD integrity with strict nonce discipline; hybrid key establishment whose
confidentiality holds unless **both** X25519 and ML-KEM-768 fall; replay protection via sliding
windows plus circuit nonces; forward secrecy via rekey chains — **epoch-based, not per-packet**.
Role boundaries are design goals that collusion degrades.

## 7. Limitations

Low-latency forwarding preserves end-to-end timing and volume; padding, covers and diversity only
raise an observer's cost. All numeric constants (replay-window size, rekey interval, rotation
cadence, cover rates) are **candidate parameters** pending measurement. The honesty clause in §1 is
binding for every document in this directory.

## 8. Test requirements

Each file carries its own test-requirement section; they aggregate into the VPN and anonymity
test programs ([../testing/vpn-testing.md](../testing/vpn-testing.md) and
[../testing/anonymity-testing.md](../testing/anonymity-testing.md), both planned).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — the routing architecture is
canonical for v0.1.0 through ADR-0011/0012/0013/0014; Outfox-derived ideas are
**RESEARCH REQUIRED**. No routing code, benchmark, or audit exists; `node/` is a Rust scaffold.

## 10. Related documents

- [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/security-boundaries.md](../architecture/security-boundaries.md)
- [../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md) ·
  [../cryptography/forward-secrecy.md](../cryptography/forward-secrecy.md)
- [ADR-0011](../adr/0011-onion-routing.md) · [ADR-0012](../adr/0012-sphinx-vs-outfox.md) ·
  [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) · [ADR-0014](../adr/0014-vpn0-zk-authorization.md)
- [../GLOSSARY.md](../GLOSSARY.md) · sibling files per §4.6 index

## 11. References

- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- VPN0 paper — https://arxiv.org/abs/1910.00159
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
