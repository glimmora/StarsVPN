//! Roundtrip and fail-closed tests for every stars-proto codec: the canonical
//! control-plane envelope (`stars_proto::envelope`), the per-hop handshake
//! messages (`stars_proto::hop_setup`), the `REKEY_SYNC` body
//! (`stars_proto::rekey`) and the shared error registry (`stars_proto::Error`).
//!
//! These are integration tests: they use only the public API of the crate and,
//! for the rekey anti-replay logic, the public API of `stars_crypto::hybrid`
//! (already a dependency of this crate). No new dependencies.
//!
//! Conventions: expected successes are `expect`ed with a reason; expected
//! failures are matched with `matches!` / `assert_eq!` on the `Err` value and
//! are never `unwrap`ed.

use stars_crypto::aead::AEAD_CHACHA20_POLY1305;
use stars_crypto::hybrid::{rekey_confirm, rekey_confirmation_tag, HandshakeError, HopKeyChain};
use stars_crypto::kdf::KDF_HKDF_SHA256;
use stars_crypto::kem::{KEM_X25519_PLUS_ML_KEM_768, ML_KEM_768_CIPHERTEXT_BYTES};
use stars_proto::envelope::{
    frame, unframe, Envelope, EnvelopeError, MessageType, ALIGNMENT, HEADER_BYTES, MAX_BODY_BYTES,
};
use stars_proto::hop_setup::{
    HopSetup, HopSetupAck, ProtoError, HOP_SETUP_ACK_FIXED_BYTES, HOP_SETUP_ACK_TRANSCRIPT_BYTES,
    HOP_SETUP_BYTES, MAX_SIGNATURE_BYTES,
};
use stars_proto::rekey::{RekeySync, REKEY_SYNC_BYTES};
use stars_proto::{negotiate_version, Error, PROTOCOL_VERSION};

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

/// A byte pattern with no repeat within 256 bytes, so two same-width fields
/// that were swapped (or dropped) during encoding decode as different values.
fn pattern(len: usize, seed: u8) -> Vec<u8> {
    (0..len)
        .map(|index| seed.wrapping_add(u8::try_from(index % 251).expect("below 251")))
        .collect()
}

fn pattern_array<const N: usize>(seed: u8) -> [u8; N] {
    let mut out = [0u8; N];
    for (index, byte) in out.iter_mut().enumerate() {
        *byte = seed.wrapping_add(u8::try_from(index % 251).expect("below 251"));
    }
    out
}

/// Every `MessageType` this build knows, discovered through the public
/// `from_u8` mapping (never hardcoded), in code order.
fn known_message_types() -> Vec<MessageType> {
    (0..=u8::MAX).filter_map(MessageType::from_u8).collect()
}

fn patterned_setup() -> HopSetup {
    HopSetup {
        version: PROTOCOL_VERSION,
        kem_suite: KEM_X25519_PLUS_ML_KEM_768,
        kdf_suite: KDF_HKDF_SHA256,
        aead_suite: AEAD_CHACHA20_POLY1305,
        hop_index: 1,
        hop_count: 3,
        circuit_id: 0x0102_0304,
        circuit_nonce: pattern_array(0x11),
        client_identity_commitment: pattern_array(0x31),
        ml_kem_ek_hash: pattern_array(0x51),
        client_nonce: pattern_array(0x71),
        client_x25519_pk: pattern_array(0x91),
        quote_hash: pattern_array(0xb1),
        escrow_id: pattern_array(0xd1),
        ml_kem_ciphertext: pattern_array(0xf1),
    }
}

fn patterned_ack(signature_len: usize) -> HopSetupAck {
    HopSetupAck {
        version: PROTOCOL_VERSION,
        kem_suite: KEM_X25519_PLUS_ML_KEM_768,
        kdf_suite: KDF_HKDF_SHA256,
        aead_suite: AEAD_CHACHA20_POLY1305,
        node_identity_commitment: pattern_array(0x21),
        node_nonce: pattern_array(0x41),
        node_x25519_pk: pattern_array(0x61),
        confirm_tag: pattern_array(0x81),
        signature: pattern(signature_len, 0xa1),
    }
}

fn patterned_sync() -> RekeySync {
    RekeySync {
        circuit_id: 0x0a0b_0c0d,
        epoch: 7,
        confirm_tag: pattern_array(0xc1),
    }
}

/// A hop key chain seeded from `seed` (a stand-in for the handshake's
/// `combine` output) — the input to the rekey confirmation logic.
fn key_chain(seed: u8, hop_index: u8) -> HopKeyChain {
    HopKeyChain::new([seed; 32].into(), hop_index)
}

fn all_registry_errors() -> [Error; 31] {
    [
        Error::HandshakeVersionUnsupported,
        Error::SuiteUnsupported,
        Error::PolicyFloorRefused,
        Error::ArtifactVersionUnsupported,
        Error::DowngradeRefused,
        Error::ReplayDetected,
        Error::CapacityExceeded,
        Error::ProviderSuspended,
        Error::StakeFloorUnsatisfied,
        Error::QuoteExpired,
        Error::SnapshotStale,
        Error::AnchorMismatch,
        Error::SignatureInvalid,
        Error::SessionNotFound,
        Error::EscrowInsufficient,
        Error::MessageMalformed,
        Error::FramingError,
        Error::NodeUnreachable,
        Error::CircuitSetupTimeout,
        Error::CircuitSetupRefused,
        Error::AeadAuthFailed,
        Error::RekeyFailed,
        Error::HeartbeatTimeout,
        Error::CircuitExpired,
        Error::NodeNotEligible,
        Error::SessionAuthRejected,
        Error::EscrowIdUnknown,
        Error::EscrowExhausted,
        Error::EscrowLockFailed,
        Error::QuoteMismatch,
        Error::VoucherInvalid,
    ]
}

/// A rendered error must be non-empty and must not be a placeholder.
fn assert_no_placeholder(text: &str, what: &str) {
    assert!(!text.is_empty(), "{what} renders empty");
    let lowered = text.to_ascii_lowercase();
    assert!(
        !lowered.contains("todo") && !lowered.contains("placeholder"),
        "{what} contains a placeholder: {text}"
    );
}

// ---------------------------------------------------------------------------
// 1. Envelope roundtrip for every message type
// ---------------------------------------------------------------------------

