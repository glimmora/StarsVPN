//! Per-hop handshake messages of the hybrid X25519 + ML-KEM-768 circuit
//! setup (canonical binary form).
//!
//! Status: IMPLEMENTED (unaudited); the layout is the candidate one and is
//! frozen only with the interoperability freeze. These are the exact bytes
//! the handshake transcript is computed over (docs/cryptography/
//! hybrid-key-exchange.md §4.3: version, suite identifiers, identity
//! commitments, circuit id and nonce, ephemeral public keys, and the KEM
//! ciphertext), so the encoding is fixed-width and byte-exact: no serde, no
//! map ordering, no platform integer layout. The handshake state machine that
//! builds and consumes these messages is `stars_crypto::hybrid`; this module
//! is only the codec plus the decode-time validation that is a framing
//! concern (length, version, suite identifiers).
//!
//! Both messages travel inside a [`crate::envelope`] frame of type
//! [`crate::envelope::MessageType::CircuitSetup`]; setup is kilobyte-scale
//! and never rides the data plane (docs/routing/packet-format.md §4.4).
//!
//! ## `HopSetup` (client → relay, 1,325 bytes)
//!
//! | Offset | Size | Field | Type |
//! |--------|------|-------|------|
//! | 0      | 1    | `version` | `u8` |
//! | 1      | 2    | `kem_suite` | `u16` BE |
//! | 3      | 2    | `kdf_suite` | `u16` BE |
//! | 5      | 2    | `aead_suite` | `u16` BE |
//! | 7      | 1    | `hop_index` | `u8` |
//! | 8      | 1    | `hop_count` | `u8` |
//! | 9      | 4    | `circuit_id` | `u32` BE |
//! | 13     | 32   | `circuit_nonce` | bytes |
//! | 45     | 32   | `client_identity_commitment` | bytes |
//! | 77     | 32   | `ml_kem_ek_hash` | bytes |
//! | 109    | 32   | `client_nonce` | bytes |
//! | 141    | 32   | `client_x25519_pk` | bytes |
//! | 173    | 32   | `quote_hash` | bytes |
//! | 205    | 32   | `escrow_id` | bytes |
//! | 237    | 1088 | `ml_kem_ciphertext` | bytes |
//!
//! ## `HopSetupAck` (relay → client, 121 + `sig_len` bytes)
//!
//! | Offset | Size | Field | Type |
//! |--------|------|-------|------|
//! | 0      | 1    | `version` | `u8` |
//! | 1      | 2    | `kem_suite` | `u16` BE |
//! | 3      | 2    | `kdf_suite` | `u16` BE |
//! | 5      | 2    | `aead_suite` | `u16` BE |
//! | 7      | 32   | `node_identity_commitment` | bytes |
//! | 39     | 32   | `node_nonce` | bytes |
//! | 71     | 32   | `node_x25519_pk` | bytes |
//! | 103    | 16   | `confirm_tag` | bytes |
//! | 119    | 2    | `sig_len` | `u16` BE |
//! | 121    | n    | `signature` | bytes |
//!
//! The signature covers exactly the first [`HOP_SETUP_ACK_TRANSCRIPT_BYTES`]
//! (119) bytes — every field before `sig_len` — and is produced with the
//! node's ML-DSA-65 identity key (docs/cryptography/authentication.md).
//! `sig_len` is bounded at [`MAX_SIGNATURE_BYTES`] (the ML-DSA-65 signature
//! is 3,309 bytes; the bound leaves room for a successor suite).

use stars_crypto::aead::AEAD_CHACHA20_POLY1305;
use stars_crypto::hybrid::HandshakeError;
use stars_crypto::kdf::KDF_HKDF_SHA256;
use stars_crypto::kem::{KEM_X25519_PLUS_ML_KEM_768, ML_KEM_768_CIPHERTEXT_BYTES};

/// Encoded size of [`HopSetup`].
pub const HOP_SETUP_BYTES: usize = 1325;

/// Size of the signed portion of [`HopSetupAck`]: bytes `0..119`, i.e. every
/// field before `sig_len`.
pub const HOP_SETUP_ACK_TRANSCRIPT_BYTES: usize = 119;

/// Fixed part of [`HopSetupAck`]: the signed 119 bytes plus the 2-byte
/// `sig_len`.
pub const HOP_SETUP_ACK_FIXED_BYTES: usize = HOP_SETUP_ACK_TRANSCRIPT_BYTES + 2;

/// Largest signature an ack may carry. Refused beyond this at encode and
/// decode (fail closed before any allocation or verification work).
pub const MAX_SIGNATURE_BYTES: usize = 4096;

