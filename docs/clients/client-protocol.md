# Client Protocol — The Shared Client Specification (v1)

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §5, §9 · **Decisions:** [ADR-0020](../adr/0020-client-architecture.md), [ADR-0011](../adr/0011-onion-routing.md), [ADR-0018](../adr/0018-cryptographic-agility.md)

## 1. Purpose

Specify the **one** client↔node protocol that Android (Kotlin), Windows (Rust), Linux (Rust), and
iOS (Swift) implement identically: the negotiation message set (version exchange, suite
selection, circuit setup), message framing, session authorization binding (quote hash +
escrow id), heartbeat/keepalive, teardown, the shared error-code registry, and the version
compatibility matrix policy. No per-platform protocol forks are permitted
([SPEC-CANON.md](../../SPEC-CANON.md) §9, master spec §34).

## 2. Scope

Client↔node wire behavior shared by all platforms. Cryptographic constructions are
[../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md); packet bytes
are [../routing/packet-format.md](../routing/packet-format.md); version semantics are
[../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md); session
policy is [tunnel-management.md](tunnel-management.md). **All field sizes and constants below
are candidate** until the interoperability freeze; nothing is frozen by this document.

## 3. Background & research

ADR-0020 made one protocol with golden test vectors the core anti-drift control; the Tor
specifications show the cost of implementation drift without shared fixtures, and WireGuard
shows one small spec ported natively everywhere. FIPS 203 sizes drive framing decisions once —
ML-KEM-768 public keys are 1,184 bytes and ciphertexts 1,088 bytes, so per-hop setup messages
are kilobyte-scale while data packets carry no public-key material. Because node identity keys
(ML-DSA-65) and KEM keys are published in the signed directory
([../architecture/control-plane.md](../architecture/control-plane.md) §4.2), a 1-RTT-per-hop
setup is possible, mirroring Tor's circuit-extension pattern with KEM-appropriate messages.

## 4. Design

### 4.1 Position and invariants

1. Four clients, one wire behavior: identical negotiation, framing, error codes, and chain
   configuration; desktop Rust core and mobile implementations all conform to this document,
   verified against **shared golden vectors** published with the spec (Phase-12 deliverable,
   [../ROADMAP.md](../ROADMAP.md) M4).
2. Transport is UDP-first with policy-controlled TCP fallback, never a cryptographic downgrade
   ([ADR-0010](../adr/0010-vpn-transport.md)).
3. Hard invariant: no per-packet blockchain RPC; eligibility and payment authorization are
   verified once at setup against cached state
   ([../architecture/data-plane.md](../architecture/data-plane.md) §4.7).
4. Replay protection: circuit nonces plus per-hop sliding windows; per-circuit strictly
   increasing packet indices ([../routing/packet-format.md](../routing/packet-format.md) §4.1).
5. Downgrade protection: clients requiring PQ silently refuse classical-only offers
   (`POLICY_FLOOR_REFUSED`); the offered suite list is transcript-bound
   ([../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md) §4.4).

### 4.2 Message framing

- Every control/setup message rides a fixed candidate envelope: `[type:1][version:1][length:2]`
  followed by the type-specific body, 16-byte aligned
  ([../routing/packet-format.md](../routing/packet-format.md) §4.6 candidate alignment).
- Setup messages larger than one datagram are chunked and reassembled; the KDF transcript hashes
  the full reassembled message (chunk header fields candidate).
- Data packets use the packet-format fixed header (version, circuit ID, replay tag) bound as
  AEAD associated data in every layer.
- IMPLEMENTED (unaudited): the fixed envelope of this section is
  `node/crates/stars-proto/src/envelope.rs`; the REKEY_SYNC body codec is
  `node/crates/stars-proto/src/rekey.rs`.

### 4.3 Negotiation message set (version exchange, suite selection, circuit setup)

| Message | Direction | Carries (candidate composition) |
|---|---|---|
| `CLIENT_HELLO` | client → node (per hop; hops 2–3 relayed under the forming circuit) | protocol versions offered; suite lists per context (KEM, AEAD, signature); ephemeral X25519 public key; ML-KEM-768 ciphertext encapsulated to the node's directory-published KEM key; client nonce; circuit nonce; hop role/index; the §4.5 session authorization binding |
| `NODE_HELLO` | node → client (per hop; also the signed hop ack) | selected version + suite; node ephemeral X25519 public key; node nonce; **ML-DSA-65 signature over the transcript so far**; capacity/eligibility confirmation |
| `HEARTBEAT` | bidirectional (client↔entry; adjacent-hop liveness) | AEAD-protected monotonic counter (§4.6) |
| `REKEY_SYNC` | bidirectional | epoch confirmation; no mid-circuit renegotiation in v1 — rekey derives from the handshake chain ([../architecture/data-plane.md](../architecture/data-plane.md) §4.3); epoch + 16-byte confirmation tag (codec: `stars-proto::rekey`; confirmation: `stars_crypto::hybrid::rekey_confirmation_tag`/`rekey_confirm` — IMPLEMENTED, unaudited) |
| `TEARDOWN` | either direction | reason code from the registry |
| `ERROR` | node → client | registry code; ML-DSA-65 signed; no diagnostics beyond public fields (§4.7) |

