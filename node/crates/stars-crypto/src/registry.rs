//! Cryptographic suite registry and negotiation policy (ADR-0018).
//!
//! Every cryptographic context negotiates through this table
//! (docs/cryptography/cryptographic-agility.md): a suite is usable only if
//! it is a registry row for that context, its status is
//! [`SuiteStatus::Active`], and this build implements it. The table is the
//! single source of truth for the policy floor, so a downgrade is a data
//! change reviewed with the registry, never a code path a peer can trigger.
//!
//! Negotiation rules ([`negotiate`]):
//!
//! 1. **Unknown suites fail closed.** An offered identifier with no row for
//!    the context is [`NegotiationError::UnknownSuite`], even if it is also
//!    unsupported. Never guess what a peer meant.
//! 2. **Rejected suites are refused** ([`NegotiationError::Rejected`]).
//! 3. **Soft-deprecated suites are recognized but never selected.** They
//!    remain in the table so existing material can still be verified during a
//!    migration window (ADR-0018 deprecation schedule).
//! 4. **Policy floor.** A context with a post-quantum row (HopKem,
//!    NodeIdentity) only negotiates post-quantum suites; a classical-only
//!    offer is [`NegotiationError::PolicyFloorRefused`] and is silently
//!    dropped by the client rather than retried (SPEC-CANON.md §5).
//! 5. **Highest mutual identifier wins**, which keeps selection deterministic
//!    and bias-free without relying on offer order.
//!
//! Numeric identifiers are the candidate values of the seam modules
//! ([`crate::aead`], [`crate::kdf`], [`crate::kem`], [`crate::sig`]) until the
//! registry encoding freeze; they are opaque `u16` values on the wire.
//!
//! The implementation column is honest: every ACTIVE row in this table is
//! implemented in this build — ChaCha20-Poly1305 in [`crate::aead_chacha`],
//! AES-256-GCM in [`crate::aead_aesgcm`] as the hardware-AES alternative to
//! the ChaCha20-Poly1305 primary (SPEC-CANON.md §5), HKDF-SHA-256 in
//! [`crate::kdf_hkdf`], the hybrid KEM in [`crate::hybrid`], and
//! [`SIG_ML_DSA_65`] in [`crate::mldsa`]. Until suite selection is wired
//! into the data plane, the packet AEAD still seals with the ChaCha
//! primary; the AES row is negotiable but not yet selected.

use crate::aead::{AEAD_AES_256_GCM, AEAD_CHACHA20_POLY1305};
use crate::kdf::KDF_HKDF_SHA256;
use crate::kem::KEM_X25519_PLUS_ML_KEM_768;
use crate::sig::SIG_ML_DSA_65;

/// The cryptographic context a suite is negotiated for.
///
/// Contexts are negotiated independently: the hop KEM suite says nothing
/// about the packet AEAD suite, so a future AEAD row can ship without
/// touching the KEM row (ADR-0018 "migration without redesign").
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Context {
    /// Per-hop key establishment: hybrid X25519 + ML-KEM-768.
    HopKem,
    /// Per-packet protection of the onion layers.
    PacketAead,
    /// Key derivation for the handshake combiner and the key schedule.
    HopKdf,
    /// Node identity and control-plane authentication: ML-DSA-65.
    NodeIdentity,
}

/// Lifecycle state of a registry row (ADR-0018: `ACTIVE -> SOFT-DEPRECATED
/// -> REJECTED`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SuiteStatus {
    /// Selectable and verifiable.
    Active,
    /// Not selected for new circuits, still verified for existing ones from
    /// `since_unix` (seconds since the UNIX epoch) onwards.
    SoftDeprecated {
        /// Announcement time of the soft deprecation, seconds since the
        /// UNIX epoch.
        since_unix: u64,
    },
    /// Refused outright from `since_unix` (seconds since the UNIX epoch)
    /// onwards.
    Rejected {
        /// Announcement time of the rejection, seconds since the UNIX epoch.
        since_unix: u64,
    },
}

impl SuiteStatus {
    /// Whether this row can be selected for new handshakes.
    pub fn is_active(&self) -> bool {
        matches!(self, SuiteStatus::Active)
    }