const U16_BYTES: usize = 2;
const U32_BYTES: usize = 4;
const HASH_BYTES: usize = 32;
const CONFIRM_TAG_BYTES: usize = 16;

// Field offsets of HopSetup (see the layout table in the module docs).
const SETUP_VERSION: usize = 0;
const SETUP_KEM: usize = 1;
const SETUP_KDF: usize = SETUP_KEM + U16_BYTES;
const SETUP_AEAD: usize = SETUP_KDF + U16_BYTES;
const SETUP_HOP_INDEX: usize = SETUP_AEAD + U16_BYTES;
const SETUP_HOP_COUNT: usize = SETUP_HOP_INDEX + 1;
const SETUP_CIRCUIT_ID: usize = SETUP_HOP_COUNT + 1;
const SETUP_CIRCUIT_NONCE: usize = SETUP_CIRCUIT_ID + U32_BYTES;
const SETUP_CLIENT_IDENTITY_COMMITMENT: usize = SETUP_CIRCUIT_NONCE + HASH_BYTES;
const SETUP_ML_KEM_EK_HASH: usize = SETUP_CLIENT_IDENTITY_COMMITMENT + HASH_BYTES;
const SETUP_CLIENT_NONCE: usize = SETUP_ML_KEM_EK_HASH + HASH_BYTES;
const SETUP_CLIENT_X25519_PK: usize = SETUP_CLIENT_NONCE + HASH_BYTES;
const SETUP_QUOTE_HASH: usize = SETUP_CLIENT_X25519_PK + HASH_BYTES;
const SETUP_ESCROW_ID: usize = SETUP_QUOTE_HASH + HASH_BYTES;
const SETUP_ML_KEM_CIPHERTEXT: usize = SETUP_ESCROW_ID + HASH_BYTES;

// Field offsets of HopSetupAck.
const ACK_VERSION: usize = 0;
const ACK_KEM: usize = 1;
const ACK_KDF: usize = ACK_KEM + U16_BYTES;
const ACK_AEAD: usize = ACK_KDF + U16_BYTES;
const ACK_NODE_IDENTITY_COMMITMENT: usize = ACK_AEAD + U16_BYTES;
const ACK_NODE_NONCE: usize = ACK_NODE_IDENTITY_COMMITMENT + HASH_BYTES;
const ACK_NODE_X25519_PK: usize = ACK_NODE_NONCE + HASH_BYTES;
const ACK_CONFIRM_TAG: usize = ACK_NODE_X25519_PK + HASH_BYTES;
const ACK_SIG_LEN: usize = ACK_CONFIRM_TAG + CONFIRM_TAG_BYTES;

/// Client → relay circuit-setup message for one hop: the offered version and
/// suites, the circuit binding, the client's identity commitment, the hash of
/// the ML-KEM encapsulation key it encapsulated to (so a key-substitution
/// attempt fails even before the KEM is evaluated), the ephemeral X25519
/// share, the session-authorization binding (quote hash + escrow id), and the
/// ML-KEM-768 ciphertext.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HopSetup {
    /// Handshake protocol version; must equal [`crate::PROTOCOL_VERSION`].
    pub version: u8,
    /// Offered KEM suite identifier (registry id, not a list).
    pub kem_suite: u16,
    /// Offered KDF suite identifier.
    pub kdf_suite: u16,
    /// Offered AEAD suite identifier.
    pub aead_suite: u16,
    /// Zero-based index of the hop this message is for.
    pub hop_index: u8,
    /// Total number of hops in the circuit.
    pub hop_count: u8,
    /// Client-chosen circuit identifier (relay-local handle).
    pub circuit_id: u32,
    /// Fresh per-circuit nonce bound into the transcript.
    pub circuit_nonce: [u8; HASH_BYTES],
    /// Commitment to the client's identity (verified by the node's
    /// authorization layer, not by this codec).
    pub client_identity_commitment: [u8; HASH_BYTES],
    /// SHA-256 of the ML-KEM-768 encapsulation key the client used.
    pub ml_kem_ek_hash: [u8; HASH_BYTES],
    /// Fresh handshake nonce of the client for this hop.
    pub client_nonce: [u8; HASH_BYTES],
    /// Client's ephemeral X25519 public key for this hop.
    pub client_x25519_pk: [u8; HASH_BYTES],
    /// Hash of the quote this circuit is paid from.
    pub quote_hash: [u8; HASH_BYTES],
    /// Escrow identifier the session draws on.
    pub escrow_id: [u8; HASH_BYTES],
    /// ML-KEM-768 ciphertext encapsulated to the hop's encapsulation key.
    pub ml_kem_ciphertext: [u8; ML_KEM_768_CIPHERTEXT_BYTES],
}