Suite selection follows [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)
§4.3: peers select the highest mutually supported version whose suites satisfy the policy floor;
unknown versions/suites fail closed; **mixed versions across hops are forbidden** — one circuit
runs one negotiated suite set end-to-end; the selection, not merely the offer, is transcript-bound.

### 4.4 Circuit setup sequence

```mermaid
sequenceDiagram
    participant Cl as Client
    participant En as Entry
    participant Mi as Middle
    participant Ex as Exit
    Cl->>En: CLIENT_HELLO hop 1 (versions, suites, KEM ct, auth binding)
    En-->>Cl: NODE_HELLO hop 1 (selection + ML-DSA-65 sig)
    Cl->>En: relayed CLIENT_HELLO hop 2
    En->>Mi: forwarded setup under circuit transcript
    Mi-->>Cl: NODE_HELLO hop 2
    Cl->>En: relayed CLIENT_HELLO hop 3
    En->>Mi: forwarded setup
    Mi->>Ex: forwarded setup
    Ex-->>Cl: NODE_HELLO hop 3 (end-to-end establishment confirmed)
```

Establishment completes when the exit's signed ack returns; per-hop keys derive via
HKDF-SHA-256 over the full transcript ([../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md) §4.2).

### 4.5 Session authorization binding (quote hash + escrow id)

- The client binds each circuit to its payment authorization: **quote hash + escrow id** plus
  an authorization-format version, carried in every `CLIENT_HELLO` and hashed into every hop's
  transcript, so a circuit cannot exist without its authorization and cannot be re-bound to a
  different session's payment.
- Each relay verifies the escrow id against **cached** settlement-plane state at setup — the one
  verification point — and never touches the chain afterwards (§4.1.3).
