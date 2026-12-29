//! Canonical binary control-plane envelope.
//!
//! Status: IMPLEMENTED (unaudited); the layout is the candidate one from
//! docs/clients/client-protocol.md §4.2 and is frozen only with the
//! interoperability freeze. Every control-plane and setup message rides this
//! fixed envelope; the type-specific body that follows is defined by the
//! owning module (for the per-hop handshake, [`crate::hop_setup`]).
//!
//! ## Layout (integers big-endian)
//!
//! | Offset | Size | Field   | Type  |
//! |--------|------|---------|-------|
//! | 0      | 1    | type    | `u8`  |
//! | 1      | 1    | version | `u8`  |
//! | 2      | 2    | length  | `u16` |
//! | 4      | n    | body    | bytes |
//! | 4 + n  | p    | padding | zero bytes |
//!
//! `length` is the **unpadded** body length. Zero padding is appended so the
//! total frame size is a whole multiple of [`ALIGNMENT`] (16 bytes, the
//! candidate layer-boundary alignment of docs/routing/packet-format.md
//! §4.6); the smallest possible frame is therefore 16 bytes. The four header
//! bytes are fixed — there is no chunking here: setup messages larger than one
//! datagram are chunked and reassembled by the transport that carries these
//! frames (docs/clients/client-protocol.md §4.2), and the handshake
//! transcript hashes the full reassembled body.
//!
//! ## Canonical form
//!
//! [`frame`] always emits zero padding and [`unframe`] refuses any frame
//! whose bytes beyond `length` are not zero ([`EnvelopeError::LengthMismatch`]),
//! so exactly one byte string encodes each (type, version, body) triple. The
//! `version` byte is carried, not checked: version negotiation is the
//! caller's job ([`crate::negotiate_version`]), and an unknown `version` must
//! reach it to be refused with the right registry code.

use std::fmt;

/// Frame sizes are multiples of this many bytes (candidate alignment,
/// docs/routing/packet-format.md §4.6).
pub const ALIGNMENT: usize = 16;

/// Size of the fixed envelope header: type (1) + version (1) + length (2).
pub const HEADER_BYTES: usize = 4;

/// Largest body one envelope can carry (the `u16` length field).
pub const MAX_BODY_BYTES: usize = u16::MAX as usize;

/// The decoded fixed header of one envelope frame.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Envelope {
    /// Message type byte; a known value after [`unframe`] (see
    /// [`Envelope::known_message_type`]).
    pub message_type: u8,
    /// Control-plane protocol version carried by the sender (validated by
    /// the caller, not by the envelope).
    pub version: u8,
    /// Unpadded body length in bytes.
    pub length: u16,
}

impl Envelope {
    /// The typed message type, or `None` for a type byte this build does not
    /// know (only possible for an [`Envelope`] built by hand: [`unframe`]
    /// rejects unknown types).
    pub fn known_message_type(&self) -> Option<MessageType> {
        MessageType::from_u8(self.message_type)
    }
}

/// Control-plane message types (docs/clients/client-protocol.md §4.3).
///
/// The discriminant is the envelope's type byte. Values are never reused or
/// renumbered; a new message type appends a value.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum MessageType {
    /// 1 — client opening message of the versioned handshake.
    ClientHello = 1,
    /// 2 — node reply to a client hello.
    NodeHello = 2,
    /// 3 — per-hop circuit setup (the handshake exchange of
    /// [`crate::hop_setup`]).
    CircuitSetup = 3,
    /// 4 — bidirectional liveness message.
    Heartbeat = 4,
    /// 5 — rekey synchronization.
    RekeySync = 5,
    /// 6 — circuit teardown.
    Teardown = 6,
    /// 7 — error envelope carrying a registry code.
    Error = 7,
}

impl MessageType {
    /// The envelope type byte for this message type.
    pub const fn code(self) -> u8 {
        self as u8
    }

    /// Maps an envelope type byte back to a known message type; `None` for
    /// unknown values (fail closed, never guess).
    pub const fn from_u8(value: u8) -> Option<Self> {
        Some(match value {
            1 => MessageType::ClientHello,
            2 => MessageType::NodeHello,
            3 => MessageType::CircuitSetup,
            4 => MessageType::Heartbeat,
            5 => MessageType::RekeySync,
            6 => MessageType::Teardown,
            7 => MessageType::Error,
            _ => return None,
        })
    }
}

/// Envelope framing failures. On the wire these surface as `MESSAGE_MALFORMED`
/// (1020) or `FRAMING_ERROR` (1021) per docs/api/errors.md §4.2.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EnvelopeError {
    /// The buffer is shorter than the [`HEADER_BYTES`]-byte fixed header.
    Truncated,
    /// The total frame size is not a multiple of [`ALIGNMENT`].
    BadAlignment,
    /// `length` does not describe the body region: it exceeds the padded
    /// capacity, or the bytes beyond `length` are not zero padding.
    LengthMismatch,
    /// The body is longer than [`MAX_BODY_BYTES`].
    BodyTooLarge,
    /// The type byte is not a known [`MessageType`]; fail closed.
    UnknownMessageType(u8),
}

