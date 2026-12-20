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
//! docs/ROADMAP.md): the data-plane UDP listener and onion forwarding loop,
//! the control-plane listener running the hybrid X25519 + ML-KEM-768
//! handshake, the metrics server, the logging stack (honoring
//! `log_policy.level`), the provider heartbeat to the directory, and real
//! signal handling. The cryptography those pieces need is implemented and
//! unit-tested in the workspace but is **unaudited and attached to no
//! listener** (stars-crypto hybrid handshake + onion, stars-wire framing,
//! stars-proto envelope + per-hop messages, `identity` here); the ML-DSA-65
//! node signature scheme is a verification seam only. Nothing in the banner
//! may claim more than that.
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
// Node identity key handling (implemented, unaudited). Nothing in the idle
// loop consumes it yet: the control-plane listener that loads the seed from
// `keys_dir` and runs the handshake against it lands with the M3 runtime.
#[allow(dead_code)]
mod identity;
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
        "key establishment: hybrid {} handshake IMPLEMENTED (unaudited) in \
         stars_crypto::hybrid; no control-plane listener is attached yet",
        stars_crypto::kem::KemSuite::X25519PlusMlKem768.name()
    );
    println!(
        "node identity: ML-KEM-768 key handling IMPLEMENTED (unaudited) in \
         identity; {} is a verification seam only",
        stars_crypto::sig::SigSuite::MlDsa65.name()
    );
    println!(
        "data plane: onion layer framing (stars_wire::onion) and sealing/peeling \
         (stars_crypto::onion) IMPLEMENTED (unaudited); no UDP listener is \
         attached yet"
    );
    println!(
        "none of this cryptography is audited, benchmarked, or deployed; \
         every constant is candidate (docs/ROADMAP.md, milestone M3)"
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
    println!("status: no listeners yet; handshake + onion implemented, unaudited (docs/ROADMAP.md, milestone M3)");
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
        // v1 header: suite_id first, then the 16-byte layout of stars-wire.
        let header = stars_wire::PacketHeader::new(
            stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768,
            7,
            1,
            42,
            100,
            0,
        )
        .expect("valid header");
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
        // serialize through the same TOML stack the configuration uses. The
        // actual wire envelope is the canonical 16-byte-aligned binary frame
        // of stars_proto::envelope (implemented, unaudited) — TOML here only
        // proves the derived message types round-trip.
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

    // End-to-end wiring check across all four crates: one circuit, three
    // hops, the real handshake and onion constructions, the canonical
    // message codecs, the wire framing, and the error registry. Everything
    // is deterministic (seeded RNGs, seed-derived identities); nothing is
    // networked. Deep per-construction coverage lives in stars-crypto.
    #[test]
    fn three_hop_circuit_setup_and_onion_roundtrip() {
        use crate::identity::test_support::TestRng;
        use crate::identity::NodeIdentity;
        use stars_crypto::aead::AEAD_CHACHA20_POLY1305;
        use stars_crypto::hybrid::{
            HandshakeError, HopKeyChain, HopSetupParams, Initiator, Responder,
        };
        use stars_crypto::kdf::KDF_HKDF_SHA256;
        use stars_crypto::kem::KEM_X25519_PLUS_ML_KEM_768;
        use stars_crypto::onion::{peel_onion, seal_onion, Direction, LayerSpec, OnionError};
        use stars_crypto::replay::ReplayWindow;
        use stars_crypto::sig::SigError;
        use stars_proto::Error;
        use stars_wire::onion::{decode_layer_body, encode_layer_body, HopHint};
        use stars_wire::PacketHeader;
        use std::net::SocketAddr;
        use std::str::FromStr;

        let entry_addr = SocketAddr::from_str("192.0.2.10:9701").expect("valid address");
        let middle_addr = SocketAddr::from_str("192.0.2.20:9701").expect("valid address");
        let exit_addr = SocketAddr::from_str("192.0.2.30:9701").expect("valid address");

        // Three independently seeded relays; each holds only its own identity.
        let identities = [
            NodeIdentity::from_seed(&[0xe1u8; 64]),
            NodeIdentity::from_seed(&[0xe2u8; 64]),
            NodeIdentity::from_seed(&[0xe3u8; 64]),
        ];
        let commitments = [[0xd1u8; 32], [0xd2u8; 32], [0xd3u8; 32]];
        let responders = [
            Responder::new(identities[0].mlkem_key().clone(), commitments[0]),
            Responder::new(identities[1].mlkem_key().clone(), commitments[1]),
            Responder::new(identities[2].mlkem_key().clone(), commitments[2]),
        ];

        // ML-DSA-65 is a verification seam only: a deterministic test signer
        // stands in for the node identity signature over the ack transcript.
        let signer = |transcript: &[u8]| -> Result<Vec<u8>, SigError> {
            Ok(transcript.iter().map(|byte| byte.wrapping_add(1)).collect())
        };
        let verifier = |message: &[u8], signature: &[u8]| -> Result<(), SigError> {
            let expected: Vec<u8> = message.iter().map(|byte| byte.wrapping_add(1)).collect();
            if signature == expected.as_slice() {
                Ok(())
            } else {
                Err(SigError::VerificationFailed)
            }
        };

        // --- Circuit setup: one hybrid handshake per hop ---------------------
        let mut client_rng = TestRng::new(22);
        let mut node_rng = TestRng::new(11);
        let mut client_chains: Vec<HopKeyChain> = Vec::new();
        for hop_index in 0..3u8 {
            let params = HopSetupParams {
                kem_suite: KEM_X25519_PLUS_ML_KEM_768,
                kdf_suite: KDF_HKDF_SHA256,
                aead_suite: AEAD_CHACHA20_POLY1305,
                hop_index,
                hop_count: 3,
                circuit_id: 0xc1c1_c1c1,
                circuit_nonce: [0xc1; 32],
                client_identity_commitment: [0xc2; 32],
                quote_hash: [0xc3; 32],
                escrow_id: [0xc4; 32],
            };
            let (setup, initiator) = Initiator::start(
                &params,
                &identities[usize::from(hop_index)].ek_bytes(),
                commitments[usize::from(hop_index)],
                &mut client_rng,
            )
            .expect("setup starts");
            assert_eq!(
                setup.ml_kem_ek_hash,
                identities[usize::from(hop_index)].ek_hash()
            );

            // The canonical codec mirrors the handshake transcript byte for byte.
            let proto_setup = stars_proto::hop_setup::HopSetup {
                version: setup.version,
                kem_suite: setup.kem_suite,
                kdf_suite: setup.kdf_suite,
                aead_suite: setup.aead_suite,
                hop_index: setup.hop_index,
                hop_count: setup.hop_count,
                circuit_id: setup.circuit_id,
                circuit_nonce: setup.circuit_nonce,
                client_identity_commitment: setup.client_identity_commitment,
                ml_kem_ek_hash: setup.ml_kem_ek_hash,
                client_nonce: setup.client_nonce,
                client_x25519_pk: setup.client_x25519_pk,
                quote_hash: setup.quote_hash,
                escrow_id: setup.escrow_id,
                ml_kem_ciphertext: setup.ml_kem_ciphertext,
            };
            let proto_bytes = proto_setup.encode();
            assert_eq!(proto_bytes[0], setup.version);
            assert_eq!(
                &proto_bytes[1..],
                setup.transcript_bytes().as_slice(),
                "codec and transcript layouts diverge"
            );

            let (ack, node_chain) = responders[usize::from(hop_index)]
                .respond(&setup, [0x5au8; 32], &mut node_rng, signer)
                .expect("node responds");
            let proto_ack = stars_proto::hop_setup::HopSetupAck {
                version: ack.version,
                kem_suite: ack.kem_suite,
                kdf_suite: ack.kdf_suite,
                aead_suite: ack.aead_suite,
                node_identity_commitment: ack.node_identity_commitment,
                node_nonce: ack.node_nonce,
                node_x25519_pk: ack.node_x25519_pk,
                confirm_tag: ack.confirm_tag,
                signature: ack.signature.clone(),
            };
            let ack_bytes = proto_ack.encode().expect("ack encodes");
            assert_eq!(
                &ack_bytes[..stars_proto::hop_setup::HOP_SETUP_ACK_TRANSCRIPT_BYTES],
                ack.signed_bytes().as_slice(),
                "codec and signed-transcript layouts diverge"
            );

            let (client_chain, _transcript) = initiator
                .complete(&ack, verifier)
                .expect("handshake completes");
            // Both sides derived the same epoch-0 keys.
            assert_eq!(client_chain.keys(), node_chain.keys());
            client_chains.push(client_chain);
        }

        // --- Forward onion: entry -> middle -> exit -> DELIVER -------------
        let forward_keys: Vec<_> = client_chains.iter().map(|chain| chain.keys()).collect();
        let header = |hop_index: u8, replay_tag: u32| {
            PacketHeader::new(
                KEM_X25519_PLUS_ML_KEM_768,
                0xc1c1_c1c1,
                hop_index,
                replay_tag,
                0,
                0,
            )
            .expect("valid header")
        };
        let payload = b"StarsVPN integration payload: exit sees exactly this.";
        let layers = [
            LayerSpec {
                keys: &forward_keys[0].forward,
                header: header(0, 1),
                hop_hint: HopHint::next_hop(middle_addr),
                padding: &[0u8; 4],
            },
            LayerSpec {
                keys: &forward_keys[1].forward,
                header: header(1, 2),
                hop_hint: HopHint::next_hop(exit_addr),
                padding: &[0u8; 8],
            },
            LayerSpec {
                keys: &forward_keys[2].forward,
                header: header(2, 3),
                hop_hint: HopHint::DELIVER,
                padding: &[],
            },
        ];
        let packet = seal_onion(payload, &layers, Direction::Forward).expect("onion seals");

        // Each hop peels exactly one layer and sees only its own hint.
        let mut window = ReplayWindow::new();
        let entry_layer = peel_onion(
            &packet,
            &forward_keys[0].forward,
            Direction::Forward,
            &mut window,
        )
        .expect("entry peels");
        assert_eq!(entry_layer.hop_hint, HopHint::next_hop(middle_addr));
        let middle_layer = peel_onion(
            &entry_layer.inner,
            &forward_keys[1].forward,
            Direction::Forward,
            &mut window,
        )
        .expect("middle peels");
        assert_eq!(middle_layer.hop_hint, HopHint::next_hop(exit_addr));
        let exit_layer = peel_onion(
            &middle_layer.inner,
            &forward_keys[2].forward,
            Direction::Forward,
            &mut window,
        )
        .expect("exit peels");
        assert!(exit_layer.hop_hint.is_deliver());
        assert_eq!(exit_layer.inner, payload);

        // Replay: the same replay tag is accepted once and refused afterwards.
        assert_eq!(
            peel_onion(
                &packet,
                &forward_keys[0].forward,
                Direction::Forward,
                &mut window
            ),
            Err(OnionError::ReplayDetected)
        );

        // --- Return onion: exit -> middle -> entry -> DELIVER ---------------
        let return_layers = [
            LayerSpec {
                keys: &forward_keys[2].return_,
                header: header(2, 4),
                hop_hint: HopHint::next_hop(middle_addr),
                padding: &[],
            },
            LayerSpec {
                keys: &forward_keys[1].return_,
                header: header(1, 5),
                hop_hint: HopHint::next_hop(entry_addr),
                padding: &[],
            },
            LayerSpec {
                keys: &forward_keys[0].return_,
                header: header(0, 6),
                hop_hint: HopHint::DELIVER,
                padding: &[],
            },
        ];
        let reply = b"reply payload: the client reads exactly this.";
        let return_packet =
            seal_onion(reply, &return_layers, Direction::Return).expect("return seals");
        let mut return_window = ReplayWindow::new();
        let mut cursor: Vec<u8> = return_packet.clone();
        let mut deliver = None;
        for keys in [
            &forward_keys[2].return_,
            &forward_keys[1].return_,
            &forward_keys[0].return_,
        ] {
            let peeled = peel_onion(&cursor, keys, Direction::Return, &mut return_window)
                .expect("return peels");
            cursor = peeled.inner.clone();
            deliver = Some(peeled);
        }
        let client_layer = deliver.expect("three return layers");
        assert!(client_layer.hop_hint.is_deliver());
        assert_eq!(client_layer.inner, reply);

        // Direction binding: a forward key opens no return layer.
        assert_eq!(
            peel_onion(
                &return_packet,
                &forward_keys[0].forward,
                Direction::Return,
                &mut return_window
            ),
            Err(OnionError::AuthenticationFailed)
        );

        // --- Error registry mapping (docs/api/errors.md §4.2) ---------------
        let cases = [
            (
                HandshakeError::EkHashMismatch,
                Error::SessionAuthRejected,
                1030,
            ),
            (
                HandshakeError::ConfirmationFailed,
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
            assert_eq!(Error::from(handshake_error), expected);
            assert_eq!(code, expected.code());
        }

        // Framing helpers agree with the layer-body layout.
        let padding = [0u8; 7];
        let framed = encode_layer_body(&HopHint::DELIVER, payload, &padding).expect("frames");
        let decoded = decode_layer_body(&framed).expect("decodes");
        assert_eq!(decoded.inner, payload);
        assert_eq!(decoded.padding_len, 7);
    }
}
