//! stars-node — the StarsVPN VPN node binary (skeleton).
//!
//! **Status: PROPOSED (skeleton)** — per SPEC-CANON.md §0. What the
//! skeleton actually does today:
//!
//! 1. parse `--config <path>` and `--role <role>` from the command line;
//! 2. load and validate the TOML configuration (see
//!    `node/config.example.toml` and `config.rs`);
//! 3. print an honest banner: versions, effective role, seams, and the
//!    loaded (non-secret) configuration summary;
//! 4. idle in a loop that does nothing harmful, and stop gracefully when
//!    stdin closes (Enter / EOF).
//!
//! What is deliberately NOT here (milestone M3, Phases 8–11,
//! docs/ROADMAP.md): the data-plane UDP listener and onion forwarding, the
//! control-plane listener with the hybrid X25519 + ML-KEM-768 handshake, the
//! metrics server, the logging stack (honoring `log_policy.level`), the
//! provider heartbeat to the directory, and real signal handling. The
//! crypto seams those pieces need live in `stars-crypto` (traits + candidate
//! registry rows); no post-quantum cryptography is implemented anywhere in
//! this workspace, and nothing in the banner may claim otherwise.
//!
//! ## Ctrl-C / shutdown (std-only skeleton)
//!
//! The standard library has no signal-handling API. The OS default for
//! SIGINT therefore terminates this process immediately — harmless for the
//! skeleton, which holds no listeners, no circuits, and no persistent
//! state. The graceful std-only stop path is stdin (Enter or EOF). Real
//! signal handling with orderly circuit teardown — per-hop key erasure and
//! exactly-once receipt emission per docs/nodes/recovery.md and
//! docs/architecture/data-plane.md §4.1 — lands with the M3 runtime
//! decision (async vs sync threading model), not before.

mod config;
mod role;

use std::path::PathBuf;
use std::str::FromStr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use crate::config::Config;
use crate::role::Role;

/// Version of this binary, injected by cargo from the workspace version.
const NODE_VERSION: &str = env!("CARGO_PKG_VERSION");

fn main() {
    if let Err(error) = run() {
        eprintln!("stars-node: {error}");
        std::process::exit(1);
    }
}

/// The skeleton runtime: arguments → configuration → banner → idle loop.
fn run() -> Result<(), String> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let cli = parse_args(&args)?;

    let mut config = Config::load_from_file(&cli.config_path).map_err(|error| {
        format!(
            "cannot load configuration from {}: {error}",
            cli.config_path.display()
        )
    })?;
    if let Some(override_role) = cli.role_override {
        config.role = override_role.name().to_string();
    }
    let role = config.role().map_err(|error| error.to_string())?;

    println!("stars-node {NODE_VERSION} — StarsVPN VPN node (skeleton)");
    println!("role: {role}");
    println!("configuration file: {}", cli.config_path.display());
    println!(
        "data-plane packet format: v{} (stars-wire)",
        stars_wire::PROTOCOL_VERSION
    );
    println!(
        "control-plane protocol: v{} (stars-proto)",
        stars_proto::PROTOCOL_VERSION
    );
    println!(
        "key establishment seam: {} — integration lands in milestone M3",
        stars_crypto::kem::KemSuite::X25519PlusMlKem768.name()
    );
    println!(
        "node identity seam: {} — integration lands in milestone M3",
        stars_crypto::sig::SigSuite::MlDsa65.name()
    );
    println!(
        "post-quantum cryptography is NOT implemented in this skeleton; \
         the seams are defined in stars-crypto (docs/ROADMAP.md, milestone M3)"
    );
    println!("loaded configuration (no secrets):");
    for line in config.summary().lines() {
        println!("  {line}");
    }
    println!();
    println!(
        "idle skeleton loop running (nothing is served yet); \
         press Enter or send EOF to stop"
    );

    let stop = AtomicBool::new(false);
    std::thread::scope(|scope| {
        // Ctrl-C: std has no signal API; see the module-level comment for
        // the documented behavior and the M3 signal-handling plan.
        let _stdin_watcher = scope.spawn(|| {
            let mut line = String::new();
            let _ = std::io::stdin().read_line(&mut line);
            stop.store(true, Ordering::SeqCst);
        });
        while !stop.load(Ordering::SeqCst) {
            // M3 fills this loop with the data-plane socket, the
            // control-plane listener, heartbeat timers, and the metrics
            // server. The skeleton deliberately does nothing: an idle
            // process cannot leak, log, or misroute traffic.
            std::thread::sleep(Duration::from_secs(1));
        }
    });
    println!("graceful shutdown complete");
    Ok(())
}

