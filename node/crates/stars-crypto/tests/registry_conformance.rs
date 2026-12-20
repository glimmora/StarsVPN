//! Registry conformance tests for the ADR-0018 cryptographic agility
//! registry (`stars_crypto::registry`).
//!
//! These tests pin the shipped registry table against the two documents that
//! define it:
//!
//! * `docs/cryptography/cryptographic-agility.md` — §4.1 holds the v1 suite
//!   registry table (context, v1 suite, policy floor); §9 records the
//!   implementation status, including that no registry *encoding* is frozen
//!   yet (the numeric identifiers are candidate values).
//! * `docs/api/errors.md` — §4.1 explains why the hexadecimal `0x0NNN`
//!   error-code scheme was retired, and §4.2 is the canonical decimal
//!   error-code registry.
//!
//! Everything here uses only `std`, the crate's public API, and
//! `include_str!` on those documents. The markdown parsing is deliberately
//! simple string splitting: no regex, no external crates.
//!
//! Test independence: no test mutates shared state (the registry is a
//! `const`), so every test can run alone or in any order.

use stars_crypto::aead::{AEAD_AES_256_GCM, AEAD_CHACHA20_POLY1305};
use stars_crypto::kdf::KDF_HKDF_SHA256;
use stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768;
use stars_crypto::registry::{
    context_requires_pq, lookup, negotiate, registry_is_consistent, Context, NegotiationError,
    SuiteRow, SuiteStatus, REGISTRY,
};
use stars_crypto::sig::SIG_ML_DSA_65;

/// The agility document, read at compile time so the tests and the document
/// can never drift apart silently.
const AGILITY_DOC: &str = include_str!("../../../../docs/cryptography/cryptographic-agility.md");
/// The error registry, read at compile time for the identifier-space checks.
const ERRORS_DOC: &str = include_str!("../../../../docs/api/errors.md");
/// The crate root, read at compile time so the "candidate identifier" caveat
/// in the crate docs and the "no encoding" status in §9 are checked together.
const CRATE_ROOT: &str = include_str!("../src/lib.rs");

/// Every context the registry models, in declaration order.
const ALL_CONTEXTS: [Context; 4] = [
    Context::HopKem,
    Context::PacketAead,
    Context::HopKdf,
    Context::NodeIdentity,
];

// ---------------------------------------------------------------------------
// Minimal markdown table parsing (string splitting only).
// ---------------------------------------------------------------------------

/// Returns the text of the section that starts at `start` and ends at the
/// next heading beginning with `end`. Panics with a clear message if either
/// heading is missing, so a renamed heading fails loudly instead of silently
/// skipping the conformance checks.
fn section<'a>(text: &'a str, start: &str, end: &str) -> &'a str {
    let begin = text
        .find(start)
        .unwrap_or_else(|| panic!("document section {:?} not found", start));
    let body = &text[begin..];
    let len = body
        .find(end)
        .unwrap_or_else(|| panic!("document section {:?} not found after {:?}", end, start));
    &body[..len]
}

/// Splits one markdown table line into its trimmed cells.
fn split_row(line: &str) -> Vec<String> {
    let mut cells: Vec<String> = line
        .split('|')
        .skip(1)
        .map(|cell| cell.trim().to_string())
        .collect();
    if cells.last().is_some_and(|cell| cell.is_empty()) {
        cells.pop();
    }
    cells
}

/// Whether a row is the `|---|---|` separator under a table header.
fn is_separator(cells: &[String]) -> bool {
    !cells.is_empty()
        && cells
            .iter()
            .all(|cell| !cell.is_empty() && cell.chars().all(|c| c == '-' || c == ':'))
}

/// Extracts the data rows of every table in `section_text`, skipping header
/// and separator rows.
fn table_rows(section_text: &str) -> Vec<Vec<String>> {
    let rows: Vec<Vec<String>> = section_text
        .lines()
        .filter(|line| line.trim_start().starts_with('|'))
        .map(split_row)
        .collect();
    let mut data = Vec::new();
    for (index, cells) in rows.iter().enumerate() {
        let is_header = rows.get(index + 1).is_some_and(|next| is_separator(next));
        if !is_header && !is_separator(cells) {
            data.push(cells.clone());
        }
    }
    data
}

