//! Configuration loading and validation for stars-node.
//!
//! Status: PROPOSED (skeleton). The configuration schema matches
//! `node/config.example.toml` and the operator documentation
//! (docs/nodes/operations.md): role, listeners, private key directory, L1
//! RPC endpoint, directory service endpoint, metrics binding, and the
//! privacy-preserving log policy. Signed configuration distribution
//! (docs/architecture/control-plane.md §4.6) is M3 work; the skeleton
//! reads plain local TOML files only.
//!
//! Two validation stances are deliberately strong:
//!
//! * **Privacy defaults are enforced, not just defaulted:** a configuration
//!   that enables traffic, client-endpoint, or destination logging is
//!   REFUSED at load time (docs/nodes/operations.md; SPEC-CANON.md §4:
//!   logs are privacy-preserving by default and never contain browsing
//!   data, DNS activity, or client endpoints).
//! * **Keys never live in the repository:** `keys_dir` names a private,
//!   operator-owned directory (SPEC-CANON.md §10); this module never reads
//!   or writes key material — key management is M3 work
//!   (docs/cryptography/key-management.md).

use std::fmt;
use std::path::{Path, PathBuf};
use std::str::FromStr;

use serde_derive::{Deserialize, Serialize};

use crate::role::Role;

/// Node configuration, deserialized from TOML
/// (see `node/config.example.toml`).
///
/// Field semantics:
/// * `role` — which role this process runs; validated via [`Role::from_str`]
///   (case-insensitive), so `"entry"` and `"Entry"` are both accepted.
/// * `listen_addrs` — listener addresses for the data and control planes;
///   ports are candidate values until frozen.
/// * `keys_dir` — private key storage directory, outside the repository.
/// * `log_policy` — privacy-preserving logging rules; absent sections load
///   as all-safe defaults ([`LogPolicy::default`]).
/// * `l1_rpc_url` — JSON-RPC endpoint of the StarsVPN L1, used at setup and
///   for settlement reads only (never per packet, SPEC-CANON.md §4).
/// * `directory_endpoint` — signed directory service endpoint
///   (docs/nodes/discovery.md).
/// * `metrics_bind` — metrics listener, loopback by default
///   (docs/nodes/monitoring.md).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Config {
    /// Node role as a raw string; use [`Config::role`] for the parsed enum.
    pub role: String,
    /// Listener addresses (host:port).
    pub listen_addrs: Vec<String>,
    /// Private key storage directory (never inside the repository).
    pub keys_dir: PathBuf,
    /// Privacy-preserving logging policy.
    #[serde(default)]
    pub log_policy: LogPolicy,
    /// JSON-RPC endpoint of the StarsVPN L1 (Subnet-EVM).
    pub l1_rpc_url: String,
    /// Directory service endpoint for discovery snapshots.
    pub directory_endpoint: String,
    /// Metrics listener address.
    pub metrics_bind: String,
}

/// Privacy-preserving log policy.
///
/// The three logging switches exist so that a harmful configuration fails
/// with an explicit, policy-citing error instead of silently changing
/// behavior: enabling any of them refuses to load
/// ([`LogPolicy::validate`]). Absent keys load as `false` — the safe
/// default — per the "privacy-preserving defaults" requirement
/// (docs/nodes/operations.md).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LogPolicy {
    /// Log verbosity; the candidate set is trace, debug, info, warn, error
    /// (enforced by the M3 logging stack; the skeleton only rejects empty).
    #[serde(default = "default_log_level")]
    pub level: String,
    /// VPN traffic logging — must stay `false`; a `true` value refuses to
    /// load.
    #[serde(default)]
    pub traffic_logging: bool,
    /// Client endpoint logging — must stay `false`; a `true` value refuses
    /// to load.
    #[serde(default)]
    pub client_endpoint_logging: bool,
    /// Destination logging — must stay `false`; a `true` value refuses to
    /// load.
    #[serde(default)]
    pub destination_logging: bool,
}

fn default_log_level() -> String {
    "info".to_string()
}

impl Default for LogPolicy {
    fn default() -> Self {
        LogPolicy {
            level: default_log_level(),
            traffic_logging: false,
            client_endpoint_logging: false,
            destination_logging: false,
        }
    }
}

