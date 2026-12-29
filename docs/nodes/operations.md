# Node Operations

**Status:** PARTIALLY IMPLEMENTED (skeleton binary, no listeners) · **Canonical rules:**
[SPEC-CANON.md](../../SPEC-CANON.md) §4, §10 · **Master spec:** [SPEC.md](../SPEC.md) §35–§36, §42

## 1. Purpose

Operator runbook for `stars-node`: what it does today, and how to build, configure, run, stop,
upgrade, back up, and monitor it. Behaviour that does not exist yet is labelled M3.

## 2. Scope

VPN provider nodes only. Identity keys: [node-identity.md](node-identity.md); metrics:
[monitoring.md](monitoring.md); failure handling: [recovery.md](recovery.md). Validator
operations are separate ([../validators/overview.md](../validators/overview.md)).

## 3. Background & research

Master spec §35 requires a CLI, service lifecycle, secure upgrades, backup, recovery, key
rotation, and privacy-preserving logs. Sections 4.1, 4.2, 4.6, and 4.7 were verified against
`stars-node` 0.1.0 by running the binary.

## 4. Design

### 4.1 Build, run, and what the binary does today

```sh
cd node
cargo build --release --bin stars-node   # writes node/target/release/stars-node
cargo run --bin stars-node -- --help     # usage text, exit 0
```

The complete command-line surface:

| Flag | Meaning |
|---|---|
| `--config <path>` | TOML configuration file; default `config.toml` in the working directory. |
| `--role <entry\|middle\|exit>` | Overrides `role`, case-insensitively. Applied **after** validation, so an invalid `role` in the file still fails. |
| `--help` | Prints usage and exits 0. |

Unknown arguments, missing flag values, and unknown roles print one stderr line and exit 1.

`stars-node --config /etc/starsvpn/config.toml` parses arguments, loads and validates the TOML
file (any error fails closed with exit 1: `configuration I/O error`, `configuration parse error`,
or `configuration invalid`), applies `--role`, prints the banner, and idles in a one-second sleep
loop. It opens no socket, reads no key file, and forwards no packet.

Banner fields, in print order:

- `stars-node 0.1.0 — StarsVPN VPN node (skeleton)` (workspace version from `node/Cargo.toml`).
- `role:`; `configuration file:` (path as given).
- `data-plane packet format: v1 (stars-wire)`; `control-plane protocol: v1 (stars-proto)`.
- `key establishment:`, `node identity:`, `data plane:` — hybrid X25519+ML-KEM-768 handshake,
  ML-KEM-768 + ML-DSA-65 identity, and onion framing/sealing, each IMPLEMENTED (unaudited), no
  listener attached.
- `none of this cryptography is audited, benchmarked, or deployed; every constant is candidate
  (docs/ROADMAP.md, milestone M3)`.
- `loaded configuration (no secrets):` `role`, `listen_addrs`, `keys_dir`, `l1_rpc_url`,
  `directory_endpoint`, `metrics_bind`, `log level`.
- `idle skeleton loop running (nothing is served yet); press Enter or send EOF to stop`.

Exit status: `0` after a clean stop (Enter or EOF on stdin; last line `graceful shutdown
complete`); `1` for argument or configuration errors; `SIGINT`/`SIGTERM` kill the process
immediately (a shell reports 130 or 143) — no handler is installed.

Baseline service unit (hardening is a baseline, not a complete lockdown):

```ini
[Service]
User=starsnode
ExecStart=/usr/local/bin/stars-node --config /etc/starsvpn/config.toml
Restart=on-failure
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
```

`systemctl stop` terminates the process at once — there is no drain — and systemd ties stdin to
`/dev/null`, so the skeleton exits 0 right after the banner and `Restart=on-failure` leaves it
inactive. Both are expected until M3 adds signal handling.

### 4.2 Configuration reference

Copy `node/config.example.toml` to a private path such as `/etc/starsvpn/config.toml`; only
plain local TOML is read (signed distribution,
[../architecture/control-plane.md](../architecture/control-plane.md) §4.6, is M3).

