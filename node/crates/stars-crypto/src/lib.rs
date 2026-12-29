//! stars-crypto — cryptography seams for the StarsVPN node software.
//!
//! **Status: PROPOSED (skeleton)** — per the status vocabulary of
//! SPEC-CANON.md §0. This crate defines the module seams and the
//! replay-window logic for the VPN cryptographic suite v1 (SPEC-CANON.md §5).
//! The actual post-quantum cryptography is NOT implemented here. The PQ
//! primitives (hybrid X25519 + ML-KEM-768 key establishment, ML-DSA-65
//! signatures, ChaCha20-Poly1305 AEAD, HKDF-SHA-256) integrate in milestone
//! M3 (Phases 8–11, docs/ROADMAP.md) from maintained, audited crates only.
//! Per SPEC-CANON.md §5: "All algorithms come from maintained, reviewed
//! libraries. Never implement PQC from scratch." Nothing in this crate may
//! be presented as cryptographically functional.
//!
//! Module map (design owners: docs/cryptography/overview.md,
//! docs/architecture/cryptographic-architecture.md — repository-relative):
//!
//! | Module | Responsibility | Status |
//! |---|---|---|
//! | [`replay`] | per-hop sliding-window replay filter | implemented in this skeleton |
//! | [`aead`] | AEAD seam — ChaCha20-Poly1305 and AES-256-GCM | IMPLEMENTED (unaudited) |
//! | [`kdf`] | KDF seam (HKDF-SHA-256, versioned suites) | IMPLEMENTED (unaudited) |
//! | [`kem`] | KEM seam (hybrid X25519 + ML-KEM-768) | IMPLEMENTED (unaudited) |
//! | [`sig`] | signature seam (ML-DSA-65 node identity) | IMPLEMENTED (unaudited) |
//!
//! Numeric suite identifiers in this crate are **candidate** values pending
//! the agility-registry encoding freeze (ADR-0018,
//! docs/cryptography/cryptographic-agility.md §9 — the registry currently has
//! no encoding). They are treated as opaque `u16` values by the negotiation
//! logic in `stars-proto`.

use serde::{Deserialize, Serialize};

// Implementations of the seams below: maintained-crate wrappers, the
// agility registry (ADR-0018), the per-hop hybrid handshake (ADR-0011) and
// the AEAD onion data plane. Each is documented as IMPLEMENTED (unaudited).
pub mod aead_aesgcm;
pub mod aead_chacha;
pub mod hybrid;
pub mod kdf_hkdf;
pub mod mldsa;
pub mod mlkem;
pub mod onion;
pub mod registry;

/// Metadata header record for a key file stored under the node's `keys_dir`.
///
/// This is the only serialized type in this crate in the skeleton: key files
/// carry their suite identifier and creation metadata alongside the key
/// material itself (docs/cryptography/key-management.md). Key material never
/// appears in the repository (SPEC-CANON.md §10).
///
/// PROPOSED — M3 key management (generation, rotation, revocation per
/// docs/nodes/node-identity.md) consumes and extends this record.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KeyMetadata {
    /// Candidate suite identifier of the key (see the [`kem`] / [`sig`]
    /// registries).
    pub suite_id: u16,
    /// Creation time as seconds since the UNIX epoch (read from the system
    /// clock by the M3 runtime; this skeleton never fabricates values).
    pub created_unix_seconds: u64,
    /// Free-form, operator-facing description. Must never contain key
    /// material or endpoints (privacy-preserving logging rules,
    /// SPEC-CANON.md §4).
    pub description: String,
}

