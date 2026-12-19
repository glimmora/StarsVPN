# Onion Routing — Layered Construction, Per-Hop Processing, Rekeying

**Status:** PROPOSED · **Decision record:** [ADR-0011](../adr/0011-onion-routing.md) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §5–§6

## 1. Purpose

Specify StarsVPN's onion design: how per-hop keys are derived from the circuit-setup KEM, how
nested AEAD layers are constructed, the disciplined per-hop processing order, how replay is
stopped, when rekeying happens — and why Sphinx-style per-packet Diffie–Hellman was replaced by
setup-time KEM key establishment.

## 2. Scope

Layer construction and per-hop behavior of the data plane. Byte-level layout:
[packet-format.md](packet-format.md); setup-handshake bytes:
[../architecture/control-plane.md](../architecture/control-plane.md); cover traffic:
[cover-traffic.md](cover-traffic.md); failure handling: [failure-recovery.md](failure-recovery.md).

## 3. Background & research

Tor negotiates per-hop keys at circuit-extension time and forwards under symmetric per-circuit
layers; WireGuard runs a pure-symmetric traffic phase under a periodic rekey (~120 s); Sphinx shows
disciplined per-hop header processing but pays with a per-packet ephemeral DH. ADR-0011 selects
the Tor/WireGuard split — **setup-time key establishment, symmetric per-packet layers** — with
hybrid X25519 + ML-KEM-768 for post-quantum establishment.

## 4. Design

### 4.1 Per-hop key derivation from the circuit-setup KEM

- At setup, the client runs one authenticated handshake per hop (entry, middle, exit) using hybrid
  **X25519 + ML-KEM-768**; shared secrets are combined via **HKDF-SHA-256 over the full handshake
  transcript**, domain-separated per hop and per direction, and bound to a unique **circuit nonce**
  (candidate info-string shape: role + direction + circuit nonce; final encoding frozen with the v1
  client protocol).
- Each hop holds keys for exactly its own layer: a **forward** key set and a cryptographically
  independent **return** key set — one circuit, two directed key sets
  ([ADR-0012](../adr/0012-sphinx-vs-outfox.md)).
- Node identity is verified at setup with **ML-DSA-65** signatures, preventing unauthorized relay
  substitution.

### 4.2 Layered AEAD construction

The client encrypts **outward — exit first, entry last**, so the entry layer is outermost. Each
layer is ChaCha20-Poly1305 (AES-256-GCM only where hardware AES is justified) under the hop key,
with a strict per-key nonce counter; associated data binds version, circuit ID and packet index.
Return traffic applies the same construction in reverse order under the return keys.

### 4.3 Per-hop processing order (authenticate own layer → peel → forward)

For every packet, a relay:

1. reads the replay tag from the fixed header and checks its **per-hop sliding replay window**
   (candidate: 64–128 packets; final value from testing);
2. **authenticates its own layer** — AEAD verification precedes any use of enclosed data; tampered
   or injected packets fail and drop;
3. **peels** its layer and reads only its hop hint — the next hop (or, at exit, the destination);
4. updates the replay window and local usage counters, then **forwards**.

Relays never process layers beyond their own, retain no unnecessary session metadata, and never
perform blockchain operations per packet. Packets failing authentication or replay are dropped;
there is no onion-level retransmission — reliability comes from the client's inner transport
([../architecture/data-plane.md](../architecture/data-plane.md) §4.2).

### 4.4 Replay windows per hop

Symmetric layers cannot rely on per-packet ephemeral public keys for freshness, so replay is
stopped by three combined mechanisms: the unique **circuit nonce** (cross-circuit tag reuse fails),
a strictly increasing **per-circuit packet index**, and the bounded **sliding window per hop**.
Window state is constant-size by design — avoiding Sphinx-context stored-tag sets, which grow
without bound and are a state-exhaustion vector ([sphinx-analysis.md](sphinx-analysis.md)).

### 4.5 Rekeying schedule

Each hop key chain **rekeys periodically** (candidate interval inspired by WireGuard's 120-second
cycle; final value set by benchmarks). The next epoch key derives from the handshake secret chain
via HKDF-SHA-256; rekey happens without interrupting the circuit; old epoch keys are **erased** at
epoch close. Rekey restores forward secrecy in bounded epochs rather than per packet.

