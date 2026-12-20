//! Per-hop hybrid handshake: X25519 + ML-KEM-768 with an HKDF-SHA-256
//! combiner over both secrets and the transcript (ADR-0011,
//! docs/cryptography/hybrid-key-exchange.md).
//!
//! Hop keys are established once per hop at circuit setup, never per packet
//! (docs/routing/onion-routing.md §4.3); the data plane then runs on the
//! symmetric layers of [`crate::onion`]. The handshake is a two-message
//! exchange per hop:
//!
//! ```text
//! client                                            relay
//! ------                                            -----
//! HopSetup  (suites, binding, X25519 pk, ML-KEM ct)  -->
//!                                                   decapsulate, DH, combine,
//!                                                   confirm tag, sign
//! <--  HopSetupAck (X25519 pk, confirm tag, ML-DSA-65 signature)
//! DH, combine, verify tag, verify signature
//! ```
//!
//! ## Combiner and transcript binding
//!
//! Both shared secrets feed one HKDF-Extract whose salt is the SHA-256
//! transcript hash ([`combine`], [`transcript_hash`]): the transcript covers
//! the suite identifiers, the circuit binding, both identity commitments,
//! the hash of the node's encapsulation key, both ephemeral public keys, both
//! nonces and the ML-KEM ciphertext. Flipping any byte therefore changes
//! every derived key, which is what makes suite or identity downgrades
//! detectable rather than silent (docs/cryptography/protocol-versioning.md
//! §4.2). The X25519 share must be contributory
//! ([`HandshakeError::NonContributoryShare`]); a small-order peer key would
//! otherwise let an attacker dictate the classical half.
//!
//! ## Key confirmation is mandatory
//!
//! ML-KEM decapsulation never reports failure: a ciphertext not produced for
//! the node's key yields a pseudorandom secret (FIPS 203 implicit rejection,
//! see [`crate::mlkem`]). Neither side can therefore learn from the KEM that
//! anything went wrong. The relay instead proves possession of the combined
//! secret with a ChaCha20-Poly1305 tag over the transcript ([`confirm_tag`]),
//! and the client refuses the ack unless the tag matches in constant time
//! ([`HandshakeError::ConfirmationFailed`]). Corrupting the ML-KEM ciphertext
//! or either X25519 share fails here, never later in the data plane.
//!
//! ## Node authentication
//!
//! The ack is signed with the node's ML-DSA-65 identity key over exactly
//! [`HopSetupAck::signed_bytes`] (prefix plus confirm tag). The signature
//! check enters through the `verify` closure of [`Initiator::complete`] and
//! the `sign` closure of [`Responder::respond`]: production wires the real
//! ML-DSA-65 key pair ([`crate::mldsa`]) with the FIPS 204 context string
//! for handshake acks ([`crate::sig::SIG_CONTEXT_SETUP_ACK`]), while tests
//! may use deterministic stand-ins. The closure injection point stays so
//! the handshake logic remains testable without a signing key present.
//!
//! ## Post-quantum forward secrecy: known limitation
//!
//! The client encapsulates to the node's **directory-published, long-lived**
//! ML-KEM encapsulation key, so a later compromise of that decapsulation key
//! exposes the ML-KEM half of every recorded handshake for as long as the key
//! is in service. The classical half remains forward secret (ephemeral
//! X25519), which does not help against a future quantum adversary. This is
//! the ADR-0011 design as written and is not changed here. Proposed
//! follow-ups for a new ADR: (1) short, directory-attested ML-KEM rotation
//! windows with overlap so recorded traffic only stays exposed for one
//! window; (2) a handshake v2 in which the node contributes a fresh,
//! one-time ML-KEM encapsulation key inside the signed ack (two-round-trip
//! setup, or piggybacked on the ack) so each circuit's PQ share is ephemeral.
//! Until then the limitation must be stated in the threat model, not assumed
//! away.
//!
//! ## Message types
//!
//! [`HopSetup`], [`HopSetupAck`] and [`HopSetupParams`] are minimal mirrors
//! of the canonical binary messages in `stars-proto` (`hop_setup` module):
//! `stars-proto`'s codec encodes the same fields in the same order, so its
//! `encode()` output and these transcript helpers agree byte for byte. The
//! mirrors exist only to keep `stars-crypto` free of a dependency on
//! `stars-proto` (crate DAG: wire <- crypto <- proto <- node).

use core::fmt;

use rand_core::CryptoRng;
use sha2::{Digest, Sha256};
use x25519_dalek::{EphemeralSecret, PublicKey, SharedSecret};
use zeroize::Zeroizing;

use crate::aead::Aead;
use crate::aead_chacha::AeadChacha20Poly1305;
use crate::kdf_hkdf::{expand, extract};
use crate::kem::{
    KemError, ML_KEM_768_CIPHERTEXT_BYTES, ML_KEM_768_ENCAPSULATION_KEY_BYTES,
    ML_KEM_768_SHARED_SECRET_BYTES,
};
use crate::mlkem::{encapsulate, MlKem768Key};
use crate::registry::{self, Context, SuiteRow};
use crate::sig::SigError;

/// Handshake format version carried in both messages.
pub const HANDSHAKE_VERSION: u8 = 1;

/// Domain-separation label prefixed to the transcript before hashing.
pub const TRANSCRIPT_LABEL: &[u8] = b"StarsVPN hop-handshake v1";

/// Output length of the per-hop key expansion: forward key (32) | forward
/// nonce prefix (4) | return key (32) | return nonce prefix (4) | chain
/// seed (32).
pub const HOP_KEYS_OKM_BYTES: usize = 104;

/// Length of the key-confirmation tag (the ChaCha20-Poly1305 tag of an empty
/// message).
pub const CONFIRM_TAG_BYTES: usize = 16;

/// HKDF `info` string for the per-hop key expansion.
pub const HOP_KEYS_INFO: &[u8] = b"StarsVPN v1 hop keys";

/// HKDF `info` string for the key-confirmation key.
pub const CONFIRM_KEY_INFO: &[u8] = b"StarsVPN v1 hop confirm";

/// HKDF-Extract salt for the rekey ratchet ([`HopKeyChain::advance`]).
pub const REKEY_SALT: &[u8] = b"StarsVPN v1 rekey";

/// HKDF `info` string for the rekey epoch-confirmation key
/// ([`rekey_confirmation_tag`]). Deliberately distinct from
/// [`HOP_KEYS_INFO`] (the per-hop key expansion) and [`CONFIRM_KEY_INFO`]
/// (the handshake confirmation): one purpose, one info string, so a tag
/// under one purpose's key can never verify under another's.
pub const REKEY_CONFIRM_INFO: &[u8] = b"StarsVPN v1 rekey confirm";

const HASH_BYTES: usize = 32;
const KEY_BYTES: usize = 32;
const NONCE_PREFIX_BYTES: usize = 4;
const U16_BYTES: usize = 2;
const U32_BYTES: usize = 4;

/// Keys for one direction of one hop: a 32-byte ChaCha20-Poly1305 key and
/// the 4-byte nonce prefix every packet nonce of that direction extends
/// ([`crate::onion::layer_nonce`]).
#[derive(Clone, PartialEq, Eq)]
pub struct DirectionKeys {
    /// AEAD key for this direction (zeroized on drop).
    pub key: Zeroizing<[u8; KEY_BYTES]>,
    /// Per-hop, per-direction nonce prefix; the per-packet counter is
    /// appended in little-endian order.
    pub nonce_prefix: [u8; NONCE_PREFIX_BYTES],
}

impl fmt::Debug for DirectionKeys {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        // Keys never reach logs; the nonce prefix is not secret but is
        // omitted as well to keep the output stable and minimal.
        f.debug_struct("DirectionKeys").finish_non_exhaustive()
    }
}

/// The forward and return keys of one hop at one epoch.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HopKeys {
    /// Client-to-exit direction (the client seals, the hop peels).
    pub forward: DirectionKeys,
    /// Exit-to-client direction (the hop seals, the client peels).
    pub return_: DirectionKeys,
}

/// A hash-ratcheted chain of per-hop keys.
///
/// Holds the pseudorandom key produced by [`combine`], the rekey epoch and
/// the hop index the keys are bound to. [`HopKeyChain::keys`] derives the
/// forward/return keys of the current epoch; [`HopKeyChain::advance`]
/// replaces the pseudorandom key with a one-way function of itself and
/// starts the next epoch (docs/architecture/data-plane.md §4.3), so a
/// compromised epoch reveals nothing about earlier ones.
#[derive(Clone, PartialEq, Eq)]
pub struct HopKeyChain {
    /// Pseudorandom key of the current epoch (zeroized on drop).
    prk: Zeroizing<[u8; HASH_BYTES]>,
    /// Number of rekeys applied so far (0 at circuit setup).
    epoch: u64,
    /// Position of this hop in the circuit; bound into every derivation.
    hop_index: u8,
}

impl fmt::Debug for HopKeyChain {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("HopKeyChain")
            .field("epoch", &self.epoch)
            .field("hop_index", &self.hop_index)
            .finish_non_exhaustive()
    }
}

