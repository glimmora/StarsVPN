//! Property-style tests for the stars-wire header codec and onion framing.
//!
//! The codec is deliberately dependency-free, so these tests use a small
//! hand-rolled deterministic PRNG (an LCG defined below) instead of an
//! external property-testing framework. Every PRNG-driven test runs from a
//! fixed seed, making failures reproducible. The tests pin the codec's
//! documented contract: byte-exact field roundtrips, fail-closed version and
//! payload-ceiling handling, opaque carriage of the suite id and the padding
//! length, canonical encoding, and the nesting/ordering rules of the onion
//! layer-body framing.
//!
//! No test uses `#[should_panic]`: every failure under test is asserted as a
//! returned `Result` value.

use std::net::{IpAddr, Ipv4Addr, SocketAddr};

use stars_wire::onion::{
    decode_layer_body, encode_layer_body, HopHint, OnionFrameError, HOP_HINT_BYTES,
    LAYER_FIXED_BYTES,
};
use stars_wire::{HeaderError, PacketHeader, HEADER_SIZE, MAX_PAYLOAD, PROTOCOL_VERSION};

/// Fixed seed for every PRNG-driven test: the sequence is identical on every
/// run, so a failure is reproducible from the seed alone.
const SEED: u64 = 0x5eed_1234_abcd_0001;

/// Candidate layer-boundary alignment documented in lib.rs (the header is "a
/// whole multiple of the candidate 16-byte layer-boundary alignment" of
/// docs/routing/packet-format.md §4.6). The crate documents but does not
/// export this value, so the test pins it locally.
const LAYER_BOUNDARY_ALIGNMENT: usize = 16;

/// Test-only pseudo-random number generator: a 64-bit linear congruential
/// generator (Knuth MMIX constants). It exists solely to drive deterministic
/// property-style tests from a fixed seed. It is NOT a cryptographic
/// primitive and must never be used for keys, nonces, replay tags, or
/// padding content on the wire.
fn lcg(state: &mut u64) -> u64 {
    *state = state
        .wrapping_mul(6_364_136_223_846_793_005)
        .wrapping_add(1_442_695_040_888_963_407);
    *state
}

/// Draws a `u16` from the high bits of the LCG state (the low bits of an LCG
/// are far less random than the high ones).
fn rand_u16(state: &mut u64) -> u16 {
    (lcg(state) >> 48) as u16
}

/// Draws a `u32` from the high bits of the LCG state.
fn rand_u32(state: &mut u64) -> u32 {
    (lcg(state) >> 32) as u32
}

/// Draws a `u8` from the high bits of the LCG state.
fn rand_u8(state: &mut u64) -> u8 {
    (lcg(state) >> 56) as u8
}

/// A header with pseudo-random fields inside the codec's accepted ranges.
///
/// `version` is always [`PROTOCOL_VERSION`]: that is the only version the
/// codec accepts (fail-closed), and rejection of every other value is covered
/// by `every_version_other_than_the_supported_one_fails_closed`. `payload_len`
/// is reduced into `0..=MAX_PAYLOAD`; `padding_len` spans the full `u16`
/// range because the codec applies no padding rule (see
/// `padding_len_is_carried_opaquely_with_no_consistency_rule`).
fn random_header(state: &mut u64) -> PacketHeader {
    let payload_len = rand_u16(state) % (MAX_PAYLOAD + 1);
    PacketHeader::new(
        rand_u16(state),
        rand_u32(state),
        rand_u8(state),
        rand_u32(state),
        payload_len,
        rand_u16(state),
    )
    .expect("payload_len is reduced below MAX_PAYLOAD, so new() accepts it")
}

/// A fixed valid header used as the base for mutation-style tests.
fn valid_header() -> PacketHeader {
    PacketHeader::new(0x0301, 0x1122_3344, 2, 0xAABB_CCDD, 100, 7).expect("valid header")
}

/// Builds a next-hop hint from an IPv4 address and port.
fn ipv4_hint(a: u8, b: u8, c: u8, d: u8, port: u16) -> HopHint {
    HopHint::next_hop(SocketAddr::new(IpAddr::V4(Ipv4Addr::new(a, b, c, d)), port))
}