#[test]
fn envelope_roundtrip_for_every_message_type() {
    let types = known_message_types();
    assert_eq!(
        types.len(),
        7,
        "client-protocol §4.3 defines seven message types"
    );
    // Body lengths around the 16-byte alignment grid: empty, exactly filling
    // the first block's body room (12), one past it, and multi-block bodies.
    let lengths = [0usize, 1, 11, 12, 13, 15, 16, 27, 28, 100, 5000];
    for message_type in &types {
        for &len in &lengths {
            let body = pattern(len, message_type.code());
            let framed = frame(*message_type, PROTOCOL_VERSION, &body)
                .expect("body fits the u16 length field");
            // Fixed layout: type, version, big-endian unpadded length, body,
            // then zero padding up to the alignment grid.
            assert_eq!(framed[0], message_type.code());
            assert_eq!(framed[1], PROTOCOL_VERSION);
            let expected_len = u16::try_from(len).expect("fits").to_be_bytes();
            assert_eq!(&framed[2..HEADER_BYTES], &expected_len);
            assert_eq!(&framed[HEADER_BYTES..HEADER_BYTES + len], &body[..]);
            assert!(framed[HEADER_BYTES + len..].iter().all(|&byte| byte == 0));
            assert_eq!(framed.len() % ALIGNMENT, 0);
            assert!(framed.len() >= ALIGNMENT);
            assert_eq!(
                framed.len(),
                (HEADER_BYTES + len).div_ceil(ALIGNMENT) * ALIGNMENT
            );

            let (envelope, decoded) = unframe(&framed).expect("a well-formed frame unframes");
            assert_eq!(
                envelope,
                Envelope {
                    message_type: message_type.code(),
                    version: PROTOCOL_VERSION,
                    length: u16::try_from(len).expect("fits"),
                }
            );
            assert_eq!(envelope.known_message_type(), Some(*message_type));
            assert_eq!(decoded, &body[..]);
            // Framing is the exact inverse of unframing.
            let known = envelope.known_message_type().expect("known after unframe");
            assert_eq!(frame(known, envelope.version, decoded), Ok(framed));
        }
    }
}

#[test]
fn envelope_carries_each_binary_codec_body() {
    // CircuitSetup (3) carries both handshake directions and RekeySync (5)
    // the epoch confirmation. The remaining types have no canonical body
    // codec in this crate yet (the skeleton types of lib.rs are
    // format-agnostic by design).
    let setup = patterned_setup();
    let framed = frame(MessageType::CircuitSetup, PROTOCOL_VERSION, &setup.encode())
        .expect("1,325 bytes fit the envelope");
    let (envelope, body) = unframe(&framed).expect("unframes");
    assert_eq!(
        envelope.known_message_type(),
        Some(MessageType::CircuitSetup)
    );
    assert_eq!(usize::from(envelope.length), HOP_SETUP_BYTES);
    assert_eq!(HopSetup::decode(body), Ok(setup));

    let ack = patterned_ack(3309);
    let encoded = ack.encode().expect("encodes");
    let framed = frame(MessageType::CircuitSetup, PROTOCOL_VERSION, &encoded).expect("fits");
    let (envelope, body) = unframe(&framed).expect("unframes");
    assert_eq!(
        envelope.known_message_type(),
        Some(MessageType::CircuitSetup)
    );
    assert_eq!(usize::from(envelope.length), encoded.len());
    assert_eq!(HopSetupAck::decode(body), Ok(ack));

    let sync = patterned_sync();
    let framed = frame(MessageType::RekeySync, PROTOCOL_VERSION, &sync.encode()).expect("fits");
    let (envelope, body) = unframe(&framed).expect("unframes");
    assert_eq!(envelope.known_message_type(), Some(MessageType::RekeySync));
    assert_eq!(usize::from(envelope.length), REKEY_SYNC_BYTES);
    assert_eq!(RekeySync::decode(body), Ok(sync));
}

#[test]
fn envelope_body_beyond_u16_is_refused_at_frame_time() {
    let oversized = vec![0u8; MAX_BODY_BYTES + 1];
    assert_eq!(
        frame(MessageType::CircuitSetup, PROTOCOL_VERSION, &oversized).err(),
        Some(EnvelopeError::BodyTooLarge)
    );
    // The largest body still frames and roundtrips.
    let biggest = vec![0xabu8; MAX_BODY_BYTES];
    let framed =
        frame(MessageType::CircuitSetup, PROTOCOL_VERSION, &biggest).expect("fits exactly");
    let (envelope, body) = unframe(&framed).expect("unframes");
    assert_eq!(usize::from(envelope.length), MAX_BODY_BYTES);
    assert_eq!(body, &biggest[..]);
}

#[test]
fn message_type_codes_are_contiguous_and_never_renumbered() {
    let types = known_message_types();
    let codes: Vec<u8> = types
        .iter()
        .map(|message_type| message_type.code())
        .collect();
    // "Values are never reused or renumbered" (envelope.rs): v1 is 1..=7.
    assert_eq!(codes, (1..=7).collect::<Vec<u8>>());
    for (index, message_type) in types.iter().enumerate() {
        assert_eq!(message_type.code(), u8::try_from(index + 1).expect("fits"));
        assert_eq!(
            MessageType::from_u8(message_type.code()),
            Some(*message_type)
        );
    }
    // A hand-built header with an unknown type byte reports no known type
    // (only possible when built by hand: `unframe` refuses such frames).
    for unknown in [0u8, 8, 0x7f, 0x80, 0xff] {
        assert_eq!(MessageType::from_u8(unknown), None);
        let hand_built = Envelope {
            message_type: unknown,
            version: PROTOCOL_VERSION,
            length: 0,
        };
        assert_eq!(hand_built.known_message_type(), None);
    }
}

// ---------------------------------------------------------------------------
// 2. Unknown message type / unknown version
// ---------------------------------------------------------------------------

#[test]
fn unknown_message_type_is_an_error_never_a_panic() {
    let known: Vec<u8> = known_message_types().iter().map(|t| t.code()).collect();
    let template = frame(MessageType::Heartbeat, PROTOCOL_VERSION, &[1, 2, 3]).expect("frames");
    // Every type byte this build does not know — the full u8 range, which
    // includes the boundaries 0x7F, 0x80 and 0xFF.
    for unknown in 0..=u8::MAX {
        if known.contains(&unknown) {
            continue;
        }
        let mut forged = template.clone();
        forged[0] = unknown;
        assert!(
            matches!(
                unframe(&forged),
                Err(EnvelopeError::UnknownMessageType(byte)) if byte == unknown
            ),
            "type byte {unknown:#04x} must fail closed with its own value"
        );
        // Refused before the length field is even looked at.
        let mut unknown_frame = frame(MessageType::Error, 9, &[]).expect("frames");
        unknown_frame[0] = unknown;
        assert!(matches!(
            unframe(&unknown_frame),
            Err(EnvelopeError::UnknownMessageType(_))
        ));
    }
    for boundary in [0x7fu8, 0x80, 0xff] {
        assert_eq!(MessageType::from_u8(boundary), None);
    }
}