impl HopKeyChain {
    /// Starts a chain at epoch 0 from the combined secret `prk` for
    /// `hop_index`. Both handshake roles construct this through
    /// [`combine`]; the result is the same on both sides.
    pub fn new(prk: Zeroizing<[u8; HASH_BYTES]>, hop_index: u8) -> Self {
        HopKeyChain {
            prk,
            epoch: 0,
            hop_index,
        }
    }

    /// The current rekey epoch (0 until the first [`Self::advance`]).
    pub fn epoch(&self) -> u64 {
        self.epoch
    }

    /// The hop position these keys are bound to.
    pub fn hop_index(&self) -> u8 {
        self.hop_index
    }

    /// Derives the forward and return keys of the current epoch:
    /// `HKDF-Expand(prk, "StarsVPN v1 hop keys" || hop_index || epoch_be64,
    /// 104)`, split into forward key | forward nonce prefix | return key |
    /// return nonce prefix | chain seed.
    pub fn keys(&self) -> HopKeys {
        let okm = self.expand_okm();
        let split = |range: core::ops::Range<usize>| -> [u8; KEY_BYTES] {
            let mut out = [0u8; KEY_BYTES];
            out.copy_from_slice(&okm[range]);
            out
        };
        let prefix = |range: core::ops::Range<usize>| -> [u8; NONCE_PREFIX_BYTES] {
            let mut out = [0u8; NONCE_PREFIX_BYTES];
            out.copy_from_slice(&okm[range]);
            out
        };
        HopKeys {
            forward: DirectionKeys {
                key: Zeroizing::new(split(0..32)),
                nonce_prefix: prefix(32..36),
            },
            return_: DirectionKeys {
                key: Zeroizing::new(split(36..68)),
                nonce_prefix: prefix(68..72),
            },
        }
    }

    /// The chain seed of the current epoch (the last 32 bytes of the key
    /// expansion). Reserved for circuit-scoped derivations that must stay
    /// independent of the packet keys; it ratchets with the chain.
    pub fn chain_seed(&self) -> Zeroizing<[u8; HASH_BYTES]> {
        let okm = self.expand_okm();
        let mut seed = [0u8; HASH_BYTES];
        seed.copy_from_slice(&okm[72..104]);
        Zeroizing::new(seed)
    }

    /// Ratchets the chain: `prk' = HKDF-Extract("StarsVPN v1 rekey", prk)`,
    /// the epoch counter advances, and the keys of the new epoch are
    /// returned. The previous epoch's pseudorandom key is erased.
    pub fn advance(&mut self) -> HopKeys {
        self.prk = Zeroizing::new(extract(REKEY_SALT, self.prk.as_slice()));
        self.epoch += 1;
        self.keys()
    }

    /// The fixed-length key expansion of the current epoch.
    fn expand_okm(&self) -> Zeroizing<[u8; HOP_KEYS_OKM_BYTES]> {
        let mut info = [0u8; HOP_KEYS_INFO.len() + 1 + 8];
        info[..HOP_KEYS_INFO.len()].copy_from_slice(HOP_KEYS_INFO);
        info[HOP_KEYS_INFO.len()] = self.hop_index;
        info[HOP_KEYS_INFO.len() + 1..].copy_from_slice(&self.epoch.to_be_bytes());
        let okm = expand(&self.prk, &info, HOP_KEYS_OKM_BYTES)
            .expect("HOP_KEYS_OKM_BYTES is a nonzero constant within the expand limit");
        let mut out = [0u8; HOP_KEYS_OKM_BYTES];
        out.copy_from_slice(&okm);
        Zeroizing::new(out)
    }
}

/// Failures of the per-hop handshake. Every variant is fail-closed: the
/// circuit is not established and no fallback suite is tried.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HandshakeError {
    /// The peer speaks a handshake version this build does not.
    VersionUnsupported,
    /// A suite identifier is not a registry row for its context.
    SuiteUnsupported(u16),
    /// The offer cannot satisfy the post-quantum policy floor (ADR-0018).
    PolicyFloorRefused,
    /// The ack selected a suite the client did not offer.
    DowngradeRefused,
    /// The encapsulation key the client used is not the relay's.
    EkHashMismatch,
    /// The X25519 share was non-contributory (small-order peer key).
    NonContributoryShare,
    /// The ML-KEM step reported a length error.
    Kem(KemError),
    /// The key-confirmation tag did not match the derived keys.
    ConfirmationFailed,
    /// The node signature was malformed or did not verify.
    Signature(SigError),
    /// A structurally invalid message (the static describes which field).
    Malformed(&'static str),
}

impl fmt::Display for HandshakeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            HandshakeError::VersionUnsupported => write!(f, "handshake version unsupported"),
            HandshakeError::SuiteUnsupported(id) => {
                write!(f, "handshake suite {id:#06x} is not supported")
            }
            HandshakeError::PolicyFloorRefused => {
                write!(f, "offer does not meet the post-quantum policy floor")
            }
            HandshakeError::DowngradeRefused => {
                write!(f, "ack selected a suite that was not offered")
            }
            HandshakeError::EkHashMismatch => write!(f, "encapsulation key hash mismatch"),
            HandshakeError::NonContributoryShare => write!(f, "non-contributory X25519 share"),
            HandshakeError::Kem(error) => write!(f, "KEM failure: {error}"),
            HandshakeError::ConfirmationFailed => write!(f, "key confirmation failed"),
            HandshakeError::Signature(error) => write!(f, "signature failure: {error}"),
            HandshakeError::Malformed(what) => write!(f, "malformed handshake message: {what}"),
        }
    }
}

impl std::error::Error for HandshakeError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            HandshakeError::Kem(error) => Some(error),
            HandshakeError::Signature(error) => Some(error),
            _ => None,
        }
    }
}

impl From<KemError> for HandshakeError {
    fn from(error: KemError) -> Self {
        HandshakeError::Kem(error)
    }
}

/// Client-to-relay setup message for one hop (mirror of the canonical
/// `stars_proto::hop_setup::HopSetup`; see the module docs).
///
/// The transcript order is the field order below after the suites:
/// `kem_suite || kdf_suite || aead_suite || hop_index || hop_count ||
/// circuit_id || circuit_nonce || client_identity_commitment ||
/// ml_kem_ek_hash || client_nonce || client_x25519_pk || quote_hash ||
/// escrow_id || ml_kem_ciphertext` (see [`Self::transcript_bytes`]).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HopSetup {
    /// Handshake format version; must equal [`HANDSHAKE_VERSION`].
    pub version: u8,
    /// Selected hop KEM suite (registry [`Context::HopKem`]).
    pub kem_suite: u16,
    /// Selected KDF suite (registry [`Context::HopKdf`]).
    pub kdf_suite: u16,
    /// Selected packet AEAD suite (registry [`Context::PacketAead`]).
    pub aead_suite: u16,
    /// Position of the destination hop in the circuit.
    pub hop_index: u8,
    /// Total number of hops in the circuit.
    pub hop_count: u8,
    /// Relay-local circuit handle.
    pub circuit_id: u32,
    /// Fresh per-circuit nonce binding all hops of one circuit.
    pub circuit_nonce: [u8; HASH_BYTES],
    /// Commitment to the client's identity (hash of its credential).
    pub client_identity_commitment: [u8; HASH_BYTES],
    /// SHA-256 of the node's ML-KEM encapsulation key the client used.
    pub ml_kem_ek_hash: [u8; HASH_BYTES],
    /// Fresh client nonce for this hop.
    pub client_nonce: [u8; HASH_BYTES],
    /// Client's ephemeral X25519 public key.
    pub client_x25519_pk: [u8; KEY_BYTES],
    /// Hash of the accepted quote (session authorization binding).
    pub quote_hash: [u8; HASH_BYTES],
    /// Escrow identifier funding the circuit.
    pub escrow_id: [u8; HASH_BYTES],
    /// ML-KEM-768 ciphertext encapsulated to the node's encapsulation key.
    pub ml_kem_ciphertext: [u8; ML_KEM_768_CIPHERTEXT_BYTES],
}

impl HopSetup {
    /// The setup's contribution to the transcript hash, in the documented
    /// byte order (multi-byte integers big-endian). The domain label is
    /// prepended by [`transcript_hash`], not included here.
    pub fn transcript_bytes(&self) -> Vec<u8> {
        let mut out = Vec::with_capacity(
            3 * U16_BYTES
                + 2
                + U32_BYTES
                + 6 * HASH_BYTES
                + KEY_BYTES
                + ML_KEM_768_CIPHERTEXT_BYTES,
        );
        out.extend_from_slice(&self.kem_suite.to_be_bytes());
        out.extend_from_slice(&self.kdf_suite.to_be_bytes());
        out.extend_from_slice(&self.aead_suite.to_be_bytes());
        out.push(self.hop_index);
        out.push(self.hop_count);
        out.extend_from_slice(&self.circuit_id.to_be_bytes());
        out.extend_from_slice(&self.circuit_nonce);
        out.extend_from_slice(&self.client_identity_commitment);
        out.extend_from_slice(&self.ml_kem_ek_hash);
        out.extend_from_slice(&self.client_nonce);
        out.extend_from_slice(&self.client_x25519_pk);
        out.extend_from_slice(&self.quote_hash);
        out.extend_from_slice(&self.escrow_id);
        out.extend_from_slice(&self.ml_kem_ciphertext);
        out
    }
}