impl LogPolicy {
    /// Validates the policy. Rejects an empty level and every enabled
    /// privacy-violating logging switch (see module docs).
    pub fn validate(&self) -> Result<(), ConfigError> {
        if self.level.trim().is_empty() {
            return Err(ConfigError::Invalid(
                "log_policy.level must not be empty (candidate set: trace, debug, info, warn, error)"
                    .to_string(),
            ));
        }
        let mut refused: Vec<&str> = Vec::new();
        if self.traffic_logging {
            refused.push("traffic_logging");
        }
        if self.client_endpoint_logging {
            refused.push("client_endpoint_logging");
        }
        if self.destination_logging {
            refused.push("destination_logging");
        }
        if !refused.is_empty() {
            return Err(ConfigError::Invalid(format!(
                "privacy-violating log settings refused: {} — this node never logs VPN \
                 traffic, client endpoints, or destinations (docs/nodes/operations.md, \
                 SPEC-CANON.md §4)",
                refused.join(", ")
            )));
        }
        Ok(())
    }
}

/// Configuration loading and validation failures.
#[derive(Debug)]
pub enum ConfigError {
    /// The file could not be read.
    Io(std::io::Error),
    /// The TOML or the deserialized shape was malformed (missing or
    /// mistyped fields).
    Parse(String),
    /// The configuration parsed but violates a validation rule
    /// (unknown role, empty paths, or refused log settings).
    Invalid(String),
}

impl fmt::Display for ConfigError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ConfigError::Io(error) => write!(f, "configuration I/O error: {error}"),
            ConfigError::Parse(message) => write!(f, "configuration parse error: {message}"),
            ConfigError::Invalid(message) => write!(f, "configuration invalid: {message}"),
        }
    }
}

impl std::error::Error for ConfigError {}

impl Config {
    /// Loads and validates a configuration from a TOML file.
    pub fn load_from_file(path: &Path) -> Result<Config, ConfigError> {
        let contents = std::fs::read_to_string(path).map_err(ConfigError::Io)?;
        Config::load_from_str(&contents)
    }

    /// Loads and validates a configuration from a TOML string.
    pub fn load_from_str(contents: &str) -> Result<Config, ConfigError> {
        let config: Config =
            toml::from_str(contents).map_err(|error| ConfigError::Parse(error.to_string()))?;
        config.validate()?;
        Ok(config)
    }

    /// Parses and returns the configured role (case-insensitive).
    pub fn role(&self) -> Result<Role, ConfigError> {
        Role::from_str(&self.role).map_err(|error| {
            ConfigError::Invalid(format!(
                "unknown role: {} (expected one of: {})",
                error.input,
                Role::NAMES.join(", ")
            ))
        })
    }

    /// Validates every field (see module docs for the two strong stances).
    pub fn validate(&self) -> Result<(), ConfigError> {
        self.role()?;
        if self.keys_dir.as_os_str().is_empty() {
            return Err(ConfigError::Invalid(
                "keys_dir must not be empty — it names the private key storage directory, \
                 which lives outside the repository (SPEC-CANON.md §10)"
                    .to_string(),
            ));
        }
        if self.listen_addrs.is_empty() {
            return Err(ConfigError::Invalid(
                "listen_addrs must contain at least one address".to_string(),
            ));
        }
        if self.directory_endpoint.trim().is_empty() {
            return Err(ConfigError::Invalid(
                "directory_endpoint must not be empty".to_string(),
            ));
        }
        if self.l1_rpc_url.trim().is_empty() {
            return Err(ConfigError::Invalid(
                "l1_rpc_url must not be empty — the node verifies eligibility and escrow at \
                 setup against the L1 (never per packet, SPEC-CANON.md §4)"
                    .to_string(),
            ));
        }
        if self.metrics_bind.trim().is_empty() {
            return Err(ConfigError::Invalid(
                "metrics_bind must not be empty".to_string(),
            ));
        }
        self.log_policy.validate()?;
        Ok(())
    }

    /// Renders a non-secret operational summary for the startup banner.
    /// Contains paths and endpoints only — never key material, never
    /// traffic data.
    pub fn summary(&self) -> String {
        format!(
            "role: {}\nlisten_addrs: {}\nkeys_dir: {}\nl1_rpc_url: {}\n\
             directory_endpoint: {}\nmetrics_bind: {}\nlog level: {}",
            self.role,
            self.listen_addrs.join(", "),
            self.keys_dir.display(),
            self.l1_rpc_url,
            self.directory_endpoint,
            self.metrics_bind,
            self.log_policy.level,
        )
    }
}

#[cfg(test)]
mod tests {
    use super::{Config, ConfigError, LogPolicy};
    use crate::role::Role;
    use std::net::SocketAddr;
    use std::path::{Path, PathBuf};
    use std::str::FromStr;

