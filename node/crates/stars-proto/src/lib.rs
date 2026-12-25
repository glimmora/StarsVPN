//! stars-proto — versioned control-plane message types and negotiation.
//!
//! **Status: PROPOSED (skeleton)** — per SPEC-CANON.md §0. This crate types
//! the control-plane messages of the shared client protocol
//! (docs/clients/client-protocol.md §4.3: `CLIENT_HELLO`, `NODE_HELLO`,
//! `HEARTBEAT`, `REKEY_SYNC`, `TEARDOWN`, `ERROR`) and the shared
//! error-code registry (docs/api/errors.md §4.2), plus the fail-closed
//! version/suite negotiation semantics of
//! docs/cryptography/protocol-versioning.md §4.3.
//!
//! Naming map (skeleton type → client-protocol message):
//! [`Hello`] ↔ `CLIENT_HELLO`, [`HelloAck`] ↔ `NODE_HELLO`,
//! [`Heartbeat`] ↔ `HEARTBEAT`, [`Teardown`] ↔ `TEARDOWN`.
//!
//! What is deliberately NOT here (M3 work, honest seams):
//! * the wire envelope `[type:1][version:1][length:2]` and chunking
//!   (docs/clients/client-protocol.md §4.2) — the envelope encoding
//!   (JSON vs compact binary) is an open wire-format decision recorded in
//!   docs/api/errors.md §7;
//! * the full `CLIENT_HELLO` field set (suite lists per context, ephemeral
//!   X25519 keys, ML-KEM-768 encapsulations, session authorization binding
//!   of quote hash + escrow id) — the M3 handshake implementation extends
//!   these types; the skeleton carries the negotiation-relevant core;
//! * `REKEY_SYNC` (rekey derives from the handshake chain in v1,
//!   docs/architecture/data-plane.md §4.3);
//! * ML-DSA-65 signatures over handshake transcripts
//!   (docs/architecture/control-plane.md §4.3) — the signature seam is
//!   `stars_crypto::sig`.
//!
//! Error codes here follow docs/api/errors.md §4.2 (1000–1999,
//! client protocol / control plane). The registry is frozen: the decimal
//! codes of docs/api/errors.md §4.2 are the single numeric source, and the
//! hex-style `0x0NNN` candidate codes are retired.

// The derive macros come from the dedicated serde_derive crate (see
// Cargo.toml); the Deserialize/Deserializer *traits* come from serde. The
// two imports share visible names across different namespaces (macro vs
// type), which is the standard split-crate setup.
use serde::Deserializer;
use serde_derive::{Deserialize, Serialize};

// M3 wire modules (implemented, unaudited): the canonical binary control-plane
// envelope and the per-hop handshake messages. Kept as separate files so the
// exact transcript bytes live next to their codec. `rekey` is the byte-exact
// codec for the REKEY_SYNC epoch-confirmation body (envelope type 5).
pub mod envelope;
pub mod hop_setup;
pub mod rekey;

/// v1 control-plane (handshake) protocol version. Distinct in meaning from
/// `stars_wire::PROTOCOL_VERSION` (the data-plane packet version), per the
/// two version carriers of docs/cryptography/protocol-versioning.md §4.1.
/// Both are 1 in v1; mixed versions across hops of one circuit are
/// forbidden (same document §4.3).
pub const PROTOCOL_VERSION: u8 = 1;

/// Maximum number of KEM payloads accepted in one [`CircuitSetupRequest`]
/// at decode. Candidate bound (default circuits are 3-hop, 2-hop permitted
/// by policy — SPEC-CANON.md §6; headroom up to 8 is a candidate allowance
/// for multi-KEM setups, to be tightened with the M3 handshake). Requests
/// with more entries are rejected at decode, fail closed.
pub const MAX_KEM_PAYLOADS: usize = 8;