/// Relay-to-client ack for one hop (mirror of the canonical
/// `stars_proto::hop_setup::HopSetupAck`; see the module docs).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HopSetupAck {
    /// Handshake format version; must equal [`HANDSHAKE_VERSION`].
    pub version: u8,
    /// Selected hop KEM suite; must equal the offered one.
    pub kem_suite: u16,
    /// Selected KDF suite; must equal the offered one.
    pub kdf_suite: u16,
    /// Selected packet AEAD suite; must equal the offered one.
    pub aead_suite: u16,
    /// Commitment to the node's identity key.
    pub node_identity_commitment: [u8; HASH_BYTES],
    /// Fresh node nonce for this hop.
    pub node_nonce: [u8; HASH_BYTES],
    /// Node's ephemeral X25519 public key.
    pub node_x25519_pk: [u8; KEY_BYTES],
    /// Key-confirmation tag ([`confirm_tag`]) over the transcript.
    pub confirm_tag: [u8; CONFIRM_TAG_BYTES],
    /// Node identity signature over [`Self::signed_bytes`].
    pub signature: Vec<u8>,
}

impl HopSetupAck {
    /// The ack's contribution to the transcript hash:
    /// `version || kem_suite || kdf_suite || aead_suite ||
    /// node_identity_commitment || node_nonce || node_x25519_pk`. The
    /// confirm tag is derived from the transcript and therefore cannot be
    /// part of it.
    pub fn transcript_prefix_bytes(&self) -> Vec<u8> {
        let mut out = Vec::with_capacity(1 + 3 * U16_BYTES + 2 * HASH_BYTES + KEY_BYTES);
        out.push(self.version);
        out.extend_from_slice(&self.kem_suite.to_be_bytes());
        out.extend_from_slice(&self.kdf_suite.to_be_bytes());
        out.extend_from_slice(&self.aead_suite.to_be_bytes());
        out.extend_from_slice(&self.node_identity_commitment);
        out.extend_from_slice(&self.node_nonce);
        out.extend_from_slice(&self.node_x25519_pk);
        out
    }

    /// Exactly the bytes the node signature covers: the transcript prefix
    /// followed by the confirm tag (119 bytes). This is the `message` input
    /// to the ML-DSA-65 verification.
    pub fn signed_bytes(&self) -> Vec<u8> {
        let mut out = self.transcript_prefix_bytes();
        out.extend_from_slice(&self.confirm_tag);
        out
    }
}

/// Client-side parameters of one hop's setup, before any secret is drawn.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HopSetupParams {
    /// Hop KEM suite to offer.
    pub kem_suite: u16,
    /// KDF suite to offer.
    pub kdf_suite: u16,
    /// Packet AEAD suite to offer.
    pub aead_suite: u16,
    /// Position of the destination hop in the circuit.
    pub hop_index: u8,
    /// Total number of hops in the circuit.
    pub hop_count: u8,
    /// Relay-local circuit handle.
    pub circuit_id: u32,
    /// Fresh per-circuit nonce.
    pub circuit_nonce: [u8; HASH_BYTES],
    /// Commitment to the client's identity.
    pub client_identity_commitment: [u8; HASH_BYTES],
    /// Hash of the accepted quote.
    pub quote_hash: [u8; HASH_BYTES],
    /// Escrow identifier funding the circuit.
    pub escrow_id: [u8; HASH_BYTES],
}

/// SHA-256 of `label || setup || ack_prefix`: the transcript every hop key
/// is bound to.
pub fn transcript_hash(setup_bytes: &[u8], ack_prefix_bytes: &[u8]) -> [u8; HASH_BYTES] {
    let mut hasher = Sha256::new();
    hasher.update(TRANSCRIPT_LABEL);
    hasher.update(setup_bytes);
    hasher.update(ack_prefix_bytes);
    hasher.finalize().into()
}

/// Combines both shared secrets under the transcript:
/// `PRK = HKDF-Extract(salt = transcript, IKM = ss_x25519 || ss_mlkem)`.
///
/// Rejects a non-contributory X25519 share with
/// [`HandshakeError::NonContributoryShare`]. The concatenated input key
/// material is zeroized on drop.
pub fn combine(
    ss_x25519: &SharedSecret,
    ss_mlkem: &[u8; ML_KEM_768_SHARED_SECRET_BYTES],
    transcript: &[u8; HASH_BYTES],
) -> Result<Zeroizing<[u8; HASH_BYTES]>, HandshakeError> {
    if !ss_x25519.was_contributory() {
        return Err(HandshakeError::NonContributoryShare);
    }
    let mut ikm = Zeroizing::new([0u8; KEY_BYTES + ML_KEM_768_SHARED_SECRET_BYTES]);
    ikm[..KEY_BYTES].copy_from_slice(ss_x25519.as_bytes());
    ikm[KEY_BYTES..].copy_from_slice(ss_mlkem);
    Ok(Zeroizing::new(extract(transcript, ikm.as_slice())))
}

/// The relay's key-confirmation tag: the ChaCha20-Poly1305 tag of an empty
/// message under `HKDF-Expand(prk, "StarsVPN v1 hop confirm", 32)` with the
/// all-zero nonce (used once per confirmation key) and the transcript as
/// associated data. Only a party holding the combined secret can produce it.
pub fn confirm_tag(keys: &HopKeyChain, transcript: &[u8; HASH_BYTES]) -> [u8; CONFIRM_TAG_BYTES] {
    let confirm_key = expand(&keys.prk, CONFIRM_KEY_INFO, KEY_BYTES)
        .expect("KEY_BYTES is a nonzero constant within the expand limit");
    let sealed = AeadChacha20Poly1305::seal(&confirm_key, &[0u8; 12], transcript, &[])
        .expect("fixed key and nonce lengths; an empty plaintext cannot overflow");
    sealed
        .as_slice()
        .try_into()
        .expect("an empty plaintext seals to exactly one 16-byte tag")
}

/// The rekey epoch-confirmation tag: the ChaCha20-Poly1305 tag of an empty
/// message under
/// `HKDF-Expand(HKDF-Extract([`REKEY_SALT`], prk), [`REKEY_CONFIRM_INFO`], 32)`
/// with the all-zero nonce (used once per confirmation key) and the **next**
/// epoch, `(keys.epoch + 1).to_be_bytes()`, as associated data.
///
/// This mirrors [`confirm_tag`]'s construction — expand a purpose-specific
/// 32-byte key from the chain's pseudorandom key, seal an empty plaintext
/// under the all-zero nonce, keep the 16-byte tag — with the ratcheted
/// `HKDF-Extract` prk of the rekey chain in place of the handshake prk and
/// the next epoch in place of the transcript. The tag is computed WITHOUT
/// advancing the chain: the sender calls this before
/// [`HopKeyChain::advance`] and ships the tag alongside the rekey
/// announcement; the receiver recomputes it from its own chain
/// ([`rekey_confirm`]) and advances only on a match. Only a holder of the
/// current chain prk can produce the tag, and the epoch in the associated
/// data binds it to exactly one epoch, so a captured tag cannot confirm any
/// later ratchet step.
pub fn rekey_confirmation_tag(keys: &HopKeyChain) -> [u8; CONFIRM_TAG_BYTES] {
    let rekey_prk = extract(REKEY_SALT, keys.prk.as_slice());
    let confirm_key = expand(&rekey_prk, REKEY_CONFIRM_INFO, KEY_BYTES)
        .expect("KEY_BYTES is a nonzero constant within the expand limit");
    let sealed = AeadChacha20Poly1305::seal(
        &confirm_key,
        &[0u8; 12],
        &(keys.epoch + 1).to_be_bytes(),
        &[],
    )
    .expect("fixed key and nonce lengths; an empty plaintext cannot overflow");
    sealed
        .as_slice()
        .try_into()
        .expect("an empty plaintext seals to exactly one 16-byte tag")
}

/// Verifies a rekey epoch-confirmation tag from the peer. `epoch` must be
/// exactly `keys.epoch + 1` — anything else, including the current or an
/// older epoch, is refused with [`HandshakeError::ConfirmationFailed`]
/// before any comparison — and the tag must match
/// [`rekey_confirmation_tag`] under the receiver's own chain, compared in
/// constant time. A mismatch means the peer is not ratcheting the same
/// chain, or is replaying an earlier confirmation, and fails closed.
///
/// The chain is NOT mutated: the caller calls [`HopKeyChain::advance`] only
/// after this returns `Ok`, so a failed verification never moves the
/// receiver's keys out of step with the sender's view.
///
/// Handler mapping: a failure of this check on the rekey path surfaces as
/// `REKEY_FAILED` (1026) on the wire via `stars_proto::Error::RekeyFailed`.
pub fn rekey_confirm(
    keys: &HopKeyChain,
    epoch: u64,
    tag: &[u8; CONFIRM_TAG_BYTES],
) -> Result<(), HandshakeError> {
    if epoch != keys.epoch + 1 {
        return Err(HandshakeError::ConfirmationFailed);
    }
    let expected = rekey_confirmation_tag(keys);
    if constant_time_eq(&expected, tag) {
        Ok(())
    } else {
        Err(HandshakeError::ConfirmationFailed)
    }
}