/// The section of the agility document holding the v1 registry table.
fn agility_registry_section() -> &'static str {
    section(
        AGILITY_DOC,
        "### 4.1 Versioned suite registry",
        "### 4.2 Negotiation rules",
    )
}

/// The agility document's registry table rows: `[context, v1 suite, policy
/// floor]`.
fn agility_registry_rows() -> Vec<Vec<String>> {
    table_rows(agility_registry_section())
}

/// Normalizes a suite name for comparison: the agility document writes the
/// hybrid KEM as "Hybrid X25519 + ML-KEM-768" while the registry names it
/// "X25519+ML-KEM-768", so whitespace and the "Hybrid" qualifier are ignored.
fn normalize(name: &str) -> String {
    name.chars()
        .filter(|c| !c.is_whitespace())
        .collect::<String>()
        .replace("Hybrid", "")
}

/// Maps an agility-document context cell onto the code `Context` it
/// describes. Rows for contexts the node does not model (anchor signatures,
/// wallets, receipts, release signing, cross-chain messaging) return `None`
/// and are skipped by the context-scoped checks.
fn doc_context(cell: &str) -> Option<Context> {
    let lower = cell.to_ascii_lowercase();
    if lower.starts_with("vpn transport: hop kem") {
        Some(Context::HopKem)
    } else if lower.starts_with("vpn transport: per-packet aead") {
        Some(Context::PacketAead)
    } else if lower.starts_with("node identity") {
        Some(Context::NodeIdentity)
    } else {
        None
    }
}

/// Reads the policy-floor cell of an agility-document row.
fn doc_requires_pq(cell: &str) -> Option<bool> {
    if cell.contains("PQ required") {
        Some(true)
    } else if cell.contains("Classical-symmetric OK") {
        Some(false)
    } else {
        None
    }
}

/// Every decimal error code listed in `docs/api/errors.md` §4.2, in document
/// order.
fn error_codes() -> Vec<u16> {
    let registry = section(
        ERRORS_DOC,
        "### 4.2 Registry (canonical)",
        "### 4.3 Diagnostics privacy",
    );
    let mut codes = Vec::new();
    for row in table_rows(registry) {
        let code = row
            .first()
            .expect("every §4.2 row has a Code cell")
            .parse::<u16>()
            .unwrap_or_else(|error| panic!("§4.2 code {:?} is not a u16: {}", row[0], error));
        codes.push(code);
    }
    codes
}

/// Every `0xNNNN` hexadecimal literal in `text`, parsed as a `u16`.
fn hex_literals(text: &str) -> Vec<u16> {
    let bytes = text.as_bytes();
    let mut literals = Vec::new();
    let mut index = 0;
    while index + 1 < bytes.len() {
        if bytes[index] == b'0' && bytes[index + 1] == b'x' {
            let mut cursor = index + 2;
            let mut digits = String::new();
            while cursor < bytes.len() && bytes[cursor].is_ascii_hexdigit() && digits.len() < 4 {
                digits.push(bytes[cursor] as char);
                cursor += 1;
            }
            if digits.len() == 4 {
                if let Ok(value) = u16::from_str_radix(&digits, 16) {
                    literals.push(value);
                }
            }
            index = cursor;
        } else {
            index += 1;
        }
    }
    literals
}

/// The registry rows of `context`.
fn rows_of(context: Context) -> Vec<&'static SuiteRow> {
    REGISTRY
        .iter()
        .filter(|row| row.context == context)
        .collect()
}

/// Whether `row` is selectable for new handshakes: ACTIVE, implemented in
/// this build, and above the context's post-quantum floor.
fn is_selectable(row: &SuiteRow) -> bool {
    row.status.is_active()
        && row.implemented
        && (!context_requires_pq(row.context) || row.pq_required)
}

// ---------------------------------------------------------------------------
// Registry table invariants.
// ---------------------------------------------------------------------------