| Key | Example value | Checked at load | Notes |
|---|---|---|---|
| `role` | `"entry"` | Yes: `entry`, `middle`, `exit`, any case | Else `configuration invalid: unknown role: … (expected one of: entry, middle, exit)` |
| `listen_addrs` | `["0.0.0.0:9701", "127.0.0.1:9702"]` | Array non-empty only | Entries not parsed as socket addresses (gap); nothing binds them |
| `keys_dir` | `"/var/lib/starsvpn/keys"` | Non-empty string only | Whitespace-only and relative paths load; never checked on disk (gap) |
| `l1_rpc_url` | `"http://localhost:9650/ext/bc/starsvpn/rpc"` | Non-blank only | Never contacted; no per-packet RPC ever (SPEC-CANON §4) |
| `directory_endpoint` | `"https://directory.starsvpn.example/v1/snapshots"` | Non-blank only | Never contacted; `.example` is reserved (RFC 2606) |
| `metrics_bind` | `"127.0.0.1:9710"` | Non-blank only | Not parsed as a socket address (gap); nothing binds it |
| `log_policy.level` | `"info"` (default) | Non-blank only | `trace`/`debug`/`info`/`warn`/`error` not enforced (gap); unread until M3 |
| `log_policy.traffic_logging`, `.client_endpoint_logging`, `.destination_logging` | `false` (default) | Strict: any `true` refuses to start | Privacy rule, SPEC-CANON §4 |

Validation order: `role`, `keys_dir`, `listen_addrs`, `directory_endpoint`, `l1_rpc_url`,
`metrics_bind`, `log_policy`; the first failure is the only one reported. Missing, mistyped, or
duplicate keys are parse errors. `[log_policy]` may be omitted (safe defaults).

Known validation gaps, pinned by tests in `node/crates/stars-node/src/config.rs`; M3 closes them.

| Gap | Behaviour today | Pinning test |
|---|---|---|
| `listen_addrs` entries are opaque strings | `not-a-socket-addr`, port `0`, port `65536`, `""` all load | `listen_addrs_are_opaque_strings_until_listener_validation_lands` |
| `metrics_bind` not parsed as an address | `"not-a-socket"` loads; only blank is refused | `rejects_blank_endpoints_and_metrics_bind` (blank check only) |
| `keys_dir` checked for emptiness only | Whitespace-only, relative, and regular-file paths all load | `whitespace_only_keys_dir_is_accepted_gap`, `keys_dir_is_not_stat_ed_so_a_regular_file_is_accepted_gap`, `relative_keys_dir_is_accepted` |
| Unknown keys ignored | `max_hops = 99`, `resource_profile = "LIGHT"` silently dropped | `unknown_fields_are_ignored_for_forward_compatibility` |
| Any non-empty log level loads | `level = "verbose"` loads | `log_level_candidate_set_is_not_enforced_yet_gap` |

`example_config_parses_with_every_documented_default` pins the shipped example and checks
every example address parses as a socket address.

### 4.3 Listeners, firewall, and resource profiles — nothing is bound yet

Firewall rules are preparation only: inbound default-deny; allow the data-plane UDP port and the
control-plane port once M3 binds them; keep `metrics_bind` on loopback. Forwarding never needs
the L1 RPC endpoint ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)). Resource profiles
([capacity.md](capacity.md)) are not a configuration key.

### 4.4 Upgrade procedure

1. Verify the artifact. Signed release manifests
   ([../architecture/control-plane.md](../architecture/control-plane.md) §4.6) are M3; today,
   build from source or check the recorded hash.
2. Stop the process (Enter/EOF or `systemctl stop`). No drain exists yet.
3. Replace the binary.
4. Restart with the same configuration file; confirm the banner and that the process stays up.
5. Configuration compatibility: no config-format version field exists. Unknown keys are
   ignored (an older binary reads a newer file); a newer binary requiring a new key fails closed
   with a parse error — read the release notes first.

### 4.5 Logs — privacy-preserving defaults

The skeleton has no logging stack; its only output is the banner (stdout) and one error line
(stderr), carrying paths and endpoints only. `log_policy.level` takes effect with the M3 logging
stack. Enforced now: the three logging switches refuse to start the node (§4.2), and no log line
may contain browsing data, DNS activity, client endpoints, destinations, payloads, or private
keys (master spec §42).

### 4.6 Process lifecycle

- **Start:** one process per role, as a dedicated unprivileged user, with its own configuration
  file and `keys_dir`; combined hosts run isolated units per role ([overview.md](overview.md) §4.1).
- **Stop:** Enter or EOF on stdin ends the loop and exits 0. `SIGINT`/`SIGTERM` kill the process
  at once; nothing is held, so nothing leaks. Orderly teardown on a signal (erase keys, emit
  receipts, drain) is M3 ([recovery.md](recovery.md) §4.3).
- **Must not:** share one `keys_dir` between roles or processes; place `keys_dir` in the
  repository, on a public RPC host, or in an application database (SPEC-CANON §10); expect a
  health check, drain, or metrics port; run as root.

### 4.7 Key management and backup

Layout, implemented and unit-tested in `node/crates/stars-node/src/identity.rs`; the binary does
not call it yet and has no key-generation command (M3).