    /// The shipped example, embedded at compile time so the test always
    /// exercises exactly the file an operator would copy. The relative path
    /// resolves from `node/crates/stars-node/src/` up to `node/`.
    const EXAMPLE_CONFIG: &str = include_str!("../../../config.example.toml");

    /// Every required top-level key of the schema, as one `key = value`
    /// line each, in the order of `config.example.toml`. `document_without`
    /// and `document_with` derive single-change variants from it.
    fn full_document() -> Vec<String> {
        [
            r#"role = "entry""#,
            r#"listen_addrs = ["127.0.0.1:9701"]"#,
            r#"keys_dir = "/var/lib/starsvpn/keys""#,
            r#"l1_rpc_url = "http://localhost:9650/ext/bc/starsvpn/rpc""#,
            r#"directory_endpoint = "https://directory.starsvpn.example/v1/snapshots""#,
            r#"metrics_bind = "127.0.0.1:9710""#,
        ]
        .map(str::to_string)
        .to_vec()
    }

    /// The full document with exactly one top-level key removed.
    fn document_without(field: &str) -> String {
        let prefix = format!("{field} =");
        let lines: Vec<String> = full_document()
            .into_iter()
            .filter(|line| !line.starts_with(prefix.as_str()))
            .collect();
        assert_eq!(
            lines.len(),
            full_document().len() - 1,
            "helper: `{field}` must be one of the top-level keys"
        );
        lines.join("\n") + "\n"
    }

    /// The full document with one top-level key replaced (appended when the
    /// key is not a top-level one), so a test can inject a single bad value.
    fn document_with(field: &str, value: &str) -> String {
        let prefix = format!("{field} =");
        let replacement = format!("{field} = {value}");
        let mut lines = full_document();
        match lines
            .iter_mut()
            .find(|line| line.starts_with(prefix.as_str()))
        {
            Some(line) => *line = replacement,
            None => lines.push(replacement),
        }
        lines.join("\n") + "\n"
    }

    /// Unique per-process path for a temporary fixture; the caller removes
    /// the file it created.
    fn unique_temp_path(tag: &str) -> PathBuf {
        std::env::temp_dir().join(format!(
            "stars-node-config-{tag}-{}.toml",
            std::process::id()
        ))
    }

    /// Asserts `result` is [`ConfigError::Invalid`] and returns its message.
    fn invalid_message(result: Result<Config, ConfigError>) -> String {
        match result {
            Err(ConfigError::Invalid(message)) => message,
            Err(other) => panic!("expected Invalid, got {other:?}"),
            Ok(config) => panic!("expected Invalid, got a loaded config: {config:?}"),
        }
    }

    /// A valid configuration body with the given role, keys_dir, and extra
    /// TOML appended (used to exercise overrides without duplicating the
    /// full file in every test).
    fn config_toml(role: &str, keys_dir: &str, extras: &str) -> String {
        format!(
            r#"role = "{role}"
listen_addrs = ["127.0.0.1:9701"]
keys_dir = "{keys_dir}"
l1_rpc_url = "http://localhost:9650/ext/bc/starsvpn/rpc"
directory_endpoint = "https://directory.starsvpn.example/v1/snapshots"
metrics_bind = "127.0.0.1:9710"

{extras}"#
        )
    }

    #[test]
    fn loads_valid_configuration_with_privacy_defaults() {
        // No [log_policy] section at all: every logging switch must load as
        // its safe default (privacy-preserving defaults).
        let config = Config::load_from_str(&config_toml("exit", "/var/lib/starsvpn/keys", ""))
            .expect("valid configuration");
        assert_eq!(config.role().expect("role parses"), Role::Exit);
        assert_eq!(config.listen_addrs, vec!["127.0.0.1:9701".to_string()]);
        assert_eq!(
            config.keys_dir,
            std::path::PathBuf::from("/var/lib/starsvpn/keys")
        );
        assert_eq!(config.log_policy.level, "info");
        assert!(!config.log_policy.traffic_logging);
        assert!(!config.log_policy.client_endpoint_logging);
        assert!(!config.log_policy.destination_logging);
        assert_eq!(
            config.l1_rpc_url,
            "http://localhost:9650/ext/bc/starsvpn/rpc"
        );
    }