#[test]
fn suite_ids_are_unique() {
    // Suite identifiers are a single global space: a peer offers bare `u16`
    // values, so one number must never name two suites, not even in two
    // different contexts.
    let mut seen: Vec<u16> = Vec::new();
    for row in REGISTRY {
        assert!(
            !seen.contains(&row.suite_id),
            "suite id {:#06x} is registered more than once (second row: {:?})",
            row.suite_id,
            row.name
        );
        seen.push(row.suite_id);
    }
    // The registry's own (context, suite_id) uniqueness check must agree.
    assert_eq!(registry_is_consistent(), Ok(()));
}

#[test]
fn every_context_has_a_registry_row() {
    for context in ALL_CONTEXTS {
        assert!(
            !rows_of(context).is_empty(),
            "{context:?} has no registry row, so it could never negotiate"
        );
    }
    assert!(
        REGISTRY.len() >= 5,
        "the v1 registry is expected to model the five implemented suites"
    );
}

#[test]
fn every_row_is_named_and_nonzero() {
    for row in REGISTRY {
        assert!(
            !row.name.is_empty(),
            "row {:#06x} has no stable human-readable name",
            row.suite_id
        );
        assert_ne!(
            row.suite_id, 0,
            "suite id 0 is reserved as the unknown-suite sentinel"
        );
    }
}

// ---------------------------------------------------------------------------
// Document <-> code conformance.
// ---------------------------------------------------------------------------

/// The single source-of-truth guard between the agility document and the
/// code registry.
///
/// The agility document's §4.1 table is the reviewed, governance-controlled
/// statement of which suite each context uses. This test is the only place
/// that holds the document and `REGISTRY` together: if a row is renamed,
/// renumbered, added to the code without a document row, or documented but
/// never implemented, the failing message names the exact document row and
/// the exact code row that disagree.
#[test]
fn doc_registry_table_matches_code() {
    let rows = agility_registry_rows();
    assert!(
        rows.len() >= 8,
        "expected the full v1 registry table in §4.1, found {} rows",
        rows.len()
    );

    // Forward direction: every code row of a documented context is named by
    // that context's document row.
    for row in &rows {
        let Some(context) = doc_context(&row[0]) else {
            continue;
        };
        let suite_cell = &row[1];
        for code_row in rows_of(context) {
            assert!(
                normalize(suite_cell).contains(&normalize(code_row.name)),
                "doc/code mismatch in §4.1 row {:?}: the code registry names \
                 {:?} (id {:#06x}) for {:?}, which that row does not list \
                 (row names {:?})",
                row[0],
                code_row.name,
                code_row.suite_id,
                context,
                suite_cell
            );
        }
    }

    // Reverse direction: every code row is documented somewhere in §4.1, so
    // the code cannot ship a suite the document does not review.
    let documented: String = rows
        .iter()
        .map(|row| normalize(&row[1]))
        .collect::<Vec<_>>()
        .join(" ");
    for code_row in REGISTRY {
        assert!(
            documented.contains(&normalize(code_row.name)),
            "code registry row {:?} (id {:#06x}, context {:?}) appears in no \
             §4.1 row of the agility document",
            code_row.name,
            code_row.suite_id,
            code_row.context
        );
    }

    // The KDF context has no dedicated document row: the agility document
    // folds HKDF-SHA-256 into the hop-KEM row ("HKDF-SHA-256 over
    // transcript"), so that row must name it.
    let hop_kem_row = rows
        .iter()
        .find(|row| doc_context(&row[0]) == Some(Context::HopKem))
        .expect("the agility document describes the hop-KEM context");
    assert!(
        normalize(&hop_kem_row[1]).contains(&normalize("HKDF-SHA-256")),
        "the §4.1 hop-KEM row must name the HKDF-SHA-256 key derivation, \
         found {:?}",
        hop_kem_row[1]
    );
}