impl HopSetup {
    /// Encodes into the fixed [`HOP_SETUP_BYTES`] layout (pure serialization;
    /// semantic validation happens at decode, on the receiving side).
    pub fn encode(&self) -> [u8; HOP_SETUP_BYTES] {
        let mut out = [0u8; HOP_SETUP_BYTES];
        out[SETUP_VERSION] = self.version;
        put_u16(&mut out, SETUP_KEM, self.kem_suite);
        put_u16(&mut out, SETUP_KDF, self.kdf_suite);
        put_u16(&mut out, SETUP_AEAD, self.aead_suite);
        out[SETUP_HOP_INDEX] = self.hop_index;
        out[SETUP_HOP_COUNT] = self.hop_count;
        put_u32(&mut out, SETUP_CIRCUIT_ID, self.circuit_id);
        put_array(&mut out, SETUP_CIRCUIT_NONCE, &self.circuit_nonce);
        put_array(
            &mut out,
            SETUP_CLIENT_IDENTITY_COMMITMENT,
            &self.client_identity_commitment,
        );
        put_array(&mut out, SETUP_ML_KEM_EK_HASH, &self.ml_kem_ek_hash);
        put_array(&mut out, SETUP_CLIENT_NONCE, &self.client_nonce);
        put_array(&mut out, SETUP_CLIENT_X25519_PK, &self.client_x25519_pk);
        put_array(&mut out, SETUP_QUOTE_HASH, &self.quote_hash);
        put_array(&mut out, SETUP_ESCROW_ID, &self.escrow_id);
        put_array(&mut out, SETUP_ML_KEM_CIPHERTEXT, &self.ml_kem_ciphertext);
        out
    }

    /// Decodes and validates a `HopSetup`.
    ///
    /// Fails closed on a buffer that is not exactly [`HOP_SETUP_BYTES`]
    /// ([`ProtoError::Truncated`] / [`ProtoError::TrailingBytes`]), an
    /// unsupported version ([`ProtoError::VersionUnsupported`]), and an
    /// offered suite that is not the v1 registry identifier for its context
    /// ([`ProtoError::SuiteUnsupported`]).
    pub fn decode(bytes: &[u8]) -> Result<HopSetup, ProtoError> {
        if bytes.len() < HOP_SETUP_BYTES {
            return Err(ProtoError::Truncated);
        }
        if bytes.len() > HOP_SETUP_BYTES {
            return Err(ProtoError::TrailingBytes);
        }
        let version = bytes[SETUP_VERSION];
        let kem_suite = get_u16(bytes, SETUP_KEM);
        let kdf_suite = get_u16(bytes, SETUP_KDF);
        let aead_suite = get_u16(bytes, SETUP_AEAD);
        validate_version_and_suites(version, kem_suite, kdf_suite, aead_suite)?;
        Ok(HopSetup {
            version,
            kem_suite,
            kdf_suite,
            aead_suite,
            hop_index: bytes[SETUP_HOP_INDEX],
            hop_count: bytes[SETUP_HOP_COUNT],
            circuit_id: get_u32(bytes, SETUP_CIRCUIT_ID),
            circuit_nonce: get_array(bytes, SETUP_CIRCUIT_NONCE),
            client_identity_commitment: get_array(bytes, SETUP_CLIENT_IDENTITY_COMMITMENT),
            ml_kem_ek_hash: get_array(bytes, SETUP_ML_KEM_EK_HASH),
            client_nonce: get_array(bytes, SETUP_CLIENT_NONCE),
            client_x25519_pk: get_array(bytes, SETUP_CLIENT_X25519_PK),
            quote_hash: get_array(bytes, SETUP_QUOTE_HASH),
            escrow_id: get_array(bytes, SETUP_ESCROW_ID),
            ml_kem_ciphertext: get_array(bytes, SETUP_ML_KEM_CIPHERTEXT),
        })
    }
}

/// Relay → client reply for one hop: the selected version and suites, the
/// node's identity commitment, its fresh nonce and ephemeral X25519 share,
/// the handshake confirmation tag, and the ML-DSA-65 signature over the
/// first [`HOP_SETUP_ACK_TRANSCRIPT_BYTES`] bytes of the encoding.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HopSetupAck {
    /// Handshake protocol version; must equal [`crate::PROTOCOL_VERSION`].
    pub version: u8,
    /// Selected KEM suite identifier (must echo the offer).
    pub kem_suite: u16,
    /// Selected KDF suite identifier.
    pub kdf_suite: u16,
    /// Selected AEAD suite identifier.
    pub aead_suite: u16,
    /// Commitment to the node's ML-DSA-65 identity key.
    pub node_identity_commitment: [u8; HASH_BYTES],
    /// Fresh handshake nonce of the node for this hop.
    pub node_nonce: [u8; HASH_BYTES],
    /// Node's ephemeral X25519 public key for this hop.
    pub node_x25519_pk: [u8; HASH_BYTES],
    /// Key-confirmation tag binding the derived handshake keys.
    pub confirm_tag: [u8; CONFIRM_TAG_BYTES],
    /// Node signature over [`HOP_SETUP_ACK_TRANSCRIPT_BYTES`] bytes (at most
    /// [`MAX_SIGNATURE_BYTES`]).
    pub signature: Vec<u8>,
}