// Per-hop replay protection.
//
// The v1 design uses per-hop sliding windows plus strictly increasing
// per-circuit packet indices (SPEC-CANON.md §5;
// docs/routing/packet-format.md §4.1). This module contains the real,
// pure-std implementation of that window: the only piece of `stars-crypto`
// that is functional today (everything else is a seam for M3).
pub mod replay {
    //! Sliding-window replay filter over strictly increasing sequence numbers.
    //!
    //! The window covers the [`WINDOW`] sequence numbers immediately below
    //! the highest accepted index; anything older is rejected without state
    //! inspection, and anything already seen inside the window is rejected as
    //! a replay. The filter state is a `u128` bitset where bit `i` means
    //! "sequence number `highest_seen - i` has been accepted".
    //!
    //! The window width (128) is the width of the bitset and matches the
    //! candidate replay-window constant of the configuration distribution
    //! (docs/architecture/control-plane.md §4.6); it remains a candidate
    //! parameter until ratified.
    //!
    //! Sequence numbers start at 1: index 0 is reserved and always rejected.
    //! The v1 wire header carries a `u32` replay tag (candidate width;
    //! docs/routing/packet-format.md proposes 8-byte tags as its own
    //! candidate) — tags are widened to `u64` in the per-circuit context
    //! before reaching this filter.

    /// Window width: 128 sequence numbers (one `u128` bitset). Candidate value.
    pub const WINDOW: u32 = 128;

    /// Sliding-window replay filter state.
    ///
    /// One filter instance guards one direction of one hop of one circuit
    /// (docs/routing/onion-routing.md §4.4). State is intentionally tiny so
    /// a node can hold one per live circuit without memory pressure; exact
    /// capacity accounting is an M3 concern (docs/nodes/capacity.md).
    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub struct ReplayWindow {
        /// Highest sequence number accepted so far (0 before the first accept).
        highest_seen: u64,
        /// Bitset of accepted sequence numbers relative to `highest_seen`.
        bitmap: u128,
    }

    impl ReplayWindow {
        /// Creates an empty filter: nothing accepted yet, every index above
        /// 0 is fresh.
        pub fn new() -> Self {
            ReplayWindow {
                highest_seen: 0,
                bitmap: 0,
            }
        }

        /// Highest sequence number accepted so far (0 before the first accept).
        pub fn highest_seen(&self) -> u64 {
            self.highest_seen
        }

        /// Checks `seq` against the window and, if fresh, records it.
        ///
        /// Returns `true` when `seq` is fresh (first time seen, inside or
        /// above the window) and `false` when it must be rejected: `seq` is 0
        /// (reserved), older than the window, or already seen inside it.
        /// Callers treat `false` as [`REPLAY_DETECTED`] (candidate code 1010,
        /// docs/api/errors.md §4.2) and must fail closed — a replayed packet
        /// is never forwarded.
        pub fn check_and_accept(&mut self, seq: u64) -> bool {
            // Index 0 is reserved: reject explicitly BEFORE the duplicate
            // check, or a zero tag would slip through an empty filter.
            if seq == 0 {
                return false;
            }
            if seq > self.highest_seen {
                // Fresh newest index: slide the window up.
                let shift = seq - self.highest_seen;
                if shift >= u64::from(WINDOW) {
                    // Jump longer than the window discards the whole bitset.
                    self.bitmap = 0;
                } else {
                    self.bitmap <<= shift;
                }
                self.bitmap |= 1; // bit 0 = the just-accepted seq itself.
                self.highest_seen = seq;
                return true;
            }
            // seq is at or below the watermark: replay analysis.
            let offset = self.highest_seen - seq; // 0 = duplicate of watermark
            if offset >= u64::from(WINDOW) {
                // Older than the window: reject without touching state.
                return false;
            }
            let bit = 1u128 << offset;
            if self.bitmap & bit != 0 {
                // Seen before inside the window: replay.
                return false;
            }
            self.bitmap |= bit;
            true
        }
    }

    impl Default for ReplayWindow {
        fn default() -> Self {
            Self::new()
        }
    }

    /// Wire reason code for a rejected tag, from the shared error registry
    /// (candidate number, docs/api/errors.md §4.2).
    pub const REPLAY_DETECTED: u16 = 1010;

    #[cfg(test)]
    mod tests {
        use super::ReplayWindow;

        #[test]
        fn accepts_strictly_increasing_sequence() {
            let mut window = ReplayWindow::new();
            assert!(window.check_and_accept(1));
            assert!(window.check_and_accept(2));
            assert!(window.check_and_accept(3));
            assert_eq!(window.highest_seen(), 3);
        }