/// The shared error-code vocabulary of the 1000–1999 client-protocol /
/// control-plane range (docs/api/errors.md §4.2).
///
/// Status: PROPOSED — names and numbers are candidate (docs/api/errors.md
/// §4.2) but stability rules apply once frozen: numbers are never reused,
/// names are never renamed (§4.4 of that document). No code in this skeleton
/// is emitted on any wire; the enum exists so negotiation and teardown logic
/// share one typed vocabulary. Unknown codes from future peers must be
/// passed through unchanged (§4.1) — see [`Error::from_code`], which returns
/// `None` for unknown values so callers keep the raw code.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Error {
    /// 1001 — peer protocol version unknown; fail closed.
    HandshakeVersionUnsupported,
    /// 1002 — suite identifier unknown, or no mutually supported suite
    /// (empty negotiation intersection).
    SuiteUnsupported,
    /// 1003 — peer offered only below-floor suites; PQ-required clients
    /// refuse silently (SPEC-CANON.md §5 downgrade policy).
    PolicyFloorRefused,
    /// 1004 — manifest/config/release artifact version unknown.
    ArtifactVersionUnsupported,
    /// 1005 — transcript-bound downgrade attempt (incl. mixed hop versions).
    DowngradeRefused,
    /// 1010 — replay-window, nonce, batch, or session-id replay.
    ReplayDetected,
    /// 1011 — no advertised headroom at the selected node; reselect.
    CapacityExceeded,
    /// 1012 — registry eligibility failed (stake/registry suspension).
    ProviderSuspended,
    /// 1013 — role stake floor not met.
    StakeFloorUnsatisfied,
    /// 1014 — quote TTL elapsed; recompute from current registry state.
    QuoteExpired,
    /// 1015 — directory snapshot beyond the staleness bound.
    SnapshotStale,
    /// 1016 — snapshot hash does not match the on-chain registry anchor.
    AnchorMismatch,
    /// 1017 — signature verification failed (any surface).
    SignatureInvalid,
    /// 1018 — unknown circuit nonce (no session for it).
    SessionNotFound,
    /// 1019 — claim or budget exceeds the session escrow cap.
    EscrowInsufficient,
    /// 1020 — message failed to parse (malformed body or field encoding).
    MessageMalformed,
    /// 1021 — envelope framing or chunking violation.
    FramingError,
    /// 1022 — selected node unreachable at the transport level.
    NodeUnreachable,
    /// 1023 — circuit setup exceeded its deadline.
    CircuitSetupTimeout,
    /// 1024 — node refused the circuit setup.
    CircuitSetupRefused,
    /// 1025 — AEAD authentication failed on a protected record.
    AeadAuthFailed,
    /// 1026 — rekey handshake failed.
    RekeyFailed,
    /// 1027 — heartbeats missed beyond the timeout window.
    HeartbeatTimeout,
    /// 1028 — circuit lifetime elapsed; teardown and rebuild.
    CircuitExpired,
    /// 1029 — node not eligible for selection (registry/policy).
    NodeNotEligible,
    /// 1030 — session authorization rejected (quote-hash + escrow-id
    /// binding mismatch).
    SessionAuthRejected,
    /// 1031 — escrow id unknown to the node.
    EscrowIdUnknown,
    /// 1032 — session escrow budget exhausted mid-session.
    EscrowExhausted,
    /// 1033 — on-chain escrow lock operation failed.
    EscrowLockFailed,
    /// 1034 — quote does not match the transcript-bound quote hash.
    QuoteMismatch,
    /// 1035 — settlement voucher rejected as invalid.
    VoucherInvalid,
}

impl Error {
    /// The candidate numeric code from docs/api/errors.md §4.2.
    pub fn code(&self) -> u16 {
        match self {
            Error::HandshakeVersionUnsupported => 1001,
            Error::SuiteUnsupported => 1002,
            Error::PolicyFloorRefused => 1003,
            Error::ArtifactVersionUnsupported => 1004,
            Error::DowngradeRefused => 1005,
            Error::ReplayDetected => 1010,
            Error::CapacityExceeded => 1011,
            Error::ProviderSuspended => 1012,
            Error::StakeFloorUnsatisfied => 1013,
            Error::QuoteExpired => 1014,
            Error::SnapshotStale => 1015,
            Error::AnchorMismatch => 1016,
            Error::SignatureInvalid => 1017,
            Error::SessionNotFound => 1018,
            Error::EscrowInsufficient => 1019,
            Error::MessageMalformed => 1020,
            Error::FramingError => 1021,
            Error::NodeUnreachable => 1022,
            Error::CircuitSetupTimeout => 1023,
            Error::CircuitSetupRefused => 1024,
            Error::AeadAuthFailed => 1025,
            Error::RekeyFailed => 1026,
            Error::HeartbeatTimeout => 1027,
            Error::CircuitExpired => 1028,
            Error::NodeNotEligible => 1029,
            Error::SessionAuthRejected => 1030,
            Error::EscrowIdUnknown => 1031,
            Error::EscrowExhausted => 1032,
            Error::EscrowLockFailed => 1033,
            Error::QuoteMismatch => 1034,
            Error::VoucherInvalid => 1035,
        }
    }