    #[test]
    fn accepts_uppercase_role_names() {
        for (raw, expected) in [
            ("Entry", Role::Entry),
            ("MIDDLE", Role::Middle),
            ("Exit", Role::Exit),
        ] {
            let config = Config::load_from_str(&config_toml(raw, "/keys", ""))
                .expect("role spelling must not matter");
            assert_eq!(config.role().expect("role parses"), expected);
        }
    }

    #[test]
    fn rejects_unknown_role() {
        let error = Config::load_from_str(&config_toml("gateway", "/keys", ""))
            .expect_err("unknown roles are rejected");
        match &error {
            ConfigError::Invalid(message) => {
                assert!(message.contains("gateway"), "message: {message}");
                assert!(message.contains("entry"), "message: {message}");
            }
            other => panic!("expected Invalid, got {:?}", other),
        }
        // The role parser agrees on the same failure.
        assert!(Role::from_str("gateway").is_err());
    }

    #[test]
    fn rejects_empty_keys_dir() {
        let error = Config::load_from_str(&config_toml("entry", "", ""))
            .expect_err("empty keys_dir is rejected");
        match &error {
            ConfigError::Invalid(message) => {
                assert!(message.contains("keys_dir"), "message: {message}");
            }
            other => panic!("expected Invalid, got {:?}", other),
        }
    }

    #[test]
    fn rejects_empty_listen_addrs() {
        let raw = r#"role = "entry"
listen_addrs = []
keys_dir = "/var/lib/starsvpn/keys"
l1_rpc_url = "http://localhost:9650/ext/bc/starsvpn/rpc"
directory_endpoint = "https://directory.starsvpn.example/v1/snapshots"
metrics_bind = "127.0.0.1:9710"
"#;
        let error = Config::load_from_str(raw).expect_err("empty listen_addrs rejected");
        match &error {
            ConfigError::Invalid(message) => {
                assert!(message.contains("listen_addrs"), "message: {message}");
            }
            other => panic!("expected Invalid, got {:?}", other),
        }
    }

    #[test]
    fn refuses_privacy_violating_log_settings() {
        // Each of the three switches alone refuses the configuration.
        for refused in [
            "traffic_logging",
            "client_endpoint_logging",
            "destination_logging",
        ] {
            let extras = format!("[log_policy]\nlevel = \"info\"\n{refused} = true\n");
            let error = Config::load_from_str(&config_toml("entry", "/keys", &extras))
                .expect_err("privacy-violating log settings must refuse to load");
            match &error {
                ConfigError::Invalid(message) => {
                    assert!(message.contains(refused), "message: {message}");
                    assert!(message.contains("privacy"), "message: {message}");
                }
                other => panic!("expected Invalid, got {:?}", other),
            }
        }
        // The explicit all-safe policy loads.
        let safe = "[log_policy]\nlevel = \"warn\"\ntraffic_logging = false\n\
                    client_endpoint_logging = false\ndestination_logging = false\n";
        let config =
            Config::load_from_str(&config_toml("entry", "/keys", safe)).expect("safe policy");
        assert_eq!(config.log_policy.level, "warn");
    }

    #[test]
    fn log_policy_level_defaults_when_section_is_partial() {
        // The section exists but the level key is absent: default "info".
        let extras = "[log_policy]\ntraffic_logging = false\n";
        let config = Config::load_from_str(&config_toml("entry", "/keys", extras))
            .expect("partial log policy loads with defaults");
        assert_eq!(config.log_policy.level, "info");
        assert!(!config.log_policy.destination_logging);
        // And the derived default matches the safe document defaults.
        assert_eq!(LogPolicy::default(), config.log_policy);
    }

    #[test]
    fn rejects_missing_required_field() {
        // directory_endpoint absent: the TOML parses as TOML but the
        // configuration shape fails — a Parse error, not an Invalid one.
        let missing = r#"role = "entry"
listen_addrs = ["127.0.0.1:9701"]
keys_dir = "/var/lib/starsvpn/keys"
l1_rpc_url = "http://localhost:9650/ext/bc/starsvpn/rpc"
metrics_bind = "127.0.0.1:9710"
"#;
        match Config::load_from_str(missing) {
            Err(ConfigError::Parse(_)) => {}
            other => panic!("expected Parse, got {:?}", other),
        }
    }

    #[test]
    fn rejects_malformed_toml() {
        match Config::load_from_str("this is not a toml document at all") {
            Err(ConfigError::Parse(_)) => {}
            other => panic!("expected Parse, got {:?}", other),
        }
    }