        #[test]
        fn rejects_zero_index() {
            let mut window = ReplayWindow::new();
            assert!(!window.check_and_accept(0));
            assert_eq!(window.highest_seen(), 0);
            // A used filter rejects 0 as well (reserved, not a duplicate path).
            assert!(window.check_and_accept(1));
            assert!(!window.check_and_accept(0));
        }

        #[test]
        fn rejects_exact_duplicate() {
            let mut window = ReplayWindow::new();
            assert!(window.check_and_accept(7));
            assert!(!window.check_and_accept(7));
            assert!(!window.check_and_accept(7));
        }

        #[test]
        fn rejects_duplicate_of_watermark_after_jump() {
            let mut window = ReplayWindow::new();
            assert!(window.check_and_accept(1));
            assert!(window.check_and_accept(500)); // long jump clears bitset
            assert!(!window.check_and_accept(500)); // duplicate of watermark
            assert!(window.check_and_accept(499)); // still fresh below it
        }

        #[test]
        fn accepts_out_of_order_inside_window() {
            let mut window = ReplayWindow::new();
            assert!(window.check_and_accept(200));
            // Everything 73..=200 is still fresh after accepting 200.
            assert!(window.check_and_accept(199));
            assert!(window.check_and_accept(193));
            assert!(window.check_and_accept(73));
            // And each of those is now a replay.
            assert!(!window.check_and_accept(199));
            assert!(!window.check_and_accept(193));
        }

        #[test]
        fn rejects_below_window_after_jump() {
            let mut window = ReplayWindow::new();
            assert!(window.check_and_accept(1000));
            // Window covers 873..=1000: accept, duplicate-reject, below-window reject.
            assert!(window.check_and_accept(900));
            assert!(!window.check_and_accept(900));
            assert!(!window.check_and_accept(872)); // exactly one below window
            assert!(window.check_and_accept(873)); // window's lower edge is fresh
        }

        #[test]
        fn window_edge_is_inclusive() {
            let mut window = ReplayWindow::new();
            assert!(window.check_and_accept(200));
            // offset 127 → inside; offset 128 → outside.
            assert!(window.check_and_accept(73));
            assert!(!window.check_and_accept(72));
        }

        #[test]
        fn fill_entire_window_then_long_jump() {
            let mut window = ReplayWindow::new();
            assert!(window.check_and_accept(1));
            // Walk up to 128; only the already-seen 1 is a replay.
            let mut rejected = 0;
            for seq in 1..=128u64 {
                if !window.check_and_accept(seq) {
                    rejected += 1;
                }
            }
            assert_eq!(rejected, 1);
            // The window now covers 1..=128; a jump far ahead resets cleanly.
            assert!(window.check_and_accept(1_000_000));
            assert!(!window.check_and_accept(1_000_000));
            assert!(!window.check_and_accept(999_871)); // just below new window
            assert!(!window.check_and_accept(999_872)); // offset 128: still outside
            assert!(window.check_and_accept(999_873)); // lower edge of window (offset 127)
        }

        #[test]
        fn independent_filters_do_not_share_state() {
            let mut a = ReplayWindow::new();
            let mut b = ReplayWindow::new();
            assert!(a.check_and_accept(5));
            assert!(b.check_and_accept(5)); // per-circuit independence
            assert!(!a.check_and_accept(5));
            assert!(b.check_and_accept(6));
        }
    }
}