    /// The stable registry name (the parseable key, docs/api/errors.md §4.1).
    pub fn name(&self) -> &'static str {
        match self {
            Error::HandshakeVersionUnsupported => "HANDSHAKE_VERSION_UNSUPPORTED",
            Error::SuiteUnsupported => "SUITE_UNSUPPORTED",
            Error::PolicyFloorRefused => "POLICY_FLOOR_REFUSED",
            Error::ArtifactVersionUnsupported => "ARTIFACT_VERSION_UNSUPPORTED",
            Error::DowngradeRefused => "DOWNGRADE_REFUSED",
            Error::ReplayDetected => "REPLAY_DETECTED",
            Error::CapacityExceeded => "CAPACITY_EXCEEDED",
            Error::ProviderSuspended => "PROVIDER_SUSPENDED",
            Error::StakeFloorUnsatisfied => "STAKE_FLOOR_UNSATISFIED",
            Error::QuoteExpired => "QUOTE_EXPIRED",
            Error::SnapshotStale => "SNAPSHOT_STALE",
            Error::AnchorMismatch => "ANCHOR_MISMATCH",
            Error::SignatureInvalid => "SIGNATURE_INVALID",
            Error::SessionNotFound => "SESSION_NOT_FOUND",
            Error::EscrowInsufficient => "ESCROW_INSUFFICIENT",
            Error::MessageMalformed => "MESSAGE_MALFORMED",
            Error::FramingError => "FRAMING_ERROR",
            Error::NodeUnreachable => "NODE_UNREACHABLE",
            Error::CircuitSetupTimeout => "CIRCUIT_SETUP_TIMEOUT",
            Error::CircuitSetupRefused => "CIRCUIT_SETUP_REFUSED",
            Error::AeadAuthFailed => "AEAD_AUTH_FAILED",
            Error::RekeyFailed => "REKEY_FAILED",
            Error::HeartbeatTimeout => "HEARTBEAT_TIMEOUT",
            Error::CircuitExpired => "CIRCUIT_EXPIRED",
            Error::NodeNotEligible => "NODE_NOT_ELIGIBLE",
            Error::SessionAuthRejected => "SESSION_AUTH_REJECTED",
            Error::EscrowIdUnknown => "ESCROW_ID_UNKNOWN",
            Error::EscrowExhausted => "ESCROW_EXHAUSTED",
            Error::EscrowLockFailed => "ESCROW_LOCK_FAILED",
            Error::QuoteMismatch => "QUOTE_MISMATCH",
            Error::VoucherInvalid => "VOUCHER_INVALID",
        }
    }

    /// Maps a wire code back to the vocabulary. Unknown codes return `None`
    /// and callers pass the raw code through unchanged
    /// (docs/api/errors.md §4.1).
    pub fn from_code(code: u16) -> Option<Error> {
        match code {
            1001 => Some(Error::HandshakeVersionUnsupported),
            1002 => Some(Error::SuiteUnsupported),
            1003 => Some(Error::PolicyFloorRefused),
            1004 => Some(Error::ArtifactVersionUnsupported),
            1005 => Some(Error::DowngradeRefused),
            1010 => Some(Error::ReplayDetected),
            1011 => Some(Error::CapacityExceeded),
            1012 => Some(Error::ProviderSuspended),
            1013 => Some(Error::StakeFloorUnsatisfied),
            1014 => Some(Error::QuoteExpired),
            1015 => Some(Error::SnapshotStale),
            1016 => Some(Error::AnchorMismatch),
            1017 => Some(Error::SignatureInvalid),
            1018 => Some(Error::SessionNotFound),
            1019 => Some(Error::EscrowInsufficient),
            1020 => Some(Error::MessageMalformed),
            1021 => Some(Error::FramingError),
            1022 => Some(Error::NodeUnreachable),
            1023 => Some(Error::CircuitSetupTimeout),
            1024 => Some(Error::CircuitSetupRefused),
            1025 => Some(Error::AeadAuthFailed),
            1026 => Some(Error::RekeyFailed),
            1027 => Some(Error::HeartbeatTimeout),
            1028 => Some(Error::CircuitExpired),
            1029 => Some(Error::NodeNotEligible),
            1030 => Some(Error::SessionAuthRejected),
            1031 => Some(Error::EscrowIdUnknown),
            1032 => Some(Error::EscrowExhausted),
            1033 => Some(Error::EscrowLockFailed),
            1034 => Some(Error::QuoteMismatch),
            1035 => Some(Error::VoucherInvalid),
            _ => None,
        }
    }
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{} (code {})", self.name(), self.code())
    }
}

