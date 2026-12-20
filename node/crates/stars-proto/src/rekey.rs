//! `REKEY_SYNC` — bidirectional epoch confirmation (canonical binary form).
//!
//! Status: IMPLEMENTED (unaudited); the layout is the candidate one and is
//! frozen only with the interoperability freeze. Rekey in v1 derives from the
//! per-hop handshake chain — there is no mid-circuit renegotiation
//! (docs/architecture/data-plane.md §4.3): both directions of a circuit
//! advance their key chain one epoch at a time, and `REKEY_SYNC`
//! (docs/clients/client-protocol.md §4.3) is the confirmation frame that
//! binds the two sides to the same epoch transition.
//!
//! The 16-byte `confirm_tag` is authenticated material: it proves possession
//! of the current chain pseudorandom key and is bound to exactly one epoch.
//! It is therefore carried as raw bytes — no serde, no map ordering, no
//! platform integer layout — and the encoding is fixed-width and byte-exact.
//! The semantics live in `stars_crypto::hybrid`; this module is only the
//! codec. The sender computes
//! `stars_crypto::hybrid::rekey_confirmation_tag` BEFORE advancing its key
//! chain (`HopKeyChain::advance`), and the receiver validates the tag with
//! `stars_crypto::hybrid::rekey_confirm` and only then advances. Those
//! semantic checks — epoch succession and tag validity — are the handler's
//! job, deliberately not decode-time checks here; a failed confirmation maps
//! to `REKEY_FAILED` (1026, docs/api/errors.md §4.2).
//!
//! The message rides inside a [`crate::envelope`] frame of type
//! [`crate::envelope::MessageType::RekeySync`]. The envelope carries the
//! version byte, so the body has no version or suite fields of its own.
//!
//! ## `RekeySync` (bidirectional, 28 bytes)
//!
//! | Offset | Size | Field         | Type      |
//! |--------|------|---------------|-----------|
//! | 0      | 4    | `circuit_id`  | `u32` BE  |
//! | 4      | 8    | `epoch`       | `u64` BE  |
//! | 12     | 16   | `confirm_tag` | bytes     |

use crate::hop_setup::ProtoError;

/// Encoded size of [`RekeySync`].
pub const REKEY_SYNC_BYTES: usize = 28;

const U32_BYTES: usize = 4;
const U64_BYTES: usize = 8;
const CONFIRM_TAG_BYTES: usize = 16;

// Field offsets of RekeySync (see the layout table in the module docs).
const SYNC_CIRCUIT_ID: usize = 0;
const SYNC_EPOCH: usize = SYNC_CIRCUIT_ID + U32_BYTES;
const SYNC_CONFIRM_TAG: usize = SYNC_EPOCH + U64_BYTES;

/// Bidirectional epoch-confirmation message for one circuit: the relay-local
/// circuit handle, the epoch the tag confirms, and the 128-bit confirmation
/// tag over the current chain pseudorandom key (computed by
/// `stars_crypto::hybrid` before the sender advances its key chain). The tag
/// is authenticated material bound to exactly one epoch; it is validated by
/// the handler via `stars_crypto::hybrid::rekey_confirm`, never by this
/// codec.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RekeySync {
    /// The circuit this confirmation belongs to (relay-local handle, same
    /// width as the packet header circuit id).
    pub circuit_id: u32,
    /// The epoch this tag confirms; both sides must agree on exactly this
    /// transition (succession of epochs is the handler's semantic check).
    pub epoch: u64,
    /// 128-bit confirmation tag proving possession of the current chain
    /// pseudorandom key, bound to exactly one `epoch`.
    pub confirm_tag: [u8; CONFIRM_TAG_BYTES],
}

impl RekeySync {
    /// Encodes into the fixed [`REKEY_SYNC_BYTES`] layout (pure
    /// serialization; semantic validation happens at decode, on the
    /// receiving side).
    pub fn encode(&self) -> [u8; REKEY_SYNC_BYTES] {
        let mut out = [0u8; REKEY_SYNC_BYTES];
        put_u32(&mut out, SYNC_CIRCUIT_ID, self.circuit_id);
        put_u64(&mut out, SYNC_EPOCH, self.epoch);
        put_array(&mut out, SYNC_CONFIRM_TAG, &self.confirm_tag);
        out
    }

    /// Decodes a `REKEY_SYNC` body.
    ///
    /// Fails closed on a buffer that is not exactly [`REKEY_SYNC_BYTES`]
    /// ([`ProtoError::Truncated`] / [`ProtoError::TrailingBytes`]). There are
    /// no version or suite fields (the envelope frame carries the version
    /// byte) and the width is fixed, so no per-field bounds checks are needed
    /// at decode. What is deliberately NOT here: epoch succession and the
    /// validity of `confirm_tag` are semantic checks over authenticated
    /// material — the handler validates the tag with
    /// `stars_crypto::hybrid::rekey_confirm` and only then advances its key
    /// chain; a failed confirmation maps to `REKEY_FAILED` (1026).
    pub fn decode(bytes: &[u8]) -> Result<RekeySync, ProtoError> {
        if bytes.len() < REKEY_SYNC_BYTES {
            return Err(ProtoError::Truncated);
        }
        if bytes.len() > REKEY_SYNC_BYTES {
            return Err(ProtoError::TrailingBytes);
        }
        Ok(RekeySync {
            circuit_id: get_u32(bytes, SYNC_CIRCUIT_ID),
            epoch: get_u64(bytes, SYNC_EPOCH),
            confirm_tag: get_array(bytes, SYNC_CONFIRM_TAG),
        })
    }
}