// AEAD seam for the v1 packet layers.
//
// PROPOSED — the ChaCha20-Poly1305 integration (primary v1 AEAD) and the
// hardware-AES branch (AES-256-GCM) land in M3 from a maintained, audited
// crate. This module defines the seam: suite identifiers, parameter sizes,
// and the trait the M3 wrapper will implement. It must never contain a
// hand-rolled cipher (SPEC-CANON.md §5).
pub mod aead {
    //! AEAD seam — per-hop packet layers, strict nonce management.
    //!
    //! v1 selection (SPEC-CANON.md §5): ChaCha20-Poly1305 primary; AES-256-GCM
    //! only where hardware AES is justified. Per-hop keys; nonces are
    //! per-hop, per-direction, derived with the KDF; the fixed packet header
    //! is bound as associated data in every layer
    //! (docs/routing/packet-format.md §4.1). AEAD tag length is 16 bytes for
    //! both v1 candidates (fixed by the constructions, not a free parameter).
    //!
    //! Status: IMPLEMENTED (unaudited) — [`crate::aead_chacha::AeadChacha20Poly1305`]
    //! (ChaCha20-Poly1305, RFC 8439) and [`crate::aead_aesgcm::AeadAes256Gcm`]
    //! (AES-256-GCM, NIST SP 800-38D) fill this seam via maintained crates;
    //! the data plane still seals with the ChaCha20-Poly1305 primary until
    //! suite selection is wired into [`crate::onion`]. Constants here are
    //! the registry rows (docs/adr/0018-cryptographic-agility.md).

    /// Candidate suite identifier: ChaCha20-Poly1305 (v1 primary).
    pub const AEAD_CHACHA20_POLY1305: u16 = 0x0101;
    /// Candidate suite identifier: AES-256-GCM (only where hardware AES is
    /// justified).
    pub const AEAD_AES_256_GCM: u16 = 0x0102;

    /// Key length for both v1 AEAD candidates (256-bit keys, fixed by the
    /// constructions).
    pub const KEY_BYTES: usize = 32;
    /// Nonce length for both v1 AEAD candidates (96-bit nonces; strict
    /// per-hop, per-direction management — never reused with one key).
    pub const NONCE_BYTES: usize = 12;
    /// Authentication tag length (16 bytes, fixed by both constructions).
    pub const TAG_BYTES: usize = 16;

    /// Failures an AEAD implementation reports. An authentication failure
    /// surfaces on the wire as `AEAD_AUTH_FAILED` (canonical 1025,
    /// docs/clients/client-protocol.md §4.7).
    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum AeadError {
        /// The key is not exactly [`KEY_BYTES`] long.
        InvalidKeyLength,
        /// The nonce is not exactly [`NONCE_BYTES`] long.
        InvalidNonceLength,
        /// The ciphertext-and-tag input did not authenticate. Callers fail
        /// closed: the packet is dropped, never partially processed.
        AuthenticationFailed,
    }

    impl std::fmt::Display for AeadError {
        fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            match self {
                AeadError::InvalidKeyLength => write!(f, "invalid AEAD key length"),
                AeadError::InvalidNonceLength => write!(f, "invalid AEAD nonce length"),
                AeadError::AuthenticationFailed => write!(f, "AEAD authentication failed"),
            }
        }
    }

    impl std::error::Error for AeadError {}

    /// Seam trait for AEAD suites.
    ///
    /// M3 implements this for the chosen maintained crate's
    /// ChaCha20-Poly1305 (and, if justified, AES-256-GCM). `seal`/`open` are
    /// associated functions because keys and nonces are explicit per-hop
    /// values, never object state; the M3 data plane calls them with the
    /// keys derived by [`crate::kdf`].
    pub trait Aead {
        /// Candidate suite identifier this implementation realizes.
        const SUITE_ID: u16;

        /// Encrypts and authenticates `plaintext` under `key` and `nonce`,
        /// binding `associated_data` (the fixed packet header per hop).
        /// Returns ciphertext with the 16-byte tag appended.
        fn seal(
            key: &[u8],
            nonce: &[u8],
            associated_data: &[u8],
            plaintext: &[u8],
        ) -> Result<Vec<u8>, AeadError>;

        /// Verifies and decrypts `ciphertext_and_tag`. Fails with
        /// [`AeadError::AuthenticationFailed`] on any tampering; callers
        /// never act on unauthenticated bytes.
        fn open(
            key: &[u8],
            nonce: &[u8],
            associated_data: &[u8],
            ciphertext_and_tag: &[u8],
        ) -> Result<Vec<u8>, AeadError>;
    }
}