#[test]
fn unknown_version_is_carried_then_refused_by_negotiation() {
    // The envelope deliberately carries the version byte unchecked so an
    // unknown version reaches `negotiate_version` and is refused with the
    // right registry code (envelope.rs, "Canonical form"). Assert both halves.
    let supported = [PROTOCOL_VERSION];
    for version in [0u8, 2, 0x7f, 0x80, 0xff] {
        assert_ne!(version, PROTOCOL_VERSION);
        let framed = frame(MessageType::ClientHello, version, b"hello").expect("frames");
        let (envelope, body) = unframe(&framed).expect("the envelope itself is well formed");
        assert_eq!(envelope.version, version);
        assert_eq!(body, b"hello");
        assert_eq!(
            negotiate_version(&[version], &supported),
            Err(Error::HandshakeVersionUnsupported)
        );
        // An offer that merely contains an unknown value still negotiates the
        // known one (highest mutually supported wins).
        assert_eq!(
            negotiate_version(&[version, PROTOCOL_VERSION], &supported),
            Ok(PROTOCOL_VERSION)
        );
    }
    // The bodies that carry their own version byte fail closed at decode.
    for version in [0u8, 2, 0x7f, 0x80, 0xff] {
        let mut forged = patterned_setup().encode();
        forged[0] = version;
        assert!(matches!(
            HopSetup::decode(&forged),
            Err(ProtoError::VersionUnsupported)
        ));
        let mut ack = patterned_ack(16).encode().expect("encodes");
        ack[0] = version;
        assert!(matches!(
            HopSetupAck::decode(&ack),
            Err(ProtoError::VersionUnsupported)
        ));
    }
    // `RekeySync` has no version field of its own (the envelope carries it):
    // the body decodes regardless, so the handler must check
    // `envelope.version` — documented behaviour, asserted here.
    let framed = frame(MessageType::RekeySync, 0xff, &patterned_sync().encode()).expect("frames");
    let (envelope, body) = unframe(&framed).expect("unframes");
    assert_eq!(envelope.version, 0xff);
    assert_eq!(RekeySync::decode(body), Ok(patterned_sync()));
}

// ---------------------------------------------------------------------------
// 3./4. Truncation and trailing bytes
// ---------------------------------------------------------------------------

#[test]
fn truncated_envelope_is_rejected_at_every_prefix_length() {
    let large_body = patterned_setup().encode();
    let frames = [
        frame(MessageType::Heartbeat, PROTOCOL_VERSION, &[1, 2, 3, 4]).expect("frames"),
        frame(MessageType::CircuitSetup, PROTOCOL_VERSION, &large_body).expect("frames"),
    ];
    for framed in &frames {
        for prefix in 0..framed.len() {
            let result = unframe(&framed[..prefix]);
            if prefix < HEADER_BYTES {
                assert_eq!(
                    result.err(),
                    Some(EnvelopeError::Truncated),
                    "prefix {prefix} of {}",
                    framed.len()
                );
            } else {
                // Longer prefixes fail on the alignment grid or on the declared
                // length exceeding the body region — never on the (still
                // valid) type byte, and never successfully.
                assert!(
                    matches!(
                        result,
                        Err(EnvelopeError::BadAlignment) | Err(EnvelopeError::LengthMismatch)
                    ),
                    "prefix {prefix} of {} yielded {result:?}",
                    framed.len()
                );
            }
        }
        // The complete frame decodes, so the prefixes above were meaningful.
        let expected_len = u16::from_be_bytes([framed[2], framed[3]]);
        assert_eq!(
            unframe(framed).map(|(envelope, _)| envelope.length),
            Ok(expected_len)
        );
    }
}

#[test]
fn handshake_and_rekey_bodies_are_rejected_at_every_prefix_length() {
    let setup = patterned_setup().encode();
    for prefix in 0..setup.len() {
        assert_eq!(
            HopSetup::decode(&setup[..prefix]).err(),
            Some(ProtoError::Truncated),
            "HopSetup prefix {prefix}"
        );
    }
    let ack = patterned_ack(64).encode().expect("encodes");
    for prefix in 0..ack.len() {
        assert_eq!(
            HopSetupAck::decode(&ack[..prefix]).err(),
            Some(ProtoError::Truncated),
            "HopSetupAck prefix {prefix}"
        );
    }
    let sync = patterned_sync().encode();
    for prefix in 0..sync.len() {
        assert_eq!(
            RekeySync::decode(&sync[..prefix]).err(),
            Some(ProtoError::Truncated),
            "RekeySync prefix {prefix}"
        );
    }
}