/// The policy floor is documentation-driven (ADR-0018: a downgrade is a data
/// change reviewed with the registry), so the code's floor predicate must
/// equal the floor the document states for each context.
#[test]
fn doc_policy_floor_matches_code() {
    let rows = agility_registry_rows();
    let mut checked = 0;
    for row in &rows {
        let Some(context) = doc_context(&row[0]) else {
            continue;
        };
        let Some(requires_pq) = doc_requires_pq(&row[2]) else {
            continue;
        };
        checked += 1;
        assert_eq!(
            context_requires_pq(context),
            requires_pq,
            "policy floor mismatch in §4.1 row {:?}: the document says {:?} \
             but context_requires_pq({:?}) is {}",
            row[0],
            row[2],
            context,
            context_requires_pq(context)
        );
    }
    assert!(
        checked >= 3,
        "expected the three node-modeled contexts to carry a policy floor, \
         checked {}",
        checked
    );
    // The KDF context is folded into the hop-KEM row and carries no
    // post-quantum floor of its own.
    assert!(!context_requires_pq(Context::HopKdf));
}

/// §9 of the agility document records that no registry *encoding* is frozen;
/// the crate root carries the matching caveat that the numeric identifiers
/// are candidate values. The two statements must move together: if either
/// claims the encoding is frozen, the other has to be updated in the same
/// change, or the wire format silently forks.
#[test]
fn doc_section_nine_status_matches_the_crate_caveat() {
    let status = section(
        AGILITY_DOC,
        "## 9. Implementation status",
        "## 10. Related documents",
    );
    assert!(
        status.contains("PROPOSED"),
        "§9 no longer records the agility framework as PROPOSED: {:?}",
        status
    );
    assert!(
        status.contains("no registry encoding"),
        "§9 no longer states that the registry encoding is unfrozen: {:?}",
        status
    );
    assert!(
        CRATE_ROOT.contains("candidate"),
        "the crate root no longer documents the suite identifiers as \
         candidate values; update it together with §9"
    );
}

// ---------------------------------------------------------------------------
// Lifecycle: disabled/retired rows are never selectable.
// ---------------------------------------------------------------------------

/// A disabled or retired row must never be selectable through the public
/// policy API.
///
/// The negotiator consults [`SuiteStatus::is_active`], so the proof has two
/// halves: the lifecycle variants report `is_active() == false`, and every
/// shipped row's selectability (ACTIVE + implemented + above the floor)
/// matches what `negotiate` actually returns for it.
#[test]
fn disabled_or_retired_rows_are_not_selectable() {
    assert!(SuiteStatus::Active.is_active());
    assert!(!SuiteStatus::SoftDeprecated {
        since_unix: 1_800_000_000
    }
    .is_active());
    assert!(!SuiteStatus::Rejected {
        since_unix: 1_700_000_000
    }
    .is_active());
    // A non-ACTIVE row carries the date it stopped being selectable, which
    // is what lets existing material stay verifiable during a migration
    // window while new selection excludes it.
    assert_eq!(SuiteStatus::Active.since_unix(), None);
    assert_eq!(
        SuiteStatus::SoftDeprecated {
            since_unix: 1_800_000_000
        }
        .since_unix(),
        Some(1_800_000_000)
    );

    for row in REGISTRY {
        if !row.status.is_active() {
            assert!(
                row.status.since_unix().is_some_and(|since| since > 0),
                "non-ACTIVE row {:?} (id {:#06x}) carries no cutover date",
                row.name,
                row.suite_id
            );
        }
        // Selecting a row against itself must succeed exactly when the row is
        // ACTIVE, implemented, and above its context's floor.
        let expected = if is_selectable(row) {
            Ok(row.suite_id)
        } else if context_requires_pq(row.context) {
            Err(NegotiationError::PolicyFloorRefused)
        } else {
            Err(NegotiationError::NoMutualSuite)
        };
        assert_eq!(
            negotiate(row.context, &[row.suite_id], &[row.suite_id]),
            expected,
            "negotiation disagrees with the lifecycle status of {:?} \
             (id {:#06x}, status {:?})",
            row.name,
            row.suite_id,
            row.status
        );
    }
}

// ---------------------------------------------------------------------------
// Policy floor.
// ---------------------------------------------------------------------------