    #[test]
    fn summary_reports_effective_role_and_endpoints() {
        let config = Config::load_from_str(&config_toml("entry", "/var/lib/starsvpn/keys", ""))
            .expect("valid configuration");
        let rendered = config.summary();
        assert!(rendered.contains("entry"), "summary: {rendered}");
        assert!(rendered.contains("127.0.0.1:9710"), "summary: {rendered}");
        assert!(
            rendered.contains("http://localhost:9650/ext/bc/starsvpn/rpc"),
            "summary: {rendered}"
        );
        assert!(
            !rendered.contains("true"),
            "summary leaks flags: {rendered}"
        );
    }

    // ------------------------------------------------------------------
    // Shipped example file
    // ------------------------------------------------------------------

    #[test]
    fn example_config_parses_with_every_documented_default() {
        let config = Config::load_from_str(EXAMPLE_CONFIG).expect("shipped example must load");
        assert_eq!(config.role, "entry");
        assert_eq!(config.role().expect("role parses"), Role::Entry);
        assert_eq!(config.listen_addrs, ["0.0.0.0:9701", "127.0.0.1:9702"]);
        assert_eq!(config.keys_dir, PathBuf::from("/var/lib/starsvpn/keys"));
        assert_eq!(
            config.l1_rpc_url,
            "http://localhost:9650/ext/bc/starsvpn/rpc"
        );
        assert_eq!(
            config.directory_endpoint,
            "https://directory.starsvpn.example/v1/snapshots"
        );
        assert_eq!(config.metrics_bind, "127.0.0.1:9710");
        // The explicit [log_policy] section equals the safe defaults.
        assert_eq!(config.log_policy, LogPolicy::default());
        assert_eq!(config.log_policy.level, "info");
        // Every documented listener is a well-formed socket address.
        for addr in config
            .listen_addrs
            .iter()
            .chain(std::iter::once(&config.metrics_bind))
        {
            addr.parse::<SocketAddr>()
                .unwrap_or_else(|error| panic!("{addr} must be a socket address: {error}"));
        }
        // Both listeners appear in the operational summary.
        let summary = config.summary();
        assert!(
            summary.contains("0.0.0.0:9701, 127.0.0.1:9702"),
            "summary: {summary}"
        );
        // The same file also loads through the file API. `CARGO_MANIFEST_DIR`
        // is `node/crates/stars-node`, so the example sits two levels up
        // (one level less than the `include_str!` path, which starts in src/).
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../config.example.toml");
        let from_file = Config::load_from_file(&path).expect("example loads from disk");
        assert_eq!(from_file, config);
    }

    // ------------------------------------------------------------------
    // Required fields and typed errors
    // ------------------------------------------------------------------

    #[test]
    fn every_required_field_is_required() {
        for field in [
            "role",
            "listen_addrs",
            "keys_dir",
            "l1_rpc_url",
            "directory_endpoint",
            "metrics_bind",
        ] {
            let result = Config::load_from_str(&document_without(field));
            match &result {
                Err(ConfigError::Parse(message)) => {
                    assert!(message.contains("missing field"), "{field}: {message}");
                    assert!(message.contains(field), "{field}: {message}");
                }
                Err(other) => panic!("{field}: expected Parse, got {other:?}"),
                Ok(config) => panic!("{field}: loaded without it: {config:?}"),
            }
        }
        // An empty document is missing the first required field, so it is a
        // Parse error too (not an Invalid one: nothing was validated).
        let error = Config::load_from_str("").expect_err("empty document must not load");
        assert!(matches!(error, ConfigError::Parse(_)), "got {error:?}");
    }

    #[test]
    fn mistyped_fields_are_parse_errors() {
        for (field, value) in [
            ("role", "42"),
            ("listen_addrs", "\"127.0.0.1:9701\""),
            ("keys_dir", "1"),
            ("log_policy", "\"none\""),
        ] {
            let result = Config::load_from_str(&document_with(field, value));
            match &result {
                Err(ConfigError::Parse(message)) => {
                    assert!(message.contains(field), "{field}: {message}");
                }
                Err(other) => panic!("{field}: expected Parse, got {other:?}"),
                Ok(config) => panic!("{field}: loaded with a bad type: {config:?}"),
            }
        }
        // A boolean switch given a non-boolean is a Parse error as well.
        let extras = "[log_policy]\nlevel = \"info\"\ntraffic_logging = \"yes\"\n";
        let error = Config::load_from_str(&config_toml("entry", "/keys", extras))
            .expect_err("string-typed flag must not load");
        assert!(matches!(error, ConfigError::Parse(_)), "got {error:?}");
    }