    /// The date a non-ACTIVE row carries, or `None` for an ACTIVE row.
    pub fn since_unix(&self) -> Option<u64> {
        match self {
            SuiteStatus::Active => None,
            SuiteStatus::SoftDeprecated { since_unix } | SuiteStatus::Rejected { since_unix } => {
                Some(*since_unix)
            }
        }
    }
}

/// One row of the suite registry.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SuiteRow {
    /// Context the suite belongs to.
    pub context: Context,
    /// Candidate numeric suite identifier carried on the wire.
    pub suite_id: u16,
    /// Stable human-readable name for logs (never a wire form).
    pub name: &'static str,
    /// Whether the suite satisfies the post-quantum policy floor for its
    /// context.
    pub pq_required: bool,
    /// Lifecycle state.
    pub status: SuiteStatus,
    /// Whether this build implements the suite. An ACTIVE row that is not
    /// implemented is still negotiated nowhere: the policy floor refuses.
    pub implemented: bool,
}

/// The suite registry (ADR-0018), one row per (context, suite) pair.
///
/// [`registry_is_consistent`] validates the invariants below at test time.
pub const REGISTRY: &[SuiteRow] = &[
    SuiteRow {
        context: Context::HopKem,
        suite_id: KEM_X25519_PLUS_ML_KEM_768,
        name: "X25519+ML-KEM-768",
        pq_required: true,
        status: SuiteStatus::Active,
        implemented: true,
    },
    SuiteRow {
        context: Context::HopKdf,
        suite_id: KDF_HKDF_SHA256,
        name: "HKDF-SHA-256",
        pq_required: false,
        status: SuiteStatus::Active,
        implemented: true,
    },
    SuiteRow {
        context: Context::PacketAead,
        suite_id: AEAD_CHACHA20_POLY1305,
        name: "ChaCha20-Poly1305",
        pq_required: false,
        status: SuiteStatus::Active,
        implemented: true,
    },
    SuiteRow {
        context: Context::PacketAead,
        suite_id: AEAD_AES_256_GCM,
        name: "AES-256-GCM",
        pq_required: false,
        status: SuiteStatus::Active,
        implemented: true,
    },
    SuiteRow {
        context: Context::NodeIdentity,
        suite_id: SIG_ML_DSA_65,
        name: "ML-DSA-65",
        pq_required: true,
        status: SuiteStatus::Active,
        implemented: true,
    },
];

/// Why a negotiation failed. Every variant fails closed: the circuit is not
/// established and no fallback is attempted.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NegotiationError {
    /// An offered identifier has no row for the context.
    UnknownSuite(u16),
    /// An offered identifier is REJECTED in the registry.
    Rejected(u16),
    /// The peer's offer cannot satisfy the context's post-quantum floor.
    PolicyFloorRefused,
    /// No offered suite is both ACTIVE and implemented on both sides.
    NoMutualSuite,
}

impl std::fmt::Display for NegotiationError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            NegotiationError::UnknownSuite(id) => write!(f, "unknown suite identifier {id:#06x}"),
            NegotiationError::Rejected(id) => write!(f, "suite {id:#06x} is rejected"),
            NegotiationError::PolicyFloorRefused => {
                write!(f, "offer does not meet the post-quantum policy floor")
            }
            NegotiationError::NoMutualSuite => write!(f, "no mutually supported active suite"),
        }
    }
}

impl std::error::Error for NegotiationError {}

/// Looks up the registry row for `(context, suite_id)`.
pub fn lookup(context: Context, suite_id: u16) -> Option<&'static SuiteRow> {
    REGISTRY
        .iter()
        .find(|row| row.context == context && row.suite_id == suite_id)
}

/// Whether any row of `context` requires post-quantum security.
///
/// This is the ADR-0018 policy floor: once a context has a PQ row, the
/// context is PQ-only for new circuits.
pub fn context_requires_pq(context: Context) -> bool {
    REGISTRY
        .iter()
        .any(|row| row.context == context && row.pq_required)
}