/// Failure of the test-side peel walk. Real ordering enforcement is the AEAD
/// (`stars_crypto::onion`); at the framing level a mis-ordered peel is
/// observable as the wrong hop hint at a given depth.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum PeelError {
    /// The hop hint decoded at `depth` was not the one expected there.
    ChainMismatch {
        /// The nesting depth at which the chain diverged (0 = outermost).
        depth: usize,
    },
    /// A layer body failed to decode at all.
    Frame(OnionFrameError),
}

/// Walks the nested layer bodies strictly outside-in, requiring the hop hint
/// decoded at each depth to equal `expected_hints[depth]`. Returns the
/// innermost plaintext on success.
fn peel(outer: &[u8], expected_hints: &[HopHint]) -> Result<Vec<u8>, PeelError> {
    let mut current = outer.to_vec();
    for (depth, expected) in expected_hints.iter().enumerate() {
        let layer = decode_layer_body(&current).map_err(PeelError::Frame)?;
        if layer.hop_hint != *expected {
            return Err(PeelError::ChainMismatch { depth });
        }
        let next = layer.inner.to_vec();
        current = next;
    }
    Ok(current)
}

#[test]
fn header_roundtrip_survives_two_thousand_random_field_combinations() {
    let mut state = SEED;
    for iteration in 0..2000 {
        let header = random_header(&mut state);
        let bytes = header
            .encode()
            .expect("encode accepts an in-range payload_len");
        assert_eq!(bytes.len(), HEADER_SIZE);
        let decoded = PacketHeader::decode(&bytes).expect("decode accepts what encode produced");
        assert_eq!(decoded, header, "iteration {iteration}");
        assert_eq!(decoded.version, PROTOCOL_VERSION);
        assert!(decoded.payload_len <= MAX_PAYLOAD);
    }
}

#[test]
fn truncated_header_is_rejected_at_every_length_below_header_size() {
    let bytes = valid_header().encode().expect("encode");
    for len in 0..HEADER_SIZE {
        match PacketHeader::decode(&bytes[..len]) {
            Err(HeaderError::InvalidLength { expected, actual }) => {
                assert_eq!(expected, HEADER_SIZE);
                assert_eq!(actual, len);
            }
            other => panic!("length {len}: expected InvalidLength, got {other:?}"),
        }
    }
    // Control: the untouched buffer still decodes to the original header.
    assert_eq!(
        PacketHeader::decode(&bytes).expect("full buffer decodes"),
        valid_header()
    );
}

#[test]
fn header_buffers_longer_than_header_size_are_rejected() {
    let bytes = valid_header().encode().expect("encode");
    for extra in 1..=8usize {
        let mut long = vec![0u8; HEADER_SIZE + extra];
        long[..HEADER_SIZE].copy_from_slice(&bytes);
        assert_eq!(
            PacketHeader::decode(&long),
            Err(HeaderError::InvalidLength {
                expected: HEADER_SIZE,
                actual: HEADER_SIZE + extra,
            }),
            "buffer length {}",
            long.len()
        );
    }
}

#[test]
fn every_version_other_than_the_supported_one_fails_closed() {
    let mut bytes = valid_header().encode().expect("encode");
    for bad_version in 0u8..=255 {
        if bad_version == PROTOCOL_VERSION {
            continue;
        }
        bytes[0] = bad_version;
        match PacketHeader::decode(&bytes) {
            Err(HeaderError::UnsupportedVersion {
                encountered,
                expected,
            }) => {
                assert_eq!(encountered, bad_version);
                assert_eq!(expected, PROTOCOL_VERSION);
            }
            other => panic!("version {bad_version}: expected UnsupportedVersion, got {other:?}"),
        }
    }
    // Control: the supported version still decodes.
    bytes[0] = PROTOCOL_VERSION;
    assert!(PacketHeader::decode(&bytes).is_ok());
}