fn put_u32(out: &mut [u8], offset: usize, value: u32) {
    out[offset..offset + U32_BYTES].copy_from_slice(&value.to_be_bytes());
}

fn put_u64(out: &mut [u8], offset: usize, value: u64) {
    out[offset..offset + U64_BYTES].copy_from_slice(&value.to_be_bytes());
}

fn put_array<const N: usize>(out: &mut [u8], offset: usize, value: &[u8; N]) {
    out[offset..offset + N].copy_from_slice(value);
}

fn get_u32(input: &[u8], offset: usize) -> u32 {
    let mut bytes = [0u8; U32_BYTES];
    bytes.copy_from_slice(&input[offset..offset + U32_BYTES]);
    u32::from_be_bytes(bytes)
}

fn get_u64(input: &[u8], offset: usize) -> u64 {
    let mut bytes = [0u8; U64_BYTES];
    bytes.copy_from_slice(&input[offset..offset + U64_BYTES]);
    u64::from_be_bytes(bytes)
}

fn get_array<const N: usize>(input: &[u8], offset: usize) -> [u8; N] {
    let mut out = [0u8; N];
    out.copy_from_slice(&input[offset..offset + N]);
    out
}

#[cfg(test)]
mod tests {
    use super::{RekeySync, REKEY_SYNC_BYTES};
    use crate::envelope::{frame, unframe, MessageType};
    use crate::hop_setup::ProtoError;
    use crate::PROTOCOL_VERSION;

    fn patterned_sync() -> RekeySync {
        RekeySync {
            circuit_id: 0x1122_3344,
            epoch: 0x0102_0304_0506_0708,
            confirm_tag: [0x9a; 16],
        }
    }

    #[test]
    fn rekey_sync_roundtrip_and_exact_layout() {
        let sync = patterned_sync();
        let bytes = sync.encode();
        assert_eq!(bytes.len(), REKEY_SYNC_BYTES);
        // Golden layout: every byte region belongs to exactly one field.
        assert_eq!(&bytes[0..4], &sync.circuit_id.to_be_bytes());
        assert_eq!(&bytes[4..12], &sync.epoch.to_be_bytes());
        assert_eq!(&bytes[12..28], &sync.confirm_tag);
        assert_eq!(bytes[0], 0x11);
        assert_eq!(bytes[3], 0x44);
        assert_eq!(bytes[4], 0x01);
        assert_eq!(bytes[11], 0x08);
        assert_eq!(bytes[12], 0x9a);
        assert_eq!(bytes[REKEY_SYNC_BYTES - 1], 0x9a);
        // 12 + 16 = 28: the tag ends exactly at the boundary.
        assert_eq!(12 + sync.confirm_tag.len(), REKEY_SYNC_BYTES);
        assert_eq!(RekeySync::decode(&bytes).expect("decodes"), sync);
    }

    #[test]
    fn rekey_sync_rejects_truncated_and_trailing() {
        let bytes = patterned_sync().encode();
        // One byte short of the fixed 28-byte width.
        assert_eq!(RekeySync::decode(&bytes[..27]), Err(ProtoError::Truncated));
        assert_eq!(RekeySync::decode(&[]), Err(ProtoError::Truncated));
        // One byte beyond the fixed width is refused, even when zero.
        let mut trailing = bytes.to_vec();
        trailing.push(0);
        assert_eq!(RekeySync::decode(&trailing), Err(ProtoError::TrailingBytes));
    }

    #[test]
    fn rekey_sync_rides_envelope_type_5() {
        let sync = patterned_sync();
        let encoded = sync.encode();
        let framed = frame(MessageType::RekeySync, PROTOCOL_VERSION, &encoded)
            .expect("28-byte body fits the envelope");
        // Header: type 5, the v1 protocol version, unpadded length 28.
        assert_eq!(framed[0], MessageType::RekeySync.code());
        assert_eq!(framed[1], PROTOCOL_VERSION);
        let (envelope, body) = unframe(&framed).expect("unframes");
        assert_eq!(envelope.message_type, MessageType::RekeySync.code());
        assert_eq!(envelope.known_message_type(), Some(MessageType::RekeySync));
        assert_eq!(envelope.version, PROTOCOL_VERSION);
        assert_eq!(usize::from(envelope.length), REKEY_SYNC_BYTES);
        assert_eq!(RekeySync::decode(body).expect("decodes"), sync);
    }
}