#[test]
fn trailing_bytes_after_a_valid_envelope_follow_the_documented_rules() {
    let framed = frame(MessageType::Heartbeat, PROTOCOL_VERSION, &[1, 2, 3, 4]).expect("frames");
    assert_eq!(framed.len(), ALIGNMENT);

    // (a) 1..=15 trailing bytes break the 16-byte grid: BadAlignment, even
    //     when the bytes are zero.
    for extra in 1..ALIGNMENT {
        let mut trailing = framed.clone();
        trailing.resize(trailing.len() + extra, 0);
        assert_eq!(
            unframe(&trailing).err(),
            Some(EnvelopeError::BadAlignment),
            "{extra} trailing bytes"
        );
    }

    // (b) A whole extra block of ZERO bytes is accepted: `unframe` treats the
    //     entire buffer as one frame and only requires the bytes beyond
    //     `length` to be zero (envelope.rs, `unframe`). This is the safe
    //     choice because the frame boundary is supplied by the datagram /
    //     chunk-reassembly transport, never inferred from the bytes, and
    //     every body codec refuses a body longer than its fixed width (see
    //     (e)), so absorbed padding cannot smuggle body bytes past a decoder.
    //     The cost is that `frame`'s *minimal* padding is not enforced at
    //     decode (reported as a gap: the "exactly one byte string per
    //     triple" canonical-form claim is not checked by `unframe`).
    let mut padded = framed.clone();
    padded.resize(padded.len() + ALIGNMENT, 0);
    let (envelope, body) = unframe(&padded).expect("zero padding beyond the body is accepted");
    assert_eq!(envelope.length, 4);
    assert_eq!(body, &[1, 2, 3, 4][..]);

    // (c) Trailing bytes that are not zero are LengthMismatch, whether they
    //     sit inside the original padding or in an extra block.
    let mut dirty = framed.clone();
    dirty[ALIGNMENT - 1] = 0x01;
    assert_eq!(unframe(&dirty).err(), Some(EnvelopeError::LengthMismatch));
    let mut dirty_block = padded;
    dirty_block[ALIGNMENT] = 0x01;
    assert_eq!(
        unframe(&dirty_block).err(),
        Some(EnvelopeError::LengthMismatch)
    );

    // (d) A second valid frame appended is not zero padding: rejected. The
    //     envelope never decodes a concatenation of frames from one buffer.
    let second = frame(MessageType::Teardown, PROTOCOL_VERSION, &[9]).expect("frames");
    let mut concatenated = framed;
    concatenated.extend_from_slice(&second);
    assert_eq!(
        unframe(&concatenated).err(),
        Some(EnvelopeError::LengthMismatch)
    );

    // (e) The body codecs are stricter than the envelope: any byte beyond the
    //     fixed width is TrailingBytes, zero or not.
    let mut setup_trailing = patterned_setup().encode().to_vec();
    setup_trailing.push(0);
    assert_eq!(
        HopSetup::decode(&setup_trailing).err(),
        Some(ProtoError::TrailingBytes)
    );
    let mut ack_trailing = patterned_ack(8).encode().expect("encodes");
    ack_trailing.push(0);
    assert_eq!(
        HopSetupAck::decode(&ack_trailing).err(),
        Some(ProtoError::TrailingBytes)
    );
    let mut sync_trailing = patterned_sync().encode().to_vec();
    sync_trailing.push(0);
    assert_eq!(
        RekeySync::decode(&sync_trailing).err(),
        Some(ProtoError::TrailingBytes)
    );
}

#[test]
fn every_envelope_error_variant_is_reachable_from_the_api() {
    // Guards the error registry of the envelope: each variant is not only
    // constructible but actually produced by frame/unframe on bad input.
    let framed = frame(MessageType::Heartbeat, PROTOCOL_VERSION, &[1, 2, 3]).expect("frames");
    assert_eq!(
        unframe(&framed[..HEADER_BYTES - 1]).err(),
        Some(EnvelopeError::Truncated)
    );
    assert_eq!(unframe(&[]).err(), Some(EnvelopeError::Truncated));
    let mut misaligned = framed.clone();
    misaligned.push(0);
    assert_eq!(
        unframe(&misaligned).err(),
        Some(EnvelopeError::BadAlignment)
    );
    let mut dirty_padding = framed;
    dirty_padding[ALIGNMENT - 1] = 0x7f;
    assert_eq!(
        unframe(&dirty_padding).err(),
        Some(EnvelopeError::LengthMismatch)
    );
    let mut unknown = frame(MessageType::Error, 1, &[]).expect("frames");
    unknown[0] = 0x80;
    assert_eq!(
        unframe(&unknown).err(),
        Some(EnvelopeError::UnknownMessageType(0x80))
    );
    let oversized = vec![0u8; MAX_BODY_BYTES + 1];
    assert_eq!(
        frame(MessageType::Error, 1, &oversized).err(),
        Some(EnvelopeError::BodyTooLarge)
    );
}

// ---------------------------------------------------------------------------
// 5. hop_setup
// ---------------------------------------------------------------------------

#[test]
fn hop_setup_initiator_roundtrip_preserves_every_field() {
    let setup = patterned_setup();
    let bytes = setup.encode();
    assert_eq!(bytes.len(), HOP_SETUP_BYTES);
    let decoded = HopSetup::decode(&bytes).expect("a well-formed HopSetup decodes");
    // Field by field, so a swapped or dropped field names itself on failure.
    assert_eq!(decoded.version, setup.version);
    assert_eq!(decoded.kem_suite, setup.kem_suite);
    assert_eq!(decoded.kdf_suite, setup.kdf_suite);
    assert_eq!(decoded.aead_suite, setup.aead_suite);
    assert_eq!(decoded.hop_index, setup.hop_index);
    assert_eq!(decoded.hop_count, setup.hop_count);
    assert_eq!(decoded.circuit_id, setup.circuit_id);
    assert_eq!(decoded.circuit_nonce, setup.circuit_nonce);
    assert_eq!(
        decoded.client_identity_commitment,
        setup.client_identity_commitment
    );
    assert_eq!(decoded.ml_kem_ek_hash, setup.ml_kem_ek_hash);
    assert_eq!(decoded.client_nonce, setup.client_nonce);
    assert_eq!(decoded.client_x25519_pk, setup.client_x25519_pk);
    assert_eq!(decoded.quote_hash, setup.quote_hash);
    assert_eq!(decoded.escrow_id, setup.escrow_id);
    assert_eq!(decoded.ml_kem_ciphertext, setup.ml_kem_ciphertext);
    assert_eq!(decoded, setup);
    // Golden layout (the transcript is computed over these exact bytes).
    assert_eq!(&bytes[1..3], &KEM_X25519_PLUS_ML_KEM_768.to_be_bytes());
    assert_eq!(&bytes[3..5], &KDF_HKDF_SHA256.to_be_bytes());
    assert_eq!(&bytes[5..7], &AEAD_CHACHA20_POLY1305.to_be_bytes());
    assert_eq!(&bytes[9..13], &setup.circuit_id.to_be_bytes());
    assert_eq!(&bytes[141..173], &setup.client_x25519_pk[..]);
    assert_eq!(&bytes[237..], &setup.ml_kem_ciphertext[..]);
    assert_eq!(237 + ML_KEM_768_CIPHERTEXT_BYTES, HOP_SETUP_BYTES);
}