// KDF seam for session binding and rekey derivation.
//
// PROPOSED — the HKDF-SHA-256 integration lands in M3 from a maintained,
// audited crate. v1 derives per-hop keys by feeding both shared secrets
// (X25519 and ML-KEM-768) plus the full handshake transcript into
// HKDF-SHA-256 — never a naive concatenation of secrets, never a
// transcript-free combination (docs/cryptography/hybrid-key-exchange.md §4.2).
// Rekey epochs chain from the same transcript with distinct `info` strings
// (docs/architecture/data-plane.md §4.3).
pub mod kdf {
    //! KDF seam — HKDF-SHA-256 over the full handshake transcript.
    //!
    //! The versioned suite enum exists so a future KDF row
    //! (docs/adr/0018-cryptographic-agility.md) can be negotiated rather
    //! than forked. The transcript binding is what makes downgrades fail:
    //! flipping any version or suite byte in the offer changes the derived
    //! keys (docs/cryptography/protocol-versioning.md §4.2).
    //!
    //! Status: IMPLEMENTED (unaudited) — [`crate::kdf_hkdf::KdfHkdfSha256`] fills
    //! the seam via the maintained `hkdf` crate.

    /// Candidate suite identifier: HKDF-SHA-256 (v1 KDF).
    pub const KDF_HKDF_SHA256: u16 = 0x0201;

    /// Versioned KDF suites. One v1 entry; successors append registry rows.
    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum KdfSuite {
        /// HKDF-SHA-256, used with SHA-256 transcript hashes.
        HkdfSha256,
    }

    impl KdfSuite {
        /// Candidate suite identifier for negotiation
        /// (docs/adr/0018-cryptographic-agility.md registry row).
        pub fn suite_id(&self) -> u16 {
            match self {
                KdfSuite::HkdfSha256 => KDF_HKDF_SHA256,
            }
        }

        /// Stable human-readable name for logs and banners (never a wire form).
        pub fn name(&self) -> &'static str {
            match self {
                KdfSuite::HkdfSha256 => "HKDF-SHA-256",
            }
        }
    }

    /// Failures a KDF implementation reports.
    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum KdfError {
        /// A zero-length output was requested; keys must be non-empty.
        EmptyOutputRequested,
        /// The requested output exceeds the construction's expand limit
        /// (255 x HashLen for HKDF, RFC 5869 §2.3). Refusing beats silently
        /// truncating key material.
        OutputTooLong,
    }

    impl std::fmt::Display for KdfError {
        fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            match self {
                KdfError::EmptyOutputRequested => write!(f, "zero-length KDF output requested"),
                KdfError::OutputTooLong => {
                    write!(f, "KDF output length exceeds the expand limit")
                }
            }
        }
    }

    impl std::error::Error for KdfError {}

    /// Seam trait for KDF suites.
    ///
    /// M3 implements this for HKDF-SHA-256: `ikm` is the concatenated input
    /// secrets, `salt` and `info` carry the transcript binding strings. The
    /// exact `info` string format is an M3 design item requiring review
    /// (docs/cryptography/hybrid-key-exchange.md §7).
    pub trait Kdf {
        /// Candidate suite identifier this implementation realizes.
        const SUITE_ID: u16;

        /// Derives `output_len` key bytes. Callers must request non-empty
        /// output; a `Result` return keeps misuse explicit.
        fn derive(
            ikm: &[u8],
            salt: &[u8],
            info: &[u8],
            output_len: usize,
        ) -> Result<Vec<u8>, KdfError>;
    }
}