### 4.6 Why setup-time KEM replaced Sphinx-style per-packet DH

Sphinx's header performs an ephemeral DH per hop **per packet**, which is cheap only because
classical public keys are tiny: an X25519 ephemeral is ~32 bytes. FIPS 203 ML-KEM-768 exchanges a
**1,184-byte** public key for a **1,088-byte** ciphertext per encapsulation — carrying
encapsulations for every hop in every packet would add roughly 2.2 KB of key material **per hop per
packet** plus KEM CPU per packet (≈70× the X25519 key bytes; estimate from published FIPS 203
parameter sizes), and there is no standardized KEM analogue of Sphinx's header blinding. ADR-0011
therefore pays the KEM cost **once at circuit setup** and uses symmetric layers per packet, with
replay windows supplying the freshness that per-packet DH would have provided. Full reasoning:
[../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) and
[sphinx-analysis.md](sphinx-analysis.md).

### 4.7 Forward secrecy properties (honest statement)

Forward secrecy is **epoch-based, not per-packet**: compromising a hop key exposes that layer only
until the next rekey erases it. A quantum adversary recording traffic today keeps per-hop layers
that remain secret as long as the handshake secret chain resists attack; a live node compromise
exposes live epoch keys for at most one epoch (candidate interval). This is a weaker forward-secrecy
granularity than per-packet DH — recorded here as a deliberate trade for KEM economics at VPN
throughput ([../cryptography/forward-secrecy.md](../cryptography/forward-secrecy.md)).

### 4.8 Attack-prevention map (master spec Part VIII §14)

| Threat | Mechanism |
|---|---|
| Replay | circuit nonce + strictly increasing index + sliding window |
| Route manipulation | hop hints authenticated inside each AEAD layer |
| Unauthorized relay substitution | ML-DSA-65 identity verification at setup |
| Packet tampering | per-hop AEAD authentication |
| Session linking | independent per-hop keys, no cross-circuit state |
| Key reuse | HKDF domain separation per hop, direction and epoch |
| Cross-circuit contamination | circuit nonce bound into associated data |

## 5. Dependencies

Hybrid key exchange ([../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md));
AEAD and nonce discipline ([../cryptography/encryption.md](../cryptography/encryption.md));
maintained, reviewed crypto libraries only — PQC is never implemented from scratch.

## 6. Security assumptions

AEAD integrity per layer; hybrid assumption (confidentiality fails only if both X25519 and
ML-KEM-768 fall); relays are untrusted for confidentiality and trusted only to forward.

## 7. Limitations

Timing and volume analysis are untouched by layering. Mandatory claim: **multi-hop VPN does not
guarantee anonymity against a global passive adversary**
([SPEC-CANON.md §6](../../SPEC-CANON.md)). Replay-window size and rekey interval are candidates
pending benchmarks; residual tagging variants and congestion timing remain research concerns
([../research/traffic-analysis.md](../research/traffic-analysis.md)).

## 8. Test requirements

Invalid ciphertexts and signatures; replay-window boundary and wrap; downgrade attempts; key
substitution; session hijacking; cross-circuit contamination; mid-session rekey continuity; nonce
exhaustion handling; cross-platform interoperability (per the ADR-0011 test list).

## 9. Implementation status

**PROPOSED** — canonical for v0.1.0 via [ADR-0011](../adr/0011-onion-routing.md); no
implementation, benchmark, or audit exists; replay-window size and rekey interval are candidate
parameters pending tests.

## 10. Related documents

- [packet-format.md](packet-format.md) · [sphinx-analysis.md](sphinx-analysis.md) ·
  [cover-traffic.md](cover-traffic.md) · [failure-recovery.md](failure-recovery.md)
- [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../research/onion-routing.md](../research/onion-routing.md) ·
  [../cryptography/forward-secrecy.md](../cryptography/forward-secrecy.md)
- [ADR-0011](../adr/0011-onion-routing.md) · [ADR-0012](../adr/0012-sphinx-vs-outfox.md) ·
  [ADR-0010](../adr/0010-vpn-transport.md)

## 11. References

- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