impl std::error::Error for Error {}

/// Client opening message of the versioned handshake (skeleton form of
/// `CLIENT_HELLO`, docs/clients/client-protocol.md §4.3).
///
/// The skeleton carries the negotiation-relevant core: the offered protocol
/// version, the primary offered suite identifier, and the 256-bit client
/// nonce (never zero; this skeleton never fabricates nonce values — real
/// entropy comes with the M3 runtime). The full `CLIENT_HELLO` field set
/// (suite lists per context, ephemeral X25519 public key, ML-KEM-768
/// encapsulation, circuit nonce, hop role/index, and the session
/// authorization binding of quote hash + escrow id) extends this type in
/// M3; everything is transcript-bound so stripping a component fails the
/// handshake rather than degrading it
/// (docs/cryptography/hybrid-key-exchange.md §4.2).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Hello {
    /// Offered control-plane protocol version (see [`PROTOCOL_VERSION`]).
    pub protocol_version: u8,
    /// Primary offered suite identifier (candidate value from the agility
    /// registry, e.g. `stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768`).
    /// Suite-list negotiation across contexts operates on full lists in
    /// [`negotiate_suite`]; this field carries the client's primary choice.
    pub suite_id: u16,
    /// 256-bit client nonce, bound into the handshake transcript.
    pub nonce: [u8; 32],
}

/// Node reply selecting the negotiated suite (skeleton form of
/// `NODE_HELLO`, docs/clients/client-protocol.md §4.3).
///
/// In the full design the node signs the transcript so far with its
/// ML-DSA-65 identity key and confirms capacity/eligibility
/// (docs/architecture/control-plane.md §4.3); signatures are an M3 addition
/// (`stars_crypto::sig` seam), as are the node's ephemeral X25519 share and
/// rekey binding.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HelloAck {
    /// Suite the node selected from the client's offer (must be present in
    /// the offer; enforced by M3 handshake state machine).
    pub selected_suite_id: u16,
    /// 256-bit node nonce, bound into the handshake transcript.
    pub nonce: [u8; 32],
}

/// Circuit-setup request carrying the per-hop hybrid-KEM payloads
/// (skeleton form of the per-hop `CLIENT_HELLO` relay, established hop by
/// hop per docs/architecture/control-plane.md §4.3).
///
/// `kem_payloads` is bounded at decode: requests with more than
/// [`MAX_KEM_PAYLOADS`] entries are rejected, fail closed. Each entry is a
/// hybrid composite ciphertext in the M3 design (candidate composition:
/// X25519 ephemeral public key + ML-KEM-768 ciphertext, 1,120 bytes —
/// `stars_crypto::kem::HYBRID_CIPHERTEXT_BYTES`); setup messages are
/// kilobyte-scale and ride the chunked setup framing, never the data plane
/// (docs/routing/packet-format.md §4.4).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CircuitSetupRequest {
    /// Relay-local circuit handle (candidate width, matches the packet
    /// header field of `stars-wire`).
    pub circuit_id: u32,
    /// Number of hops the client is establishing: default 3, 2 permitted
    /// by policy (SPEC-CANON.md §6). Semantic checks (hop/payload
    /// consistency, authorization binding) land with the M3 handshake.
    pub hop_count: u8,
    /// Per-hop hybrid-KEM payloads; bounded at decode (≤
    /// [`MAX_KEM_PAYLOADS`]).
    #[serde(deserialize_with = "deserialize_bounded_kem_payloads")]
    pub kem_payloads: Vec<Vec<u8>>,
}

