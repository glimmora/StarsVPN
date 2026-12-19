//! Node roles for stars-node (SPEC-CANON.md §4).
//!
//! The StarsVPN data plane separates three node roles with explicit
//! knowledge boundaries. One process runs one role; combined operators run
//! one process per role with strict process, key, listener, and record
//! isolation (docs/nodes/overview.md §4.1, master spec §35).
//!
//! **Mandatory honest claim** (SPEC-CANON.md §6): the role boundaries below
//! are *design goals, not unconditional guarantees* — collusion between
//! roles and a global passive adversary degrade them, and multi-hop VPN
//! does not guarantee anonymity against a global passive adversary.

use std::fmt;
use std::str::FromStr;

/// The role this node process runs as. Role selection is configuration,
/// not compilation (docs/nodes/overview.md §4.1); the binary never
/// performs consensus.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Role {
    /// First hop the client connects to.
    ///
    /// **Knowledge boundary (design goal):** the entry node sees the client
    /// network endpoint and timing/volume toward the middle hop. It must
    /// not learn the destination, the content, or the full route
    /// (docs/nodes/entry.md).
    Entry,
    /// Relay hop between entry and exit.
    ///
    /// **Knowledge boundary (design goal):** the middle node sees adjacent
    /// hops only (previous and next hop addresses, plus timing/volume
    /// between them). It must not learn the client endpoint, the
    /// destination, or the content (docs/nodes/middle.md).
    Middle,
    /// Last hop, delivering traffic to destinations.
    ///
    /// **Knowledge boundary (design goal):** the exit node sees the
    /// destination and any traffic the client does not protect end-to-end.
    /// It must not learn the client endpoint, the full route, or other
    /// circuits (docs/nodes/exit.md). The exit role carries the heaviest
    /// abuse-handling and stake obligations.
    Exit,
}

impl Role {
    /// Canonical lowercase names, in entry, middle, exit order. Used by
    /// `--help` output and error messages; one shared list prevents drift
    /// between the parser and the documentation.
    pub const NAMES: [&'static str; 3] = ["entry", "middle", "exit"];

    /// Canonical lowercase name of this role (also its `Display` form).
    pub fn name(&self) -> &'static str {
        match self {
            Role::Entry => "entry",
            Role::Middle => "middle",
            Role::Exit => "exit",
        }
    }
}

impl fmt::Display for Role {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.name())
    }
}

/// Error produced when a string is not a node role name.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParseRoleError {
    /// The rejected input, kept verbatim for the operator-facing message.
    pub input: String,
}

impl fmt::Display for ParseRoleError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            f,
            "unknown node role: {} (expected one of: {})",
            self.input,
            Role::NAMES.join(", ")
        )
    }
}

impl std::error::Error for ParseRoleError {}

impl FromStr for Role {
    type Err = ParseRoleError;

    /// Parses a role name, case-insensitively (and tolerant of surrounding
    /// whitespace) so `entry`, `Entry`, and `ENTRY` all select the entry
    /// role. Every other input fails with [`ParseRoleError`] — the node
    /// never guesses a role (fail-closed parsing per
    /// docs/cryptography/protocol-versioning.md §4.5).
    fn from_str(s: &str) -> Result<Role, ParseRoleError> {
        match s.trim().to_ascii_lowercase().as_str() {
            "entry" => Ok(Role::Entry),
            "middle" => Ok(Role::Middle),
            "exit" => Ok(Role::Exit),
            _ => Err(ParseRoleError {
                input: s.to_string(),
            }),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{ParseRoleError, Role};
    use std::str::FromStr;

    #[test]
    fn displays_lowercase_names() {
        assert_eq!(Role::Entry.to_string(), "entry");
        assert_eq!(Role::Middle.to_string(), "middle");
        assert_eq!(Role::Exit.to_string(), "exit");
        assert_eq!(Role::Entry.name(), "entry");
    }

    #[test]
    fn parses_case_insensitively() {
        assert_eq!(Role::from_str("entry"), Ok(Role::Entry));
        assert_eq!(Role::from_str("Entry"), Ok(Role::Entry));
        assert_eq!(Role::from_str("ENTRY"), Ok(Role::Entry));
        assert_eq!(Role::from_str("middle"), Ok(Role::Middle));
        assert_eq!(Role::from_str("MIDDLE"), Ok(Role::Middle));
        assert_eq!(Role::from_str("Exit"), Ok(Role::Exit));
        assert_eq!(Role::from_str("exit"), Ok(Role::Exit));
        // Surrounding whitespace is tolerated.
        assert_eq!(Role::from_str("  exit "), Ok(Role::Exit));
    }

    #[test]
    fn parse_roundtrips_every_documented_name() {
        for name in Role::NAMES {
            let role = Role::from_str(name).expect("documented names must parse");
            assert_eq!(role.name(), name);
        }
        // Also via the std .parse() surface.
        let parsed: Role = "middle".parse().expect("parse surface must work");
        assert_eq!(parsed, Role::Middle);
    }

    #[test]
    fn rejects_unknown_roles_with_verbatim_input() {
        for bad in ["", "gateway", "relayer", "entry-exit", "validator"] {
            let error = Role::from_str(bad).expect_err("must be rejected");
            assert_eq!(
                error,
                ParseRoleError {
                    input: bad.to_string()
                }
            );
            // Operator-facing message names the input and the valid set.
            let rendered = error.to_string();
            assert!(rendered.contains(bad), "message: {rendered}");
            assert!(rendered.contains("entry"), "message: {rendered}");
            assert!(rendered.contains("middle"), "message: {rendered}");
            assert!(rendered.contains("exit"), "message: {rendered}");
        }
        // Whitespace-only input is rejected too.
        assert!(Role::from_str("   ").is_err());
    }

    #[test]
    fn names_list_covers_all_variants_in_order() {
        assert_eq!(Role::NAMES, ["entry", "middle", "exit"]);
    }
}