    #[test]
    fn missing_file_is_an_io_error() {
        let path = unique_temp_path("missing-file");
        assert!(!path.exists(), "fixture must not pre-exist");
        let error = Config::load_from_file(&path).expect_err("missing file must fail");
        assert!(
            matches!(error, ConfigError::Io(_)),
            "expected Io, got {error:?}"
        );
        assert!(
            error.to_string().starts_with("configuration I/O error"),
            "{error}"
        );
        assert!(!path.exists(), "loading must never create the file");
    }

    #[test]
    fn load_from_file_reads_a_written_document() {
        let path = unique_temp_path("written-file");
        std::fs::write(&path, config_toml("middle", "/keys", "")).expect("write fixture");
        let result = Config::load_from_file(&path);
        std::fs::remove_file(&path).expect("remove fixture");
        let config = result.expect("written document loads");
        assert_eq!(config.role().expect("role parses"), Role::Middle);
        assert_eq!(config.keys_dir, PathBuf::from("/keys"));
    }

    #[test]
    fn config_error_display_names_each_failure_kind() {
        let io = ConfigError::Io(std::io::Error::new(std::io::ErrorKind::NotFound, "gone"));
        assert_eq!(io.to_string(), "configuration I/O error: gone");
        assert_eq!(
            ConfigError::Parse("bad".to_string()).to_string(),
            "configuration parse error: bad"
        );
        assert_eq!(
            ConfigError::Invalid("no".to_string()).to_string(),
            "configuration invalid: no"
        );
        // The error type is boxable as a std::error::Error.
        let boxed: Box<dyn std::error::Error> = Box::new(io);
        assert!(boxed.to_string().starts_with("configuration I/O error"));
    }

    // ------------------------------------------------------------------
    // TOML parser behaviour
    // ------------------------------------------------------------------

    #[test]
    fn duplicate_keys_are_rejected_by_the_toml_parser() {
        // Same key twice at the document root.
        let duplicated = format!("{}role = \"exit\"\n", config_toml("entry", "/keys", ""));
        let result = Config::load_from_str(&duplicated);
        match &result {
            Err(ConfigError::Parse(message)) => {
                assert!(message.contains("duplicate"), "{message}");
                assert!(message.contains("role"), "{message}");
            }
            other => panic!("expected Parse, got {other:?}"),
        }
        // Same key twice inside a table.
        let extras = "[log_policy]\nlevel = \"info\"\nlevel = \"debug\"\n";
        let result = Config::load_from_str(&config_toml("entry", "/keys", extras));
        match &result {
            Err(ConfigError::Parse(message)) => {
                assert!(message.contains("duplicate"), "{message}");
            }
            other => panic!("expected Parse, got {other:?}"),
        }
    }

    #[test]
    fn unknown_fields_are_ignored_for_forward_compatibility() {
        // `Config` does NOT use `#[serde(deny_unknown_fields)]`, so unknown
        // keys are ignored: an older binary can read a newer operator file.
        // This test pins that behaviour; flip it to assert rejection if the
        // schema is ever frozen. Note the consequence: `max_hops` is not a
        // node setting in this skeleton (the 2..=3 hop rule is a circuit
        // construction policy), so even an out-of-range value such as 99 is
        // silently dropped rather than rejected (reported gap).
        let extras = "max_hops = 99\nfuture_section = { enabled = true }\n\
                      [log_policy]\nlevel = \"info\"\nunknown_log_key = 1\n";
        let config = Config::load_from_str(&config_toml("entry", "/keys", extras))
            .expect("unknown keys are ignored");
        let summary = config.summary();
        assert!(!summary.contains("max_hops"), "summary: {summary}");
        assert!(!summary.contains("future_section"), "summary: {summary}");
        assert!(!summary.contains("unknown_log_key"), "summary: {summary}");
        assert_eq!(config.log_policy, LogPolicy::default());
    }

    // ------------------------------------------------------------------
    // Role
    // ------------------------------------------------------------------