#[test]
fn payload_len_above_the_ceiling_is_rejected_at_construction_and_encode() {
    // Every value above the ceiling is refused by new() ...
    for len in (MAX_PAYLOAD + 1)..=u16::MAX {
        assert_eq!(
            PacketHeader::new(0x0301, 1, 0, 1, len, 0),
            Err(HeaderError::PayloadTooLarge {
                len,
                max: MAX_PAYLOAD
            }),
            "payload_len {len}"
        );
    }
    // ... and by encode() on a directly-constructed header, whose public
    // fields bypass new(), so encode must re-check the ceiling itself.
    for len in [MAX_PAYLOAD + 1, MAX_PAYLOAD + 2, 0x8000, u16::MAX] {
        let oversized = PacketHeader {
            version: PROTOCOL_VERSION,
            suite_id: 0x0301,
            circuit_id: 1,
            hop_index: 0,
            replay_tag: 1,
            payload_len: len,
            padding_len: 0,
        };
        assert_eq!(
            oversized.encode(),
            Err(HeaderError::PayloadTooLarge {
                len,
                max: MAX_PAYLOAD
            }),
            "payload_len {len}"
        );
    }
    // The ceiling itself is the last accepted value on both paths.
    let at_ceiling = PacketHeader::new(0x0301, 1, 0, 1, MAX_PAYLOAD, 0).expect("ceiling is legal");
    assert_eq!(
        at_ceiling.encode().expect("encodes")[12..14],
        MAX_PAYLOAD.to_be_bytes()
    );
}

#[test]
fn payload_len_above_the_ceiling_is_rejected_at_decode() {
    // Every value above the ceiling fails closed on the wire ...
    for len in (MAX_PAYLOAD + 1)..=u16::MAX {
        let mut bytes = [0u8; HEADER_SIZE];
        bytes[0] = PROTOCOL_VERSION;
        bytes[12..14].copy_from_slice(&len.to_be_bytes());
        assert_eq!(
            PacketHeader::decode(&bytes),
            Err(HeaderError::PayloadTooLarge {
                len,
                max: MAX_PAYLOAD
            }),
            "payload_len {len}"
        );
    }
    // ... while the ceiling and everything below it decodes.
    for len in [0u16, 1, MAX_PAYLOAD - 1, MAX_PAYLOAD] {
        let mut bytes = [0u8; HEADER_SIZE];
        bytes[0] = PROTOCOL_VERSION;
        bytes[12..14].copy_from_slice(&len.to_be_bytes());
        let decoded = PacketHeader::decode(&bytes).expect("within the ceiling");
        assert_eq!(decoded.payload_len, len);
    }
}

#[test]
fn decode_fails_closed_in_documented_precedence_length_then_version_then_payload() {
    // Length is checked first: a short buffer reports the length problem even
    // when it also carries an unsupported version (the codec never reads
    // fields it does not have).
    let mut short = [0u8; HEADER_SIZE - 1];
    short[0] = 0;
    assert_eq!(
        PacketHeader::decode(&short),
        Err(HeaderError::InvalidLength {
            expected: HEADER_SIZE,
            actual: HEADER_SIZE - 1,
        })
    );
    // The version is checked before the payload ceiling.
    let mut bytes = valid_header().encode().expect("encode");
    bytes[0] = 0;
    bytes[12..14].copy_from_slice(&(MAX_PAYLOAD + 1).to_be_bytes());
    assert_eq!(
        PacketHeader::decode(&bytes),
        Err(HeaderError::UnsupportedVersion {
            encountered: 0,
            expected: PROTOCOL_VERSION,
        })
    );
}