impl HopSetupAck {
    /// The signed portion of the message: exactly the first
    /// [`HOP_SETUP_ACK_TRANSCRIPT_BYTES`] bytes of the encoding (every field
    /// before `sig_len`). This is the `message` input to the ML-DSA-65
    /// verification of the handshake.
    pub fn transcript_bytes(&self) -> [u8; HOP_SETUP_ACK_TRANSCRIPT_BYTES] {
        let mut out = [0u8; HOP_SETUP_ACK_TRANSCRIPT_BYTES];
        out[ACK_VERSION] = self.version;
        put_u16(&mut out, ACK_KEM, self.kem_suite);
        put_u16(&mut out, ACK_KDF, self.kdf_suite);
        put_u16(&mut out, ACK_AEAD, self.aead_suite);
        put_array(
            &mut out,
            ACK_NODE_IDENTITY_COMMITMENT,
            &self.node_identity_commitment,
        );
        put_array(&mut out, ACK_NODE_NONCE, &self.node_nonce);
        put_array(&mut out, ACK_NODE_X25519_PK, &self.node_x25519_pk);
        put_array(&mut out, ACK_CONFIRM_TAG, &self.confirm_tag);
        out
    }

    /// Encodes as `transcript (119) || sig_len (u16 BE) || signature`.
    ///
    /// Fails with [`ProtoError::SignatureTooLarge`] when the signature is
    /// longer than [`MAX_SIGNATURE_BYTES`].
    pub fn encode(&self) -> Result<Vec<u8>, ProtoError> {
        let sig_len =
            u16::try_from(self.signature.len()).map_err(|_| ProtoError::SignatureTooLarge)?;
        if self.signature.len() > MAX_SIGNATURE_BYTES {
            return Err(ProtoError::SignatureTooLarge);
        }
        let mut out = Vec::with_capacity(HOP_SETUP_ACK_FIXED_BYTES + self.signature.len());
        out.extend_from_slice(&self.transcript_bytes());
        out.extend_from_slice(&sig_len.to_be_bytes());
        out.extend_from_slice(&self.signature);
        Ok(out)
    }

    /// Decodes and validates a `HopSetupAck`.
    ///
    /// Fails closed on a buffer shorter than its fixed part or shorter than
    /// the signature it declares ([`ProtoError::Truncated`]), trailing bytes
    /// ([`ProtoError::TrailingBytes`]), a declared signature above
    /// [`MAX_SIGNATURE_BYTES`] ([`ProtoError::SignatureTooLarge`]), an
    /// unsupported version ([`ProtoError::VersionUnsupported`]), and a suite
    /// that is not the v1 registry identifier for its context
    /// ([`ProtoError::SuiteUnsupported`]). The signature itself is **not**
    /// verified here: that is the handshake's job over
    /// [`HopSetupAck::transcript_bytes`].
    pub fn decode(bytes: &[u8]) -> Result<HopSetupAck, ProtoError> {
        if bytes.len() < HOP_SETUP_ACK_FIXED_BYTES {
            return Err(ProtoError::Truncated);
        }
        let sig_len = usize::from(get_u16(bytes, ACK_SIG_LEN));
        if sig_len > MAX_SIGNATURE_BYTES {
            return Err(ProtoError::SignatureTooLarge);
        }
        let total_len = HOP_SETUP_ACK_FIXED_BYTES + sig_len;
        if bytes.len() < total_len {
            return Err(ProtoError::Truncated);
        }
        if bytes.len() > total_len {
            return Err(ProtoError::TrailingBytes);
        }
        let version = bytes[ACK_VERSION];
        let kem_suite = get_u16(bytes, ACK_KEM);
        let kdf_suite = get_u16(bytes, ACK_KDF);
        let aead_suite = get_u16(bytes, ACK_AEAD);
        validate_version_and_suites(version, kem_suite, kdf_suite, aead_suite)?;
        Ok(HopSetupAck {
            version,
            kem_suite,
            kdf_suite,
            aead_suite,
            node_identity_commitment: get_array(bytes, ACK_NODE_IDENTITY_COMMITMENT),
            node_nonce: get_array(bytes, ACK_NODE_NONCE),
            node_x25519_pk: get_array(bytes, ACK_NODE_X25519_PK),
            confirm_tag: get_array(bytes, ACK_CONFIRM_TAG),
            signature: bytes[HOP_SETUP_ACK_FIXED_BYTES..].to_vec(),
        })
    }
}