/// Bidirectional liveness message (skeleton form of `HEARTBEAT`,
/// docs/clients/client-protocol.md §4.6).
///
/// The counter is AEAD-protected in the real protocol; a single candidate
/// cadence serves liveness detection, NAT maintenance, and idle upkeep.
/// Missed heartbeats beyond the timeout window trigger teardown and
/// rebuild under the kill switch. Cadence and timeout constants are M3
/// benchmark items — no number is claimed now.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Heartbeat {
    /// The circuit this heartbeat belongs to.
    pub circuit_id: u32,
    /// Monotonic heartbeat counter (strictly increasing per direction).
    pub seq: u64,
}

/// Circuit teardown (skeleton form of `TEARDOWN`,
/// docs/clients/client-protocol.md §4.7).
///
/// Teardown erases per-hop keys and emits signed receipts exactly once
/// (docs/architecture/data-plane.md §4.1 — key erasure and receipt flow are
/// M3 work). `reason_code` carries a candidate numeric code from the shared
/// registry (docs/api/errors.md §4.2); client-state codes never appear on
/// the wire.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Teardown {
    /// The circuit being torn down.
    pub circuit_id: u32,
    /// Candidate registry reason code (e.g. 1010 `REPLAY_DETECTED`,
    /// see [`Error::code`]).
    pub reason_code: u16,
}

/// Whether `count` KEM payloads is within the decode bound.
///
/// Public so the M3 framing and tests share the exact rule.
pub fn kem_payload_count_within_bound(count: usize) -> bool {
    count <= MAX_KEM_PAYLOADS
}

/// Serde hook enforcing the [`MAX_KEM_PAYLOADS`] bound at decode time:
/// an oversized `kem_payloads` list fails deserialization itself, not a
/// later validation step (fail closed at the parse boundary).
fn deserialize_bounded_kem_payloads<'de, D>(deserializer: D) -> Result<Vec<Vec<u8>>, D::Error>
where
    D: Deserializer<'de>,
{
    let payloads: Vec<Vec<u8>> = serde::Deserialize::deserialize(deserializer)?;
    if !kem_payload_count_within_bound(payloads.len()) {
        return Err(<D::Error as serde::de::Error>::custom(format!(
            "kem_payloads has {} entries; the v1 maximum is {MAX_KEM_PAYLOADS}",
            payloads.len(),
        )));
    }
    Ok(payloads)
}

/// Suite negotiation: the highest suite identifier present in BOTH lists
/// wins (docs/cryptography/protocol-versioning.md §4.3: highest mutually
/// supported, unknown fails closed).
///
/// An empty intersection — including an empty offer or support list —
/// fails with [`Error::SuiteUnsupported`] (1002 `SUITE_UNSUPPORTED` per the
/// shared registry, docs/api/errors.md §4.2; the client-protocol contract
/// maps "no mutual suite" to the same code, docs/clients/client-protocol.md
/// §4.7). Finer error mapping (below-floor offers → `POLICY_FLOOR_REFUSED`
/// 1003 for the policy engine of docs/cryptography/cryptographic-agility.md
/// §4.2) remains future work; the selected value, not merely the offer, is
/// transcript-bound in the M3 handshake so the choice cannot be tampered.
///
/// Suite identifiers are opaque here; the candidate registry values live in
/// `stars_crypto` (e.g. `KEM_X25519_PLUS_ML_KEM_768`).
pub fn negotiate_suite(offered: &[u16], supported: &[u16]) -> Result<u16, Error> {
    offered
        .iter()
        .copied()
        .filter(|suite| supported.contains(suite))
        .max()
        .ok_or(Error::SuiteUnsupported)
}