    #[test]
    fn every_documented_role_name_loads() {
        for (raw, expected) in [
            ("entry", Role::Entry),
            ("Entry", Role::Entry),
            ("middle", Role::Middle),
            ("MIDDLE", Role::Middle),
            ("exit", Role::Exit),
            ("eXiT", Role::Exit),
        ] {
            let config = Config::load_from_str(&config_toml(raw, "/keys", ""))
                .unwrap_or_else(|error| panic!("role `{raw}` must load: {error}"));
            let parsed = config
                .role()
                .unwrap_or_else(|error| panic!("role `{raw}` must parse: {error}"));
            assert_eq!(parsed, expected, "role `{raw}`");
            // The raw string is preserved verbatim for the banner.
            assert_eq!(config.role, raw);
        }
        // The documented list covers every enum variant, in order.
        let parsed: Vec<Role> = Role::NAMES
            .iter()
            .map(|name| name.parse().expect("documented name parses"))
            .collect();
        assert_eq!(parsed, [Role::Entry, Role::Middle, Role::Exit]);
    }

    #[test]
    fn rejects_whitespace_only_role_as_invalid() {
        // The role parser trims before matching, so a blank role is an
        // unknown role (Invalid), not a parse failure.
        let message = invalid_message(Config::load_from_str(&config_toml("   ", "/keys", "")));
        assert!(message.contains("unknown role"), "{message}");
    }

    #[test]
    fn role_error_quotes_input_verbatim_and_lists_valid_names() {
        let error = Config::load_from_str(&config_toml("Gateway", "/keys", ""))
            .expect_err("unknown role must not load");
        match &error {
            ConfigError::Invalid(message) => {
                assert!(message.contains("Gateway"), "{message}");
                assert!(message.contains("entry, middle, exit"), "{message}");
            }
            other => panic!("expected Invalid, got {other:?}"),
        }
        // The operator-facing text is stable.
        assert_eq!(
            error.to_string(),
            "configuration invalid: unknown role: Gateway (expected one of: entry, middle, exit)"
        );
    }

    // ------------------------------------------------------------------
    // Paths and endpoints
    // ------------------------------------------------------------------

    #[test]
    fn relative_keys_dir_is_accepted() {
        // Validation only rejects an empty path; a relative path is kept as
        // given and resolved against the process working directory later.
        let config = Config::load_from_str(&config_toml("entry", "keys", ""))
            .expect("relative keys_dir loads");
        assert_eq!(config.keys_dir, PathBuf::from("keys"));
        assert!(config.keys_dir.is_relative());
    }

    #[test]
    fn whitespace_only_keys_dir_is_accepted_gap() {
        // KNOWN GAP (reported): `validate` checks `is_empty()` only, so a
        // blank path loads. Replace with a rejection assertion once the
        // check is tightened to `trim().is_empty()`.
        let config = Config::load_from_str(&config_toml("entry", "   ", ""))
            .expect("blank keys_dir is currently accepted (gap)");
        assert_eq!(config.keys_dir, PathBuf::from("   "));
    }

    #[test]
    fn keys_dir_is_not_stat_ed_so_a_regular_file_is_accepted_gap() {
        // KNOWN GAP (reported): validation never touches the filesystem, so
        // a keys_dir naming an existing regular file passes. Key management
        // (M3) must create/verify the directory before any key is written.
        let path = unique_temp_path("keys-dir-is-a-file");
        std::fs::write(&path, b"not a directory").expect("write fixture");
        let raw = path.to_str().expect("temp path is UTF-8");
        let result = Config::load_from_str(&config_toml("entry", raw, ""));
        std::fs::remove_file(&path).expect("remove fixture");
        let config = result.expect("a file path is currently accepted (gap)");
        assert_eq!(config.keys_dir, path);
    }

    #[test]
    fn rejects_blank_endpoints_and_metrics_bind() {
        for field in ["l1_rpc_url", "directory_endpoint", "metrics_bind"] {
            let result = Config::load_from_str(&document_with(field, "\"   \""));
            let message = invalid_message(result);
            assert!(message.contains(field), "{field}: {message}");
            assert!(message.contains("must not be empty"), "{field}: {message}");
        }
    }

    #[test]
    fn listen_addrs_are_opaque_strings_until_listener_validation_lands() {
        // KNOWN GAP (reported): entries are stored verbatim and never parsed
        // as `SocketAddr`, so port 0, port 65536, an empty string, and plain
        // text all load. This pins the current behaviour so the gap stays
        // visible; replace the loop with rejection assertions when the M3
        // listener work adds address validation.
        for addr in ["not-a-socket-addr", "0.0.0.0:0", "0.0.0.0:65536", ""] {
            let raw = document_with("listen_addrs", &format!("[\"{addr}\"]"));
            let config = Config::load_from_str(&raw)
                .unwrap_or_else(|error| panic!("`{addr}` is currently accepted (gap): {error}"));
            assert_eq!(config.listen_addrs, [addr]);
        }
        // A well-formed address is preserved verbatim.
        let raw = document_with("listen_addrs", "[\"127.0.0.1:9701\"]");
        let config = Config::load_from_str(&raw).expect("well-formed listener loads");
        assert_eq!(config.listen_addrs, ["127.0.0.1:9701"]);
        "127.0.0.1:9701"
            .parse::<SocketAddr>()
            .expect("the stored text is a valid socket address");
    }