// KEM seam for per-hop circuit key establishment.
//
// PROPOSED — the hybrid X25519 + ML-KEM-768 handshake lands in M3
// (Phases 8–11, docs/ROADMAP.md) using maintained, audited crates. Per
// SPEC-CANON.md §5 and ADR-0011/ADR-0012, hop keys are established once
// per circuit at setup (not per packet — Sphinx's per-packet DH trick is
// economically incompatible with KEMs); the data plane then uses symmetric
// onion layers only.
pub mod kem {
    //! KEM seam — hybrid X25519 + ML-KEM-768 per hop, at circuit setup only.
    //!
    //! v1 selection (SPEC-CANON.md §5): hybrid X25519 + ML-KEM-768, combined
    //! via HKDF-SHA-256 over the full handshake transcript
    //! (docs/cryptography/hybrid-key-exchange.md).
    //!
    //! Published parameter sizes (FIPS 203 parameter set, as recorded in
    //! docs/cryptography/ml-kem.md):
    //!
    //! * ML-KEM-768 encapsulation key (public key): **1,184 bytes**
    //! * ML-KEM-768 decapsulation key (secret key): **2,400 bytes**
    //! * ML-KEM-768 ciphertext: **1,088 bytes**
    //! * ML-KEM-768 shared secret: **32 bytes**
    //! * X25519 public key: 32 bytes; X25519 shared secret: 32 bytes (RFC 7748)
    //!
    //! These sizes are the published FIPS 203 constants, not candidates; the
    //! *composition* of the hybrid message (X25519 ephemeral public key
    //! followed by the ML-KEM ciphertext — candidate) and its framing
    //! (docs/clients/client-protocol.md §4.2) are candidate until the
    //! interoperability freeze. ML-KEM material is kilobyte-scale and moves
    //! at setup only, never per packet (docs/routing/packet-format.md §4.4).
    //!
    //! Status: IMPLEMENTED (unaudited) — ML-KEM-768 lives in
    //! [`crate::mlkem`] and the transcript-bound hybrid construction in
    //! [`crate::hybrid`]; the one-shot trait below remains as a compatibility
    //! seam (v1 uses the hybrid module).

    /// Candidate suite identifier: hybrid X25519 + ML-KEM-768 (v1 KEM).
    pub const KEM_X25519_PLUS_ML_KEM_768: u16 = 0x0301;

    /// ML-KEM-768 encapsulation key size — 1,184 bytes (FIPS 203 published).
    pub const ML_KEM_768_ENCAPSULATION_KEY_BYTES: usize = 1184;
    /// ML-KEM-768 decapsulation key size — 2,400 bytes (FIPS 203 published).
    pub const ML_KEM_768_DECAPSULATION_KEY_BYTES: usize = 2400;
    /// ML-KEM-768 ciphertext size — 1,088 bytes (FIPS 203 published).
    pub const ML_KEM_768_CIPHERTEXT_BYTES: usize = 1088;
    /// ML-KEM-768 shared secret size — 32 bytes (FIPS 203 published).
    pub const ML_KEM_768_SHARED_SECRET_BYTES: usize = 32;
    /// X25519 public key size — 32 bytes (RFC 7748).
    pub const X25519_PUBLIC_KEY_BYTES: usize = 32;
    /// X25519 shared secret size — 32 bytes (RFC 7748).
    pub const X25519_SHARED_SECRET_BYTES: usize = 32;
    /// Candidate hybrid composite ciphertext: X25519 ephemeral public key
    /// (32) + ML-KEM-768 ciphertext (1,088) = 1,120 bytes. The exact
    /// composition order is frozen with the M3 handshake framing.
    pub const HYBRID_CIPHERTEXT_BYTES: usize =
        X25519_PUBLIC_KEY_BYTES + ML_KEM_768_CIPHERTEXT_BYTES;

    /// Versioned KEM suites. One v1 entry; successors append registry rows.
    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum KemSuite {
        /// Hybrid X25519 + ML-KEM-768 — the only v1 suite. Clients configured
        /// to require post-quantum suites silently refuse classical-only
        /// fallbacks (SPEC-CANON.md §5 downgrade policy).
        X25519PlusMlKem768,
    }

    impl KemSuite {
        /// Candidate suite identifier for negotiation
        /// (docs/adr/0018-cryptographic-agility.md registry row).
        pub fn suite_id(&self) -> u16 {
            match self {
                KemSuite::X25519PlusMlKem768 => KEM_X25519_PLUS_ML_KEM_768,
            }
        }