/// Parsed command line.
#[derive(Debug)]
struct Cli {
    config_path: PathBuf,
    role_override: Option<Role>,
}

/// Parses `--config <path>` and `--role <role>`; unknown arguments and
/// missing values fail with a message instead of guessing. `--role` is
/// validated case-insensitively via [`Role::from_str`].
fn parse_args(args: &[String]) -> Result<Cli, String> {
    let mut config_path: Option<PathBuf> = None;
    let mut role_override: Option<Role> = None;
    let mut index = 0;
    while index < args.len() {
        let arg = args[index].as_str();
        match arg {
            "--config" => {
                index += 1;
                let value = args
                    .get(index)
                    .ok_or_else(|| "missing path after --config".to_string())?;
                config_path = Some(PathBuf::from(value));
            }
            "--role" => {
                index += 1;
                let value = args
                    .get(index)
                    .ok_or_else(|| "missing role after --role".to_string())?;
                let parsed = Role::from_str(value).map_err(|error| error.to_string())?;
                role_override = Some(parsed);
            }
            "--help" => {
                print_usage();
                std::process::exit(0);
            }
            unknown => return Err(format!("unknown argument: {unknown}")),
        }
        index += 1;
    }
    let config_path = config_path.unwrap_or_else(|| PathBuf::from("config.toml"));
    Ok(Cli {
        config_path,
        role_override,
    })
}

/// Operator-facing usage text for `--help`.
fn print_usage() {
    println!("stars-node {NODE_VERSION} — StarsVPN VPN node (skeleton)");
    println!();
    println!("usage: stars-node [--config <path>] [--role <role>]");
    println!();
    println!("  --config <path>  path to the TOML configuration file");
    println!("                    default: config.toml in the working directory");
    println!("  --role <role>    override the role from the configuration file;");
    println!("                    one of:");
    for name in Role::NAMES {
        println!("                      {name}");
    }
    println!();
    println!("configuration reference: node/config.example.toml");
    println!("role knowledge boundaries: docs/nodes/overview.md §4.2 (SPEC-CANON.md §4)");
    println!("status: skeleton — no listeners, no cryptography (docs/ROADMAP.md, milestone M3)");
}

#[cfg(test)]
mod tests {
    use super::{parse_args, Cli};
    use crate::config::Config;
    use crate::role::Role;
    use std::path::PathBuf;
    use std::str::FromStr;

    fn arg(list: &[&str]) -> Vec<String> {
        list.iter().map(|item| item.to_string()).collect()
    }

    #[test]
    fn parses_config_and_role_flags() {
        let cli = parse_args(&arg(&[
            "--config",
            "/etc/starsvpn/config.toml",
            "--role",
            "Exit",
        ]))
        .expect("flags parse");
        assert_eq!(cli.config_path, PathBuf::from("/etc/starsvpn/config.toml"));
        assert_eq!(cli.role_override, Some(Role::Exit));
    }

    #[test]
    fn defaults_to_config_toml_without_override() {
        let cli = parse_args(&[]).expect("no arguments parse");
        assert_eq!(cli.config_path, PathBuf::from("config.toml"));
        assert_eq!(cli.role_override, None);
    }

    #[test]
    fn role_override_is_case_insensitive() {
        let cli = parse_args(&arg(&["--role", "ENTRY"])).expect("role parses");
        assert_eq!(cli.role_override, Some(Role::Entry));
        let cli = parse_args(&arg(&["--role", "Middle"])).expect("role parses");
        assert_eq!(cli.role_override, Some(Role::Middle));
    }

    #[test]
    fn rejects_unknown_argument() {
        let error = parse_args(&arg(&["--verbose"])).expect_err("unknown argument rejected");
        assert!(error.contains("--verbose"), "message: {error}");
    }

    #[test]
    fn rejects_missing_flag_values() {
        assert!(parse_args(&arg(&["--config"])).is_err());
        assert!(parse_args(&arg(&["--role"])).is_err());
    }

    #[test]
    fn rejects_invalid_role_value() {
        assert!(parse_args(&arg(&["--role", "gateway"])).is_err());
    }