    // ------------------------------------------------------------------
    // Log policy
    // ------------------------------------------------------------------

    #[test]
    fn rejects_empty_or_whitespace_log_level() {
        for level in ["", "   "] {
            let extras = format!("[log_policy]\nlevel = \"{level}\"\n");
            let result = Config::load_from_str(&config_toml("entry", "/keys", &extras));
            let message = invalid_message(result);
            assert!(message.contains("log_policy.level"), "{level:?}: {message}");
        }
    }

    #[test]
    fn log_level_candidate_set_is_not_enforced_yet_gap() {
        // KNOWN GAP (reported): any non-empty level string loads; restricting
        // to trace|debug|info|warn|error is left to the M3 logging stack
        // (see the doc comment on `LogPolicy::level`).
        let extras = "[log_policy]\nlevel = \"verbose\"\n";
        let config = Config::load_from_str(&config_toml("entry", "/keys", extras))
            .expect("unknown level is currently accepted (gap)");
        assert_eq!(config.log_policy.level, "verbose");
    }

    #[test]
    fn all_refused_switches_are_named_in_one_error_in_order() {
        let extras = "[log_policy]\nlevel = \"info\"\ntraffic_logging = true\n\
                    client_endpoint_logging = true\ndestination_logging = true\n";
        let result = Config::load_from_str(&config_toml("entry", "/keys", extras));
        let message = invalid_message(result);
        let mut previous = None;
        for name in [
            "traffic_logging",
            "client_endpoint_logging",
            "destination_logging",
        ] {
            let position = message
                .find(name)
                .unwrap_or_else(|| panic!("{name} missing from: {message}"));
            if let Some(previous) = previous {
                assert!(previous < position, "order changed: {message}");
            }
            previous = Some(position);
        }
    }

    #[test]
    fn log_policy_validate_is_usable_directly() {
        assert!(LogPolicy::default().validate().is_ok());
        let mut policy = LogPolicy {
            destination_logging: true,
            ..LogPolicy::default()
        };
        match policy.validate().expect_err("refused switch must fail") {
            ConfigError::Invalid(message) => {
                assert!(message.contains("destination_logging"), "{message}");
                assert!(message.contains("privacy"), "{message}");
            }
            other => panic!("expected Invalid, got {other:?}"),
        }
        // Level validation runs before the switch check.
        policy.level = String::new();
        match policy.validate().expect_err("empty level must fail") {
            ConfigError::Invalid(message) => {
                assert!(message.contains("level"), "{message}");
            }
            other => panic!("expected Invalid, got {other:?}"),
        }
    }

    // ------------------------------------------------------------------
    // Round trip
    // ------------------------------------------------------------------

    #[test]
    fn serialize_parse_round_trip_is_identity() {
        let original = Config::load_from_str(EXAMPLE_CONFIG).expect("example loads");
        let serialized = toml::to_string(&original).expect("config serializes");
        let reparsed = Config::load_from_str(&serialized).expect("serialized config parses back");
        assert_eq!(reparsed, original);
        // Serialization is stable: a second pass yields the same text.
        assert_eq!(
            toml::to_string(&reparsed).expect("re-serializes"),
            serialized
        );
        // The serialized form keeps every privacy switch disabled.
        for flag in [
            "traffic_logging",
            "client_endpoint_logging",
            "destination_logging",
        ] {
            assert!(
                !serialized.contains(&format!("{flag} = true")),
                "{serialized}"
            );
            assert!(
                serialized.contains(&format!("{flag} = false")),
                "{serialized}"
            );
        }
        // A config with a non-default (but safe) policy round-trips too.
        let extras = "[log_policy]\nlevel = \"warn\"\n";
        let custom = Config::load_from_str(&config_toml("exit", "/keys", extras))
            .expect("custom policy loads");
        let custom_text = toml::to_string(&custom).expect("custom serializes");
        assert_eq!(
            Config::load_from_str(&custom_text).expect("custom parses back"),
            custom
        );
    }
}