#[test]
fn padding_len_is_carried_opaquely_with_no_consistency_rule() {
    // Pins the codec's actual contract (lib.rs "Alignment and padding policy"
    // and docs/routing/packet-format.md §4.6): the header carries
    // `padding_len` verbatim and applies NO consistency rule against
    // `payload_len` — deciding padding is the profile-driven policy engine's
    // job, not the codec's. The codec must therefore roundtrip every padding
    // value, including ones a policy engine would reject. If a future change
    // makes the codec validate padding, this test must be updated consciously.
    let inconsistent = [
        // Padding above the payload ceiling.
        (0u16, u16::MAX),
        (0, MAX_PAYLOAD),
        (MAX_PAYLOAD, MAX_PAYLOAD),
        // payload + padding not a multiple of the layer-boundary alignment.
        (1, 1),
        (MAX_PAYLOAD, 15),
        (17, 3),
        // No padding at all.
        (0, 0),
    ];
    for (payload_len, padding_len) in inconsistent {
        let header = PacketHeader::new(0x0301, 7, 0, 1, payload_len, padding_len)
            .expect("padding is not validated at construction");
        let bytes = header.encode().expect("padding is not validated at encode");
        assert_eq!(&bytes[12..14], &payload_len.to_be_bytes());
        assert_eq!(&bytes[14..16], &padding_len.to_be_bytes());
        assert_eq!(
            PacketHeader::decode(&bytes).expect("padding is not validated at decode"),
            header,
            "payload {payload_len}, padding {padding_len}"
        );
    }
    // Random padding values are carried verbatim too.
    let mut state = SEED;
    for _ in 0..2000 {
        let padding_len = rand_u16(&mut state);
        let header =
            PacketHeader::new(0x0301, 7, 0, 1, 0, padding_len).expect("accepted at construction");
        let bytes = header.encode().expect("accepted at encode");
        assert_eq!(&bytes[14..16], &padding_len.to_be_bytes());
        assert_eq!(
            PacketHeader::decode(&bytes)
                .expect("accepted at decode")
                .padding_len,
            padding_len
        );
    }
}

#[test]
fn suite_id_is_opaque_and_roundtrips_registry_invalid_values() {
    // The crypto registry would reject these ids, but the codec must stay
    // permissive (documented design decision, lib.rs module docs): suite
    // validation belongs to `stars_crypto::registry`, not the codec.
    for suite in [0x0000u16, 0x8000, 0xFFFF] {
        let header = PacketHeader::new(suite, 0x1122_3344, 2, 0xAABB_CCDD, 100, 7)
            .expect("suite id is never validated here");
        let bytes = header.encode().expect("encode accepts any suite id");
        // Byte-exact carriage: offsets 1..3 hold the big-endian suite id.
        assert_eq!(&bytes[1..3], &suite.to_be_bytes());
        let decoded = PacketHeader::decode(&bytes).expect("decode accepts any suite id");
        assert_eq!(decoded, header);
        assert_eq!(decoded.suite_id, suite);
    }
}

#[test]
fn header_size_is_16_bytes_and_a_whole_multiple_of_the_layer_alignment() {
    assert_eq!(HEADER_SIZE, 16);
    // lib.rs: HEADER_SIZE is "a whole multiple of the candidate 16-byte
    // layer-boundary alignment" of docs/routing/packet-format.md §4.6.
    assert_eq!(HEADER_SIZE % LAYER_BOUNDARY_ALIGNMENT, 0);
}

#[test]
fn encode_is_canonical_and_fully_initialized() {
    let header = valid_header();
    let first = header.encode().expect("encode");
    let second = header.encode().expect("encode");
    assert_eq!(
        first, second,
        "encoding the same fields twice must be byte-identical"
    );
    // Hand-written golden bytes: every one of the 16 bytes is accounted for
    // by a field, so no byte can be stale or uninitialized.
    let expected: [u8; HEADER_SIZE] = [
        0x01, // version = PROTOCOL_VERSION
        0x03, 0x01, // suite_id = 0x0301, big-endian
        0x11, 0x22, 0x33, 0x44, // circuit_id, big-endian
        0x02, // hop_index
        0xAA, 0xBB, 0xCC, 0xDD, // replay_tag, big-endian
        0x00, 0x64, // payload_len = 100, big-endian
        0x00, 0x07, // padding_len = 7, big-endian
    ];
    assert_eq!(first, expected);
    // The construction path must not matter: new() and the public struct
    // literal produce identical bytes.
    let literal = PacketHeader {
        version: PROTOCOL_VERSION,
        suite_id: 0x0301,
        circuit_id: 0x1122_3344,
        hop_index: 2,
        replay_tag: 0xAABB_CCDD,
        payload_len: 100,
        padding_len: 7,
    };
    assert_eq!(header, literal);
    assert_eq!(literal.encode().expect("encode"), first);
}

#[test]
fn random_headers_encode_deterministically_and_reencode_byte_stably() {
    let mut state = SEED;
    for iteration in 0..2000 {
        let header = random_header(&mut state);
        let first = header.encode().expect("encode");
        let second = header.encode().expect("encode");
        assert_eq!(
            first, second,
            "iteration {iteration}: encode must be deterministic"
        );
        let decoded = PacketHeader::decode(&first).expect("decode accepts what encode produced");
        assert_eq!(
            decoded.encode().expect("re-encode"),
            first,
            "iteration {iteration}: decode followed by encode must reproduce the exact bytes"
        );
    }
}