#[test]
fn policy_floor_refuses_an_offer_without_a_pq_suite() {
    // The two post-quantum contexts refuse an offer that contains no
    // post-quantum suite, rather than falling back to a classical one.
    assert_eq!(
        negotiate(Context::HopKem, &[], &[]),
        Err(NegotiationError::PolicyFloorRefused)
    );
    assert_eq!(
        negotiate(Context::NodeIdentity, &[], &[]),
        Err(NegotiationError::PolicyFloorRefused)
    );
    // A below-floor offer names a suite that is legitimate in its own
    // context but does not satisfy this context's floor: it is refused, never
    // accepted and never silently substituted.
    assert_eq!(
        negotiate(
            Context::HopKem,
            &[AEAD_CHACHA20_POLY1305],
            &[AEAD_CHACHA20_POLY1305]
        ),
        Err(NegotiationError::UnknownSuite(AEAD_CHACHA20_POLY1305))
    );
    assert_eq!(
        negotiate(Context::HopKem, &[KDF_HKDF_SHA256], &[KDF_HKDF_SHA256]),
        Err(NegotiationError::UnknownSuite(KDF_HKDF_SHA256))
    );
    assert_eq!(
        negotiate(
            Context::NodeIdentity,
            &[AEAD_AES_256_GCM],
            &[AEAD_AES_256_GCM]
        ),
        Err(NegotiationError::UnknownSuite(AEAD_AES_256_GCM))
    );
    // The post-quantum suite itself still negotiates in both contexts.
    assert_eq!(
        negotiate(
            Context::HopKem,
            &[KEM_X25519_PLUS_ML_KEM_768],
            &[KEM_X25519_PLUS_ML_KEM_768]
        ),
        Ok(KEM_X25519_PLUS_ML_KEM_768)
    );
    assert_eq!(
        negotiate(Context::NodeIdentity, &[SIG_ML_DSA_65], &[SIG_ML_DSA_65]),
        Ok(SIG_ML_DSA_65)
    );
}

#[test]
fn policy_floor_applies_only_to_pq_contexts() {
    // The document marks the per-packet AEAD context "Classical-symmetric
    // OK", so a classical suite negotiates there and an empty offer reports
    // "no mutual suite" rather than a refused floor.
    assert!(!context_requires_pq(Context::PacketAead));
    assert!(!context_requires_pq(Context::HopKdf));
    assert_eq!(
        negotiate(
            Context::PacketAead,
            &[AEAD_CHACHA20_POLY1305],
            &[AEAD_CHACHA20_POLY1305]
        ),
        Ok(AEAD_CHACHA20_POLY1305)
    );
    assert_eq!(
        negotiate(Context::PacketAead, &[], &[]),
        Err(NegotiationError::NoMutualSuite)
    );
    assert_eq!(
        negotiate(Context::HopKdf, &[], &[]),
        Err(NegotiationError::NoMutualSuite)
    );
}

// ---------------------------------------------------------------------------
// Fail-closed handling of unknown identifiers.
// ---------------------------------------------------------------------------

#[test]
fn unknown_suite_ids_fail_closed() {
    let unknown = [0x0000, 0x00FF, 0x0100, 0x0202, 0x0300, 0x0402, 0xFFFF];
    for context in ALL_CONTEXTS {
        for id in unknown {
            assert!(
                lookup(context, id).is_none(),
                "{:#06x} unexpectedly resolves to a {:?} row",
                id,
                context
            );
            // Unknown is refused before the supported list is consulted, so
            // even a peer that claims to support the identifier is refused.
            assert_eq!(
                negotiate(context, &[id], &[id]),
                Err(NegotiationError::UnknownSuite(id)),
                "unknown suite {:#06x} was accepted in {:?}",
                id,
                context
            );
            // ...and it is refused even alongside a valid suite.
            let valid = rows_of(context)[0].suite_id;
            assert_eq!(
                negotiate(context, &[id, valid], &[valid]),
                Err(NegotiationError::UnknownSuite(id)),
                "unknown suite {:#06x} was accepted alongside {:#06x} in {:?}",
                id,
                valid,
                context
            );
        }
    }
}

