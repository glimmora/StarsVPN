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
    use std::str::FromStr;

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
}
