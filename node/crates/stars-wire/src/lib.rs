//! stars-wire — v1 data-plane packet header codec.
//!
//! **Status: IMPLEMENTED (unaudited), widths candidate** — per SPEC-CANON.md
//! §0. This crate implements the fixed packet header of the v1 data-plane
//! design (docs/routing/packet-format.md): encode/decode of the header fields,
//! version fail-closed checks, and the candidate payload ceiling. It also
//! implements the dependency-free framing of the nested AEAD layer structure
//! (hop hints and per-layer length fields inside each hop's AEAD body,
//! docs/routing/packet-format.md §4.2–§4.3) in [`onion`]. The AEAD itself is
//! NOT here: sealing and opening the per-hop ChaCha20-Poly1305 layers over
//! these framed bodies lives in `stars_crypto::onion`; this crate owns only
//! the byte layout (fixed outer header plus layer-body framing).
//!
//! ## Byte layout (v1 header, all multi-byte integers big-endian)
//!
//! | Offset | Size | Field        | Type  |
//! |--------|------|--------------|-------|
//! | 0      | 1    | `version`    | `u8`  |
//! | 1      | 2    | `suite_id`   | `u16` |
//! | 3      | 4    | `circuit_id` | `u32` |
//! | 7      | 1    | `hop_index`  | `u8`  |
//! | 8      | 4    | `replay_tag` | `u32` |
//! | 12     | 2    | `payload_len`| `u16` |
//! | 14     | 2    | `padding_len`| `u16` |
//!
//! Total: **16 bytes** ([`HEADER_SIZE`]) — a whole multiple of the candidate
//! 16-byte layer-boundary alignment of docs/routing/packet-format.md §4.6.
//! The `suite_id` field carries the cryptographic suite identifier selected
//! for the circuit (ADR-0012: the header layout carries a suite identifier so
//! a migrated circuit is self-describing on the wire); the codec itself stays
//! permissive on the value — suite validation is the crypto registry's job
//! (`stars_crypto::registry`), not the codec's. All widths remain candidate
//! parameters pending the interoperability freeze — docs/routing/
//! packet-format.md itself proposes different candidate widths (8-byte
//! circuit IDs, 8-byte replay tags) and §7 of that document states nothing is
//! frozen.
//!
//! ## Alignment and padding policy
//!
//! * No implicit padding: fields are byte-packed at the offsets above.
//! * Readers never assume alignment; every field is read via explicit
//!   big-endian byte assembly (no `#[repr]` games, no casting).
//! * `padding_len` counts padding appended within the current layer per
//!   the profile-driven policy (LOW_LATENCY minimal / BALANCED_PRIVACY
//!   standard / HIGH_ANONYMITY quantized buckets,
//!   docs/routing/traffic-obfuscation.md); the policy engine is M3 work.
//!
//! ## Security invariants
//!
//! * The header is bound as AEAD associated data in every layer
//!   (docs/routing/packet-format.md §4.1) — this codec only parses, it
//!   never authenticates. Callers MUST NOT act on decoded fields before the
//!   owning hop's AEAD layer verifies.
//! * Unknown versions fail closed (docs/routing/packet-format.md §4.5:
//!   relays reject unknown versions rather than guess).
//! * [`replay_tag`] passes through the per-hop sliding window
//!   (`stars_crypto::replay`) before any forwarding decision.
//!
//! This crate is pure std and dependency-free on purpose: the four platform
//! clients (docs/clients/client-protocol.md §4.1) port this exact layout,
//! so it stays minimal, byte-exact, and trivial to mirror.

/// v1 wire-format version carried in every packet header. This is the
/// version of the packet format itself; the handshake carries its own
/// control-plane version (`stars_proto::PROTOCOL_VERSION`). The two are
/// versioned per docs/cryptography/protocol-versioning.md §4.1.
pub const PROTOCOL_VERSION: u8 = 1;

// Onion layer framing (implemented, unaudited): hop hints and the per-layer
// length fields that sit inside each hop's AEAD body. Kept in its own module
// so the fixed header and the layer-body layout stay independently portable.
pub mod onion;

/// Exact encoded size of the v1 fixed header in bytes (see module docs for
/// the layout table).
pub const HEADER_SIZE: usize = 16;

/// Candidate ceiling on the payload length field. The client exposes a
/// reduced tunnel MTU so encapsulated packets fit the path MTU without
/// fragmentation (docs/routing/packet-format.md §4.4); the exact value is
/// frozen with benchmarks and may change with the interoperability freeze.
/// Enforced fail-closed at both encode and decode.
pub const MAX_PAYLOAD: u16 = 1400;

