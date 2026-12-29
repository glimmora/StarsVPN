# Packet Format — v1 Design (All Sizes Candidate)

**Status:** PROPOSED · **Decision record:** [ADR-0012](../adr/0012-sphinx-vs-outfox.md) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §5–§6

## 1. Purpose

Specify the v1 on-wire packet format for onion-encrypted VPN forwarding: header fields, the nested
AEAD layer structure, sizing considerations, version negotiation, and alignment/padding rules.
**Every protocol-chosen size below is a candidate pending implementation**; nothing is frozen, and
no number on this page may be quoted as final.

## 2. Scope

Data-plane packet bytes only. The setup handshake (which does carry ML-KEM-768 material) is
control-plane territory ([../architecture/control-plane.md](../architecture/control-plane.md));
layer semantics are in [onion-routing.md](onion-routing.md).

## 3. Background & research

v1 follows the Sphinx-inspired header discipline selected by
[ADR-0012](../adr/0012-sphinx-vs-outfox.md), adapted to circuit-setup keys: fixed-size fields,
explicit replay tags, deterministic layer-peeling order — but **no per-packet public-key
material**. The framing implements [ADR-0011](../adr/0011-onion-routing.md): symmetric nested AEAD
per hop with per-hop replay windows. Tor's fixed-size cells are the comparative deployed format;
Sphinx's fixed-size headers are the discipline source ([sphinx-analysis.md](sphinx-analysis.md)).

## 4. Design

### 4.1 Fixed header (visible to the authenticating hop)

| Field | Purpose | Candidate size |
|---|---|---|
| Version | wire-format version plus suite identifier | 1 byte (candidate) |
| Circuit ID | relay-local circuit handle assigned at setup | 8 bytes (candidate) |
| Replay tag | strictly increasing per-circuit packet index | 8 bytes (candidate) |

These fields are bound as AEAD associated data in every layer, so they cannot be altered without
failing authentication. Suite-identifier semantics follow the agility registry of
[ADR-0018](../adr/0018-cryptographic-agility.md).

### 4.2 Per-layer fields (inside each hop's AEAD body)

| Field | Purpose | Candidate size |
|---|---|---|
| Hop hint | authenticated directive: next-hop address or deliver flag | 16–32 bytes (candidate) |
| Payload length | byte count of the enclosed payload | 2 bytes (candidate) |
| Padding length | padding appended within this layer | 2 bytes (candidate) |
| AEAD tag | per-layer authentication tag | 16 bytes (determined by the AEAD) |

Even the illustrative widths above are candidates. The AEAD tag length is fixed by the selected
construction (16 bytes for both ChaCha20-Poly1305 and AES-256-GCM), and the AEAD choice itself is
versioned, not frozen.

### 4.3 Layering structure (nested AEAD, 3-hop example)

```mermaid
flowchart LR
    P["Payload plus per-layer padding"] -->|"exit layer: AEAD under exit key"| X["hop hint = deliver"]
    X -->|"middle layer: AEAD under middle key"| M["hop hint = exit"]
    M -->|"entry layer: AEAD under entry key"| E["hop hint = middle"]
    E --> H["Fixed header: version, circuit ID, replay tag - associated data"]
```

The client builds the packet inside-out: exit layer first, middle wraps it, entry wraps that, and
the fixed header travels outside. Return packets apply the same structure in reverse order under
the independent return keys. Each relay opens exactly one layer
([onion-routing.md](onion-routing.md) §4.3).

### 4.4 Sizing considerations

- **Per-hop overhead block** = hop hint + length fields + AEAD tag; candidate on the order of
  32–48 bytes per hop (estimate, not benchmarked). A 3-hop circuit adds three blocks — candidate
  ~100–150 bytes per packet total (estimate).
- **Interface MTU:** the client exposes a reduced MTU on its virtual tunnel device so encapsulated
  packets fit the path MTU without fragmentation; fragmentation is both a performance and a
  traffic-analysis problem ([../architecture/data-plane.md](../architecture/data-plane.md) §4.4).
  The exact reduction is candidate, set with benchmarks.
- **ML-KEM-768 sizes apply at setup only:** each setup handshake moves a 1,184-byte public key and
  a 1,088-byte ciphertext (FIPS 203 parameter set) — kilobyte-scale, once per circuit, never per
  packet. After setup, the data plane carries no public-key material at all
  ([onion-routing.md](onion-routing.md) §4.6).

### 4.5 Version negotiation

- Handshake v1 carries explicit version and suite identifiers; relays **reject unknown versions**
  rather than guess ([ADR-0012](../adr/0012-sphinx-vs-outfox.md) migration rule).
- Clients configured to require post-quantum suites **silently refuse classical-only fallbacks**
  (SPEC-CANON §5 downgrade policy).
- The wire format reserves version space so a KEM-native successor — if per-packet KEM ever becomes
  viable — can be negotiated as v2 circuits without breaking v1 relays
  ([ADR-0011](../adr/0011-onion-routing.md) migration requirements;
  [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)).

### 4.6 Alignment and padding rules

- Candidate: 16-byte alignment of layer boundaries (matches the AEAD tag size); final alignment
  constant frozen with the format.
- Padding is applied **per layer** with an explicit length field; policy is profile-driven:
  `LOW_LATENCY` minimal, `BALANCED_PRIVACY` standard, `HIGH_ANONYMITY` quantized size buckets
  ([traffic-obfuscation.md](traffic-obfuscation.md); [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)).
- Cover packets use the same framing — indistinguishability requires identical outer appearance
  ([cover-traffic.md](cover-traffic.md)).

## 5. Dependencies

AEAD and nonce discipline ([../cryptography/encryption.md](../cryptography/encryption.md));
protocol versioning ([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md));
client protocol constants (candidate until the interoperability freeze).

## 6. Security assumptions

Header integrity via associated-data binding; per-layer authentication before any enclosed data is
acted on; replay tags checked before forwarding; unknown versions rejected.

## 7. Limitations

All sizes are candidates; nothing here is implemented or measured. Variable-length observables
(payload length, total size) remain visible to on-path observers unless HIGH_ANONYMITY bucketing is
active — a known traffic-analysis exposure
([../research/traffic-analysis.md](../research/traffic-analysis.md)). Multi-hop VPN does not
guarantee anonymity against a global passive adversary ([SPEC-CANON.md §6](../../SPEC-CANON.md)).

## 8. Test requirements

Corrupted-layer peeling; replay-tag collision and expiry; cross-circuit tag reuse; return-path key
independence; unknown-version rejection; MTU/fragmentation checks; padding-bucket overhead
measurement before HIGH_ANONYMITY pricing; cross-implementation interoperability.

## 9. Implementation status

**IMPLEMENTED (unaudited)** — the v1 format is coded: fixed header in
`node/crates/stars-wire/src/lib.rs`, hop hints and per-layer fields in
`node/crates/stars-wire/src/onion.rs`, and nested AEAD sealing/peeling in
`node/crates/stars-crypto/src/onion.rs`. **All sizes remain candidate** pending the
interoperability freeze; no cross-implementation conformance test or benchmark exists.

## 10. Related documents

- [onion-routing.md](onion-routing.md) · [sphinx-analysis.md](sphinx-analysis.md) ·
  [traffic-obfuscation.md](traffic-obfuscation.md) · [cover-traffic.md](cover-traffic.md)
- [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)
- [ADR-0011](../adr/0011-onion-routing.md) · [ADR-0012](../adr/0012-sphinx-vs-outfox.md) ·
  [ADR-0018](../adr/0018-cryptographic-agility.md)

## 11. References

- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