/// Constant-time equality for fixed-size tags: the comparison time does not
/// depend on where the first differing byte is.
fn constant_time_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    a.iter().zip(b).fold(0u8, |diff, (x, y)| diff | (x ^ y)) == 0
}

/// Validates the three suite identifiers of a setup or offer against the
/// registry, refusing anything this build cannot run.
fn check_offered_suites(
    kem_suite: u16,
    kdf_suite: u16,
    aead_suite: u16,
) -> Result<(), HandshakeError> {
    for (context, id) in [
        (Context::HopKem, kem_suite),
        (Context::HopKdf, kdf_suite),
        (Context::PacketAead, aead_suite),
    ] {
        let row: &SuiteRow =
            registry::lookup(context, id).ok_or(HandshakeError::SuiteUnsupported(id))?;
        let floor_refused = registry::context_requires_pq(context) && !row.pq_required;
        if floor_refused {
            return Err(HandshakeError::PolicyFloorRefused);
        }
        if !row.status.is_active() || !row.implemented {
            return Err(HandshakeError::SuiteUnsupported(id));
        }
    }
    Ok(())
}

/// Rejects a circuit geometry that cannot address the destination hop.
fn check_hop_geometry(hop_index: u8, hop_count: u8) -> Result<(), HandshakeError> {
    if hop_count == 0 || hop_index >= hop_count {
        return Err(HandshakeError::Malformed("hop index outside the circuit"));
    }
    Ok(())
}

/// Client-side state of one hop's handshake, between sending the setup and
/// receiving the ack. Holds the ephemeral X25519 secret, the ML-KEM shared
/// secret and the setup as sent; everything secret is zeroized on drop.
pub struct Initiator {
    secret: EphemeralSecret,
    ss_pq: Zeroizing<[u8; ML_KEM_768_SHARED_SECRET_BYTES]>,
    /// The setup exactly as sent; it carries the client nonce and the
    /// client's ephemeral public key, so the transcript is rebuilt from it.
    setup: HopSetup,
    node_identity_commitment: [u8; HASH_BYTES],
}

impl fmt::Debug for Initiator {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Initiator")
            .field("hop_index", &self.setup.hop_index)
            .finish_non_exhaustive()
    }
}

impl Initiator {
    /// Starts the handshake with the hop described by `params`.
    ///
    /// `node_ek` is the node's directory-published ML-KEM encapsulation key
    /// and `node_identity_commitment` its directory identity commitment; the
    /// ack must present the same commitment or the handshake fails. Draws
    /// the ML-KEM encapsulation, the ephemeral X25519 key and the client
    /// nonce from `rng`. Returns the setup to send and the state needed by
    /// [`Self::complete`].
    pub fn start(
        params: &HopSetupParams,
        node_ek: &[u8; ML_KEM_768_ENCAPSULATION_KEY_BYTES],
        node_identity_commitment: [u8; HASH_BYTES],
        rng: &mut dyn CryptoRng,
    ) -> Result<(HopSetup, Initiator), HandshakeError> {
        check_offered_suites(params.kem_suite, params.kdf_suite, params.aead_suite)?;
        check_hop_geometry(params.hop_index, params.hop_count)?;

        let ml_kem_ek_hash: [u8; HASH_BYTES] = Sha256::digest(node_ek).into();
        let (ml_kem_ciphertext, ss_pq) = encapsulate(node_ek, rng)?;
        let secret = EphemeralSecret::random_from_rng(rng);
        let client_pk = PublicKey::from(&secret).to_bytes();
        let mut client_nonce = [0u8; HASH_BYTES];
        rng.fill_bytes(&mut client_nonce);

        let setup = HopSetup {
            version: HANDSHAKE_VERSION,
            kem_suite: params.kem_suite,
            kdf_suite: params.kdf_suite,
            aead_suite: params.aead_suite,
            hop_index: params.hop_index,
            hop_count: params.hop_count,
            circuit_id: params.circuit_id,
            circuit_nonce: params.circuit_nonce,
            client_identity_commitment: params.client_identity_commitment,
            ml_kem_ek_hash,
            client_nonce,
            client_x25519_pk: client_pk,
            quote_hash: params.quote_hash,
            escrow_id: params.escrow_id,
            ml_kem_ciphertext,
        };
        Ok((
            setup.clone(),
            Initiator {
                secret,
                ss_pq,
                setup,
                node_identity_commitment,
            },
        ))
    }

    /// Finishes the handshake from the relay's `ack`.
    ///
    /// Checks, in order: the ack version; that every selected suite is a
    /// registry row and equals the offered one (else
    /// [`HandshakeError::DowngradeRefused`]); the node identity commitment;
    /// the key-confirmation tag in constant time; and the node signature via
    /// `verify(message, signature)`. Returns the hop key chain and the
    /// transcript hash the keys are bound to.
    pub fn complete(
        self,
        ack: &HopSetupAck,
        verify: impl Fn(&[u8], &[u8]) -> Result<(), SigError>,
    ) -> Result<(HopKeyChain, [u8; HASH_BYTES]), HandshakeError> {
        if ack.version != HANDSHAKE_VERSION {
            return Err(HandshakeError::VersionUnsupported);
        }
        for (context, selected, offered) in [
            (Context::HopKem, ack.kem_suite, self.setup.kem_suite),
            (Context::HopKdf, ack.kdf_suite, self.setup.kdf_suite),
            (Context::PacketAead, ack.aead_suite, self.setup.aead_suite),
        ] {
            if registry::lookup(context, selected).is_none() {
                return Err(HandshakeError::SuiteUnsupported(selected));
            }
            if selected != offered {
                return Err(HandshakeError::DowngradeRefused);
            }
        }
        if ack.node_identity_commitment != self.node_identity_commitment {
            return Err(HandshakeError::Malformed(
                "node identity commitment differs from the directory entry",
            ));
        }

        let transcript = transcript_hash(
            &self.setup.transcript_bytes(),
            &ack.transcript_prefix_bytes(),
        );
        let ss_x = self
            .secret
            .diffie_hellman(&PublicKey::from(ack.node_x25519_pk));
        let prk = combine(&ss_x, &self.ss_pq, &transcript)?;
        let chain = HopKeyChain::new(prk, self.setup.hop_index);
        let expected = confirm_tag(&chain, &transcript);
        if !constant_time_eq(&expected, &ack.confirm_tag) {
            return Err(HandshakeError::ConfirmationFailed);
        }
        verify(&ack.signed_bytes(), &ack.signature).map_err(HandshakeError::Signature)?;
        Ok((chain, transcript))
    }
}

/// Relay-side handshake state: the node's ML-KEM key and identity
/// commitment. Stateless otherwise, so one value serves every circuit.
#[derive(Clone)]
pub struct Responder {
    key: MlKem768Key,
    node_identity_commitment: [u8; HASH_BYTES],
}

impl fmt::Debug for Responder {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Responder").finish_non_exhaustive()
    }
}

impl Responder {
    /// Creates the responder for a node holding `key` with the directory
    /// identity commitment `node_identity_commitment`.
    pub fn new(key: MlKem768Key, node_identity_commitment: [u8; HASH_BYTES]) -> Self {
        Responder {
            key,
            node_identity_commitment,
        }
    }

    /// SHA-256 of the node's ML-KEM encapsulation key. Must equal
    /// [`HopSetup::ml_kem_ek_hash`] of any setup this node accepts.
    pub fn ek_hash(&self) -> [u8; HASH_BYTES] {
        Sha256::digest(self.key.encapsulation_key()).into()
    }

    /// The identity commitment this responder presents in acks.
    pub fn node_identity_commitment(&self) -> [u8; HASH_BYTES] {
        self.node_identity_commitment
    }

    /// Produces the ack for a client's `setup` and the matching key chain.
    ///
    /// Checks the version, the suites, the hop geometry and the
    /// encapsulation-key hash before decapsulating; draws the node's
    /// ephemeral X25519 key from `rng`; derives the confirmation tag; and
    /// signs the ack with `sign(message)`. The returned chain equals the
    /// client's once the client accepts the ack.
    pub fn respond(
        &self,
        setup: &HopSetup,
        node_nonce: [u8; HASH_BYTES],
        rng: &mut dyn CryptoRng,
        sign: impl FnOnce(&[u8]) -> Result<Vec<u8>, SigError>,
    ) -> Result<(HopSetupAck, HopKeyChain), HandshakeError> {
        if setup.version != HANDSHAKE_VERSION {
            return Err(HandshakeError::VersionUnsupported);
        }
        check_offered_suites(setup.kem_suite, setup.kdf_suite, setup.aead_suite)?;
        check_hop_geometry(setup.hop_index, setup.hop_count)?;
        if setup.ml_kem_ek_hash != self.ek_hash() {
            return Err(HandshakeError::EkHashMismatch);
        }

        let ss_pq = self.key.decapsulate(&setup.ml_kem_ciphertext)?;
        let secret = EphemeralSecret::random_from_rng(rng);
        let mut ack = HopSetupAck {
            version: HANDSHAKE_VERSION,
            kem_suite: setup.kem_suite,
            kdf_suite: setup.kdf_suite,
            aead_suite: setup.aead_suite,
            node_identity_commitment: self.node_identity_commitment,
            node_nonce,
            node_x25519_pk: PublicKey::from(&secret).to_bytes(),
            confirm_tag: [0u8; CONFIRM_TAG_BYTES],
            signature: Vec::new(),
        };
        let transcript = transcript_hash(&setup.transcript_bytes(), &ack.transcript_prefix_bytes());
        let ss_x = secret.diffie_hellman(&PublicKey::from(setup.client_x25519_pk));
        let prk = combine(&ss_x, &ss_pq, &transcript)?;
        let chain = HopKeyChain::new(prk, setup.hop_index);
        ack.confirm_tag = confirm_tag(&chain, &transcript);
        ack.signature = sign(&ack.signed_bytes()).map_err(HandshakeError::Signature)?;
        Ok((ack, chain))
    }
}