impl fmt::Display for EnvelopeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            EnvelopeError::Truncated => {
                write!(f, "envelope shorter than the {HEADER_BYTES}-byte header")
            }
            EnvelopeError::BadAlignment => {
                write!(f, "envelope size is not a multiple of {ALIGNMENT} bytes")
            }
            EnvelopeError::LengthMismatch => {
                write!(f, "envelope length does not match its padded body")
            }
            EnvelopeError::BodyTooLarge => {
                write!(f, "envelope body exceeds {MAX_BODY_BYTES} bytes")
            }
            EnvelopeError::UnknownMessageType(value) => {
                write!(f, "unknown envelope message type {value}")
            }
        }
    }
}

impl std::error::Error for EnvelopeError {}

/// Frames `body` as `[type:1][version:1][length:2] || body || zero padding`.
///
/// `length` is the unpadded body length; padding extends the frame to a
/// multiple of [`ALIGNMENT`]. Fails with [`EnvelopeError::BodyTooLarge`] when
/// the body does not fit the `u16` length field.
pub fn frame(
    message_type: MessageType,
    version: u8,
    body: &[u8],
) -> Result<Vec<u8>, EnvelopeError> {
    let length = u16::try_from(body.len()).map_err(|_| EnvelopeError::BodyTooLarge)?;
    let unpadded_len = HEADER_BYTES + body.len();
    let total_len = unpadded_len.div_ceil(ALIGNMENT) * ALIGNMENT;
    let mut out = vec![0u8; total_len];
    out[0] = message_type.code();
    out[1] = version;
    out[2..HEADER_BYTES].copy_from_slice(&length.to_be_bytes());
    out[HEADER_BYTES..unpadded_len].copy_from_slice(body);
    Ok(out)
}

/// Validates and decodes one envelope frame, returning the header and the
/// unpadded body slice (padding excluded).
///
/// Fails closed on a frame shorter than the fixed header
/// ([`EnvelopeError::Truncated`]), a size that is not a multiple of
/// [`ALIGNMENT`] ([`EnvelopeError::BadAlignment`]), an unknown type byte
/// ([`EnvelopeError::UnknownMessageType`]), and a `length` that does not
/// match the padded body region ([`EnvelopeError::LengthMismatch`]). The
/// `version` byte is returned unchecked for the caller's negotiation.
pub fn unframe(bytes: &[u8]) -> Result<(Envelope, &[u8]), EnvelopeError> {
    if bytes.len() < HEADER_BYTES {
        return Err(EnvelopeError::Truncated);
    }
    if !bytes.len().is_multiple_of(ALIGNMENT) {
        return Err(EnvelopeError::BadAlignment);
    }
    let message_type = bytes[0];
    if MessageType::from_u8(message_type).is_none() {
        return Err(EnvelopeError::UnknownMessageType(message_type));
    }
    let version = bytes[1];
    let length = usize::from(u16::from_be_bytes([bytes[2], bytes[3]]));
    let body_region = &bytes[HEADER_BYTES..];
    if length > body_region.len() {
        return Err(EnvelopeError::LengthMismatch);
    }
    let (body, padding) = body_region.split_at(length);
    if padding.iter().any(|&byte| byte != 0) {
        return Err(EnvelopeError::LengthMismatch);
    }
    Ok((
        Envelope {
            message_type,
            version,
            length: u16::try_from(body.len()).expect("body length was read from a u16 field"),
        },
        body,
    ))
}

#[cfg(test)]
mod tests {
    use super::{
        frame, unframe, Envelope, EnvelopeError, MessageType, ALIGNMENT, HEADER_BYTES,
        MAX_BODY_BYTES,
    };