#[test]
fn hop_setup_ack_responder_roundtrip_preserves_every_field() {
    for signature_len in [0usize, 1, 64, 3309, MAX_SIGNATURE_BYTES] {
        let ack = patterned_ack(signature_len);
        let bytes = ack.encode().expect("within the signature bound");
        assert_eq!(bytes.len(), HOP_SETUP_ACK_FIXED_BYTES + signature_len);
        let declared = u16::try_from(signature_len).expect("bounded by MAX_SIGNATURE_BYTES");
        assert_eq!(
            &bytes[HOP_SETUP_ACK_TRANSCRIPT_BYTES..HOP_SETUP_ACK_FIXED_BYTES],
            &declared.to_be_bytes()
        );
        // The signed prefix is exactly `transcript_bytes`.
        assert_eq!(
            &bytes[..HOP_SETUP_ACK_TRANSCRIPT_BYTES],
            &ack.transcript_bytes()
        );

        let decoded = HopSetupAck::decode(&bytes).expect("a well-formed ack decodes");
        assert_eq!(decoded.version, ack.version);
        assert_eq!(decoded.kem_suite, ack.kem_suite);
        assert_eq!(decoded.kdf_suite, ack.kdf_suite);
        assert_eq!(decoded.aead_suite, ack.aead_suite);
        assert_eq!(
            decoded.node_identity_commitment,
            ack.node_identity_commitment
        );
        assert_eq!(decoded.node_nonce, ack.node_nonce);
        assert_eq!(decoded.node_x25519_pk, ack.node_x25519_pk);
        assert_eq!(decoded.confirm_tag, ack.confirm_tag);
        assert_eq!(decoded.signature, ack.signature);
        assert_eq!(decoded, ack);
        assert_eq!(&bytes[HOP_SETUP_ACK_FIXED_BYTES..], &ack.signature[..]);
        assert_eq!(
            &bytes[103..119],
            &ack.confirm_tag[..],
            "the confirmation tag sits at offset 103"
        );
    }
}

#[test]
fn suite_mismatch_is_rejected_fail_closed() {
    // v1 has exactly one registry identifier per context, so an ack that does
    // not echo the offer's suite cannot carry a valid id for that context and
    // is refused as SuiteUnsupported at decode — in both directions.
    let setup = patterned_setup();
    let ack = patterned_ack(16);
    for (offset, context) in [(1usize, "kem"), (3, "kdf"), (5, "aead")] {
        for bad_suite in [0u16, 0x0302, 0x0202, 0x0102, u16::MAX] {
            let mut forged = setup.encode();
            forged[offset..offset + 2].copy_from_slice(&bad_suite.to_be_bytes());
            assert_eq!(
                HopSetup::decode(&forged).err(),
                Some(ProtoError::SuiteUnsupported),
                "HopSetup {context} = {bad_suite:#06x}"
            );
            let mut forged = ack.encode().expect("encodes");
            forged[offset..offset + 2].copy_from_slice(&bad_suite.to_be_bytes());
            assert_eq!(
                HopSetupAck::decode(&forged).err(),
                Some(ProtoError::SuiteUnsupported),
                "HopSetupAck {context} = {bad_suite:#06x}"
            );
        }
    }
    // A registry id in the wrong context slot is refused too.
    let mut swapped = setup.encode();
    swapped[1..3].copy_from_slice(&KDF_HKDF_SHA256.to_be_bytes());
    assert_eq!(
        HopSetup::decode(&swapped).err(),
        Some(ProtoError::SuiteUnsupported)
    );

    // The envelope header carries no suite id, so there is no header/body
    // suite pair to cross-check. What the crate does NOT check is the
    // envelope `version` byte against the body's `version` byte: a frame
    // stamped with an unknown version whose body says v1 decodes at both
    // layers. That is by design (version negotiation is the caller's job,
    // envelope.rs), but a handler must compare `envelope.version` with
    // `PROTOCOL_VERSION` itself — reported as an API gap.
    let framed = frame(MessageType::CircuitSetup, 0x7f, &setup.encode()).expect("frames");
    let (envelope, body) = unframe(&framed).expect("unframes");
    assert_eq!(envelope.version, 0x7f);
    assert_eq!(
        HopSetup::decode(body)
            .expect("the body is a self-consistent v1 message")
            .version,
        PROTOCOL_VERSION
    );
}

#[test]
fn oversized_signature_is_refused_at_encode_and_decode() {
    let max = patterned_ack(MAX_SIGNATURE_BYTES);
    let bytes = max.encode().expect("the bound is inclusive");
    assert_eq!(HopSetupAck::decode(&bytes), Ok(max));

    let oversized = patterned_ack(MAX_SIGNATURE_BYTES + 1);
    assert_eq!(
        oversized.encode().err(),
        Some(ProtoError::SignatureTooLarge)
    );

    let mut forged = bytes;
    let declared = u16::try_from(MAX_SIGNATURE_BYTES + 1).expect("4,097 fits u16");
    forged[HOP_SETUP_ACK_TRANSCRIPT_BYTES..HOP_SETUP_ACK_FIXED_BYTES]
        .copy_from_slice(&declared.to_be_bytes());
    forged.push(0);
    assert_eq!(
        HopSetupAck::decode(&forged).err(),
        Some(ProtoError::SignatureTooLarge)
    );
}

// ---------------------------------------------------------------------------
// 6. rekey
// ---------------------------------------------------------------------------

#[test]
fn rekey_sync_roundtrip_preserves_every_field() {
    let sync = patterned_sync();
    let bytes = sync.encode();
    assert_eq!(bytes.len(), REKEY_SYNC_BYTES);
    assert_eq!(&bytes[0..4], &sync.circuit_id.to_be_bytes());
    assert_eq!(&bytes[4..12], &sync.epoch.to_be_bytes());
    assert_eq!(&bytes[12..], &sync.confirm_tag[..]);

    let decoded = RekeySync::decode(&bytes).expect("a well-formed REKEY_SYNC decodes");
    assert_eq!(decoded.circuit_id, sync.circuit_id);
    assert_eq!(decoded.epoch, sync.epoch);
    assert_eq!(decoded.confirm_tag, sync.confirm_tag);
    assert_eq!(decoded, sync);

    // Through the envelope, as message type 5.
    let framed = frame(MessageType::RekeySync, PROTOCOL_VERSION, &bytes).expect("fits");
    let (envelope, body) = unframe(&framed).expect("unframes");
    assert_eq!(envelope.known_message_type(), Some(MessageType::RekeySync));
    assert_eq!(usize::from(envelope.length), REKEY_SYNC_BYTES);
    assert_eq!(RekeySync::decode(body), Ok(sync));

    // Fixed width: one zero byte beyond it is refused.
    let mut trailing = bytes.to_vec();
    trailing.push(0);
    assert_eq!(
        RekeySync::decode(&trailing).err(),
        Some(ProtoError::TrailingBytes)
    );
}