/// Protocol-version negotiation with the same fail-closed semantics as
/// [`negotiate_suite`]: highest mutually supported version wins, unknown
/// versions fail closed, never guess
/// (docs/routing/packet-format.md §4.5).
pub fn negotiate_version(offered: &[u8], supported: &[u8]) -> Result<u8, Error> {
    offered
        .iter()
        .copied()
        .filter(|version| supported.contains(version))
        .max()
        .ok_or(Error::HandshakeVersionUnsupported)
}

#[cfg(test)]
mod tests {
    use super::{Error, Hello, HelloAck, MAX_KEM_PAYLOADS, PROTOCOL_VERSION};

    #[test]
    fn negotiates_highest_mutually_supported_suite() {
        assert_eq!(super::negotiate_suite(&[3, 1, 2], &[2, 4]), Ok(2));
        assert_eq!(super::negotiate_suite(&[5, 7], &[7, 9]), Ok(7));
        assert_eq!(super::negotiate_suite(&[9, 1], &[9]), Ok(9));
        // Duplicates in the offer are harmless.
        assert_eq!(super::negotiate_suite(&[2, 2, 1], &[2]), Ok(2));
    }

    #[test]
    fn suite_negotiation_fails_closed_on_empty_intersection() {
        assert_eq!(
            super::negotiate_suite(&[5], &[6]),
            Err(Error::SuiteUnsupported)
        );
        assert_eq!(
            super::negotiate_suite(&[], &[1]),
            Err(Error::SuiteUnsupported)
        );
        assert_eq!(
            super::negotiate_suite(&[1], &[]),
            Err(Error::SuiteUnsupported)
        );
    }

    #[test]
    fn negotiates_highest_mutually_supported_version() {
        assert_eq!(super::negotiate_version(&[1], &[1]), Ok(1));
        assert_eq!(super::negotiate_version(&[2, 1], &[3, 2]), Ok(2));
        assert_eq!(
            super::negotiate_version(&[7], &[1]),
            Err(Error::HandshakeVersionUnsupported)
        );
    }

    #[test]
    fn registry_codes_match_errors_md() {
        // Candidate numbers from docs/api/errors.md §4.2 (1000–1999 range).
        let expected: [(Error, u16, &str); 31] = [
            (
                Error::HandshakeVersionUnsupported,
                1001,
                "HANDSHAKE_VERSION_UNSUPPORTED",
            ),
            (Error::SuiteUnsupported, 1002, "SUITE_UNSUPPORTED"),
            (Error::PolicyFloorRefused, 1003, "POLICY_FLOOR_REFUSED"),
            (
                Error::ArtifactVersionUnsupported,
                1004,
                "ARTIFACT_VERSION_UNSUPPORTED",
            ),
            (Error::DowngradeRefused, 1005, "DOWNGRADE_REFUSED"),
            (Error::ReplayDetected, 1010, "REPLAY_DETECTED"),
            (Error::CapacityExceeded, 1011, "CAPACITY_EXCEEDED"),
            (Error::ProviderSuspended, 1012, "PROVIDER_SUSPENDED"),
            (
                Error::StakeFloorUnsatisfied,
                1013,
                "STAKE_FLOOR_UNSATISFIED",
            ),
            (Error::QuoteExpired, 1014, "QUOTE_EXPIRED"),
            (Error::SnapshotStale, 1015, "SNAPSHOT_STALE"),
            (Error::AnchorMismatch, 1016, "ANCHOR_MISMATCH"),
            (Error::SignatureInvalid, 1017, "SIGNATURE_INVALID"),
            (Error::SessionNotFound, 1018, "SESSION_NOT_FOUND"),
            (Error::EscrowInsufficient, 1019, "ESCROW_INSUFFICIENT"),
            (Error::MessageMalformed, 1020, "MESSAGE_MALFORMED"),
            (Error::FramingError, 1021, "FRAMING_ERROR"),
            (Error::NodeUnreachable, 1022, "NODE_UNREACHABLE"),
            (Error::CircuitSetupTimeout, 1023, "CIRCUIT_SETUP_TIMEOUT"),
            (Error::CircuitSetupRefused, 1024, "CIRCUIT_SETUP_REFUSED"),
            (Error::AeadAuthFailed, 1025, "AEAD_AUTH_FAILED"),
            (Error::RekeyFailed, 1026, "REKEY_FAILED"),
            (Error::HeartbeatTimeout, 1027, "HEARTBEAT_TIMEOUT"),
            (Error::CircuitExpired, 1028, "CIRCUIT_EXPIRED"),
            (Error::NodeNotEligible, 1029, "NODE_NOT_ELIGIBLE"),
            (Error::SessionAuthRejected, 1030, "SESSION_AUTH_REJECTED"),
            (Error::EscrowIdUnknown, 1031, "ESCROW_ID_UNKNOWN"),
            (Error::EscrowExhausted, 1032, "ESCROW_EXHAUSTED"),
            (Error::EscrowLockFailed, 1033, "ESCROW_LOCK_FAILED"),
            (Error::QuoteMismatch, 1034, "QUOTE_MISMATCH"),
            (Error::VoucherInvalid, 1035, "VOUCHER_INVALID"),
        ];
        for (variant, code, name) in expected {
            assert_eq!(variant.code(), code, "code mismatch for {name}");
            assert_eq!(variant.name(), name, "name mismatch for {code}");
            assert_eq!(Error::from_code(code), Some(variant));
        }
    }