#[test]
fn onion_framing_constants_match_the_documented_layout() {
    assert_eq!(HOP_HINT_BYTES, 18);
    assert_eq!(LAYER_FIXED_BYTES, 22);
    // The fixed part is the hop hint plus the two u16 length fields.
    assert_eq!(LAYER_FIXED_BYTES, HOP_HINT_BYTES + 4);
}

#[test]
fn onion_layers_peel_in_order_to_the_sealed_plaintext() {
    // Five nested layers, outermost first, each with a distinct next-hop hint
    // and distinct padding; the innermost layer carries the deliver directive.
    let hints = [
        ipv4_hint(192, 0, 2, 1, 9701),
        ipv4_hint(192, 0, 2, 2, 9702),
        ipv4_hint(192, 0, 2, 3, 9703),
        ipv4_hint(192, 0, 2, 4, 9704),
        HopHint::DELIVER,
    ];
    let paddings: [&[u8]; 5] = [
        b"",
        b"\x11",
        b"\x22\x22",
        b"\x33\x33\x33",
        b"\x44\x44\x44\x44",
    ];
    let plaintext = b"the exit hop's plaintext";

    // Seal from the inside out: each layer's body becomes the next outer
    // layer's `inner` payload.
    let mut bodies: Vec<Vec<u8>> = Vec::with_capacity(hints.len());
    let mut inner: Vec<u8> = plaintext.to_vec();
    for depth in (0..hints.len()).rev() {
        let body =
            encode_layer_body(&hints[depth], &inner, paddings[depth]).expect("layer body encodes");
        inner = body.clone();
        bodies.push(body);
    }
    bodies.reverse(); // bodies[0] is now the outermost layer
    assert_eq!(bodies.len(), hints.len());

    // Peel strictly outside-in and check every layer against what was sealed.
    let mut current: &[u8] = &bodies[0];
    for depth in 0..hints.len() {
        let layer = decode_layer_body(current).expect("each sealed layer decodes");
        assert_eq!(layer.hop_hint, hints[depth], "depth {depth}");
        assert_eq!(usize::from(layer.padding_len), paddings[depth].len());
        // The padding bytes follow `inner` verbatim in the layer buffer.
        assert_eq!(
            &current[LAYER_FIXED_BYTES + layer.inner.len()..],
            paddings[depth]
        );
        if depth + 1 < hints.len() {
            // A relaying hop's plaintext is the next layer's body, byte for byte.
            assert_eq!(layer.inner, &bodies[depth + 1][..], "depth {depth}");
        } else {
            // The exit hop's plaintext is the delivered payload.
            assert_eq!(layer.inner, &plaintext[..]);
        }
        current = layer.inner;
    }
}

#[test]
fn layer_body_whose_inner_len_exceeds_its_own_length_is_rejected() {
    let hint = ipv4_hint(192, 0, 2, 10, 9701);
    let body = encode_layer_body(&hint, b"0123456789", &[]).expect("encodes");
    assert_eq!(body.len(), LAYER_FIXED_BYTES + 10);

    // Control: the truthful body decodes.
    assert_eq!(
        decode_layer_body(&body)
            .expect("truthful body decodes")
            .inner,
        &b"0123456789"[..]
    );

    // A body declaring one inner byte more than it carries is rejected ...
    let mut oversize = body.clone();
    oversize[HOP_HINT_BYTES..HOP_HINT_BYTES + 2].copy_from_slice(&11u16.to_be_bytes());
    assert_eq!(
        decode_layer_body(&oversize),
        Err(OnionFrameError::LengthMismatch)
    );

    // ... as is a body declaring the maximal inner length on a small buffer.
    let mut maximal = body.clone();
    maximal[HOP_HINT_BYTES..HOP_HINT_BYTES + 2].copy_from_slice(&u16::MAX.to_be_bytes());
    assert_eq!(
        decode_layer_body(&maximal),
        Err(OnionFrameError::LengthMismatch)
    );

    // A padding length that overruns the buffer is rejected the same way.
    let mut bad_padding = body.clone();
    bad_padding[HOP_HINT_BYTES + 2..HOP_HINT_BYTES + 4].copy_from_slice(&1u16.to_be_bytes());
    assert_eq!(
        decode_layer_body(&bad_padding),
        Err(OnionFrameError::LengthMismatch)
    );

    // Restoring the truthful length makes the very same buffer decode again.
    let mut repaired = oversize;
    repaired[HOP_HINT_BYTES..HOP_HINT_BYTES + 2].copy_from_slice(&10u16.to_be_bytes());
    assert!(decode_layer_body(&repaired).is_ok());
}