#[test]
fn rekey_confirmation_is_epoch_bound_and_accepts_exactly_the_next_epoch() {
    let mut chain = key_chain(0x5a, 1);
    assert_eq!(chain.epoch(), 0);
    // Sender: the tag for epoch 1 is computed BEFORE advancing and shipped
    // in a REKEY_SYNC body; receiver: decode, confirm, only then advance.
    let sync = RekeySync {
        circuit_id: 7,
        epoch: 1,
        confirm_tag: rekey_confirmation_tag(&chain),
    };
    let decoded = RekeySync::decode(&sync.encode()).expect("decodes");
    assert_eq!(
        rekey_confirm(&chain, decoded.epoch, &decoded.confirm_tag),
        Ok(())
    );
    let _ = chain.advance();
    assert_eq!(chain.epoch(), 1);

    // Anything but exactly `epoch + 1` is refused before any tag comparison.
    let current_tag = rekey_confirmation_tag(&chain);
    for wrong_epoch in [0u64, 1, 3, u64::MAX] {
        assert!(
            matches!(
                rekey_confirm(&chain, wrong_epoch, &current_tag),
                Err(HandshakeError::ConfirmationFailed)
            ),
            "epoch {wrong_epoch}"
        );
    }
    // A tag from another chain (different prk) is refused for the right epoch.
    let foreign = rekey_confirmation_tag(&key_chain(0xa5, 1));
    assert!(matches!(
        rekey_confirm(&chain, 2, &foreign),
        Err(HandshakeError::ConfirmationFailed)
    ));
    // A single flipped tag bit is refused.
    let mut flipped = rekey_confirmation_tag(&chain);
    flipped[0] ^= 0x01;
    assert!(matches!(
        rekey_confirm(&chain, 2, &flipped),
        Err(HandshakeError::ConfirmationFailed)
    ));
    // The wire code for a failed rekey confirmation on the rekey path.
    assert_eq!(Error::RekeyFailed.code(), 1026);
    assert_eq!(Error::from_code(1026), Some(Error::RekeyFailed));
}

#[test]
fn replayed_rekey_sync_is_rejected_by_the_anti_replay_logic() {
    // The sequence/anti-replay logic for rekeys lives in
    // `stars_crypto::hybrid::rekey_confirm` (the epoch must be exactly
    // current + 1); the stars-proto codec itself carries no replay state.
    let mut receiver = key_chain(0x33, 2);
    // Both sides derive the same chain from the handshake, so the sender's
    // tag equals the receiver's expectation.
    let first = RekeySync {
        circuit_id: 9,
        epoch: 1,
        confirm_tag: rekey_confirmation_tag(&receiver),
    };
    let wire = frame(MessageType::RekeySync, PROTOCOL_VERSION, &first.encode()).expect("fits");

    // First delivery: accepted; the receiver advances to epoch 1.
    let (_, body) = unframe(&wire).expect("unframes");
    let decoded = RekeySync::decode(body).expect("decodes");
    assert_eq!(
        rekey_confirm(&receiver, decoded.epoch, &decoded.confirm_tag),
        Ok(())
    );
    let _ = receiver.advance();

    // Replay of the identical frame: the body decodes again (it is a valid
    // body) but its epoch is no longer "current + 1", so the confirmation
    // fails closed and the chain does not move.
    let (_, body) = unframe(&wire).expect("unframes");
    let replayed = RekeySync::decode(body).expect("decodes");
    assert_eq!(replayed, first);
    assert!(matches!(
        rekey_confirm(&receiver, replayed.epoch, &replayed.confirm_tag),
        Err(HandshakeError::ConfirmationFailed)
    ));
    assert_eq!(
        receiver.epoch(),
        1,
        "a rejected replay must not advance the chain"
    );

    // A rekey confirmation for a different circuit id is NOT rejected by the
    // codec — it has no circuit context; `circuit_id` is preserved so the
    // handler can compare it with its own handle (API gap: no helper does
    // this). Even if the handler forgot, the tag is bound to this circuit's
    // chain, so a confirmation produced for another circuit fails.
    let other_circuit = key_chain(0x77, 2);
    let foreign = RekeySync {
        circuit_id: 0xffff,
        epoch: 2,
        confirm_tag: rekey_confirmation_tag(&other_circuit),
    };
    let decoded = RekeySync::decode(&foreign.encode()).expect("the codec has no circuit context");
    assert_eq!(decoded.circuit_id, 0xffff);
    assert_ne!(decoded.circuit_id, first.circuit_id);
    assert!(matches!(
        rekey_confirm(&receiver, decoded.epoch, &decoded.confirm_tag),
        Err(HandshakeError::ConfirmationFailed)
    ));
}

// ---------------------------------------------------------------------------
// 7. Deterministic encoding
// ---------------------------------------------------------------------------

#[test]
fn encoding_is_deterministic_and_decode_encode_is_identity() {
    let setup = patterned_setup();
    assert_eq!(setup.encode(), setup.encode());
    let ack = patterned_ack(77);
    assert_eq!(ack.encode(), ack.encode());
    assert_eq!(ack.transcript_bytes(), ack.transcript_bytes());
    let sync = patterned_sync();
    assert_eq!(sync.encode(), sync.encode());

    let body = pattern(1000, 0x42);
    for message_type in known_message_types() {
        for version in [0u8, PROTOCOL_VERSION, 0xff] {
            assert_eq!(
                frame(message_type, version, &body),
                frame(message_type, version, &body)
            );
        }
    }

    // encode(decode(bytes)) == bytes for every codec.
    let setup_bytes = setup.encode();
    assert_eq!(
        HopSetup::decode(&setup_bytes).expect("decodes").encode(),
        setup_bytes
    );
    let ack_bytes = ack.encode().expect("encodes");
    assert_eq!(
        HopSetupAck::decode(&ack_bytes).expect("decodes").encode(),
        Ok(ack_bytes)
    );
    let sync_bytes = sync.encode();
    assert_eq!(
        RekeySync::decode(&sync_bytes).expect("decodes").encode(),
        sync_bytes
    );
    let framed = frame(MessageType::CircuitSetup, PROTOCOL_VERSION, &setup_bytes).expect("fits");
    let (envelope, decoded) = unframe(&framed).expect("unframes");
    let known = envelope.known_message_type().expect("known after unframe");
    assert_eq!(frame(known, envelope.version, decoded), Ok(framed));
}

// ---------------------------------------------------------------------------
// 8. Error variants: Display/Debug
// ---------------------------------------------------------------------------