        /// Stable human-readable name for logs and banners (never a wire form).
        pub fn name(&self) -> &'static str {
            match self {
                KemSuite::X25519PlusMlKem768 => "X25519+ML-KEM-768",
            }
        }
    }

    /// The encapsulation output: shared secret plus the ciphertext that
    /// carries it to the recipient.
    #[derive(Debug, Clone, PartialEq, Eq)]
    pub struct KemEncapsulation {
        /// The hybrid shared secret (both components contribute; the
        /// combiner is HKDF-SHA-256 over the transcript — M3 review item).
        pub shared_secret: Vec<u8>,
        /// The composite ciphertext (candidate: X25519 ephemeral key +
        /// ML-KEM ciphertext, [`HYBRID_CIPHERTEXT_BYTES`] long).
        pub ciphertext: Vec<u8>,
    }

    /// Failures a KEM implementation reports.
    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum KemError {
        /// The peer public key has the wrong length for the suite.
        InvalidKeyLength,
        /// The ciphertext has the wrong length for the suite.
        InvalidCiphertextLength,
        /// The decapsulation rejected its input (must be indistinguishable
        /// from a shared-secret mismatch — never leak which check failed).
        DecapsulationFailed,
    }

    impl std::fmt::Display for KemError {
        fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            match self {
                KemError::InvalidKeyLength => write!(f, "invalid KEM public key length"),
                KemError::InvalidCiphertextLength => write!(f, "invalid KEM ciphertext length"),
                KemError::DecapsulationFailed => write!(f, "KEM decapsulation failed"),
            }
        }
    }

    impl std::error::Error for KemError {}

    /// Seam trait for KEM suites.
    ///
    /// M3 implements this for the hybrid X25519 + ML-KEM-768 construction
    /// built on maintained, audited crates. `encapsulate` runs on the client
    /// against the node's directory-published KEM key; `decapsulate` runs on
    /// the node with its decapsulation key from `keys_dir`.
    pub trait Kem {
        /// Candidate suite identifier this implementation realizes.
        const SUITE_ID: u16;

        /// Encapsulates to `recipient_public_key`, yielding the shared
        /// secret and the composite ciphertext.
        fn encapsulate(recipient_public_key: &[u8]) -> Result<KemEncapsulation, KemError>;

        /// Recovers the shared secret from `ciphertext` using the node's
        /// `secret_key`.
        fn decapsulate(secret_key: &[u8], ciphertext: &[u8]) -> Result<Vec<u8>, KemError>;
    }
}

// Signature seam for node identity and control-plane authentication.
//
// PROPOSED — the ML-DSA-65 integration lands in M3 from a maintained,
// audited crate. ML-DSA-65 (FIPS 204) is the v1 identity algorithm for the
// whole VPN control plane (SPEC-CANON.md §5; distinct from Quill, which
// covers on-chain smart-account authorization). SLH-DSA (FIPS 205) may
// later anchor long-lived keys where hash-based defense-in-depth is
// justified — it gets its own registry row when that proposal is accepted.
pub mod sig {
    //! Signature seam — ML-DSA-65 node identity everywhere in the control
    //! plane.
    //!
    //! Published parameter sizes (FIPS 204 parameter set, as recorded in
    //! docs/cryptography/ml-dsa.md):
    //!
    //! * ML-DSA-65 verification key (public key): **1,952 bytes**
    //! * ML-DSA-65 signing key (secret key): **4,032 bytes**
    //! * ML-DSA-65 signature: **3,309 bytes**
    //!
    //! FIPS 204 context strings domain-separate signature purposes
    //! (docs/cryptography/authentication.md): the M3 integration must pin
    //! explicit, distinct context strings per surface (directory
    //! announcements, handshake acks, error envelopes) — never a shared
    //! default context.
    //!
    //! Status: IMPLEMENTED (unaudited) — [`crate::mldsa`] fills the seam via
    //! the maintained `ml-dsa` crate (FIPS 204); the handshake keeps the
    //! closure injection point so tests can stand in for a signing key.