    #[test]
    fn envelope_roundtrip_and_alignment() {
        let mut body = Vec::new();
        for seed in 0..1000u32 {
            body.push(u8::try_from(seed % 251).expect("fits"));
        }
        // Body lengths around the alignment boundary, plus empty and large.
        let lengths = [0usize, 1, 11, 12, 13, 15, 16, 27, 28, 100, 1000];
        for (index, message_type) in [
            MessageType::ClientHello,
            MessageType::NodeHello,
            MessageType::CircuitSetup,
            MessageType::Heartbeat,
            MessageType::RekeySync,
            MessageType::Teardown,
            MessageType::Error,
        ]
        .into_iter()
        .enumerate()
        {
            // Types are numbered 1..=7 in declaration order (never reused).
            assert_eq!(usize::from(message_type.code()), index + 1);
            assert_eq!(
                MessageType::from_u8(message_type.code()),
                Some(message_type)
            );
            for &len in &lengths {
                let payload = &body[..len];
                let framed = frame(message_type, 7, payload).expect("frames");
                // Total size: a multiple of the alignment, never below it.
                assert_eq!(framed.len() % ALIGNMENT, 0);
                assert!(framed.len() >= ALIGNMENT);
                assert_eq!(
                    framed.len(),
                    (HEADER_BYTES + len).div_ceil(ALIGNMENT) * ALIGNMENT
                );
                // Header: type, version, unpadded length (big-endian).
                assert_eq!(framed[0], message_type.code());
                assert_eq!(framed[1], 7);
                let expected_len = u16::try_from(len).expect("fits").to_be_bytes();
                assert_eq!(&framed[2..HEADER_BYTES], &expected_len);
                // Body then zero padding.
                assert_eq!(&framed[HEADER_BYTES..HEADER_BYTES + len], payload);
                assert!(framed[HEADER_BYTES + len..].iter().all(|&byte| byte == 0));

                let (envelope, decoded) = unframe(&framed).expect("unframes");
                assert_eq!(
                    envelope,
                    Envelope {
                        message_type: message_type.code(),
                        version: 7,
                        length: u16::try_from(len).expect("fits"),
                    }
                );
                assert_eq!(envelope.known_message_type(), Some(message_type));
                assert_eq!(decoded, payload);
            }
        }
        // The largest body fits exactly and still aligns.
        let biggest = vec![0xabu8; MAX_BODY_BYTES];
        let framed = frame(MessageType::CircuitSetup, 1, &biggest).expect("frames");
        assert_eq!(framed.len() % ALIGNMENT, 0);
        let (envelope, decoded) = unframe(&framed).expect("unframes");
        assert_eq!(usize::from(envelope.length), MAX_BODY_BYTES);
        assert_eq!(decoded, &biggest[..]);
    }

    #[test]
    fn envelope_length_mismatch_rejected() {
        let framed = frame(MessageType::Heartbeat, 1, &[1, 2, 3, 4]).expect("frames");

        // Declared length beyond the padded capacity.
        let mut too_long = framed.clone();
        too_long[2..HEADER_BYTES]
            .copy_from_slice(&u16::try_from(framed.len()).expect("fits").to_be_bytes());
        assert_eq!(unframe(&too_long), Err(EnvelopeError::LengthMismatch));

        // Declared length shorter than the body: the leftover bytes are not
        // zero padding, so the frame is not canonical.
        let mut too_short = framed.clone();
        too_short[2..HEADER_BYTES].copy_from_slice(&2u16.to_be_bytes());
        assert_eq!(unframe(&too_short), Err(EnvelopeError::LengthMismatch));

        // Non-zero padding is refused even when length itself is consistent.
        let mut dirty_padding = frame(MessageType::Heartbeat, 1, &[1, 2]).expect("frames");
        *dirty_padding.last_mut().expect("non-empty") = 0x01;
        assert_eq!(unframe(&dirty_padding), Err(EnvelopeError::LengthMismatch));

        // Shorter than the fixed header.
        assert_eq!(unframe(&[]), Err(EnvelopeError::Truncated));
        assert_eq!(
            unframe(&framed[..HEADER_BYTES - 1]),
            Err(EnvelopeError::Truncated)
        );

        // Total size off the alignment grid.
        let mut misaligned = framed.clone();
        misaligned.push(0);
        assert_eq!(unframe(&misaligned), Err(EnvelopeError::BadAlignment));
        let mut short_frame = framed[..ALIGNMENT - 1].to_vec();
        short_frame[2..HEADER_BYTES].copy_from_slice(&0u16.to_be_bytes());
        assert_eq!(unframe(&short_frame), Err(EnvelopeError::BadAlignment));

        // A body that cannot be declared in u16 is refused at frame time.
        let oversized = vec![0u8; MAX_BODY_BYTES + 1];
        assert_eq!(
            frame(MessageType::CircuitSetup, 1, &oversized),
            Err(EnvelopeError::BodyTooLarge)
        );
    }

    #[test]
    fn unknown_message_type_rejected() {
        for unknown in [0u8, 8, 42, 255] {
            let mut framed = frame(MessageType::Error, 1, b"code").expect("frames");
            framed[0] = unknown;
            assert_eq!(
                unframe(&framed),
                Err(EnvelopeError::UnknownMessageType(unknown))
            );
            assert_eq!(MessageType::from_u8(unknown), None);
        }
        // Every defined type is known and keeps its documented value.
        let expected = [
            (1u8, MessageType::ClientHello),
            (2, MessageType::NodeHello),
            (3, MessageType::CircuitSetup),
            (4, MessageType::Heartbeat),
            (5, MessageType::RekeySync),
            (6, MessageType::Teardown),
            (7, MessageType::Error),
        ];
        for (code, message_type) in expected {
            assert_eq!(MessageType::from_u8(code), Some(message_type));
            assert_eq!(message_type.code(), code);
        }
    }
}