- Mismatches surface `SESSION_AUTH_REJECTED`, `ESCROW_ID_UNKNOWN`, `QUOTE_EXPIRED`, or
  `QUOTE_MISMATCH` (§4.7); mid-session exhaustion surfaces `ESCROW_EXHAUSTED` and triggers
  graceful teardown ([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.1).

### 4.6 Heartbeat and keepalive

A single candidate cadence serves liveness detection
([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.2), NAT maintenance, and
idle-circuit upkeep; missed heartbeats beyond the timeout window (candidate) trigger teardown
(`HEARTBEAT_TIMEOUT`) and rebuild under the kill switch. Client↔node session heartbeats are
distinct from provider→directory liveness announcements
([../architecture/control-plane.md](../architecture/control-plane.md) §4.4). The cadence is
tuned with battery and loss benchmarks before the freeze — no number is claimed now.

### 4.7 Teardown and the shared error-code registry

`TEARDOWN` erases per-hop keys and emits signed receipts exactly once
([../architecture/data-plane.md](../architecture/data-plane.md) §4.1). The codes below are the
wire- and client-relevant subset of the one registry all platforms implement; the full registry
(2000–2999 node operator API + public-RPC envelope, 3000–3999 SDK revert decoding, 9000–9999
generic) lives in [../api/errors.md](../api/errors.md) §4.2 — the only numeric source (the
numbers below are a mirror; §4.2 wins on any conflict). Wire errors are node-signed;
client-state codes never appear on the wire. Mismatch semantics per
[../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §4.5.

| Code | Name | Surface |
|---|---|---|
| 0 | OK | wire TEARDOWN reason (not an error) |
| 1001 | HANDSHAKE_VERSION_UNSUPPORTED | wire |
| 1002 | SUITE_UNSUPPORTED | wire |
| 1003 | POLICY_FLOOR_REFUSED | wire |
| 1004 | ARTIFACT_VERSION_UNSUPPORTED | wire |
| 1005 | DOWNGRADE_REFUSED | wire |
| 1010 | REPLAY_DETECTED | wire |
| 1011 | CAPACITY_EXCEEDED | wire |
| 1012 | PROVIDER_SUSPENDED | wire |
| 1013 | STAKE_FLOOR_UNSATISFIED | wire |
| 1014 | QUOTE_EXPIRED | wire |
| 1015 | SNAPSHOT_STALE | wire |
| 1016 | ANCHOR_MISMATCH | wire |
| 1017 | SIGNATURE_INVALID | wire |
| 1018 | SESSION_NOT_FOUND | wire |
| 1019 | ESCROW_INSUFFICIENT | wire |
| 1020 | MESSAGE_MALFORMED | wire |
| 1021 | FRAMING_ERROR | wire |
| 1022 | NODE_UNREACHABLE | wire |
| 1023 | CIRCUIT_SETUP_TIMEOUT | wire |
| 1024 | CIRCUIT_SETUP_REFUSED | wire |
| 1025 | AEAD_AUTH_FAILED | wire |
| 1026 | REKEY_FAILED | wire |
| 1027 | HEARTBEAT_TIMEOUT | wire |
| 1028 | CIRCUIT_EXPIRED | wire |
| 1029 | NODE_NOT_ELIGIBLE | wire |
| 1030 | SESSION_AUTH_REJECTED | wire |
| 1031 | ESCROW_ID_UNKNOWN | wire |
| 1032 | ESCROW_EXHAUSTED | wire |
| 1033 | ESCROW_LOCK_FAILED | client local |
| 1034 | QUOTE_MISMATCH | wire |
| 1035 | VOUCHER_INVALID | wire |
| 4001 | KILL_SWITCH_ENGAGED | client local |
| 4002 | TUNNEL_INTERFACE_ERROR | client local |
| 4003 | DNS_ENFORCEMENT_UNAVAILABLE | client local |
| 5001 | WALLET_DISCONNECTED | client local |
| 5002 | CHAIN_ID_MISMATCH | client local |
| 5003 | INSUFFICIENT_STV | client local |
| 5004 | WALLET_SIGNATURE_REFUSED | client local |
| 5005 | ERC1271_UNAVAILABLE | client local |

Parity rule: identical condition → identical code on every platform; parity is a release gate
([ADR-0020](../adr/0020-client-architecture.md) test requirements).

### 4.8 Version compatibility matrix policy

A maintained **compatibility matrix** (client versions × node versions × suites) is part of the
registry, test-enforced, and published per release
([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §4.3):
highest mutually supported version wins; unknown fails closed; `SOFT-DEPRECATED` suites stop
being offered but continue to verify; `REJECTED` suites are refused. Protocol bumps ship here
first, then to all clients in lockstep within a governance-set window — the slowest platform
blocks the bump for all ([ADR-0020](../adr/0020-client-architecture.md) migration requirements).

## 5. Dependencies

Directory snapshots (node KEM/identity keys, eligibility); settlement escrow state at setup;
maintained FIPS 203/204 libraries; the golden-vector test corpus; the agility suite registry.

## 6. Security assumptions

Transcript binding holds (any tampering changes derived keys); ML-DSA-65 node authentication is
unforgeable; replay windows and circuit nonces are enforced per hop; cached authorization state
is fresh within its staleness bound at setup time.

## 7. Limitations

Nothing is implemented on any wire; every size and timing constant is candidate until the
interoperability freeze, and the golden vectors do not exist yet. Registry numbers are frozen by
the canonical registry ([../api/errors.md](../api/errors.md) §4.2): only appends within a range
are permitted — numbers are never reused or renumbered.

## 8. Test requirements

Cross-platform: golden-vector conformance per client; 4-client × node interoperability matrix
per release; negative vectors (invalid ciphertext, replayed setup, strip-a-suite-component,
unknown version) — per master spec Part VI §9.5 and
[../testing/pqc-interoperability.md](../testing/pqc-interoperability.md). Error-code parity
tests; session-binding tests (circuit refused with wrong/absent escrow id); heartbeat timeout
and teardown/erasure verification ([../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** — this specification is design-canonical for v1; no client or node implements it,
and no wire bytes or golden vectors exist yet (Phase 12 / milestone M4,
[../ROADMAP.md](../ROADMAP.md)). At the codec level only, the envelope framing and the
REKEY_SYNC epoch-confirmation message are implemented (unaudited) in the node workspace; golden
vectors and the cross-platform matrix do not exist yet.

## 10. Related documents

- [overview.md](overview.md) · [tunnel-management.md](tunnel-management.md) · [kill-switch.md](kill-switch.md) ·
  [dns-protection.md](dns-protection.md) · [android.md](android.md) · [windows.md](windows.md) ·
  [linux.md](linux.md) · [ios.md](ios.md) · [wallet-integration.md](wallet-integration.md)
- [../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md) ·
  [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) ·
  [../cryptography/cryptographic-agility.md](../cryptography/cryptographic-agility.md) ·
  [../cryptography/forward-secrecy.md](../cryptography/forward-secrecy.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../routing/packet-format.md](../routing/packet-format.md) ·
  [../routing/failure-recovery.md](../routing/failure-recovery.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md) ·
  [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md)

## 11. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- WireGuard (one-spec-many-ports precedent) — https://www.wireguard.com/
- Tor specifications (circuit-extension and drift-control precedent) — https://spec.torproject.org/
- Sphinx packet format — https://arxiv.org/abs/2312.08028