#[test]
fn a_registered_id_in_the_wrong_context_is_unknown() {
    // Suite identifiers are scoped to their context: a KEM identifier offered
    // during AEAD negotiation names no AEAD row and must be refused.
    for row in REGISTRY {
        for other in ALL_CONTEXTS {
            if other == row.context {
                continue;
            }
            assert!(
                lookup(other, row.suite_id).is_none(),
                "{:#06x} resolves in {:?} as well as {:?}",
                row.suite_id,
                other,
                row.context
            );
            assert_eq!(
                negotiate(other, &[row.suite_id], &[row.suite_id]),
                Err(NegotiationError::UnknownSuite(row.suite_id)),
                "suite {:#06x} from {:?} was accepted in {:?}",
                row.suite_id,
                row.context,
                other
            );
        }
    }
}

#[test]
fn negotiation_errors_name_the_offending_identifier() {
    // The refusal has to be diagnosable on the wire and in the logs.
    let rendered = NegotiationError::UnknownSuite(0x0302).to_string();
    assert!(rendered.contains("0x0302"), "{rendered}");
    let rendered = NegotiationError::Rejected(0x0103).to_string();
    assert!(rendered.contains("0x0103"), "{rendered}");
    assert!(NegotiationError::PolicyFloorRefused
        .to_string()
        .contains("post-quantum"));
    // The error type crosses API boundaries as a real error.
    fn assert_error<E: std::error::Error>(_: &E) {}
    assert_error(&NegotiationError::NoMutualSuite);
}

// ---------------------------------------------------------------------------
// Negotiation between two peers.
// ---------------------------------------------------------------------------

#[test]
fn negotiation_selects_a_suite_both_peers_support() {
    for context in ALL_CONTEXTS {
        // Both peers advertise every registry row of the context.
        let ids: Vec<u16> = rows_of(context).iter().map(|row| row.suite_id).collect();
        let selected = negotiate(context, &ids, &ids)
            .unwrap_or_else(|error| panic!("{context:?} failed to negotiate: {error}"));
        // The result is one of the offered suites...
        assert!(
            ids.contains(&selected),
            "{context:?} selected {selected:#06x}, which neither peer offered"
        );
        // ...and it clears the context's policy floor.
        let row = lookup(context, selected).expect("a selected suite has a row");
        assert!(
            is_selectable(row),
            "{context:?} selected {:?} (id {:#06x}), which is not selectable",
            row.name,
            selected
        );
    }
}

#[test]
fn negotiation_with_an_empty_intersection_returns_an_error() {
    // Disjoint supported sets: no panic, no fallback, a typed error.
    assert_eq!(
        negotiate(
            Context::PacketAead,
            &[AEAD_CHACHA20_POLY1305],
            &[AEAD_AES_256_GCM]
        ),
        Err(NegotiationError::NoMutualSuite)
    );
    assert_eq!(
        negotiate(
            Context::PacketAead,
            &[AEAD_AES_256_GCM],
            &[AEAD_CHACHA20_POLY1305]
        ),
        Err(NegotiationError::NoMutualSuite)
    );
    // A peer that offers nothing we support, and a peer that offers nothing
    // at all, both fail closed.
    assert_eq!(
        negotiate(Context::PacketAead, &[], &[AEAD_AES_256_GCM]),
        Err(NegotiationError::NoMutualSuite)
    );
    assert_eq!(
        negotiate(Context::HopKdf, &[], &[KDF_HKDF_SHA256]),
        Err(NegotiationError::NoMutualSuite)
    );
    // In a post-quantum context an empty offer is reported as a refused
    // floor, because the context has no below-floor suite to fall back to.
    assert_eq!(
        negotiate(Context::HopKem, &[], &[KEM_X25519_PLUS_ML_KEM_768]),
        Err(NegotiationError::PolicyFloorRefused)
    );
}