/// Codec failures for the per-hop handshake messages.
///
/// Which registry code they map to is the handshake's decision
/// (docs/api/errors.md §4.2): a truncated or trailing buffer is
/// `MESSAGE_MALFORMED` (1020), an unsupported version is
/// `HANDSHAKE_VERSION_UNSUPPORTED` (1001), an unsupported suite is
/// `SUITE_UNSUPPORTED` (1002), and an oversized signature is refused as
/// malformed input.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProtoError {
    /// The buffer is shorter than the message (or its declared signature).
    Truncated,
    /// The buffer carries bytes beyond the message.
    TrailingBytes,
    /// The version byte is not [`crate::PROTOCOL_VERSION`].
    VersionUnsupported,
    /// A suite identifier is not the v1 registry identifier for its context.
    SuiteUnsupported,
    /// The signature exceeds [`MAX_SIGNATURE_BYTES`].
    SignatureTooLarge,
}

impl std::fmt::Display for ProtoError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ProtoError::Truncated => write!(f, "handshake message is truncated"),
            ProtoError::TrailingBytes => write!(f, "handshake message has trailing bytes"),
            ProtoError::VersionUnsupported => write!(f, "unsupported handshake version"),
            ProtoError::SuiteUnsupported => write!(f, "unsupported handshake suite"),
            ProtoError::SignatureTooLarge => {
                write!(f, "handshake signature exceeds {MAX_SIGNATURE_BYTES} bytes")
            }
        }
    }
}

impl std::error::Error for ProtoError {}

/// Shared decode-time validation: the version must be the one this build
/// speaks, and each offered suite must be the v1 registry identifier for its
/// context (0x0301 KEM, 0x0201 KDF, 0x0101 AEAD). Suite *lists* and the
/// policy floor are negotiated by `stars_crypto::hybrid`; this check only
/// refuses identifiers the handshake could not process at all.
fn validate_version_and_suites(
    version: u8,
    kem_suite: u16,
    kdf_suite: u16,
    aead_suite: u16,
) -> Result<(), ProtoError> {
    if version != crate::PROTOCOL_VERSION {
        return Err(ProtoError::VersionUnsupported);
    }
    if kem_suite != KEM_X25519_PLUS_ML_KEM_768
        || kdf_suite != KDF_HKDF_SHA256
        || aead_suite != AEAD_CHACHA20_POLY1305
    {
        return Err(ProtoError::SuiteUnsupported);
    }
    Ok(())
}

fn put_u16(out: &mut [u8], offset: usize, value: u16) {
    out[offset..offset + U16_BYTES].copy_from_slice(&value.to_be_bytes());
}

fn put_u32(out: &mut [u8], offset: usize, value: u32) {
    out[offset..offset + U32_BYTES].copy_from_slice(&value.to_be_bytes());
}

fn put_array<const N: usize>(out: &mut [u8], offset: usize, value: &[u8; N]) {
    out[offset..offset + N].copy_from_slice(value);
}

fn get_u16(input: &[u8], offset: usize) -> u16 {
    let mut bytes = [0u8; U16_BYTES];
    bytes.copy_from_slice(&input[offset..offset + U16_BYTES]);
    u16::from_be_bytes(bytes)
}

fn get_u32(input: &[u8], offset: usize) -> u32 {
    let mut bytes = [0u8; U32_BYTES];
    bytes.copy_from_slice(&input[offset..offset + U32_BYTES]);
    u32::from_be_bytes(bytes)
}

fn get_array<const N: usize>(input: &[u8], offset: usize) -> [u8; N] {
    let mut out = [0u8; N];
    out.copy_from_slice(&input[offset..offset + N]);
    out
}