#[test]
fn every_registry_error_variant_renders_name_and_code_without_placeholders() {
    let all = all_registry_errors();
    assert_eq!(all.len(), 31);
    let mut codes = Vec::new();
    let mut names = Vec::new();
    for error in &all {
        let display = error.to_string();
        let debug = format!("{error:?}");
        assert_no_placeholder(&display, &format!("Display of {debug}"));
        assert_no_placeholder(&debug, &format!("Debug of {debug}"));
        assert!(
            display.contains(error.name()),
            "{display} lacks the registry name"
        );
        assert!(
            display.contains(&error.code().to_string()),
            "{display} lacks the code"
        );
        assert_eq!(Error::from_code(error.code()), Some(*error));
        // Every code sits in the 1000–1999 client-protocol range of §4.2.
        assert!(
            (1000..=1999).contains(&error.code()),
            "{} out of range",
            error.name()
        );
        codes.push(error.code());
        names.push(error.name());
    }
    codes.sort_unstable();
    codes.dedup();
    names.sort_unstable();
    names.dedup();
    assert_eq!(
        (codes.len(), names.len()),
        (31, 31),
        "codes and names are pairwise distinct"
    );
    // Unknown codes pass through as None — never guessed or collapsed.
    for unknown in [
        0u16,
        1000,
        1006,
        1007,
        1008,
        1009,
        1036,
        1999,
        2000,
        u16::MAX,
    ] {
        assert_eq!(Error::from_code(unknown), None, "code {unknown}");
    }
    // Leaf error: no wrapped source. (Fully qualified because `Error` here is
    // the registry enum, not the std trait.)
    assert!(std::error::Error::source(&Error::RekeyFailed).is_none());
}

#[test]
fn every_codec_error_variant_renders_without_placeholders() {
    let envelope_errors = [
        EnvelopeError::Truncated,
        EnvelopeError::BadAlignment,
        EnvelopeError::LengthMismatch,
        EnvelopeError::BodyTooLarge,
        EnvelopeError::UnknownMessageType(0x7f),
        EnvelopeError::UnknownMessageType(0xff),
    ];
    for error in &envelope_errors {
        let display = error.to_string();
        let debug = format!("{error:?}");
        assert_no_placeholder(&display, &format!("Display of {debug}"));
        assert_no_placeholder(&debug, &format!("Debug of {debug}"));
        assert!(std::error::Error::source(error).is_none());
    }
    // The unknown type byte is surfaced in both renderings.
    assert!(envelope_errors[4].to_string().contains("127"));
    assert!(format!("{:?}", envelope_errors[5]).contains("255"));
    assert!(envelope_errors[3]
        .to_string()
        .contains(&MAX_BODY_BYTES.to_string()));

    let proto_errors = [
        ProtoError::Truncated,
        ProtoError::TrailingBytes,
        ProtoError::VersionUnsupported,
        ProtoError::SuiteUnsupported,
        ProtoError::SignatureTooLarge,
    ];
    for error in &proto_errors {
        let display = error.to_string();
        let debug = format!("{error:?}");
        assert_no_placeholder(&display, &format!("Display of {debug}"));
        assert_no_placeholder(&debug, &format!("Debug of {debug}"));
        assert!(std::error::Error::source(error).is_none());
    }
    assert!(proto_errors[4]
        .to_string()
        .contains(&MAX_SIGNATURE_BYTES.to_string()));
    // Distinct variants render distinctly.
    let renderings: Vec<String> = proto_errors.iter().map(|error| error.to_string()).collect();
    for (index, left) in renderings.iter().enumerate() {
        for right in &renderings[index + 1..] {
            assert_ne!(left, right);
        }
    }
}

// ---------------------------------------------------------------------------
// 9. Cross-check against docs/api/errors.md §4.2
// ---------------------------------------------------------------------------

/// One row of the §4.2 registry table.
struct RegistryRow {
    code: u16,
    name: String,
    meaning: String,
}

/// Parses the §4.2 table of docs/api/errors.md with plain string splitting
/// (no markdown dependency): from the `### 4.2` heading to the next `###`
/// heading, every pipe-row whose first cell parses as a decimal code.
fn parse_errors_md_section_4_2() -> Vec<RegistryRow> {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../docs/api/errors.md");
    let markdown =
        std::fs::read_to_string(path).unwrap_or_else(|error| panic!("cannot read {path}: {error}"));
    let mut lines = markdown.lines();
    assert!(
        lines
            .by_ref()
            .any(|line| line.trim() == "### 4.2 Registry (canonical)"),
        "errors.md has no `### 4.2 Registry (canonical)` heading"
    );
    let mut rows = Vec::new();
    let mut saw_header = false;
    for line in lines {
        let trimmed = line.trim();
        if trimmed.starts_with("### ") {
            break; // §4.3 begins
        }
        if !trimmed.starts_with('|') {
            continue;
        }
        let cells: Vec<&str> = trimmed.split('|').map(str::trim).collect();
        if cells.len() < 6 {
            continue;
        }
        if cells[1] == "Code" {
            saw_header = cells[2] == "Name" && cells[3] == "Meaning";
            continue;
        }
        if cells[1].starts_with("---") {
            continue;
        }
        let Ok(code) = cells[1].parse::<u16>() else {
            continue;
        };
        rows.push(RegistryRow {
            code,
            name: cells[2].to_string(),
            meaning: cells[3].to_string(),
        });
    }
    assert!(
        saw_header,
        "the §4.2 table header `| Code | Name | Meaning |` was not found"
    );
    assert!(rows.len() >= 31, "§4.2 parsed only {} rows", rows.len());
    rows
}

/// The `/// 10XX — meaning` doc comment of every `Error` variant in lib.rs,
/// keyed by variant identifier (`Debug` rendering of the fieldless enum).
fn crate_error_doc_comments() -> Vec<(String, String)> {
    let source = include_str!("../src/lib.rs");
    let enum_start = source
        .lines()
        .position(|line| line.trim_start().starts_with("pub enum Error {"))
        .expect("lib.rs declares `pub enum Error`");
    let mut docs = Vec::new();
    let mut pending = String::new();
    for line in source.lines().skip(enum_start + 1) {
        let trimmed = line.trim();
        if trimmed == "}" {
            break;
        }
        if let Some(text) = trimmed.strip_prefix("///") {
            pending.push_str(text.trim());
            pending.push(' ');
            continue;
        }
        if let Some(ident) = trimmed.strip_suffix(',') {
            let is_ident = !ident.is_empty()
                && ident
                    .chars()
                    .all(|character| character.is_ascii_alphanumeric() || character == '_');
            if is_ident {
                docs.push((ident.to_string(), std::mem::take(&mut pending)));
            }
        }
    }
    docs
}