#[test]
fn highest_mutual_suite_wins_regardless_of_offer_order() {
    // AES-256-GCM (0x0102) is the highest implemented AEAD identifier, so it
    // is selected over ChaCha20-Poly1305 (0x0101) whatever the order.
    for (offered, supported) in [
        (
            [AEAD_CHACHA20_POLY1305, AEAD_AES_256_GCM],
            [AEAD_CHACHA20_POLY1305, AEAD_AES_256_GCM],
        ),
        (
            [AEAD_AES_256_GCM, AEAD_CHACHA20_POLY1305],
            [AEAD_CHACHA20_POLY1305, AEAD_AES_256_GCM],
        ),
        (
            [AEAD_CHACHA20_POLY1305, AEAD_AES_256_GCM],
            [AEAD_AES_256_GCM, AEAD_CHACHA20_POLY1305],
        ),
    ] {
        assert_eq!(
            negotiate(Context::PacketAead, &offered, &supported),
            Ok(AEAD_AES_256_GCM),
            "selection is not order-independent for offered {:?} / supported {:?}",
            offered,
            supported
        );
    }
    // If only the lower suite is mutual, that one is selected: "highest
    // mutual" never means "highest offered".
    assert_eq!(
        negotiate(
            Context::PacketAead,
            &[AEAD_CHACHA20_POLY1305],
            &[AEAD_CHACHA20_POLY1305, AEAD_AES_256_GCM]
        ),
        Ok(AEAD_CHACHA20_POLY1305)
    );
}

// ---------------------------------------------------------------------------
// Lookup determinism.
// ---------------------------------------------------------------------------

#[test]
fn lookup_is_deterministic() {
    for row in REGISTRY {
        let first =
            lookup(row.context, row.suite_id).unwrap_or_else(|| panic!("{} has no row", row.name));
        let second =
            lookup(row.context, row.suite_id).unwrap_or_else(|| panic!("{} has no row", row.name));
        // Equal metadata on every lookup...
        assert_eq!(first, second, "{:?} is not stable across lookups", row.name);
        // ...and in fact the same row of the static table, so no lookup can
        // hand out per-call metadata that later diverges.
        assert!(
            std::ptr::eq(first, second),
            "{:?} is re-created on every lookup",
            row.name
        );
        // The row found is the row that was asked for.
        assert_eq!(first.suite_id, row.suite_id);
        assert_eq!(first.context, row.context);
    }
    // An identifier that exists nowhere in the registry resolves to nothing.
    assert!(lookup(Context::PacketAead, 0xFFFF).is_none());
}

// ---------------------------------------------------------------------------
// Suite identifiers versus error codes.
// ---------------------------------------------------------------------------

/// The error registry abandoned hexadecimal `0x0NNN` codes because that
/// notation collided with the `stars-crypto` suite identifiers
/// (`docs/api/errors.md` §4.1). This test encodes that decision: every code
/// in the canonical §4.2 table is a decimal number, so a hexadecimal error
/// code can never return unnoticed.
#[test]
fn error_registry_codes_are_decimal_only() {
    let registry = section(
        ERRORS_DOC,
        "### 4.2 Registry (canonical)",
        "### 4.3 Diagnostics privacy",
    );
    let mut codes = Vec::new();
    for row in table_rows(registry) {
        let raw = row.first().expect("every §4.2 row has a Code cell");
        assert!(
            raw.chars().all(|c| c.is_ascii_digit()),
            "§4.2 code {:?} is not a plain decimal number; hexadecimal error \
             codes were retired because they collided with suite identifiers",
            raw
        );
        codes.push(raw.parse::<u16>().expect("a decimal code fits in a u16"));
    }
    assert!(
        codes.len() >= 100,
        "expected the canonical error registry, found {} codes",
        codes.len()
    );
    // The codes the negotiation failures map onto are present.
    assert!(codes.contains(&1002), "SUITE_UNSUPPORTED");
    assert!(codes.contains(&1003), "POLICY_FLOOR_REFUSED");
    assert!(codes.contains(&0), "OK");
    // No error code is written in hexadecimal anywhere in the table.
    assert!(
        !hex_literals(registry)
            .iter()
            .any(|literal| codes.contains(literal)),
        "§4.2 lists a hexadecimal code that aliases a decimal one"
    );
}