/// The v1 fixed packet header (see module docs for the byte layout).
///
/// Build via [`PacketHeader::new`] (which stamps
/// [`PROTOCOL_VERSION`]) or decode from bytes with [`PacketHeader::decode`].
/// All fields are candidate-width per docs/routing/packet-format.md §4.1.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PacketHeader {
    /// Wire-format version; must equal [`PROTOCOL_VERSION`] on decode.
    pub version: u8,
    /// Cryptographic suite identifier selected for this circuit
    /// (registry ids live in `stars_crypto`; ADR-0012 header-carried suite
    /// id). Validated by the crypto registry, not by this codec.
    pub suite_id: u16,
    /// Relay-local circuit handle assigned at setup (candidate width).
    pub circuit_id: u32,
    /// Index of the hop whose replay window and keys authenticate this
    /// packet; the onion construction lives in `stars_crypto::onion`.
    pub hop_index: u8,
    /// Strictly increasing per-circuit packet index; feeds the per-hop
    /// replay window (candidate width; widened to u64 per circuit).
    pub replay_tag: u32,
    /// Byte count of the enclosed payload (≤ [`MAX_PAYLOAD`], fail closed).
    pub payload_len: u16,
    /// Padding appended within the current layer (profile-driven, M3).
    pub padding_len: u16,
}

/// Codec and header-validation failures.
///
/// Codes surface on the wire as `MESSAGE_MALFORMED` / `FRAMING_ERROR`
/// (canonical decimal codes 1020 / 1021) or `HANDSHAKE_VERSION_UNSUPPORTED`
/// (1001) per docs/api/errors.md §4.2 — the decimal registry is the single
/// numeric source (the former hex-style candidate codes are retired).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HeaderError {
    /// Input is not exactly [`HEADER_SIZE`] bytes.
    InvalidLength {
        /// The exact size the v1 header must have.
        expected: usize,
        /// The size that was presented.
        actual: usize,
    },
    /// The version byte is not [`PROTOCOL_VERSION`] — fail closed, never
    /// guess (docs/routing/packet-format.md §4.5).
    UnsupportedVersion {
        /// The version byte that was encountered.
        encountered: u8,
        /// The version this build speaks.
        expected: u8,
    },
    /// The payload length exceeds [`MAX_PAYLOAD`].
    PayloadTooLarge {
        /// The offending length value.
        len: u16,
        /// The enforced ceiling.
        max: u16,
    },
}

impl std::fmt::Display for HeaderError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            HeaderError::InvalidLength { expected, actual } => write!(
                f,
                "invalid header length: expected {expected} bytes, got {actual}",
            ),
            HeaderError::UnsupportedVersion {
                encountered,
                expected,
            } => write!(
                f,
                "unsupported header version {encountered} (expected {expected})",
            ),
            HeaderError::PayloadTooLarge { len, max } => {
                write!(f, "payload length {len} exceeds maximum {max}")
            }
        }
    }
}

impl std::error::Error for HeaderError {}

impl PacketHeader {
    /// Builds a v1 header, stamping [`PROTOCOL_VERSION`] and enforcing the
    /// [`MAX_PAYLOAD`] ceiling. Other fields are caller-defined; their
    /// semantic bounds (e.g. hop reachability, suite-id validity) are
    /// enforced by the M3 data-plane logic and the crypto registry, not by
    /// the codec.
    pub fn new(
        suite_id: u16,
        circuit_id: u32,
        hop_index: u8,
        replay_tag: u32,
        payload_len: u16,
        padding_len: u16,
    ) -> Result<PacketHeader, HeaderError> {
        if payload_len > MAX_PAYLOAD {
            return Err(HeaderError::PayloadTooLarge {
                len: payload_len,
                max: MAX_PAYLOAD,
            });
        }
        Ok(PacketHeader {
            version: PROTOCOL_VERSION,
            suite_id,
            circuit_id,
            hop_index,
            replay_tag,
            payload_len,
            padding_len,
        })
    }