#[cfg(test)]
mod tests {
    use super::{
        combine, confirm_tag, constant_time_eq, rekey_confirm, rekey_confirmation_tag,
        transcript_hash, HandshakeError, HopKeyChain, HopSetup, HopSetupAck, HopSetupParams,
        Initiator, Responder, CONFIRM_KEY_INFO, CONFIRM_TAG_BYTES, HANDSHAKE_VERSION,
        HOP_KEYS_INFO, HOP_KEYS_OKM_BYTES, KEY_BYTES, REKEY_CONFIRM_INFO, TRANSCRIPT_LABEL,
    };
    use crate::aead::{Aead, AEAD_AES_256_GCM, AEAD_CHACHA20_POLY1305};
    use crate::aead_chacha::AeadChacha20Poly1305;
    use crate::kdf::KDF_HKDF_SHA256;
    use crate::kdf_hkdf::expand;
    use crate::kem::{KemError, KEM_X25519_PLUS_ML_KEM_768, ML_KEM_768_ENCAPSULATION_KEY_BYTES};
    use crate::mlkem::test_support::TestRng;
    use crate::mlkem::MlKem768Key;
    use crate::sig::SigError;
    use sha2::{Digest, Sha256};
    use std::error::Error as _;
    use x25519_dalek::{EphemeralSecret, PublicKey};
    use zeroize::Zeroizing;

    /// Seed of the client's deterministic RNG (same seed, same handshake).
    const CLIENT_SEED: u64 = 0x0102;
    /// Seed of the relay's deterministic RNG for its ephemeral key.
    const NODE_EPHEMERAL_SEED: u64 = 0x0506;

    fn bytes32(hex: &str) -> [u8; 32] {
        assert_eq!(hex.len(), 64, "a 32-byte value is 64 hex digits");
        let mut out = [0u8; 32];
        for (index, chunk) in hex.as_bytes().chunks(2).enumerate() {
            let pair = std::str::from_utf8(chunk).expect("hex digits are ASCII");
            out[index] = u8::from_str_radix(pair, 16).expect("hex byte");
        }
        out
    }

    /// Deterministic stand-in for ML-DSA-65: the "signature" is SHA-256 of
    /// the message and verification recomputes it.
    fn test_sign(message: &[u8]) -> Result<Vec<u8>, SigError> {
        Ok(Sha256::digest(message).to_vec())
    }

    fn test_verify(message: &[u8], signature: &[u8]) -> Result<(), SigError> {
        if signature == Sha256::digest(message).as_slice() {
            Ok(())
        } else {
            Err(SigError::VerificationFailed)
        }
    }

    fn params(hop_index: u8) -> HopSetupParams {
        HopSetupParams {
            kem_suite: KEM_X25519_PLUS_ML_KEM_768,
            kdf_suite: KDF_HKDF_SHA256,
            aead_suite: AEAD_CHACHA20_POLY1305,
            hop_index,
            hop_count: 3,
            circuit_id: 0x0c1c,
            circuit_nonce: [0xc1; 32],
            client_identity_commitment: [0xc2; 32],
            quote_hash: [0xc3; 32],
            escrow_id: [0xc4; 32],
        }
    }

    /// A relay with a seed-derived ML-KEM key and its directory entry data.
    struct Fixture {
        node: Responder,
        identity_commitment: [u8; 32],
        ek: [u8; ML_KEM_768_ENCAPSULATION_KEY_BYTES],
    }

    impl Fixture {
        fn new() -> Self {
            let mut rng = TestRng::new(0x0304);
            let key = MlKem768Key::generate(&mut rng);
            let ek = key.encapsulation_key();
            let identity_commitment = [0xab; 32];
            Fixture {
                node: Responder::new(key, identity_commitment),
                identity_commitment,
                ek,
            }
        }

        /// Starts the client side deterministically.
        fn start(&self, params: &HopSetupParams) -> (HopSetup, Initiator) {
            let mut rng = TestRng::new(CLIENT_SEED);
            Initiator::start(params, &self.ek, self.identity_commitment, &mut rng)
                .expect("client starts")
        }

        /// Runs the relay side with its deterministic ephemeral RNG.
        fn respond(&self, setup: &HopSetup) -> Result<(HopSetupAck, HopKeyChain), HandshakeError> {
            self.node.respond(
                setup,
                [0xee; 32],
                &mut TestRng::new(NODE_EPHEMERAL_SEED),
                test_sign,
            )
        }
    }

    fn complete(
        initiator: Initiator,
        ack: &HopSetupAck,
    ) -> Result<(HopKeyChain, [u8; 32]), HandshakeError> {
        initiator.complete(ack, test_verify)
    }

    /// The error of a client `start` with these parameters (deterministic).
    fn start_error(fx: &Fixture, params: &HopSetupParams) -> HandshakeError {
        let mut rng = TestRng::new(CLIENT_SEED);
        match Initiator::start(params, &fx.ek, fx.identity_commitment, &mut rng) {
            Ok(_) => panic!("start unexpectedly succeeded"),
            Err(error) => error,
        }
    }

    #[test]
    fn initiator_and_responder_derive_identical_keys() {
        let fx = Fixture::new();
        let (setup, initiator) = fx.start(&params(1));
        assert_eq!(setup.version, HANDSHAKE_VERSION);
        assert_eq!(setup.ml_kem_ek_hash, fx.node.ek_hash());
        let (ack, node_chain) = fx.respond(&setup).expect("node responds");
        let (client_chain, transcript) = complete(initiator, &ack).expect("client completes");

        assert_eq!(client_chain, node_chain);
        assert_eq!(client_chain.epoch(), 0);
        assert_eq!(client_chain.hop_index(), 1);
        assert_eq!(client_chain.keys(), node_chain.keys());
        assert_eq!(client_chain.chain_seed(), node_chain.chain_seed());
        assert_eq!(ack.node_identity_commitment, fx.identity_commitment);

        // Both sides hash the same transcript and derive the same tag.
        let transcript_again =
            transcript_hash(&setup.transcript_bytes(), &ack.transcript_prefix_bytes());
        assert_eq!(transcript, transcript_again);
        assert_eq!(ack.confirm_tag, confirm_tag(&node_chain, &transcript));
        assert_eq!(ack.confirm_tag.len(), CONFIRM_TAG_BYTES);

        // Wire shape of the mirror messages (stars-proto encodes the same
        // fields in the same order).
        assert_eq!(
            setup.transcript_bytes().len(),
            6 + 2 + 4 + 6 * 32 + 32 + 1088
        );
        assert_eq!(ack.transcript_prefix_bytes().len(), 103);
        assert_eq!(ack.signed_bytes().len(), 119);
        assert_eq!(ack.signed_bytes()[..103], ack.transcript_prefix_bytes()[..]);
        assert_eq!(ack.signed_bytes()[103..], ack.confirm_tag);
        assert_eq!(ack.signature, Sha256::digest(ack.signed_bytes()).to_vec());
        // Transcript byte order: suites, hop geometry, circuit id, then the
        // fixed-size fields in declaration order, then the ciphertext.
        let bytes = setup.transcript_bytes();
        assert_eq!(&bytes[..2], &KEM_X25519_PLUS_ML_KEM_768.to_be_bytes());
        assert_eq!(&bytes[2..4], &KDF_HKDF_SHA256.to_be_bytes());
        assert_eq!(&bytes[4..6], &AEAD_CHACHA20_POLY1305.to_be_bytes());
        assert_eq!(bytes[6], 1);
        assert_eq!(bytes[7], 3);
        assert_eq!(&bytes[8..12], &0x0c1cu32.to_be_bytes());
        assert_eq!(&bytes[12..44], &[0xc1; 32]);
        assert_eq!(&bytes[44..76], &[0xc2; 32]);
        assert_eq!(&bytes[76..108], &fx.node.ek_hash());
        assert_eq!(&bytes[108..140], &setup.client_nonce);
        assert_eq!(&bytes[140..172], &setup.client_x25519_pk);
        assert_eq!(&bytes[172..204], &[0xc3; 32]);
        assert_eq!(&bytes[204..236], &[0xc4; 32]);
        assert_eq!(&bytes[236..], &setup.ml_kem_ciphertext);
        let prefix = ack.transcript_prefix_bytes();
        assert_eq!(prefix[0], HANDSHAKE_VERSION);
        assert_eq!(&prefix[1..7], &bytes[..6]);
        assert_eq!(&prefix[7..39], &[0xab; 32]);
        assert_eq!(&prefix[39..71], &[0xee; 32]);
        assert_eq!(&prefix[71..103], &ack.node_x25519_pk);

        // The label is domain separation: hashing without it differs.
        let without_label = Sha256::new()
            .chain_update(setup.transcript_bytes())
            .chain_update(&prefix)
            .finalize();
        assert_ne!(transcript.as_slice(), without_label.as_slice());
        assert_eq!(TRANSCRIPT_LABEL, b"StarsVPN hop-handshake v1");

        // Debug output never carries key material.
        let rendered = format!("{client_chain:?} {:?}", client_chain.keys());
        assert!(rendered.contains("epoch: 0"), "{rendered}");
        assert!(rendered.contains("hop_index: 1"), "{rendered}");
        assert!(!rendered.contains("prk"), "{rendered}");
        assert!(!format!("{:?}", fx.start(&params(1)).1).contains("secret"));
        assert_eq!(format!("{:?}", fx.node), "Responder { .. }");
    }