| File under `keys_dir` | Size | Content |
|---|---|---|
| `identity-mlkem768.seed` | exactly 64 bytes | raw ML-KEM-768 seed (FIPS 203) |
| `identity-mldsa65.seed` | exactly 32 bytes | raw ML-DSA-65 seed (FIPS 204) |

Each file is the raw seed only — no header, no metadata record (`stars_crypto::KeyMetadata`:
`suite_id`, `created_unix_seconds`, `description` exists as PROPOSED; nothing writes it). The
loader refuses non-regular files, wrong lengths, and on Unix any group/other permission bit (mode
must be `0600`); non-Unix platforms are refused. The writer creates files new (never replacing
an identity), syncs before reporting success, and pins `0600`. Both key pairs derive
deterministically from the seeds, so the announced public values (`ek`, `vk`, `ek_hash`, and the
commitment `vk_hash`) are reproducible after a restore. Record both hashes, the creation date,
role, and host in an offline inventory.

```sh
sudo install -d -m 0700 -o starsnode -g starsnode /var/lib/starsvpn/keys
stat -c '%a %s %n' /var/lib/starsvpn/keys/identity-*.seed   # expect 600 64 and 600 32
```

Back up both seed files, the configuration file, and firewall rules, encrypted and offline;
never back up session state (circuits are memory-only by design). Key material never enters the
repository (SPEC-CANON §10); CI secret scanning is enforced and a key that lands in a commit is
burned and must be rotated. Restore only into a fresh `0700` directory on a host you control.

### 4.8 Monitoring

Observable today: process presence, the banner, and the exit status; `metrics_bind` is printed
but never bound. M3 will expose the metric families of [monitoring.md](monitoring.md) §4.1 on
`metrics_bind` (loopback default) — aggregate throughput, sessions, setup latency, error and
replay counts, rekey events, host resources; never per-circuit, per-client, or destination rows —
plus its alerting rules (§4.2), registry and escrow watcher (§4.3), and load-aggregate
heartbeats (§4.4). None of that is implemented.

### 4.9 Not implemented yet

| Capability | State today | Delivered by |
|---|---|---|
| UDP data-plane listener and onion forwarding loop | Absent; framing and sealing implemented in `stars-wire`/`stars-crypto`, unaudited | M3, Phases 8 and 10 ([../ROADMAP.md](../ROADMAP.md)) |
| Control-plane listener, hybrid handshake, identity loading | Handshake and `identity` implemented, attached to nothing | M3, Phases 8 and 10 |
| Metrics server on `metrics_bind` | Absent | M3 |
| Logging stack honouring `log_policy.level` | Absent | M3 |
| Persistence of circuits, receipts, checkpoints | Absent; memory only | M3 |
| Signal handling and drain | stdin EOF only | M3 runtime decision |
| Directory heartbeat and L1 eligibility checks | Absent | M3 |
| Signed usage receipts and settlement flush | Unsigned in-memory records only | M3, Phase 11 |

## 5. Dependencies

Cargo toolchain; a supervisor such as systemd; encrypted offline backup storage; the registry
for identity re-binding after rotation.

## 6. Security assumptions

The service user cannot read another role's key directory (unit separation plus `0600` files in
`0700` directories); configuration files contain no secrets.

## 7. Limitations

Everything in §4.3 and §4.8 beyond the banner is M3 design; firewall guidance assumes Linux
servers.

## 8. Test requirements

Argument parsing, configuration validation, and seed-file rules are unit-tested in
`node/crates/stars-node/src/`. Still required for M3: lifecycle tests with state erasure on
stop; upgrade-manifest signature verification; log-content tests asserting no endpoints or
destinations; a backup-restore drill ([../testing/vpn-testing.md](../testing/vpn-testing.md),
[../testing/recovery.md](../testing/recovery.md)).

## 9. Implementation status

**PARTIALLY IMPLEMENTED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)): the binary,
its flags, TOML validation with privacy defaults, and the identity seed-file loader and writer
exist and are unit-tested (unaudited). Everything in §4.9 is not implemented.

## 10. Related documents

- [overview.md](overview.md) · [node-identity.md](node-identity.md) · [monitoring.md](monitoring.md) ·
  [recovery.md](recovery.md) · [capacity.md](capacity.md)
- [../operations/provider-installation.md](../operations/provider-installation.md) ·
  [../operations/upgrades.md](../operations/upgrades.md) ·
  [../operations/backup.md](../operations/backup.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- WireGuard (operational minimalism precedent) — https://www.wireguard.com/
- systemd exec options — https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