/// Maps handshake failures onto the shared error registry
/// (docs/api/errors.md §4.2).
///
/// Negotiation outcomes keep their dedicated codes — version (1001), suite
/// (1002), policy floor (1003), downgrade (1005) — and a signature failure is
/// `SIGNATURE_INVALID` (1017). Every failure that means "this handshake did
/// not authenticate its peer" (encapsulation-key hash mismatch,
/// non-contributory share, key-confirmation failure, a KEM or framing
/// failure) collapses to `SESSION_AUTH_REJECTED` (1030) so the wire never
/// reveals which check failed.
impl From<HandshakeError> for crate::Error {
    fn from(error: HandshakeError) -> Self {
        match error {
            HandshakeError::VersionUnsupported => crate::Error::HandshakeVersionUnsupported,
            HandshakeError::SuiteUnsupported(_) => crate::Error::SuiteUnsupported,
            HandshakeError::PolicyFloorRefused => crate::Error::PolicyFloorRefused,
            HandshakeError::DowngradeRefused => crate::Error::DowngradeRefused,
            HandshakeError::EkHashMismatch
            | HandshakeError::NonContributoryShare
            | HandshakeError::ConfirmationFailed
            | HandshakeError::Kem(_)
            | HandshakeError::Malformed(_) => crate::Error::SessionAuthRejected,
            HandshakeError::Signature(_) => crate::Error::SignatureInvalid,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{
        HandshakeError, HopSetup, HopSetupAck, ProtoError, HOP_SETUP_ACK_FIXED_BYTES,
        HOP_SETUP_ACK_TRANSCRIPT_BYTES, HOP_SETUP_BYTES, MAX_SIGNATURE_BYTES,
    };
    use crate::Error;
    use stars_crypto::kem::{
        KemError, ML_KEM_768_CIPHERTEXT_BYTES, ML_KEM_768_SHARED_SECRET_BYTES,
    };
    use stars_crypto::sig::SigError;

    fn patterned_setup() -> HopSetup {
        HopSetup {
            version: crate::PROTOCOL_VERSION,
            kem_suite: stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768,
            kdf_suite: stars_crypto::kdf::KDF_HKDF_SHA256,
            aead_suite: stars_crypto::aead::AEAD_CHACHA20_POLY1305,
            hop_index: 1,
            hop_count: 3,
            circuit_id: 0x1122_3344,
            circuit_nonce: [0x11; 32],
            client_identity_commitment: [0x22; 32],
            ml_kem_ek_hash: [0x33; 32],
            client_nonce: [0x44; 32],
            client_x25519_pk: [0x55; 32],
            quote_hash: [0x66; 32],
            escrow_id: [0x77; 32],
            ml_kem_ciphertext: [0x88; ML_KEM_768_CIPHERTEXT_BYTES],
        }
    }

    fn patterned_ack(signature_len: usize) -> HopSetupAck {
        HopSetupAck {
            version: crate::PROTOCOL_VERSION,
            kem_suite: stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768,
            kdf_suite: stars_crypto::kdf::KDF_HKDF_SHA256,
            aead_suite: stars_crypto::aead::AEAD_CHACHA20_POLY1305,
            node_identity_commitment: [0xa1; 32],
            node_nonce: [0xb2; 32],
            node_x25519_pk: [0xc3; 32],
            confirm_tag: [0xd4; 16],
            signature: vec![0xe5; signature_len],
        }
    }

    #[test]
    fn hop_setup_bytes_exact_len_1325() {
        let setup = patterned_setup();
        let bytes = setup.encode();
        assert_eq!(bytes.len(), HOP_SETUP_BYTES);
        // Golden offsets: the transcript is computed over these exact bytes.
        assert_eq!(bytes[0], 1); // version
        assert_eq!(&bytes[1..3], &0x0301u16.to_be_bytes()); // kem
        assert_eq!(&bytes[3..5], &0x0201u16.to_be_bytes()); // kdf
        assert_eq!(&bytes[5..7], &0x0101u16.to_be_bytes()); // aead
        assert_eq!(bytes[7], 1); // hop_index
        assert_eq!(bytes[8], 3); // hop_count
        assert_eq!(&bytes[9..13], &0x1122_3344u32.to_be_bytes()); // circuit_id
        assert_eq!(bytes[13], 0x11); // circuit_nonce starts here
        assert_eq!(bytes[44], 0x11);
        assert_eq!(bytes[45], 0x22); // client_identity_commitment
        assert_eq!(bytes[77], 0x33); // ml_kem_ek_hash
        assert_eq!(bytes[109], 0x44); // client_nonce
        assert_eq!(bytes[141], 0x55); // client_x25519_pk
        assert_eq!(bytes[173], 0x66); // quote_hash
        assert_eq!(bytes[205], 0x77); // escrow_id
        assert_eq!(bytes[236], 0x77);
        assert_eq!(bytes[237], 0x88); // ml_kem_ciphertext
        assert_eq!(bytes[HOP_SETUP_BYTES - 1], 0x88);
        // 237 + 1,088 = 1,325: the ciphertext ends exactly at the boundary.
        assert_eq!(237 + ML_KEM_768_CIPHERTEXT_BYTES, HOP_SETUP_BYTES);
        assert_eq!(HopSetup::decode(&bytes).expect("decodes"), setup);
        // Every byte position is accounted for by exactly one field.
        let mut covered = vec![false; HOP_SETUP_BYTES];
        for (start, len) in [
            (0usize, 1usize),
            (1, 2),
            (3, 2),
            (5, 2),
            (7, 1),
            (8, 1),
            (9, 4),
            (13, 32),
            (45, 32),
            (77, 32),
            (109, 32),
            (141, 32),
            (173, 32),
            (205, 32),
            (237, ML_KEM_768_CIPHERTEXT_BYTES),
        ] {
            for slot in &mut covered[start..start + len] {
                assert!(!*slot, "fields overlap at offset {start}");
                *slot = true;
            }
        }
        assert!(covered.into_iter().all(|slot| slot));
    }

    #[test]
    fn hop_setup_ack_roundtrip_with_signature() {
        // ML-DSA-65 signatures are 3,309 bytes; the bound leaves headroom.
        let ack = patterned_ack(3309);
        let bytes = ack.encode().expect("encodes");
        assert_eq!(bytes.len(), HOP_SETUP_ACK_FIXED_BYTES + 3309);
        assert_eq!(
            &bytes[HOP_SETUP_ACK_TRANSCRIPT_BYTES..HOP_SETUP_ACK_FIXED_BYTES],
            &3309u16.to_be_bytes()
        );
        assert_eq!(ack.transcript_bytes().len(), HOP_SETUP_ACK_TRANSCRIPT_BYTES);
        assert_eq!(
            &bytes[..HOP_SETUP_ACK_TRANSCRIPT_BYTES],
            &ack.transcript_bytes()
        );
        // Golden offsets of the signed part.
        assert_eq!(bytes[0], 1);
        assert_eq!(&bytes[1..3], &0x0301u16.to_be_bytes());
        assert_eq!(&bytes[3..5], &0x0201u16.to_be_bytes());
        assert_eq!(&bytes[5..7], &0x0101u16.to_be_bytes());
        assert_eq!(bytes[7], 0xa1); // node_identity_commitment
        assert_eq!(bytes[38], 0xa1);
        assert_eq!(bytes[39], 0xb2); // node_nonce
        assert_eq!(bytes[70], 0xb2);
        assert_eq!(bytes[71], 0xc3); // node_x25519_pk
        assert_eq!(bytes[102], 0xc3);
        assert_eq!(bytes[103], 0xd4); // confirm_tag
        assert_eq!(bytes[118], 0xd4);
        assert_eq!(bytes[119], 0x0c); // sig_len = 3309 = 0x0ced
        assert_eq!(bytes[120], 0xed);
        assert_eq!(bytes[HOP_SETUP_ACK_FIXED_BYTES], 0xe5);
        assert_eq!(HopSetupAck::decode(&bytes).expect("decodes"), ack);

        // An unsigned ack is representable (verification then fails).
        let unsigned = patterned_ack(0);
        let bytes = unsigned.encode().expect("encodes");
        assert_eq!(bytes.len(), HOP_SETUP_ACK_FIXED_BYTES);
        assert_eq!(HopSetupAck::decode(&bytes).expect("decodes"), unsigned);

        // The bound is inclusive at exactly MAX_SIGNATURE_BYTES ...
        let max = patterned_ack(MAX_SIGNATURE_BYTES);
        let bytes = max.encode().expect("encodes");
        assert_eq!(HopSetupAck::decode(&bytes).expect("decodes"), max);
        // ... and refused one byte beyond it, at encode and at decode.
        let oversized = patterned_ack(MAX_SIGNATURE_BYTES + 1);
        assert_eq!(
            oversized.encode().err(),
            Some(ProtoError::SignatureTooLarge)
        );
        let mut forged = bytes;
        forged[HOP_SETUP_ACK_TRANSCRIPT_BYTES..HOP_SETUP_ACK_FIXED_BYTES]
            .copy_from_slice(&(MAX_SIGNATURE_BYTES as u16 + 1).to_be_bytes());
        forged.push(0);
        assert_eq!(
            HopSetupAck::decode(&forged),
            Err(ProtoError::SignatureTooLarge)
        );
    }

    #[test]
    fn decode_rejects_wrong_version_and_suites() {
        let setup = patterned_setup();
        let bytes = setup.encode();

        // Length first: short and long buffers are refused before any field
        // is interpreted.
        assert_eq!(HopSetup::decode(&[]), Err(ProtoError::Truncated));
        assert_eq!(
            HopSetup::decode(&bytes[..HOP_SETUP_BYTES - 1]),
            Err(ProtoError::Truncated)
        );
        let mut long = bytes.to_vec();
        long.push(0);
        assert_eq!(HopSetup::decode(&long), Err(ProtoError::TrailingBytes));

        // Version: anything but v1 fails closed.
        for bad_version in [0u8, 2, 255] {
            let mut forged = bytes;
            forged[0] = bad_version;
            assert_eq!(
                HopSetup::decode(&forged),
                Err(ProtoError::VersionUnsupported)
            );
        }

        // Suites: each context must carry exactly its v1 registry id.
        for (offset, bad_suite) in [
            (1usize, 0x0302u16),
            (3, 0x0202),
            (5, 0x0102), // AES-256-GCM is a registry row, not the v1 offer
            (1, 0),
            (3, 0),
            (5, 0),
        ] {
            let mut forged = bytes;
            forged[offset..offset + 2].copy_from_slice(&bad_suite.to_be_bytes());
            assert_eq!(HopSetup::decode(&forged), Err(ProtoError::SuiteUnsupported));
        }
        // The exact registry ids are what the valid encoding carries.
        assert_eq!(
            (
                stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768,
                stars_crypto::kdf::KDF_HKDF_SHA256,
                stars_crypto::aead::AEAD_CHACHA20_POLY1305
            ),
            (0x0301, 0x0201, 0x0101)
        );

        // Same rules for the ack, plus its declared signature length.
        let ack = patterned_ack(64);
        let bytes = ack.encode().expect("encodes");
        assert_eq!(HopSetupAck::decode(&[]), Err(ProtoError::Truncated));
        assert_eq!(
            HopSetupAck::decode(&bytes[..HOP_SETUP_ACK_FIXED_BYTES - 1]),
            Err(ProtoError::Truncated)
        );
        // Declared signature longer than the buffer.
        assert_eq!(
            HopSetupAck::decode(&bytes[..bytes.len() - 1]),
            Err(ProtoError::Truncated)
        );
        let mut trailing = bytes.clone();
        trailing.push(0);
        assert_eq!(
            HopSetupAck::decode(&trailing),
            Err(ProtoError::TrailingBytes)
        );
        for bad_version in [0u8, 2, 255] {
            let mut forged = bytes.clone();
            forged[0] = bad_version;
            assert_eq!(
                HopSetupAck::decode(&forged),
                Err(ProtoError::VersionUnsupported)
            );
        }
        for (offset, bad_suite) in [(1usize, 0x0302u16), (3, 0x0202), (5, 0x0102)] {
            let mut forged = bytes.clone();
            forged[offset..offset + 2].copy_from_slice(&bad_suite.to_be_bytes());
            assert_eq!(
                HopSetupAck::decode(&forged),
                Err(ProtoError::SuiteUnsupported)
            );
        }
        // A wrong declared length that stays inside the signature bound is a
        // structural error, not a signature-size error.
        let mut short_sig = bytes.clone();
        short_sig[HOP_SETUP_ACK_TRANSCRIPT_BYTES..HOP_SETUP_ACK_FIXED_BYTES]
            .copy_from_slice(&63u16.to_be_bytes());
        assert_eq!(
            HopSetupAck::decode(&short_sig),
            Err(ProtoError::TrailingBytes)
        );
    }

    #[test]
    fn handshake_errors_map_to_registry_codes() {
        let cases = vec![
            (
                HandshakeError::VersionUnsupported,
                Error::HandshakeVersionUnsupported,
                1001,
            ),
            (
                HandshakeError::SuiteUnsupported(0x0302),
                Error::SuiteUnsupported,
                1002,
            ),
            (
                HandshakeError::PolicyFloorRefused,
                Error::PolicyFloorRefused,
                1003,
            ),
            (
                HandshakeError::DowngradeRefused,
                Error::DowngradeRefused,
                1005,
            ),
            (
                HandshakeError::EkHashMismatch,
                Error::SessionAuthRejected,
                1030,
            ),
            (
                HandshakeError::NonContributoryShare,
                Error::SessionAuthRejected,
                1030,
            ),
            (
                HandshakeError::ConfirmationFailed,
                Error::SessionAuthRejected,
                1030,
            ),
            (
                HandshakeError::Kem(KemError::DecapsulationFailed),
                Error::SessionAuthRejected,
                1030,
            ),
            (
                HandshakeError::Malformed("hop setup"),
                Error::SessionAuthRejected,
                1030,
            ),
            (
                HandshakeError::Signature(SigError::VerificationFailed),
                Error::SignatureInvalid,
                1017,
            ),
        ];
        for (handshake_error, expected, code) in cases {
            let mapped = Error::from(handshake_error);
            assert_eq!(mapped, expected, "code {code}");
            assert_eq!(mapped.code(), code);
            assert_eq!(mapped.name(), expected.name());
        }
        // Sanity: a 32-byte KEM shared secret is what the handshake combines.
        assert_eq!(ML_KEM_768_SHARED_SECRET_BYTES, 32);
    }
}