    #[test]
    fn rfc7748_x25519_vector() {
        // RFC 7748 section 6.1: Alice's and Bob's private and public keys
        // and the shared secret both derive.
        let alice_scalar =
            bytes32("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a");
        let alice_public =
            bytes32("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a");
        let bob_scalar =
            bytes32("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb");
        let bob_public =
            bytes32("de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f");
        let shared = bytes32("4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742");
        let mut basepoint = [0u8; 32];
        basepoint[0] = 9;

        // Public keys are the scalar multiples of the base point.
        assert_eq!(x25519_dalek::x25519(alice_scalar, basepoint), alice_public);
        assert_eq!(x25519_dalek::x25519(bob_scalar, basepoint), bob_public);
        // Both sides derive the RFC's shared secret from the other's key.
        assert_eq!(x25519_dalek::x25519(alice_scalar, bob_public), shared);
        assert_eq!(x25519_dalek::x25519(bob_scalar, alice_public), shared);

        // The handshake's DH path (clamped Montgomery multiplication in
        // x25519-dalek) agrees with the RFC function on the same keys: the
        // scalar cannot be injected into EphemeralSecret by design, so the
        // agreement is checked between two dalek peers and against the
        // contributory check combine relies on.
        let alice = EphemeralSecret::random_from_rng(&mut TestRng::new(0x77));
        let alice_pk = PublicKey::from(&alice);
        let bob = EphemeralSecret::random_from_rng(&mut TestRng::new(0x78));
        let bob_pk = PublicKey::from(&bob);
        let ss_alice = alice.diffie_hellman(&bob_pk);
        let ss_bob = bob.diffie_hellman(&alice_pk);
        assert_eq!(ss_alice.to_bytes(), ss_bob.to_bytes());
        assert!(ss_alice.was_contributory() && ss_bob.was_contributory());
        assert!(constant_time_eq(&ss_alice.to_bytes(), &ss_bob.to_bytes()));
        // Clamping: the RFC function on the raw scalar bytes is not the
        // same key as the dalek path (dalek clamps internally); what must
        // hold is that dalek's own two ends agree, which is shown above.

        // combine: salt is the transcript, IKM is ss_x || ss_pq.
        let transcript = [0x11; 32];
        let prk = combine(&ss_alice, &[0x22; 32], &transcript).expect("contributory");
        assert_eq!(
            prk.to_vec(),
            super::extract(&transcript, &[ss_alice.to_bytes(), [0x22; 32]].concat())
        );
        assert_eq!(combine(&ss_bob, &[0x22; 32], &transcript), Ok(prk.clone()));
        // Any input moves the pseudorandom key.
        let other =
            EphemeralSecret::random_from_rng(&mut TestRng::new(0x79)).diffie_hellman(&alice_pk);
        assert_ne!(combine(&other, &[0x22; 32], &transcript), Ok(prk.clone()));
        assert_ne!(
            combine(&ss_alice, &[0x23; 32], &transcript),
            Ok(prk.clone())
        );
        assert_ne!(
            combine(&ss_alice, &[0x22; 32], &[0x12; 32]),
            Ok(prk.clone())
        );
        // The all-zero public key is the identity element: non-contributory.
        let zero = EphemeralSecret::random_from_rng(&mut TestRng::new(0x7a))
            .diffie_hellman(&PublicKey::from([0u8; 32]));
        assert!(!zero.was_contributory());
        assert_eq!(
            combine(&zero, &[0x22; 32], &transcript),
            Err(HandshakeError::NonContributoryShare)
        );
        // Constant-time comparison helper.
        assert!(constant_time_eq(&[1, 2, 3], &[1, 2, 3]));
        assert!(constant_time_eq(&[], &[]));
        assert!(!constant_time_eq(&[1, 2, 3], &[1, 2, 4]));
        assert!(!constant_time_eq(&[1, 2], &[1, 2, 3]));
        assert!(!constant_time_eq(&[1, 2, 3], &[0, 2, 3]));
    }

    /// Flips the transcript byte at `position` by editing the setup field
    /// that produces it (the transcript is a pure function of the fields).
    fn flip_setup_transcript_byte(setup: &mut HopSetup, position: usize) {
        match position {
            0..=1 => {
                let mut b = setup.kem_suite.to_be_bytes();
                b[position] ^= 0x01;
                setup.kem_suite = u16::from_be_bytes(b);
            }
            2..=3 => {
                let mut b = setup.kdf_suite.to_be_bytes();
                b[position - 2] ^= 0x01;
                setup.kdf_suite = u16::from_be_bytes(b);
            }
            4..=5 => {
                let mut b = setup.aead_suite.to_be_bytes();
                b[position - 4] ^= 0x01;
                setup.aead_suite = u16::from_be_bytes(b);
            }
            6 => setup.hop_index ^= 0x01,
            7 => setup.hop_count ^= 0x01,
            8..=11 => {
                let mut b = setup.circuit_id.to_be_bytes();
                b[position - 8] ^= 0x01;
                setup.circuit_id = u32::from_be_bytes(b);
            }
            12..=43 => setup.circuit_nonce[position - 12] ^= 0x01,
            44..=75 => setup.client_identity_commitment[position - 44] ^= 0x01,
            76..=107 => setup.ml_kem_ek_hash[position - 76] ^= 0x01,
            108..=139 => setup.client_nonce[position - 108] ^= 0x01,
            140..=171 => setup.client_x25519_pk[position - 140] ^= 0x01,
            172..=203 => setup.quote_hash[position - 172] ^= 0x01,
            204..=235 => setup.escrow_id[position - 204] ^= 0x01,
            236..=1323 => setup.ml_kem_ciphertext[position - 236] ^= 0x01,
            _ => panic!("position {position} is outside the setup transcript"),
        }
    }

    #[test]
    fn flipping_any_transcript_byte_changes_keys_and_fails_confirmation() {
        let fx = Fixture::new();
        let (setup, _) = fx.start(&params(1));
        let (_, honest_chain) = fx.respond(&setup).expect("honest handshake");

        // One representative byte of every setup transcript field.
        let positions = [
            0usize, 2, 4, // suites
            6, 7,   // hop index, hop count
            9,   // circuit id
            12,  // circuit nonce
            44,  // client identity commitment
            76,  // ek hash
            108, // client nonce
            140, // client X25519 pk
            172, // quote hash
            204, // escrow id
            236, 700, 1323, // ML-KEM ciphertext
        ];
        for position in positions {
            let mut tampered = setup.clone();
            flip_setup_transcript_byte(&mut tampered, position);
            let before = setup.transcript_bytes();
            let after = tampered.transcript_bytes();
            assert_ne!(before[position], after[position], "position {position}");
            assert_eq!(before.len(), after.len());

            match fx.respond(&tampered) {
                Ok((ack, chain)) => {
                    // The relay derives different keys from the tampered
                    // setup, and the client (which hashed the original)
                    // refuses the ack.
                    assert_ne!(chain, honest_chain, "position {position}");
                    let (_, fresh) = fx.start(&params(1));
                    assert_eq!(
                        complete(fresh, &ack),
                        Err(HandshakeError::ConfirmationFailed),
                        "position {position}"
                    );
                }
                // Suites that no longer parse, or a foreign ek hash, are
                // refused before any key is derived.
                Err(HandshakeError::EkHashMismatch) | Err(HandshakeError::SuiteUnsupported(_)) => {}
                other => panic!("position {position}: unexpected {other:?}"),
            }
        }

        // A byte of the ack prefix (the node nonce) moves the client's
        // transcript: confirmation fails there, though the relay's own
        // derivation used the ack it produced.
        let (setup, initiator) = fx.start(&params(1));
        let (mut ack, _) = fx.respond(&setup).expect("node responds");
        ack.node_nonce[5] ^= 0x80;
        assert_eq!(
            complete(initiator, &ack),
            Err(HandshakeError::ConfirmationFailed)
        );
        // A wrong confirm tag is refused in constant time.
        let (setup, initiator) = fx.start(&params(1));
        let (mut ack, _) = fx.respond(&setup).expect("node responds");
        ack.confirm_tag[15] ^= 0x01;
        assert_eq!(
            complete(initiator, &ack),
            Err(HandshakeError::ConfirmationFailed)
        );
    }