    #[test]
    fn registry_codes_and_names_are_pairwise_distinct() {
        // Registry stability rules: numbers are never reused, names are
        // never renamed (docs/api/errors.md §4.4).
        let all = [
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
        ];
        for (index, left) in all.iter().enumerate() {
            for right in &all[index + 1..] {
                assert_ne!(left.code(), right.code());
                assert_ne!(left.name(), right.name());
            }
        }
    }

    #[test]
    fn unknown_codes_are_not_collapsed() {
        // Unknown codes pass through unchanged (docs/api/errors.md §4.1):
        // from_code returns None and the caller keeps the raw value.
        assert_eq!(Error::from_code(0), None);
        assert_eq!(Error::from_code(1000), None);
        assert_eq!(Error::from_code(1006), None);
        assert_eq!(Error::from_code(u16::MAX), None);
    }

    #[test]
    fn display_renders_name_and_code() {
        let rendered = Error::HandshakeVersionUnsupported.to_string();
        assert!(
            rendered.contains("HANDSHAKE_VERSION_UNSUPPORTED") && rendered.contains("1001"),
            "unexpected rendering: {rendered}"
        );
    }

    #[test]
    fn kem_payload_bound_rule() {
        assert!(super::kem_payload_count_within_bound(0));
        assert!(super::kem_payload_count_within_bound(3));
        assert!(super::kem_payload_count_within_bound(MAX_KEM_PAYLOADS));
        assert!(!super::kem_payload_count_within_bound(MAX_KEM_PAYLOADS + 1));
        assert!(!super::kem_payload_count_within_bound(1000));
    }

    #[test]
    fn message_types_are_constructible_with_candidate_fields() {
        // Compile-and-shape check of the skeleton message forms; the wire
        // envelope and full CLIENT_HELLO field set land in M3 (module docs).
        let hello = Hello {
            protocol_version: PROTOCOL_VERSION,
            suite_id: 0x0301,
            nonce: [0u8; 32],
        };
        let ack = HelloAck {
            selected_suite_id: hello.suite_id,
            nonce: [0u8; 32],
        };
        assert_eq!(hello.protocol_version, PROTOCOL_VERSION);
        assert_eq!(ack.selected_suite_id, hello.suite_id);
        let setup = super::CircuitSetupRequest {
            circuit_id: 42,
            hop_count: 3,
            kem_payloads: vec![vec![0u8; 16], vec![0u8; 16], vec![0u8; 16]],
        };
        assert_eq!(setup.kem_payloads.len(), 3);
        assert_eq!(setup.hop_count, 3);
        let teardown = super::Teardown {
            circuit_id: setup.circuit_id,
            reason_code: Error::ReplayDetected.code(),
        };
        assert_eq!(teardown.reason_code, 1010);
        let heartbeat = super::Heartbeat {
            circuit_id: 42,
            seq: 1,
        };
        assert_eq!(heartbeat.seq, 1);
    }
}