    /// Encodes into the fixed [`HEADER_SIZE`]-byte big-endian layout.
    ///
    /// Returns [`HeaderError::PayloadTooLarge`] if a directly-constructed
    /// header (public fields) violates the [`MAX_PAYLOAD`] ceiling.
    pub fn encode(&self) -> Result<[u8; HEADER_SIZE], HeaderError> {
        if self.payload_len > MAX_PAYLOAD {
            return Err(HeaderError::PayloadTooLarge {
                len: self.payload_len,
                max: MAX_PAYLOAD,
            });
        }
        let mut out = [0u8; HEADER_SIZE];
        out[0] = self.version;
        out[1..3].copy_from_slice(&self.suite_id.to_be_bytes());
        out[3..7].copy_from_slice(&self.circuit_id.to_be_bytes());
        out[7] = self.hop_index;
        out[8..12].copy_from_slice(&self.replay_tag.to_be_bytes());
        out[12..14].copy_from_slice(&self.payload_len.to_be_bytes());
        out[14..16].copy_from_slice(&self.padding_len.to_be_bytes());
        Ok(out)
    }

    /// Decodes and validates a v1 header.
    ///
    /// Fails closed on wrong length, unknown version, or an oversized
    /// payload-length field. Decoding never authenticates: the caller binds
    /// these bytes as AEAD associated data (module docs, Security
    /// invariants).
    pub fn decode(bytes: &[u8]) -> Result<PacketHeader, HeaderError> {
        if bytes.len() != HEADER_SIZE {
            return Err(HeaderError::InvalidLength {
                expected: HEADER_SIZE,
                actual: bytes.len(),
            });
        }
        let version = bytes[0];
        if version != PROTOCOL_VERSION {
            return Err(HeaderError::UnsupportedVersion {
                encountered: version,
                expected: PROTOCOL_VERSION,
            });
        }
        let suite_id = u16::from_be_bytes([bytes[1], bytes[2]]);
        let circuit_id = u32::from_be_bytes([bytes[3], bytes[4], bytes[5], bytes[6]]);
        let hop_index = bytes[7];
        let replay_tag = u32::from_be_bytes([bytes[8], bytes[9], bytes[10], bytes[11]]);
        let payload_len = u16::from_be_bytes([bytes[12], bytes[13]]);
        let padding_len = u16::from_be_bytes([bytes[14], bytes[15]]);
        if payload_len > MAX_PAYLOAD {
            return Err(HeaderError::PayloadTooLarge {
                len: payload_len,
                max: MAX_PAYLOAD,
            });
        }
        Ok(PacketHeader {
            version,
            suite_id,
            circuit_id,
            hop_index,
            replay_tag,
            payload_len,
            padding_len,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::{HeaderError, PacketHeader, HEADER_SIZE, MAX_PAYLOAD, PROTOCOL_VERSION};

    #[test]
    fn roundtrip_typical_values() {
        let header = PacketHeader::new(0x0301, 0x1122_3344, 1, 500, 512, 16).expect("valid header");
        assert_eq!(header.version, PROTOCOL_VERSION);
        let bytes = header.encode().expect("encode");
        assert_eq!(bytes.len(), HEADER_SIZE);
        let decoded = PacketHeader::decode(&bytes).expect("decode");
        assert_eq!(decoded, header);
    }

    #[test]
    fn roundtrip_extreme_values() {
        // Zero and maximal field values must survive the codec unchanged.
        let header =
            PacketHeader::new(u16::MAX, u32::MAX, u8::MAX, u32::MAX, MAX_PAYLOAD, u16::MAX)
                .expect("valid header");
        let decoded = PacketHeader::decode(&header.encode().expect("encode")).expect("decode");
        assert_eq!(decoded, header);
        let zero = PacketHeader::new(0, 0, 0, 1, 0, 0).expect("valid header");
        let decoded_zero = PacketHeader::decode(&zero.encode().expect("encode")).expect("decode");
        assert_eq!(decoded_zero, zero);
    }

    #[test]
    fn encoded_bytes_match_layout_exactly() {
        // Golden layout check: pins offsets, endianness, and header size so
        // any accidental format change fails a test (the four platform
        // clients mirror these exact bytes, docs/clients/client-protocol.md
        // §4.1).
        let header =
            PacketHeader::new(0x0301, 0x1122_3344, 2, 0xAABB_CCDD, 100, 7).expect("valid header");
        let bytes = header.encode().expect("encode");
        let expected: [u8; HEADER_SIZE] = [
            0x01, // version = PROTOCOL_VERSION
            0x03, 0x01, // suite_id = 0x0301 (X25519 + ML-KEM-768), big-endian
            0x11, 0x22, 0x33, 0x44, // circuit_id, big-endian
            0x02, // hop_index
            0xAA, 0xBB, 0xCC, 0xDD, // replay_tag, big-endian
            0x00, 0x64, // payload_len = 100, big-endian
            0x00, 0x07, // padding_len = 7, big-endian
        ];
        assert_eq!(bytes, expected);
        let decoded = PacketHeader::decode(&expected).expect("decode");
        assert_eq!(decoded, header);
    }

    #[test]
    fn rejects_short_and_long_buffers() {
        let header = PacketHeader::new(0x0301, 1, 0, 1, 10, 0).expect("valid header");
        let bytes = header.encode().expect("encode");
        let short: &[u8] = &bytes[..HEADER_SIZE - 1];
        let tail: &[u8] = &bytes[1..];
        let mut long_storage = [0u8; HEADER_SIZE + 1];
        long_storage[..HEADER_SIZE].copy_from_slice(&bytes);
        let long: &[u8] = &long_storage[..];
        for malformed in [short, tail, long] {
            match PacketHeader::decode(malformed) {
                Err(HeaderError::InvalidLength { expected, actual }) => {
                    assert_eq!(expected, HEADER_SIZE);
                    assert_eq!(actual, malformed.len());
                }
                other => panic!("expected InvalidLength, got {other:?}"),
            }
        }
    }

    #[test]
    fn rejects_empty_buffer() {
        match PacketHeader::decode(&[]) {
            Err(HeaderError::InvalidLength { expected, actual }) => {
                assert_eq!(expected, HEADER_SIZE);
                assert_eq!(actual, 0);
            }
            other => panic!("expected InvalidLength, got {other:?}"),
        }
    }

    #[test]
    fn rejects_unknown_versions() {
        let header = PacketHeader::new(0x0301, 1, 0, 1, 10, 0).expect("valid header");
        let mut bytes = header.encode().expect("encode");
        for bad_version in [0u8, 2, 255] {
            bytes[0] = bad_version;
            match PacketHeader::decode(&bytes) {
                Err(HeaderError::UnsupportedVersion {
                    encountered,
                    expected,
                }) => {
                    assert_eq!(encountered, bad_version);
                    assert_eq!(expected, PROTOCOL_VERSION);
                }
                other => panic!("expected UnsupportedVersion, got {other:?}"),
            }
        }
    }

    #[test]
    fn rejects_oversized_payload_at_construction() {
        match PacketHeader::new(0x0301, 1, 0, 1, MAX_PAYLOAD + 1, 0) {
            Err(HeaderError::PayloadTooLarge { len, max }) => {
                assert_eq!(len, MAX_PAYLOAD + 1);
                assert_eq!(max, MAX_PAYLOAD);
            }
            other => panic!("expected PayloadTooLarge, got {other:?}"),
        }
        // The ceiling itself must be accepted.
        assert!(PacketHeader::new(0x0301, 1, 0, 1, MAX_PAYLOAD, 0).is_ok());
    }

    #[test]
    fn rejects_oversized_payload_at_encode_and_decode() {
        // Directly-constructed header (public fields) bypassing new():
        let oversized = PacketHeader {
            version: PROTOCOL_VERSION,
            suite_id: 0x0301,
            circuit_id: 1,
            hop_index: 0,
            replay_tag: 1,
            payload_len: MAX_PAYLOAD + 1,
            padding_len: 0,
        };
        assert!(matches!(
            oversized.encode(),
            Err(HeaderError::PayloadTooLarge { .. })
        ));
        // Malformed length field on the wire fails closed at decode:
        let mut bytes = [0u8; HEADER_SIZE];
        bytes[0] = PROTOCOL_VERSION;
        bytes[12..14].copy_from_slice(&2000u16.to_be_bytes());
        assert!(matches!(
            PacketHeader::decode(&bytes),
            Err(HeaderError::PayloadTooLarge { .. })
        ));
    }

    #[test]
    fn error_messages_mention_the_offending_values() {
        // Operators must be able to diagnose a mismatch without extra
        // tooling (and never with more diagnostics than the public version
        // fields allow, docs/cryptography/protocol-versioning.md §4.5).
        let error = PacketHeader::decode(&[0u8; 7]).expect_err("short buffer");
        let rendered = error.to_string();
        assert!(rendered.contains("16"), "message: {rendered}");
        let error = PacketHeader::decode(&[0u8; HEADER_SIZE]).expect_err("version 0");
        let rendered = error.to_string();
        assert!(rendered.contains("version"), "message: {rendered}");
    }
}