    #[test]
    fn corrupt_kem_component_fails_confirmation() {
        let fx = Fixture::new();
        let (setup, _) = fx.start(&params(1));
        let (_, honest_chain) = fx.respond(&setup).expect("honest handshake");
        let mut tampered = setup.clone();
        tampered.ml_kem_ciphertext[1000] ^= 0x01;
        // Implicit rejection: the relay still answers, under other keys.
        let (ack, chain) = fx
            .respond(&tampered)
            .expect("implicit rejection is not an error");
        assert_ne!(chain, honest_chain);
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            complete(fresh, &ack),
            Err(HandshakeError::ConfirmationFailed)
        );
        // The relay's ML-KEM key checks ciphertext lengths before
        // decapsulation (the fixed-size message field cannot carry a short
        // ciphertext, so this is checked at the key directly).
        assert_eq!(
            fx.node.key.decapsulate(&[0u8; 7]),
            Err(KemError::InvalidCiphertextLength)
        );
    }

    #[test]
    fn corrupt_x25519_component_fails_confirmation() {
        let fx = Fixture::new();
        // Client share corrupted before the relay sees it.
        let (mut setup, _) = fx.start(&params(1));
        setup.client_x25519_pk[31] ^= 0x01;
        let (ack, _) = fx.respond(&setup).expect("node responds");
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            complete(fresh, &ack),
            Err(HandshakeError::ConfirmationFailed)
        );
        // Node share corrupted before the client sees it.
        let (setup, initiator) = fx.start(&params(1));
        let (mut ack, _) = fx.respond(&setup).expect("node responds");
        ack.node_x25519_pk[0] ^= 0x01;
        assert_eq!(
            complete(initiator, &ack),
            Err(HandshakeError::ConfirmationFailed)
        );
        // A small-order node share is refused as non-contributory.
        let (setup, initiator) = fx.start(&params(1));
        let (mut ack, _) = fx.respond(&setup).expect("node responds");
        ack.node_x25519_pk = [0u8; 32];
        assert_eq!(
            complete(initiator, &ack),
            Err(HandshakeError::NonContributoryShare)
        );
        // A small-order client share is refused on the relay side too.
        let (mut setup, _) = fx.start(&params(1));
        setup.client_x25519_pk = [0u8; 32];
        assert_eq!(
            fx.respond(&setup),
            Err(HandshakeError::NonContributoryShare)
        );
    }

    #[test]
    fn ack_selecting_unoffered_suite_is_downgrade() {
        let fx = Fixture::new();
        let (setup, initiator) = fx.start(&params(1));
        let (mut ack, _) = fx.respond(&setup).expect("node responds");
        // A known suite that was not offered is a downgrade.
        ack.aead_suite = AEAD_AES_256_GCM;
        assert_eq!(
            complete(initiator, &ack),
            Err(HandshakeError::DowngradeRefused)
        );
        // An unknown suite is unsupported, not a downgrade.
        let (_, initiator) = fx.start(&params(1));
        ack.aead_suite = 0x0199;
        assert_eq!(
            complete(initiator, &ack),
            Err(HandshakeError::SuiteUnsupported(0x0199))
        );
        // The KEM slot refuses a classical-only id (policy floor) and the
        // relay refuses a setup naming an unimplemented suite.
        let mut classical = params(1);
        classical.kem_suite = 0x0300;
        assert_eq!(
            start_error(&fx, &classical),
            HandshakeError::SuiteUnsupported(0x0300)
        );
        // AES-256-GCM (0x0102) is now an implemented PacketAead row
        // (aead_aesgcm), so a setup naming it is accepted: both v1 AEAD
        // candidates are selectable, and the highest implemented mutual id
        // wins the negotiation.
        let mut setup = setup;
        setup.aead_suite = AEAD_AES_256_GCM;
        assert!(fx.respond(&setup).is_ok());
        // A suite from another context is unknown in the wrong slot.
        let mut wrong_context = params(1);
        wrong_context.aead_suite = KDF_HKDF_SHA256;
        assert_eq!(
            start_error(&fx, &wrong_context),
            HandshakeError::SuiteUnsupported(KDF_HKDF_SHA256)
        );
    }

    #[test]
    fn ack_with_other_version_rejected() {
        let fx = Fixture::new();
        let (setup, _) = fx.start(&params(1));
        let (mut ack, _) = fx.respond(&setup).expect("node responds");
        for version in [0u8, 2, 255] {
            ack.version = version;
            let (_, fresh) = fx.start(&params(1));
            assert_eq!(
                complete(fresh, &ack),
                Err(HandshakeError::VersionUnsupported)
            );
        }
        // The relay refuses other setup versions before touching the KEM.
        let mut setup = setup;
        setup.version = 2;
        assert_eq!(fx.respond(&setup), Err(HandshakeError::VersionUnsupported));
    }

    #[test]
    fn ek_hash_mismatch_rejected() {
        let fx = Fixture::new();
        // A setup naming another ek hash is refused before decapsulation.
        let (mut setup, _) = fx.start(&params(1));
        setup.ml_kem_ek_hash[0] ^= 0x01;
        assert_eq!(fx.respond(&setup), Err(HandshakeError::EkHashMismatch));
        // Encapsulating to a different node's key never matches this node.
        let other = MlKem768Key::from_seed(&[9; 64]);
        let mut rng = TestRng::new(CLIENT_SEED);
        let (setup, _) = Initiator::start(
            &params(1),
            &other.encapsulation_key(),
            fx.identity_commitment,
            &mut rng,
        )
        .expect("starts");
        assert_ne!(setup.ml_kem_ek_hash, fx.node.ek_hash());
        assert_eq!(fx.respond(&setup), Err(HandshakeError::EkHashMismatch));
        let expected: [u8; 32] = Sha256::digest(fx.ek).into();
        assert_eq!(fx.node.ek_hash(), expected);
    }

    #[test]
    fn forward_and_return_keys_are_independent() {
        let fx = Fixture::new();
        let (setup, initiator) = fx.start(&params(1));
        let (ack, node_chain) = fx.respond(&setup).expect("node responds");
        let (client_chain, _) = complete(initiator, &ack).expect("client completes");
        assert_eq!(client_chain, node_chain);
        let keys = node_chain.keys();
        assert_ne!(keys.forward.key, keys.return_.key);
        assert_ne!(keys.forward.nonce_prefix, keys.return_.nonce_prefix);
        assert_eq!(keys.forward.key.len(), 32);
        assert_eq!(keys.forward.nonce_prefix.len(), 4);
        // Neither packet key equals the pseudorandom key, the chain seed or
        // the confirmation key.
        assert_ne!(keys.forward.key.as_slice(), node_chain.prk.as_slice());
        assert_ne!(keys.return_.key.as_slice(), node_chain.prk.as_slice());
        assert_ne!(keys.forward.key, node_chain.chain_seed());
        assert_ne!(keys.return_.key, node_chain.chain_seed());
        let confirm_key = expand(&node_chain.prk, CONFIRM_KEY_INFO, 32).expect("derives");
        assert_ne!(keys.forward.key.as_slice(), confirm_key.as_slice());
        assert_ne!(keys.return_.key.as_slice(), confirm_key.as_slice());
        // The OKM is consumed exactly: 32 | 4 | 32 | 4 | 32.
        assert_eq!(HOP_KEYS_OKM_BYTES, 104);
        assert_eq!(32 + 4 + 32 + 4 + 32, HOP_KEYS_OKM_BYTES);
    }

    #[test]
    fn rekey_epoch_keys_differ() {
        let fx = Fixture::new();
        let (setup, initiator) = fx.start(&params(1));
        let (ack, mut chain) = fx.respond(&setup).expect("node responds");
        let (client_chain, _) = complete(initiator, &ack).expect("client completes");
        assert_eq!(chain, client_chain);

        let epoch0 = chain.keys();
        let seed0 = chain.chain_seed();
        assert_eq!(chain.epoch(), 0);
        // keys() is pure within an epoch.
        assert_eq!(chain.keys(), epoch0);
        let epoch1 = chain.advance();
        assert_eq!(chain.epoch(), 1);
        assert_eq!(chain.keys(), epoch1);
        assert_ne!(epoch1, epoch0);
        assert_ne!(chain.chain_seed(), seed0);
        assert_ne!(epoch1.forward.key, epoch0.forward.key);
        assert_ne!(epoch1.return_.key, epoch0.return_.key);
        assert_ne!(epoch1.forward.key, epoch0.return_.key);
        // The ratchet is the documented extract: prk' = Extract(salt, prk),
        // applied once per epoch.
        let expected_prk1 = super::extract(super::REKEY_SALT, client_chain.prk.as_slice());
        assert_eq!(chain.prk.as_slice(), expected_prk1);
        let epoch2 = chain.advance();
        assert_eq!(chain.epoch(), 2);
        assert_ne!(epoch2, epoch1);
        assert_ne!(epoch2, epoch0);
        let expected_prk2 = super::extract(super::REKEY_SALT, &expected_prk1);
        assert_eq!(chain.prk.as_slice(), expected_prk2);
        // The ratchet is deterministic: an equal chain advances equally.
        let mut again = client_chain.clone();
        assert_eq!(again.advance(), epoch1);
        assert_eq!(again.advance(), epoch2);
        assert_eq!(again.prk, chain.prk);
        // Information strings are the documented constants.
        assert_eq!(HOP_KEYS_INFO, b"StarsVPN v1 hop keys");
        assert_eq!(super::REKEY_SALT, b"StarsVPN v1 rekey");
    }

    #[test]
    fn rekey_confirmation_tag_is_epoch_bound_and_shared() {
        let fx = Fixture::new();
        let (setup, initiator) = fx.start(&params(1));
        let (ack, node_chain) = fx.respond(&setup).expect("node responds");
        let (client_chain, _) = complete(initiator, &ack).expect("client completes");
        assert_eq!(client_chain, node_chain);

        // Equal chains derive the same confirmation tag.
        let tag = rekey_confirmation_tag(&client_chain);
        assert_eq!(tag, rekey_confirmation_tag(&node_chain));

        // The tag is bound to the next epoch: once the chain has advanced,
        // the recomputed tag no longer matches.
        let mut advanced = client_chain.clone();
        advanced.advance();
        assert_ne!(tag, rekey_confirmation_tag(&advanced));

        // Direct derivation from the documented primitives:
        // Expand(Extract(REKEY_SALT, prk), REKEY_CONFIRM_INFO, 32), sealed
        // empty under the all-zero nonce with the next epoch as AAD.
        let rekey_prk = super::extract(super::REKEY_SALT, client_chain.prk.as_slice());
        let confirm_key = expand(&rekey_prk, REKEY_CONFIRM_INFO, KEY_BYTES).expect("derives");
        let sealed = AeadChacha20Poly1305::seal(
            &confirm_key,
            &[0u8; 12],
            &(client_chain.epoch() + 1).to_be_bytes(),
            &[],
        )
        .expect("fixed key and nonce lengths; an empty plaintext cannot overflow");
        let direct: [u8; CONFIRM_TAG_BYTES] = sealed
            .as_slice()
            .try_into()
            .expect("an empty plaintext seals to exactly one 16-byte tag");
        assert_eq!(tag, direct);

        // The info string is the documented constant.
        assert_eq!(REKEY_CONFIRM_INFO, b"StarsVPN v1 rekey confirm");
    }

    #[test]
    fn rekey_confirm_accepts_next_epoch_and_rejects_the_rest() {
        let fx = Fixture::new();
        let (setup, initiator) = fx.start(&params(1));
        let (ack, mut sender) = fx.respond(&setup).expect("node responds");
        let (mut recv, _) = complete(initiator, &ack).expect("client completes");
        assert_eq!(sender, recv);
        let n = recv.epoch();

        // The sender confirms the next epoch before ratcheting into it.
        let tag = rekey_confirmation_tag(&sender);
        sender.advance();

        // The receiver accepts exactly the next epoch, and verification
        // leaves its chain untouched: it advances only after the Ok.
        let untouched = recv.clone();
        assert_eq!(rekey_confirm(&recv, n + 1, &tag), Ok(()));
        assert_eq!(recv, untouched);
        recv.advance();

        // Replaying the same tag for a later epoch is refused.
        assert_eq!(
            rekey_confirm(&recv, n + 2, &tag),
            Err(HandshakeError::ConfirmationFailed)
        );
        // An epoch that is not the receiver's next one (here: the current
        // epoch) is refused before any comparison.
        assert_eq!(
            rekey_confirm(&recv, n, &tag),
            Err(HandshakeError::ConfirmationFailed)
        );

        // A single flipped tag byte fails the constant-time comparison.
        let mut flipped = tag;
        flipped[0] ^= 0x01;
        assert_eq!(
            rekey_confirm(&untouched, n + 1, &flipped),
            Err(HandshakeError::ConfirmationFailed)
        );

        // A tag derived from a different chain prk is refused.
        let other = HopKeyChain::new(Zeroizing::new([0x5a; 32]), untouched.hop_index());
        let foreign = rekey_confirmation_tag(&other);
        assert_ne!(foreign, tag);
        assert_eq!(
            rekey_confirm(&untouched, n + 1, &foreign),
            Err(HandshakeError::ConfirmationFailed)
        );
    }

    #[test]
    fn different_hop_index_yields_different_keys() {
        let prk = Zeroizing::new([0x55; 32]);
        let mut hop0 = HopKeyChain::new(prk.clone(), 0);
        let mut hop1 = HopKeyChain::new(prk.clone(), 1);
        let hop255 = HopKeyChain::new(prk, 255);
        assert_eq!(hop0.hop_index(), 0);
        assert_eq!(hop255.hop_index(), 255);
        assert_ne!(hop0.keys(), hop1.keys());
        assert_ne!(hop0.keys(), hop255.keys());
        assert_ne!(hop1.keys(), hop255.keys());
        assert_ne!(hop0.chain_seed(), hop1.chain_seed());
        assert_ne!(hop0.keys().forward.key, hop1.keys().forward.key);
        // Ratcheting keeps the hop binding.
        assert_ne!(hop0.advance(), hop1.advance());
        // A different pseudorandom key differs for the same hop.
        let other_prk = HopKeyChain::new(Zeroizing::new([0x56; 32]), 0);
        assert_ne!(hop0, other_prk);
        assert_ne!(hop0.keys(), other_prk.keys());
        // The expansion is HKDF-Expand with info "label || hop_index ||
        // epoch_be64" over the prk, which the test recomputes directly.
        let mut info = Vec::new();
        info.extend_from_slice(HOP_KEYS_INFO);
        info.push(1);
        info.extend_from_slice(&0u64.to_be_bytes());
        let direct = expand(&[0x55; 32], &info, HOP_KEYS_OKM_BYTES).expect("derives");
        let fresh = HopKeyChain::new(Zeroizing::new([0x55; 32]), 1);
        assert_eq!(fresh.expand_okm().as_slice(), direct.as_slice());
        // The epoch is bound after the hop index, big-endian.
        let mut info_epoch1 = info.clone();
        let epoch_one = 1u64.to_be_bytes();
        let info_len = info_epoch1.len();
        info_epoch1[info_len - 8..].copy_from_slice(&epoch_one);
        let direct_epoch1 = expand(&[0x55; 32], &info_epoch1, HOP_KEYS_OKM_BYTES).expect("derives");
        let chain_epoch1 = HopKeyChain {
            prk: Zeroizing::new([0x55; 32]),
            epoch: 1,
            hop_index: 1,
        };
        assert_eq!(
            chain_epoch1.expand_okm().as_slice(),
            direct_epoch1.as_slice()
        );
        assert_ne!(chain_epoch1.expand_okm().as_slice(), direct.as_slice());
    }

    #[test]
    fn signature_commitment_and_geometry_checks() {
        let fx = Fixture::new();
        let (setup, initiator) = fx.start(&params(1));
        let (mut ack, _) = fx.respond(&setup).expect("node responds");
        // A signature that does not verify is refused after the tag.
        ack.signature[0] ^= 0xff;
        assert_eq!(
            complete(initiator, &ack),
            Err(HandshakeError::Signature(SigError::VerificationFailed))
        );
        let (_, initiator) = fx.start(&params(1));
        ack.signature.truncate(3);
        assert_eq!(
            complete(initiator, &ack),
            Err(HandshakeError::Signature(SigError::VerificationFailed))
        );
        // The signer's failure propagates on the relay side.
        let failing = |_message: &[u8]| Err::<Vec<u8>, _>(SigError::InvalidKeyLength);
        assert_eq!(
            fx.node.respond(
                &setup,
                [0xee; 32],
                &mut TestRng::new(NODE_EPHEMERAL_SEED),
                failing
            ),
            Err(HandshakeError::Signature(SigError::InvalidKeyLength))
        );
        // An ack presenting another identity commitment than the directory
        // entry is refused before any key is confirmed.
        let (setup, initiator) = fx.start(&params(1));
        let (mut ack, _) = fx.respond(&setup).expect("node responds");
        ack.node_identity_commitment[0] ^= 0x01;
        assert_eq!(
            complete(initiator, &ack),
            Err(HandshakeError::Malformed(
                "node identity commitment differs from the directory entry"
            ))
        );
        // Geometry: a hop index outside the circuit is malformed on both
        // sides, and so is an empty circuit.
        let mut beyond = params(3);
        beyond.hop_count = 3;
        assert_eq!(
            start_error(&fx, &beyond),
            HandshakeError::Malformed("hop index outside the circuit")
        );
        let mut empty = params(0);
        empty.hop_count = 0;
        assert_eq!(
            start_error(&fx, &empty),
            HandshakeError::Malformed("hop index outside the circuit")
        );
        let mut setup = setup;
        setup.hop_index = 3;
        assert_eq!(
            fx.respond(&setup),
            Err(HandshakeError::Malformed("hop index outside the circuit"))
        );
        // Error rendering and source chaining.
        assert!(HandshakeError::Signature(SigError::VerificationFailed)
            .to_string()
            .contains("signature"));
        assert!(HandshakeError::Signature(SigError::VerificationFailed)
            .source()
            .is_some());
        assert!(HandshakeError::Kem(KemError::InvalidCiphertextLength)
            .to_string()
            .contains("KEM"));
        assert!(HandshakeError::Malformed("x").to_string().contains("x"));
        assert!(HandshakeError::SuiteUnsupported(1)
            .to_string()
            .contains("0x0001"));
        assert!(HandshakeError::VersionUnsupported.source().is_none());
    }
}