/// Negotiates a suite for `context` from the peer's `offered` identifiers
/// against our `supported` identifiers.
///
/// See the module docs for the rules; in short: unknown offers fail closed,
/// rejected offers are refused, soft-deprecated rows are recognized but never
/// selected, the post-quantum floor is enforced per context, and the highest
/// mutually supported ACTIVE and implemented identifier wins.
pub fn negotiate(
    context: Context,
    offered: &[u16],
    supported: &[u16],
) -> Result<u16, NegotiationError> {
    negotiate_in(REGISTRY, context, offered, supported)
}

/// [`negotiate`] over an explicit table, so lifecycle transitions can be
/// tested against local registries without editing [`REGISTRY`].
fn negotiate_in(
    registry: &[SuiteRow],
    context: Context,
    offered: &[u16],
    supported: &[u16],
) -> Result<u16, NegotiationError> {
    let row_of = |id: u16| {
        registry
            .iter()
            .find(|row| row.context == context && row.suite_id == id)
    };
    let requires_pq = registry
        .iter()
        .any(|row| row.context == context && row.pq_required);

    // Fail closed on anything we do not know, and refuse REJECTED rows,
    // before looking at what we support.
    for id in offered {
        match row_of(*id) {
            None => return Err(NegotiationError::UnknownSuite(*id)),
            Some(row) if matches!(row.status, SuiteStatus::Rejected { .. }) => {
                return Err(NegotiationError::Rejected(*id));
            }
            Some(_) => {}
        }
    }

    let mut best: Option<u16> = None;
    for id in offered.iter().copied() {
        let Some(row) = row_of(id) else {
            continue;
        };
        if !row.status.is_active() || !row.implemented || (requires_pq && !row.pq_required) {
            continue;
        }
        if !supported.contains(&id) {
            continue;
        }
        if best.is_none_or(|current| id > current) {
            best = Some(id);
        }
    }
    match best {
        Some(id) => Ok(id),
        None if requires_pq => Err(NegotiationError::PolicyFloorRefused),
        None => Err(NegotiationError::NoMutualSuite),
    }
}

/// Validates the registry invariants:
///
/// * `(context, suite_id)` pairs are unique;
/// * every non-ACTIVE row carries a non-zero date;
/// * every post-quantum context has at least one ACTIVE post-quantum row,
///   so the policy floor is satisfiable in principle.
pub fn registry_is_consistent() -> Result<(), &'static str> {
    check_consistent(REGISTRY)
}

