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

### 4.9 Versioning and negotiation

Two version bytes exist
([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §4.1): the
control-plane `stars_proto::PROTOCOL_VERSION` (envelope byte 1; also
`stars_crypto::hybrid::HANDSHAKE_VERSION` in handshake messages) and the data-plane
`stars_wire::PROTOCOL_VERSION` (header byte 0); both are 1 in v1.

- Fail closed: `stars_proto::envelope::unframe` carries the version unchecked so
  `stars_proto::negotiate_version` refuses it as `stars_proto::Error::HandshakeVersionUnsupported`
  (1001); the codecs refuse another version with `ProtoError::VersionUnsupported` or
  `HeaderError::UnsupportedVersion`, also 1001. No client retries at a lower version.
- Suites: `stars_crypto::registry::negotiate` per context (`Context::HopKem`, `Context::HopKdf`,
  `Context::PacketAead`; [../cryptography/cryptographic-agility.md](../cryptography/cryptographic-agility.md)
  §4.2) fails closed with `NegotiationError::UnknownSuite` or `NegotiationError::Rejected` (1002),
  `NegotiationError::PolicyFloorRefused` (1003) for below-floor offers, or `NoMutualSuite` (1002),
  and otherwise selects the highest mutually supported `ACTIVE` implemented row. The setup codec
  accepts only `KEM_X25519_PLUS_ML_KEM_768`, `KDF_HKDF_SHA256` and `AEAD_CHACHA20_POLY1305`
  (`ProtoError::SuiteUnsupported`, 1002).
- No downgrade: the ack must echo the offer; a selection outside the registry is
  `HandshakeError::SuiteUnsupported` (1002), one differing from the offer is
  `HandshakeError::DowngradeRefused` (1005), which also covers mixed hop versions (§4.3).

### 4.10 Circuit establishment

Per hop (`hop_index` < `hop_count`; 3 hops by default, 2 permitted) the §4.4 exchange rides envelope
type `stars_proto::envelope::MessageType::CircuitSetup` (3):

- `CLIENT_HELLO` is `stars_proto::hop_setup::HopSetup` (1,325 bytes, `HOP_SETUP_BYTES`), built by
  `stars_crypto::hybrid::Initiator::start(&HopSetupParams, node_ek, node_identity_commitment, rng)`;
  its fields — including `ml_kem_ek_hash` (`stars_crypto::mlkem::ek_hash` of the directory key), the
  §4.5 `quote_hash`/`escrow_id` and the 1,088-byte `ml_kem_ciphertext` — are transcript-bound.
- `NODE_HELLO` is `stars_proto::hop_setup::HopSetupAck` (`HOP_SETUP_ACK_FIXED_BYTES` = 121, plus the
  signature), built by
  `stars_crypto::hybrid::Responder::respond(&setup, node_nonce, rng, sign)`: selected suites,
  `node_identity_commitment`, `node_nonce`, `node_x25519_pk`, a 16-byte `confirm_tag`, `sig_len`
  (offset 119) and a signature over the first `HOP_SETUP_ACK_TRANSCRIPT_BYTES` (119) bytes under
  `stars_crypto::sig::SIG_CONTEXT_SETUP_ACK`. With ML-DSA-65 (`ML_DSA_65_SIGNATURE_BYTES`, 3,309)
  the body is 3,430 bytes — beyond one datagram; the §4.2 chunked transport is not in the codec.

`Initiator::complete(&ack, verify)` checks the version, that each selected suite is a registry row
equal to the offer, the directory `node_identity_commitment`
(`stars_crypto::mldsa::node_identity_commitment`), the confirmation tag in constant time, then the
signature via
`stars_crypto::mldsa::verify(vk, SIG_CONTEXT_SETUP_ACK, &ack.signed_bytes(), &ack.signature)`, and
returns the hop's `HopKeyChain`; `HopKeyChain::keys()` yields `HopKeys { forward, return_ }` of
`DirectionKeys`. Envelope types 1 and 2 carry the uncoded `stars_proto::Hello` and
`stars_proto::HelloAck` skeletons.

### 4.11 Data plane

#### 4.11.1 Fixed header

Every data packet starts with the 16-byte `stars_wire::PacketHeader` (`stars_wire::HEADER_SIZE`);
integers are big-endian.

| Offset | Size | Field | Rule |
|---|---|---|---|
| 0 | 1 | `version` | must equal `stars_wire::PROTOCOL_VERSION` (1) |
| 1 | 2 | `suite_id` | negotiated packet suite; opaque to the codec, registry-validated |
| 3 | 4 | `circuit_id` | relay-local handle from `HopSetup` |
| 7 | 1 | `hop_index` | hop whose keys and replay window authenticate this packet |
| 8 | 4 | `replay_tag` | strictly increasing per direction per hop; 0 is never valid |
| 12 | 2 | `payload_len` | ciphertext body length, at most `stars_wire::MAX_PAYLOAD` (1400) |
| 14 | 2 | `padding_len` | padding inside this layer; carried opaquely |

`PacketHeader::decode` fails closed in the precedence length (`HeaderError::InvalidLength`), version
(`HeaderError::UnsupportedVersion`), payload (`HeaderError::PayloadTooLarge`); the widths are
candidate ([../routing/packet-format.md](../routing/packet-format.md) §4.1).
`stars_crypto::onion::layer_aad` binds the header as associated data with a direction byte
(`Direction::Forward` = 1, `Direction::Return` = 2); a header is never acted on before its layer
authenticates.

#### 4.11.2 Onion layer framing

A layer is `header || ciphertext || tag`. The AEAD body, framed by
`stars_wire::onion::encode_layer_body`, is `hop_hint (18) || inner_len (2) || padding_len (2) ||
inner || padding` (`LAYER_FIXED_BYTES` = 22); the all-zero `HopHint` is `HopHint::DELIVER`.
`decode_layer_body` fails closed: `OnionFrameError::Truncated` below 22 bytes,
`OnionFrameError::LengthMismatch` when declared lengths do not consume the buffer exactly.
`stars_crypto::onion::PER_HOP_OVERHEAD` (54 bytes) makes `stars_crypto::onion::max_payload(3)` =
1,238 the tunnel-MTU bound ([../architecture/data-plane.md](../architecture/data-plane.md) §4.4).

`stars_crypto::onion::seal_onion(payload, &[LayerSpec], direction)` wraps exit-first with the nonce
`stars_crypto::onion::layer_nonce(&keys.nonce_prefix, replay_tag)` under ChaCha20-Poly1305.
`peel_onion(packet, &DirectionKeys, direction, &mut ReplayWindow)` runs header decode, the length
check (`OnionError::PayloadLengthMismatch`), AEAD open (`OnionError::AuthenticationFailed`), body
decode (`OnionError::BodyMalformed`) and only then `ReplayWindow::check_and_accept`
(`OnionError::ReplayDetected`). Authenticating before the replay check deviates from the step order of
[../routing/onion-routing.md](../routing/onion-routing.md) §4.3 so an unauthenticated sender cannot
slide the window; a failed packet is still dropped, never forwarded.

#### 4.11.3 Replay tags, payload and padding

`replay_tag` starts at 1 and increases strictly per direction per hop; `stars_crypto::replay::ReplayWindow`
(`WINDOW` = 128) rejects 0, anything below the window and anything already seen (`REPLAY_DETECTED`,
1010). Payload beyond `max_payload(hops)` is refused at seal (`OnionError::PayloadTooLarge`) and never
reaches the wire. Padding is per layer with an explicit length, carried verbatim and unchecked by the
codec; its volume follows the profile of
[../routing/traffic-obfuscation.md](../routing/traffic-obfuscation.md).

### 4.12 Rekey

`HopKeyChain::advance` sets `prk' = HKDF-Extract(REKEY_SALT, prk)`, increments the epoch, erases the
old key and returns the new `HopKeys` ([../architecture/data-plane.md](../architecture/data-plane.md)
§4.3). A confirmation is valid only for exactly `chain.epoch() + 1`; any other epoch is
`HandshakeError::ConfirmationFailed` before any tag comparison and surfaces as `REKEY_FAILED` (1026).

The sender computes `stars_crypto::hybrid::rekey_confirmation_tag(&chain)` **before** advancing,
sends `stars_proto::rekey::RekeySync { circuit_id, epoch, confirm_tag }` (28 bytes,
`REKEY_SYNC_BYTES`, in envelope type `MessageType::RekeySync`), then calls `advance`. The receiver
decodes, checks `circuit_id` against its live circuits, calls
`rekey_confirm(&chain, epoch, &tag)` and advances only on `Ok`; the tag is bound to the next epoch
(`REKEY_CONFIRM_INFO`), so a replayed `RekeySync` fails and the circuit is torn down (1026).

### 4.13 Teardown

A client close sends envelope type `MessageType::Teardown` (6) with the skeleton body
`stars_proto::Teardown { circuit_id, reason_code }` and reason 0 (`OK`, §4.7) once per circuit, then
erases every `HopKeyChain` and `DirectionKeys` and keeps the kill switch engaged until a replacement
exists ([kill-switch.md](kill-switch.md)). A node `TEARDOWN` reason or signed `ERROR` (§4.3) is final:
the client never reuses the `circuit_id` or `circuit_nonce` and rebuilds under the kill switch
([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.2). Key erasure and exactly-once
receipts are node obligations ([../architecture/data-plane.md](../architecture/data-plane.md) §4.1);
the client sends `TEARDOWN` at most once per circuit and accepts `SESSION_NOT_FOUND` (1018) to a late
`TEARDOWN` without retrying. Unknown reason codes pass through as raw numbers
([../api/errors.md](../api/errors.md) §4.1).

### 4.14 Error handling

Codes are the canonical numbers of [../api/errors.md](../api/errors.md) §4.2 (mirror in §4.7).
Data-plane failures are observed locally, since relays drop packets without per-packet errors; a
node-originated `ERROR` must verify under the node's ML-DSA-65 key before its code is acted on.

| Client-observable failure | Implementing symbol | Code | Required behaviour |
|---|---|---|---|
| Version unknown (either plane) | `stars_proto::Error::HandshakeVersionUnsupported`, `ProtoError::VersionUnsupported`, `HeaderError::UnsupportedVersion` | 1001 | Abort or drop; never retry at a lower version |
| Suite unknown, rejected or no mutual suite | `NegotiationError::UnknownSuite`, `NegotiationError::Rejected`, `NegotiationError::NoMutualSuite`, `HandshakeError::SuiteUnsupported` | 1002 | Abort; never substitute a suite the node did not select |
| Below-floor (classical-only) offer | `HandshakeError::PolicyFloorRefused` | 1003 | Refuse silently; reselect a node |
| Ack selects an unoffered suite | `HandshakeError::DowngradeRefused` | 1005 | Discard the ack; derive no keys from it |
| Envelope truncated, misaligned or length-inconsistent | `EnvelopeError::Truncated`, `EnvelopeError::BadAlignment`, `EnvelopeError::LengthMismatch` | 1021 | Drop the frame; never re-parse with padding stripped |
| Unknown envelope type, body parse failure, trailing bytes, oversized signature, malformed or non-contributory key material | `EnvelopeError::UnknownMessageType`, `ProtoError::TrailingBytes`, `ProtoError::SignatureTooLarge`, `HandshakeError::Malformed`, `HandshakeError::NonContributoryShare`, `HandshakeError::Kem` | 1020 | Drop or refuse; count as a protocol violation |
| Wrong encapsulation key or identity commitment | `HandshakeError::EkHashMismatch` (relay), `HandshakeError::Malformed` (client) | 1024 / 1020 | Refuse the hop; refresh the directory snapshot |
| Confirmation tag mismatch | `HandshakeError::ConfirmationFailed` | 1025 (handshake) / 1026 (rekey) | Refuse the ack, or do not advance the chain; tear down |
| Invalid node signature | `HandshakeError::Signature` | 1017 | Treat the node as unauthenticated; do not reconnect |
| Replayed packet | `OnionError::ReplayDetected` | 1010 | Drop; never advance state; rebuild if persistent |
| AEAD failure, length mismatch or oversized payload | `OnionError::AuthenticationFailed`, `OnionError::PayloadLengthMismatch`, `HeaderError::InvalidLength`, `HeaderError::PayloadTooLarge` | 1025 / 1021 | Drop; never act on decoded fields; at seal reduce the tunnel MTU |
| Setup deadline, refusal, heartbeat timeout, expiry | Signed `ERROR` or `TEARDOWN` reason | 1023, 1024, 1027, 1028 | Rebuild under the kill switch (§4.6, §4.7) |

### 4.15 Security requirements for implementers

- No key logging: `DirectionKeys` and `HopKeyChain` redact their debug output and zeroize on drop;
  ports must too, and never serialise keys, shared secrets or the chain seed.
- No nonce reuse: the layer nonce is `nonce_prefix || replay_tag` and `seal_onion` keeps no sender
  state, so a reused `replay_tag` is a true nonce reuse that only the receiver's window catches. Keep
  a strictly increasing counter per direction per epoch.
- Verify before payload: `PacketHeader::decode` only parses; nothing derived from a header or hop
  hint is acted on, and no plaintext reaches the tunnel device, before the owning layer
  authenticates. The ack's `confirm_tag` and signature are verified before any packet key is used.
- Fail closed on unknown suites and versions via `stars_crypto::registry::lookup` and the policy
  floor (`stars_crypto::registry::context_requires_pq`); there is no fallback suite.
- Compare `confirm_tag` and rekey tags in constant time; verify ML-DSA-65 only through the FIPS 204
  library, and draw nonces and ephemeral keys from a CSPRNG.
- Erase all per-circuit keys on teardown and keep the kill switch engaged until a new circuit exists.

### 4.16 Interop test vectors

The golden vectors of §4.1 do not exist yet; these Rust suites are the executable reference each
native port must reproduce ([../adr/0020-client-architecture.md](../adr/0020-client-architecture.md)
test requirements, [../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)).

- `stars-wire/tests/wire_props.rs`: 16-byte, 16-aligned header; byte-exact canonical encoding; decode
  precedence length, version, payload; other versions and `payload_len` above 1400 fail closed at
  construction, encode and decode; `padding_len` and `suite_id` opaque; layer constants 18 and 22;
  declared lengths must consume the body exactly; in-order peeling only.
- `stars-crypto/tests/hybrid_negative.rs`: tampered, all-zero and all-`0xff` ML-KEM ciphertexts never
  yield a shared secret; tampered X25519 keys, a wrong suite, encapsulation-key hash or version are
  refused before key derivation; circuit-binding fields are transcript-bound; classical-only offers
  and unoffered-suite acks are refused; confirm-tag corruption at every byte and bit, and tampered or
  missing ML-DSA-65 signatures (wrong key or context), fail; reflected or replayed messages cannot
  complete a handshake; packet keys reject replayed and misdirected packets; sender-side nonce reuse
  is caught by the receiver window; rekey replay and epoch reuse are rejected; every truncation
  prefix is rejected.
- `stars-proto/tests/proto_roundtrip.rs`: envelope round-trips per message type; type codes 1–7 are
  contiguous and never renumbered; an unknown type is an error, never a panic; an unknown version is
  carried, then refused by negotiation; truncation and trailing-byte rules hold; `HopSetup`,
  `HopSetupAck` and `RekeySync` round-trip every field; suite mismatch and oversized signatures fail
  closed; rekey confirmation is epoch-bound and replay is rejected; encoding is deterministic;
  registry names and codes match [../api/errors.md](../api/errors.md) §4.2.
- `stars-crypto/tests/registry_conformance.rs`: the registry table and policy floor match
  [../cryptography/cryptographic-agility.md](../cryptography/cryptographic-agility.md); unknown or
  wrong-context identifiers fail closed; the highest mutual suite wins regardless of offer order; an
  empty intersection is an error; error codes are decimal only and collide with no suite identifier
  except the recorded `0x0401` = 1025 case.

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