    #[test]
    fn cli_fields_hold_what_was_parsed() {
        let cli = Cli {
            config_path: PathBuf::from("/tmp/node.toml"),
            role_override: Some(Role::Exit),
        };
        assert_eq!(cli.config_path, PathBuf::from("/tmp/node.toml"));
        assert_eq!(cli.role_override, Some(Role::Exit));
    }

    // Cross-crate smoke checks: these exercise the workspace wiring (the
    // binary's path dependencies) with the real crate APIs. Deep behavioral
    // coverage lives in each crate's own tests.

    #[test]
    fn wire_header_roundtrips_through_workspace_crate() {
        let header =
            stars_wire::PacketHeader::new(7, 1, 42, 100, 0).expect("valid header");
        let bytes = header.encode().expect("encode");
        assert_eq!(bytes.len(), stars_wire::HEADER_SIZE);
        let decoded = stars_wire::PacketHeader::decode(&bytes).expect("decode");
        assert_eq!(decoded, header);
    }

    #[test]
    fn negotiation_uses_crypto_registry_values() {
        let offered = [stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768];
        let supported = [
            stars_crypto::aead::AEAD_CHACHA20_POLY1305,
            stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768,
        ];
        assert_eq!(
            stars_proto::negotiate_suite(&offered, &supported),
            Ok(stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768)
        );
        // Disjoint offers fail closed with the shared registry error.
        let only_aes = [stars_crypto::aead::AEAD_AES_256_GCM];
        assert_eq!(
            stars_proto::negotiate_suite(&offered, &only_aes),
            Err(stars_proto::Error::HandshakeVersionUnsupported)
        );
    }

    #[test]
    fn replay_filter_rejects_duplicates() {
        let mut window = stars_crypto::replay::ReplayWindow::new();
        assert!(window.check_and_accept(1));
        assert!(!window.check_and_accept(1));
        assert!(window.check_and_accept(2));
    }

    #[test]
    fn control_plane_hello_survives_a_toml_roundtrip() {
        // Integration check across the serde seams: the control-plane types
        // serialize through the same TOML stack the configuration uses.
        // The actual wire envelope (JSON vs compact binary) is an open M3
        // decision (docs/api/errors.md §7) — TOML here only proves the
        // derived message types round-trip.
        let hello = stars_proto::Hello {
            protocol_version: stars_proto::PROTOCOL_VERSION,
            suite_id: stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768,
            nonce: [7u8; 32],
        };
        let encoded = toml::to_string(&hello).expect("hello serializes");
        let decoded: stars_proto::Hello = toml::from_str(&encoded).expect("hello parses");
        assert_eq!(decoded, hello);
    }

    #[test]
    fn circuit_setup_rejects_oversized_kem_payloads_at_decode() {
        let within_bound = r"circuit_id = 7
hop_count = 3
kem_payloads = [[], [], []]
";
        let request: stars_proto::CircuitSetupRequest =
            toml::from_str(within_bound).expect("three payloads decode");
        assert_eq!(request.kem_payloads.len(), 3);
        assert_eq!(request.circuit_id, 7);
        assert_eq!(request.hop_count, 3);

        let over_bound = r"circuit_id = 7
hop_count = 3
kem_payloads = [[], [], [], [], [], [], [], [], []]
";
        let result = toml::from_str::<stars_proto::CircuitSetupRequest>(over_bound);
        assert!(result.is_err(), "nine payloads must fail decode");
    }

    #[test]
    fn effective_role_banner_value_comes_from_config_or_override() {
        // The run() flow reduced to its role logic: the override wins over
        // the configuration file's role, normalized to the canonical name.
        let raw = r#"role = "middle"
listen_addrs = ["127.0.0.1:9701"]
keys_dir = "/var/lib/starsvpn/keys"
l1_rpc_url = "http://localhost:9650/ext/bc/starsvpn/rpc"
directory_endpoint = "https://directory.starsvpn.example/v1/snapshots"
metrics_bind = "127.0.0.1:9710"
"#;
        let mut config = Config::load_from_str(raw).expect("valid configuration");
        assert_eq!(config.role().expect("role parses"), Role::Middle);
        config.role = Role::Exit.name().to_string();
        assert_eq!(config.role().expect("role parses"), Role::Exit);
        // And the case-insensitive parse agrees with the typed enum.
        assert_eq!(Role::from_str("exit").expect("parses"), Role::Exit);
    }
}
