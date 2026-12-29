# Encryption — AEAD Policy for Packet Layers

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5 · **Status:** PROPOSED

## 1. Purpose

Specify symmetric encryption for the data plane: which AEADs, why, how nonces are constructed, what
is bound as associated data, how onion layers nest, and how rekeying evolves keys.

## 2. Scope

Per-packet encryption of VPN traffic over established circuits. Key establishment is
[hybrid-key-exchange.md](hybrid-key-exchange.md); key lifecycles are
[key-management.md](key-management.md); forward-secrecy granularity is
[forward-secrecy.md](forward-secrecy.md).

## 3. Background & research

After circuit setup, every packet is pure symmetric work — the WireGuard-proven model: expensive
public-key cryptography once, cheap AEAD per packet, periodic rekey (ADR-0010/0011). Onion
layering follows Tor's precedent: the client wraps packets in successive AEAD layers; each relay
authenticates and removes only its own layer and learns only forwarding data. Two AEADs are
retained in the suite because deployment reality differs by platform: AES hardware is not
ubiquitous across the four target clients, and ChaCha20-Poly1305 is the constant-time software
choice where it is absent.

## 4. Design

### 4.1 ChaCha20-Poly1305 primary

- **Rationale:** constant-time software implementation with no AES-NI/ARM-crypto dependency;
  uniformly fast across Android/iOS/Windows/Linux clients and commodity relays; a widely deployed,
  audited AEAD (the tunnel encryption choice of WireGuard).
- **Policy:** default for every hop layer and every platform unless §4.2 applies.

### 4.2 AES-256-GCM where hardware AES is justified

- **Rationale:** on platforms with AES hardware acceleration, AES-256-GCM delivers higher
  throughput and lower CPU per byte for relay-class workloads.
- **Policy:** permitted **only** where (a) hardware AES is present at runtime, (b) the operator
  profile justifies the throughput need, and (c) the choice is explicit in the node/client policy
  configuration — never a silent substitution, never negotiated away from a peer that lacks it.
  Both AEADs remain in the registry with identical security floors (256-bit keys, 128-bit tags)
  ([cryptographic-agility.md](cryptographic-agility.md)).

### 4.3 Nonce construction (strict management)

1. **Never random nonces.** Random 96-bit nonces invite collision after roughly 2^32
   encryptions under a single key (birthday bound, standard guidance for both AEADs); a single
   reuse breaks confidentiality and authenticity catastrophically.
2. **Counter nonces:** per-key monotonically increasing counters, constructed as a 96-bit nonce
   = fixed/derived 32-bit prefix (HKDF-derived per key) + 64-bit little-endian counter
   (**candidate** v1 layout; exact split frozen at implementation).
3. **Never wrap:** counters must not repeat under a key. Approaching the counter limit forces a
   rekey before exhaustion; counter wrap is a hard error and a test target.
4. **Per-key scope:** counters are scoped per (key, direction); forward and return directions use
   independent keys, so counters never collide across directions.

### 4.4 Associated data binding

Every AEAD operation binds as associated data: the packet header (version and suite identifier,
hop-appropriate fields), circuit identifier, hop index, and direction. Consequence: headers and
context are tamper-evident without encrypting them, and a packet cannot be replayed onto a
different circuit, hop position, or direction without failing authentication
([threat-model.md](threat-model.md)).

### 4.5 Packet layering — nested AEAD onion

- The client applies one AEAD layer per hop, innermost last: for hops 1→3, packet =
  `L1(L2(L3(payload)))` with independent per-hop keys.
- Each relay: verifies its own layer's tag (with associated data), strips exactly its layer,
  enforces its per-hop sliding replay window (candidate size 64–128 packets per ADR-0011), and
  forwards — never touching inner layers.
- The exit strips the final layer and forwards plaintext to the destination; return traffic uses
  the independent return-direction keys, layered in reverse order.
- Per-layer overhead is one authentication tag (16 bytes) plus the header per hop — small constants;
  no per-packet public-key work ([../adr/0011-onion-routing.md](../adr/0011-onion-routing.md)).

### 4.6 Rekey derivation

- Per-hop key chains rekey on a **candidate interval** (inspired by WireGuard's 120-second cycle;
  final value from benchmarks) and at nonce-limit proximity.
- New keys derive from the handshake-derived rekey chain via HKDF-SHA-256 with epoch counters in
  the `info` string; predecessor keys are erased at switch ([forward-secrecy.md](forward-secrecy.md)).
- Rekey is initiated independently per hop; a failed rekey tears down the circuit rather than
  continuing on stale keys.

## 5. Dependencies

Audited ChaCha20-Poly1305 and AES-256-GCM implementations (hardware AES detection at runtime);
HKDF-SHA-256 rekey chains; per-hop replay window state; versioned packet headers
([protocol-versioning.md](protocol-versioning.md)).

## 6. Security assumptions

Per-key nonce uniqueness (by construction, §4.3); AEAD security of both primitives (standard
assumptions); independent keys per hop/direction (by HKDF domain separation); replay-window state
survives relay restarts long enough to prevent cross-restart replay.

## 7. Limitations

No benchmarks exist for per-platform throughput of either AEAD at layered-VPN rates; the AES-GCM
justification is qualitative until measured. Encryption does not hide packet sizes/timing —
padding and cover traffic belong to
[../adr/0013-loopix-high-anonymity-mode.md](../adr/0013-loopix-high-anonymity-mode.md). Replay
windows are bounded state: an adversary replaying outside the window is not detected, only
rejected.

## 8. Test requirements

Nonce-uniqueness invariants (including restart and rekey boundaries); counter-exhaustion rekey
forcing; layer-tamper rejection per hop; associated-data mismatch rejection (circuit/hop/direction
swap vectors); replay-window boundary and wrap; rekey under load; ChaCha↔AES policy equivalence
interop ([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md),
[../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** — AEAD policy canonical for v0.1.0; no implementation or benchmarks exist. Nonce
layout prefix, replay-window size, and rekey interval are candidate parameters pending tests.

## 10. Related documents

- [overview.md](overview.md) · [hybrid-key-exchange.md](hybrid-key-exchange.md) ·
  [key-management.md](key-management.md) · [forward-secrecy.md](forward-secrecy.md) ·
  [threat-model.md](threat-model.md) · [protocol-versioning.md](protocol-versioning.md)
- [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../routing/packet-format.md](../routing/packet-format.md)
- [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md) ·
  [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md)
- [../SPEC.md](../SPEC.md) Part VI §9.3 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §4–§5

## 11. References

- WireGuard — https://www.wireguard.com/
- Tor specifications — https://spec.torproject.org/
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