#[test]
fn registry_codes_and_meanings_match_errors_md_section_4_2() {
    let rows = parse_errors_md_section_4_2();
    // Distinctive stems of each meaning that must appear in BOTH the crate's
    // doc comment and the §4.2 meaning cell (the two texts are paraphrases,
    // not verbatim copies, so equality is checked through shared stems).
    let expected: [(Error, &[&str]); 31] = [
        (
            Error::HandshakeVersionUnsupported,
            &["version", "fail closed"],
        ),
        (Error::SuiteUnsupported, &["suite", "unknown"]),
        (
            Error::PolicyFloorRefused,
            &["below-floor", "refuse silently"],
        ),
        (
            Error::ArtifactVersionUnsupported,
            &["manifest/config/release", "version unknown"],
        ),
        (
            Error::DowngradeRefused,
            &["transcript-bound downgrade", "mixed hop versions"],
        ),
        (Error::ReplayDetected, &["replay", "nonce", "session-id"]),
        (
            Error::CapacityExceeded,
            &["no advertised headroom", "reselect"],
        ),
        (Error::ProviderSuspended, &["registry eligibility"]),
        (Error::StakeFloorUnsatisfied, &["stake floor not met"]),
        (Error::QuoteExpired, &["quote ttl elapsed", "recompute"]),
        (
            Error::SnapshotStale,
            &["snapshot beyond", "staleness bound"],
        ),
        (Error::AnchorMismatch, &["snapshot hash", "registry anchor"]),
        (Error::SignatureInvalid, &["signature verification failed"]),
        (Error::SessionNotFound, &["unknown circuit nonce"]),
        (Error::EscrowInsufficient, &["exceeds", "escrow cap"]),
        (Error::MessageMalformed, &["message", "pars"]),
        (Error::FramingError, &["envelope", "violation"]),
        (Error::NodeUnreachable, &["selected node"]),
        (Error::CircuitSetupTimeout, &["setup"]),
        (Error::CircuitSetupRefused, &["node refused", "setup"]),
        (Error::AeadAuthFailed, &["authentication"]),
        (Error::RekeyFailed, &["rekey"]),
        (Error::HeartbeatTimeout, &["window"]),
        (Error::CircuitExpired, &["circuit"]),
        (Error::NodeNotEligible, &["node not eligible"]),
        (
            Error::SessionAuthRejected,
            &["quote-hash", "escrow-id binding"],
        ),
        (Error::EscrowIdUnknown, &["escrow id"]),
        (Error::EscrowExhausted, &["mid-session", "budget"]),
        (Error::EscrowLockFailed, &["escrow lock"]),
        (Error::QuoteMismatch, &["quote hash"]),
        (Error::VoucherInvalid, &["voucher"]),
    ];
    let all = all_registry_errors();
    assert_eq!(
        expected.len(),
        all.len(),
        "the stem table covers every variant"
    );

    let mut drift = Vec::new();
    for (variant, stems) in expected {
        assert!(
            all.contains(&variant),
            "{variant:?} missing from the variant list"
        );
        // §4.2: the name and the decimal code must agree in both directions.
        let by_code: Vec<&RegistryRow> = rows
            .iter()
            .filter(|row| row.code == variant.code())
            .collect();
        let by_name: Vec<&RegistryRow> = rows
            .iter()
            .filter(|row| row.name == variant.name())
            .collect();
        if by_code.len() != 1 {
            drift.push(format!(
                "§4.2 lists code {} {} times",
                variant.code(),
                by_code.len()
            ));
            continue;
        }
        if by_name.len() != 1 {
            drift.push(format!(
                "§4.2 lists {} {} times",
                variant.name(),
                by_name.len()
            ));
            continue;
        }
        if by_code[0].name != variant.name() {
            drift.push(format!(
                "§4.2 names code {} `{}` but the crate calls it `{}`",
                variant.code(),
                by_code[0].name,
                variant.name()
            ));
        }
        if by_name[0].code != variant.code() {
            drift.push(format!(
                "§4.2 gives {} code {} but the crate uses {}",
                variant.name(),
                by_name[0].code,
                variant.code()
            ));
        }
        // Meaning: non-empty and carrying the same distinctive stems.
        let meaning = by_code[0].meaning.to_ascii_lowercase();
        if meaning.is_empty() {
            drift.push(format!("§4.2 meaning of {} is empty", variant.name()));
        }
        for stem in stems {
            if !meaning.contains(stem) {
                drift.push(format!(
                    "§4.2 meaning of {} lacks `{stem}`: {}",
                    variant.name(),
                    by_code[0].meaning
                ));
            }
        }
    }
    assert!(
        drift.is_empty(),
        "drift between stars-proto and errors.md §4.2: {drift:#?}"
    );

    // The crate's own doc comments agree with both: `/// 10XX — ...` carries
    // the same number and the same stems.
    let docs = crate_error_doc_comments();
    assert_eq!(
        docs.len(),
        31,
        "every `Error` variant has a doc comment in lib.rs"
    );
    for (variant, stems) in expected {
        let ident = format!("{variant:?}");
        let (_, doc) = docs
            .iter()
            .find(|(name, _)| name == &ident)
            .unwrap_or_else(|| panic!("no doc comment for {ident}"));
        let doc_code = doc
            .split_whitespace()
            .next()
            .unwrap_or_else(|| panic!("doc comment of {ident} does not start with a code"));
        assert_eq!(
            doc_code,
            variant.code().to_string(),
            "lib.rs doc comment code of {ident}"
        );
        let lowered = doc.to_ascii_lowercase();
        for stem in stems {
            assert!(
                lowered.contains(stem),
                "lib.rs doc comment of {ident} lacks `{stem}`: {doc}"
            );
        }
    }

    // Every §4.2 code in the crate's 1000–1999 range is defined by the crate
    // (the other ranges — 0, 2xxx, 3xxx, 4xxx, 5xxx, 9xxx — belong to other
    // surfaces and must never collide with the crate's codes).
    let crate_codes: Vec<u16> = all.iter().map(Error::code).collect();
    let range_rows: Vec<&RegistryRow> = rows
        .iter()
        .filter(|row| (1000..=1999).contains(&row.code))
        .collect();
    assert_eq!(
        range_rows.len(),
        31,
        "§4.2 lists {} codes in 1000–1999 but the crate defines 31",
        range_rows.len()
    );
    for row in range_rows {
        assert!(
            crate_codes.contains(&row.code),
            "§4.2 defines {} {} which the crate lacks",
            row.code,
            row.name
        );
    }
}