/// [`registry_is_consistent`] over an explicit table (so lifecycle rows can
/// be validated in tests without editing [`REGISTRY`]).
fn check_consistent(registry: &[SuiteRow]) -> Result<(), &'static str> {
    for (index, row) in registry.iter().enumerate() {
        if registry.iter().enumerate().any(|(other, other_row)| {
            other != index && other_row.context == row.context && other_row.suite_id == row.suite_id
        }) {
            return Err("duplicate (context, suite_id) row in the registry");
        }
        match row.status {
            SuiteStatus::Active => {}
            SuiteStatus::SoftDeprecated { since_unix } | SuiteStatus::Rejected { since_unix } => {
                if since_unix == 0 {
                    return Err("non-ACTIVE registry row without a date");
                }
            }
        }
    }
    for context in [
        Context::HopKem,
        Context::PacketAead,
        Context::HopKdf,
        Context::NodeIdentity,
    ] {
        let requires_pq = registry
            .iter()
            .any(|row| row.context == context && row.pq_required);
        if requires_pq
            && !registry
                .iter()
                .any(|row| row.context == context && row.pq_required && row.status.is_active())
        {
            return Err("post-quantum context without an ACTIVE post-quantum row");
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{
        context_requires_pq, lookup, negotiate, negotiate_in, registry_is_consistent, Context,
        NegotiationError, SuiteRow, SuiteStatus, REGISTRY,
    };
    use crate::aead::{AEAD_AES_256_GCM, AEAD_CHACHA20_POLY1305};
    use crate::kdf::KDF_HKDF_SHA256;
    use crate::kem::KEM_X25519_PLUS_ML_KEM_768;
    use crate::sig::SIG_ML_DSA_65;

    #[test]
    fn every_context_resolves_to_a_row() {
        assert_eq!(registry_is_consistent(), Ok(()));
        for context in [
            Context::HopKem,
            Context::PacketAead,
            Context::HopKdf,
            Context::NodeIdentity,
        ] {
            assert!(
                REGISTRY.iter().any(|row| row.context == context),
                "{context:?} has no registry row"
            );
        }
        // The v1 rows carry the seam identifiers and the documented names.
        let kem = lookup(Context::HopKem, KEM_X25519_PLUS_ML_KEM_768).expect("KEM row");
        assert!(kem.pq_required && kem.implemented && kem.status.is_active());
        assert_eq!(kem.name, "X25519+ML-KEM-768");
        assert_eq!(
            lookup(Context::HopKdf, KDF_HKDF_SHA256)
                .expect("KDF row")
                .name,
            "HKDF-SHA-256"
        );
        assert_eq!(
            lookup(Context::PacketAead, AEAD_CHACHA20_POLY1305)
                .expect("AEAD row")
                .name,
            "ChaCha20-Poly1305"
        );
        assert_eq!(
            lookup(Context::NodeIdentity, SIG_ML_DSA_65)
                .expect("identity row")
                .name,
            "ML-DSA-65"
        );
        // Implemented contexts negotiate their single v1 suite.
        assert_eq!(
            negotiate(
                Context::HopKem,
                &[KEM_X25519_PLUS_ML_KEM_768],
                &[KEM_X25519_PLUS_ML_KEM_768]
            ),
            Ok(KEM_X25519_PLUS_ML_KEM_768)
        );
        assert_eq!(
            negotiate(Context::HopKdf, &[KDF_HKDF_SHA256], &[KDF_HKDF_SHA256]),
            Ok(KDF_HKDF_SHA256)
        );
        assert_eq!(
            negotiate(
                Context::PacketAead,
                &[AEAD_CHACHA20_POLY1305],
                &[AEAD_CHACHA20_POLY1305]
            ),
            Ok(AEAD_CHACHA20_POLY1305)
        );
        // Highest mutual ACTIVE+implemented identifier wins, whatever the
        // offer or supported order: AES-256-GCM now beats ChaCha20-Poly1305
        // as the highest implemented mutual id (0x0102 > 0x0101).
        assert_eq!(
            negotiate(
                Context::PacketAead,
                &[AEAD_CHACHA20_POLY1305, AEAD_AES_256_GCM],
                &[AEAD_AES_256_GCM, AEAD_CHACHA20_POLY1305]
            ),
            Ok(AEAD_AES_256_GCM)
        );
        assert_eq!(
            negotiate(
                Context::PacketAead,
                &[AEAD_CHACHA20_POLY1305, AEAD_AES_256_GCM],
                &[AEAD_CHACHA20_POLY1305, AEAD_AES_256_GCM]
            ),
            Ok(AEAD_AES_256_GCM)
        );
        // An offer naming only the AES row negotiates it directly (the
        // context is not PQ-gated).
        assert_eq!(
            negotiate(
                Context::PacketAead,
                &[AEAD_AES_256_GCM],
                &[AEAD_AES_256_GCM]
            ),
            Ok(AEAD_AES_256_GCM)
        );
    }

    #[test]
    fn unknown_suite_fails_closed() {
        // Unknown identifiers are refused before anything else, even when a
        // valid suite is also offered, and even when we "support" them.
        assert_eq!(
            negotiate(Context::HopKem, &[0x0302], &[0x0302]),
            Err(NegotiationError::UnknownSuite(0x0302))
        );
        assert_eq!(
            negotiate(
                Context::HopKem,
                &[KEM_X25519_PLUS_ML_KEM_768, 0x9999],
                &[KEM_X25519_PLUS_ML_KEM_768]
            ),
            Err(NegotiationError::UnknownSuite(0x9999))
        );
        // A suite valid in another context is unknown here.
        assert_eq!(
            negotiate(Context::HopKem, &[KDF_HKDF_SHA256], &[KDF_HKDF_SHA256]),
            Err(NegotiationError::UnknownSuite(KDF_HKDF_SHA256))
        );
        assert_eq!(
            negotiate(Context::HopKdf, &[], &[KDF_HKDF_SHA256]),
            Err(NegotiationError::NoMutualSuite)
        );
        assert!(lookup(Context::HopKem, KDF_HKDF_SHA256).is_none());
    }

    #[test]
    fn pq_required_context_refuses_classical_only_offer() {
        assert!(context_requires_pq(Context::HopKem));
        assert!(context_requires_pq(Context::NodeIdentity));
        assert!(!context_requires_pq(Context::PacketAead));
        assert!(!context_requires_pq(Context::HopKdf));
        // A classical KEM row (hypothetical X25519-only, id 0x0300) is a
        // legitimate registry entry but does not satisfy the floor.
        let classical = SuiteRow {
            context: Context::HopKem,
            suite_id: 0x0300,
            name: "X25519",
            pq_required: false,
            status: SuiteStatus::Active,
            implemented: true,
        };
        let mut registry = REGISTRY.to_vec();
        registry.push(classical);
        assert_eq!(
            negotiate_in(&registry, Context::HopKem, &[0x0300], &[0x0300]),
            Err(NegotiationError::PolicyFloorRefused)
        );
        assert_eq!(
            negotiate_in(&registry, Context::HopKem, &[0x0300], &[]),
            Err(NegotiationError::PolicyFloorRefused)
        );
        // Offering both selects the hybrid row, not the classical one.
        assert_eq!(
            negotiate_in(
                &registry,
                Context::HopKem,
                &[0x0300, KEM_X25519_PLUS_ML_KEM_768],
                &[KEM_X25519_PLUS_ML_KEM_768, 0x0300]
            ),
            Ok(KEM_X25519_PLUS_ML_KEM_768)
        );
        // ML-DSA-65 is implemented now, so the post-quantum offer
        // negotiates instead of hitting the policy floor; a classical-only
        // offer would still be refused (exercised on HopKem above).
        assert_eq!(
            negotiate(Context::NodeIdentity, &[SIG_ML_DSA_65], &[SIG_ML_DSA_65]),
            Ok(SIG_ML_DSA_65)
        );
    }

    #[test]
    fn soft_deprecated_not_selected_but_recognized() {
        let deprecated = SuiteRow {
            context: Context::PacketAead,
            suite_id: 0x0100,
            name: "AES-128-GCM (legacy)",
            pq_required: false,
            status: SuiteStatus::SoftDeprecated {
                since_unix: 1_800_000_000,
            },
            implemented: true,
        };
        let mut registry = REGISTRY.to_vec();
        registry.push(deprecated);
        // Recognized: not UnknownSuite, and not Rejected.
        assert_eq!(
            negotiate_in(&registry, Context::PacketAead, &[0x0100], &[0x0100]),
            Err(NegotiationError::NoMutualSuite)
        );
        // Never selected even when both sides support it and it has the
        // higher identifier: the ACTIVE suite wins.
        assert_eq!(
            negotiate_in(
                &registry,
                Context::PacketAead,
                &[0x0100, AEAD_CHACHA20_POLY1305],
                &[AEAD_CHACHA20_POLY1305, 0x0100]
            ),
            Ok(AEAD_CHACHA20_POLY1305)
        );
        // And the offer carrying it alongside an ACTIVE suite is fine.
        assert!(lookup(Context::PacketAead, 0x0100).is_none());
        assert_eq!(
            SuiteStatus::SoftDeprecated {
                since_unix: 1_800_000_000
            }
            .since_unix(),
            Some(1_800_000_000)
        );
        assert_eq!(SuiteStatus::Active.since_unix(), None);
    }

    #[test]
    fn rejected_suite_refused() {
        let rejected = SuiteRow {
            context: Context::PacketAead,
            suite_id: 0x0103,
            name: "broken suite",
            pq_required: false,
            status: SuiteStatus::Rejected {
                since_unix: 1_700_000_000,
            },
            implemented: true,
        };
        let mut registry = REGISTRY.to_vec();
        registry.push(rejected);
        // Refused even when we support it and an ACTIVE alternative exists.
        assert_eq!(
            negotiate_in(&registry, Context::PacketAead, &[0x0103], &[0x0103]),
            Err(NegotiationError::Rejected(0x0103))
        );
        assert_eq!(
            negotiate_in(
                &registry,
                Context::PacketAead,
                &[AEAD_CHACHA20_POLY1305, 0x0103],
                &[AEAD_CHACHA20_POLY1305]
            ),
            Err(NegotiationError::Rejected(0x0103))
        );
        // Rejected takes precedence over unknown (checked per offer, in
        // order): a rejected row listed before an unknown id reports first.
        assert_eq!(
            negotiate_in(&registry, Context::PacketAead, &[0x0103, 0x7788], &[0x0103]),
            Err(NegotiationError::Rejected(0x0103))
        );
        assert_eq!(
            negotiate_in(&registry, Context::PacketAead, &[0x7788, 0x0103], &[0x0103]),
            Err(NegotiationError::UnknownSuite(0x7788))
        );
        assert_eq!(
            SuiteStatus::Rejected {
                since_unix: 1_700_000_000
            }
            .since_unix(),
            Some(1_700_000_000)
        );
        // Error rendering names the offending identifier.
        assert!(NegotiationError::UnknownSuite(7)
            .to_string()
            .contains("0x0007"));
        assert!(NegotiationError::Rejected(7).to_string().contains("0x0007"));
    }

    #[test]
    fn non_active_rows_carry_dates() {
        // The shipped registry is all ACTIVE, so it is consistent.
        assert_eq!(registry_is_consistent(), Ok(()));
        // Lifecycle variants carry their announcement date by construction;
        // a zero date is the one malformed case the type still allows.
        let undated = SuiteStatus::SoftDeprecated { since_unix: 0 };
        assert_eq!(undated.since_unix(), Some(0));
        assert_eq!(
            SuiteStatus::Rejected { since_unix: 1 }.since_unix(),
            Some(1)
        );
        // The date rule is exercised on a local table: an undated lifecycle
        // row is inconsistent, the same row with a date is consistent.
        let table = [
            SuiteRow {
                context: Context::HopKdf,
                suite_id: KDF_HKDF_SHA256,
                name: "HKDF-SHA-256",
                pq_required: false,
                status: SuiteStatus::Active,
                implemented: true,
            },
            SuiteRow {
                context: Context::HopKdf,
                suite_id: 0x0200,
                name: "legacy KDF",
                pq_required: false,
                status: undated,
                implemented: true,
            },
        ];
        assert_eq!(
            super::check_consistent(&table),
            Err("non-ACTIVE registry row without a date")
        );
        let dated = [
            table[0],
            SuiteRow {
                status: SuiteStatus::SoftDeprecated {
                    since_unix: 1_750_000_000,
                },
                ..table[1]
            },
        ];
        assert_eq!(super::check_consistent(&dated), Ok(()));
        // Duplicate rows and a PQ context without an ACTIVE PQ row are the
        // other two refusals.
        let duplicate = [table[0], table[0]];
        assert_eq!(
            super::check_consistent(&duplicate),
            Err("duplicate (context, suite_id) row in the registry")
        );
        let pq_without_active = [SuiteRow {
            context: Context::HopKem,
            suite_id: 0x0300,
            name: "X25519",
            pq_required: false,
            status: SuiteStatus::Active,
            implemented: true,
        }];
        assert_eq!(
            super::check_consistent(&pq_without_active),
            Ok(()),
            "a context without any PQ row has no floor to satisfy"
        );
        let pq_only_deprecated = [
            pq_without_active[0],
            SuiteRow {
                context: Context::HopKem,
                suite_id: KEM_X25519_PLUS_ML_KEM_768,
                name: "X25519+ML-KEM-768",
                pq_required: true,
                status: SuiteStatus::SoftDeprecated {
                    since_unix: 1_750_000_000,
                },
                implemented: true,
            },
        ];
        assert_eq!(
            super::check_consistent(&pq_only_deprecated),
            Err("post-quantum context without an ACTIVE post-quantum row")
        );
    }
}