#[test]
fn onion_layers_peeled_out_of_order_fail() {
    let hints = [
        ipv4_hint(192, 0, 2, 1, 9701),
        ipv4_hint(192, 0, 2, 2, 9702),
        ipv4_hint(192, 0, 2, 3, 9703),
        HopHint::DELIVER,
    ];
    // Deliberately short, so treating the delivered payload as one more layer
    // is a framing error rather than an accidental valid frame.
    let plaintext = b"payload";
    let mut bodies: Vec<Vec<u8>> = Vec::new();
    let mut inner: Vec<u8> = plaintext.to_vec();
    for depth in (0..hints.len()).rev() {
        let body = encode_layer_body(&hints[depth], &inner, &[]).expect("layer body encodes");
        inner = body.clone();
        bodies.push(body);
    }
    bodies.reverse(); // bodies[0] is the outermost layer

    // Control: the correct order peels all the way to the plaintext.
    let recovered = peel(&bodies[0], &hints).expect("in-order peel succeeds");
    assert_eq!(recovered, plaintext.to_vec());

    // Reversing the expected hint chain is detected at the first layer.
    let mut reversed = hints;
    reversed.reverse();
    assert_eq!(
        peel(&bodies[0], &reversed),
        Err(PeelError::ChainMismatch { depth: 0 })
    );

    // Skipping a layer (expecting hop 3's hint where hop 2's is sealed) is
    // detected at the depth where the chain diverges.
    assert_eq!(
        peel(&bodies[0], &[hints[0], hints[2], hints[3]]),
        Err(PeelError::ChainMismatch { depth: 1 })
    );

    // Starting from an inner layer while expecting the outermost hint is
    // detected immediately: the framing itself is positionless, the hop-hint
    // chain is what encodes the order.
    assert_eq!(
        peel(&bodies[1], &hints),
        Err(PeelError::ChainMismatch { depth: 0 })
    );

    // Peeling past the deliver directive treats the delivered payload as yet
    // another layer body; a 7-byte payload is not a valid frame.
    assert_eq!(
        peel(
            &bodies[0],
            &[hints[0], hints[1], hints[2], hints[3], HopHint::DELIVER]
        ),
        Err(PeelError::Frame(OnionFrameError::Truncated))
    );
}

#[test]
fn layer_bodies_roundtrip_for_random_inner_and_padding_lengths() {
    let hint = ipv4_hint(198, 51, 100, 7, 8445);
    let mut state = SEED;
    for iteration in 0..2000 {
        let inner_len = (lcg(&mut state) % 2048) as usize;
        let padding_len = (lcg(&mut state) % 64) as usize;
        let mut inner = vec![0u8; inner_len];
        for byte in &mut inner {
            *byte = rand_u8(&mut state);
        }
        let mut padding = vec![0u8; padding_len];
        for byte in &mut padding {
            *byte = rand_u8(&mut state);
        }
        let body = encode_layer_body(&hint, &inner, &padding).expect("encodes");
        assert_eq!(
            body.len(),
            LAYER_FIXED_BYTES + inner_len + padding_len,
            "iteration {iteration}"
        );
        let decoded = decode_layer_body(&body).expect("decodes");
        assert_eq!(decoded.hop_hint, hint);
        assert_eq!(usize::from(decoded.padding_len), padding_len);
        assert_eq!(decoded.inner, &inner[..], "iteration {iteration}");
        // The padding bytes are carried verbatim after the inner payload.
        assert_eq!(
            &body[LAYER_FIXED_BYTES + inner_len..],
            &padding[..],
            "iteration {iteration}"
        );
    }
}