/// The suite identifiers that `docs/api/errors.md` §4.1 cites as the reason
/// hexadecimal error codes were retired must really be suite identifiers in
/// the code registry: the two documents have to agree about what collided.
#[test]
fn suite_ids_cited_by_the_error_doc_are_registered() {
    let rationale = section(
        ERRORS_DOC,
        "### 4.1 Wire representation and registry rules",
        "### 4.2 Registry (canonical)",
    );
    for cited in ["0x0101", "0x0201", "0x0301"] {
        assert!(
            rationale.contains(cited),
            "§4.1 no longer cites {cited} as a colliding suite identifier"
        );
        let value = u16::from_str_radix(&cited[2..], 16).expect("a four-digit hex literal");
        assert!(
            ALL_CONTEXTS
                .iter()
                .any(|context| lookup(*context, value).is_some()),
            "{cited} is cited as a suite identifier but is not registered"
        );
    }
    // The hexadecimal error-code scheme is documented as retired, not merely
    // unused (matched case-insensitively: the document opens the sentence
    // with a capital "Hexadecimal").
    let rationale_lower = rationale.to_ascii_lowercase();
    assert!(
        rationale_lower.contains("retired") && rationale_lower.contains("hexadecimal"),
        "§4.1 no longer records the retirement of hexadecimal error codes"
    );
}

/// No suite identifier the agility document writes may collide with a
/// canonical error code.
///
/// The agility document carries no numeric suite identifiers today — its
/// registry table names suites by algorithm and §9 records the encoding as
/// unfrozen — so this guard is dormant until identifiers are added to the
/// document, at which point it starts checking every `0xNNNN` literal in the
/// document against `docs/api/errors.md` §4.2.
#[test]
fn no_suite_id_literal_in_the_agility_doc_collides_with_an_error_code() {
    let codes = error_codes();
    for id in hex_literals(AGILITY_DOC) {
        assert!(
            !codes.contains(&id),
            "the agility document writes suite id {id:#06x}, which is also a \
             canonical error code"
        );
    }
    // The identifiers the error document cites as the collision must be suite
    // identifiers, never error codes.
    for cited in [0x0101, 0x0201, 0x0301] {
        assert!(
            !codes.contains(&cited),
            "error code {cited} collides with a suite identifier"
        );
        assert!(
            ALL_CONTEXTS
                .iter()
                .any(|context| lookup(*context, cited).is_some()),
            "suite id {cited:#06x} is not registered"
        );
    }
}

/// Pins the numeric overlap between the two identifier spaces.
///
/// Suite identifiers and error codes are independent `u16` spaces: a suite
/// identifier travels in a handshake or signature field, an error code inside
/// an `ERROR`/`TEARDOWN` envelope, and no code path compares one with the
/// other. They are therefore separated by field and by notation (hexadecimal
/// suite identifiers, decimal error codes) rather than by value, and one
/// value is currently shared: `SIG_ML_DSA_65` is `0x0401` = 1025, which is
/// also the decimal error code `AEAD_AUTH_FAILED`.
///
/// This test asserts that the overlap is exactly that one value, so any
/// change to either registry that widens it has to be reviewed here.
#[test]
fn suite_and_error_code_value_overlap_is_limited_to_the_known_collision() {
    let codes = error_codes();
    let mut overlaps: Vec<u16> = REGISTRY
        .iter()
        .map(|row| row.suite_id)
        .filter(|id| codes.contains(id))
        .collect();
    overlaps.sort_unstable();
    overlaps.dedup();
    assert_eq!(
        overlaps,
        vec![0x0401],
        "the suite-id / error-code overlap changed; review the identifier \
         spaces together"
    );
    // The shared value is the ML-DSA-65 suite and the AEAD failure code.
    let identity = lookup(Context::NodeIdentity, 0x0401).expect("ML-DSA-65 row");
    assert_eq!(identity.name, "ML-DSA-65");
    assert_eq!(identity.suite_id, SIG_ML_DSA_65);
    // Every other suite identifier is numerically distinct from every error
    // code, so the overlap cannot be mistaken for systematic aliasing.
    for row in REGISTRY {
        if row.suite_id == 0x0401 {
            continue;
        }
        assert!(
            !codes.contains(&row.suite_id),
            "{:?} (id {:#06x}) unexpectedly aliases an error code",
            row.name,
            row.suite_id
        );
    }
}