    /// Candidate suite identifier: ML-DSA-65 (v1 identity signature).
    pub const SIG_ML_DSA_65: u16 = 0x0401;

    /// ML-DSA-65 verification key size — 1,952 bytes (FIPS 204 published).
    pub const ML_DSA_65_PUBLIC_KEY_BYTES: usize = 1952;
    /// ML-DSA-65 signing key size — 4,032 bytes (FIPS 204 published).
    pub const ML_DSA_65_SECRET_KEY_BYTES: usize = 4032;
    /// ML-DSA-65 signature size — 3,309 bytes (FIPS 204 published).
    pub const ML_DSA_65_SIGNATURE_BYTES: usize = 3309;

    /// Versioned signature suites. One v1 entry; successors append registry
    /// rows.
    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum SigSuite {
        /// ML-DSA-65 node identity (FIPS 204).
        MlDsa65,
    }

    impl SigSuite {
        /// Candidate suite identifier for negotiation
        /// (docs/adr/0018-cryptographic-agility.md registry row).
        pub fn suite_id(&self) -> u16 {
            match self {
                SigSuite::MlDsa65 => SIG_ML_DSA_65,
            }
        }

        /// Stable human-readable name for logs and banners (never a wire form).
        pub fn name(&self) -> &'static str {
            match self {
                SigSuite::MlDsa65 => "ML-DSA-65",
            }
        }
    }

    /// FIPS 204 context string for handshake setup acknowledgments — the
    /// first surface pinned per ADR-0018 (distinct, non-empty context per
    /// surface; docs/cryptography/authentication.md §4.1,
    /// docs/cryptography/ml-dsa.md §4.1). Other surfaces add their own
    /// constants as they are implemented; never share a context string.
    pub const SIG_CONTEXT_SETUP_ACK: &[u8] = b"starsvpn/identity/setup-ack";

    /// Failures a signature implementation reports. Verification failures
    /// surface as `SIGNATURE_INVALID` (candidate code 1017,
    /// docs/api/errors.md §4.2).
    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum SigError {
        /// The key has the wrong length for the suite.
        InvalidKeyLength,
        /// The signature has the wrong length for the suite.
        InvalidSignatureLength,
        /// The FIPS 204 context string is empty or longer than 255 bytes
        /// (enforced by the wrapper: FIPS 204 itself permits any context,
        /// but StarsVPN pins distinct, non-empty per-surface strings).
        InvalidContextLength,
        /// The signature did not verify for this key/message/context.
        VerificationFailed,
    }

    impl std::fmt::Display for SigError {
        fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            match self {
                SigError::InvalidKeyLength => write!(f, "invalid signature key length"),
                SigError::InvalidSignatureLength => write!(f, "invalid signature length"),
                SigError::InvalidContextLength => write!(f, "invalid signature context length"),
                SigError::VerificationFailed => write!(f, "signature verification failed"),
            }
        }
    }

    impl std::error::Error for SigError {}

    /// Seam trait for signature suites.
    ///
    /// [`crate::mldsa`] implements this for ML-DSA-65: `context` is the
    /// FIPS 204 context string for the calling surface (pinned per surface,
    /// see module docs). `sign` takes an RNG so implementations can enforce
    /// hedged (randomized) signing; production passes the OS entropy source,
    /// tests a deterministic generator.
    pub trait SignatureScheme {
        /// Candidate suite identifier this implementation realizes.
        const SUITE_ID: u16;

        /// Signs `message` under `secret_key` and `context`, drawing
        /// randomness for hedged (randomized) signatures from `rng`.
        fn sign(
            secret_key: &[u8],
            context: &[u8],
            message: &[u8],
            rng: &mut dyn rand_core::CryptoRng,
        ) -> Result<Vec<u8>, SigError>;

        /// Verifies `signature` over `message` under `public_key` and
        /// `context`. Callers fail closed on `Err`.
        fn verify(
            public_key: &[u8],
            context: &[u8],
            message: &[u8],
            signature: &[u8],
        ) -> Result<(), SigError>;
    }
}
