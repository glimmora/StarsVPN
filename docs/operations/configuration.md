# Configuration Reference — Design

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §6, §10 ·
**Config artifact contract:** [../nodes/operations.md](../nodes/operations.md) §4.1

## 1. Purpose

Specify the design of StarsVPN's configuration surfaces: the node config file structure, the
separation between L1 validator and VPN provider configuration, directory service endpoints,
client privacy profiles, and the policy that keeps secrets out of environment variables.

## 2. Scope

Configuration design for operators and client developers. Installation is
[installation.md](installation.md); the example file `node/config.example.toml` is a planned
artifact — this document is its design contract; exact key names are finalized with the binary.

## 3. Background & research

Master spec §35 requires small, reviewable configuration; [../nodes/operations.md](../nodes/operations.md)
follows WireGuard's operational minimalism. Two canonical rules shape this file: nodes fail
closed on state they cannot trust (corrupt config prevents startup), and secrets never live in
repositories or environment-exposed surfaces where avoidable ([SPEC-CANON.md](../../SPEC-CANON.md) §10).

## 4. Design

### 4.1 Node config file structure (TOML)

| Section | Keys (design) | Notes |
|---|---|---|
| `role` | `entry` / `middle` / `exit` | one role per instance; `combined` operators run isolated units |
| `resource_profile` | `LIGHT` / `STANDARD` / `HIGH-CAPACITY` | gates concurrency defaults and advertised headroom |
| `listen` | data-plane (UDP-first) and control-plane bind addresses | no listener on public management ports |
| `keys` | key-store directory path | encrypted store, restricted file permissions, never a key value inline |
| `log` | level + policy | defaults: **no traffic logging**; aggregate event classes only; short operator-set retention |
| `chain` | chain parameters (candidate chain ID 42661), RPC endpoint | RPC is for registration/monitoring only — never on the forwarding path ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)) |
| `directory` | announcement endpoints | signed announcements and heartbeats ([../nodes/discovery.md](../nodes/discovery.md)) |
| `capacity` | declared bandwidth/session headroom | consistent with the resource profile |
| `heartbeat` | cadence | aggregate load only |

### 4.2 L1/validator config separation

AvalancheGo configuration lives in AvalancheGo's own config surface under the validator's service
user; the VPN node's TOML lives under the provider's. **Never shared files, directories, users,
or key stores** — combined operators keep processes, keys, permissions, interfaces and records
isolated ([SPEC-CANON.md](../../SPEC-CANON.md) §4). Chain-identity parameters (chain ID, manager
addresses) are pinned from genesis values at deployment
([l1-deployment.md](l1-deployment.md) §4.1), never hand-copied between environments.

### 4.3 Directory service endpoints

- Configured as a **multi-endpoint set**; the node verifies signed directory snapshots against
  pinned directory signing keys delivered through authenticated configuration distribution
  ([../security/node-security.md](../security/node-security.md) §4.6,
  [../security/incident-response.md](../security/incident-response.md) §4.3).
- A stale or incomplete snapshot degrades discovery freshness only — the on-chain registry
  remains the eligibility root, so a bad directory can never fabricate providers.
- Endpoint rotation ships as a signed config update, never an ad-hoc edit.

### 4.4 Client privacy profile selection

| Profile | Effect |
|---|---|
| `LOW_LATENCY` | route for speed; no cover traffic |
| `BALANCED_PRIVACY` | default posture balancing latency and route diversity |
| `HIGH_ANONYMITY` | Loopix-inspired cover traffic (optional, **off by default**) and stronger diversity requirements |

Profiles change routing and cover-traffic behavior only. Leak protection (DNS, IPv4/IPv6) and the
kill switch are the mandatory baseline for **every** profile and are never traded away for speed
([../clients/overview.md](../clients/overview.md), [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)).

### 4.5 Environment variables policy

- **Secrets never in environment variables where avoidable.** Key material lives in the key-store
  directory with owner-restricted permissions; wallets stay in wallet tooling.
- Environment variables may carry only non-secret overrides (bind addresses, log level, config
  path). A variable that could carry a secret is a design bug, not a supported surface.
- No secret ever enters the repository; CI secret scanning (gitleaks) enforces this
  ([SPEC-CANON.md](../../SPEC-CANON.md) §10).

### 4.6 Validation and failure behavior

The node validates the config at startup and **fails closed**: corrupt, incomplete, or
unparseable configuration prevents startup and emits an event class — never a degraded serve
([../nodes/recovery.md](../nodes/recovery.md) §4.4). A config referencing a role's key store the
service user cannot read is a startup failure, not a warning.

## 5. Dependencies

`node/config.example.toml` (planned artifact shipped with the binary); authenticated config
distribution; the on-chain registry for eligibility; genesis values for chain parameters.

## 6. Security assumptions

File permissions and unit separation are enforced by the OS; config distribution signatures are
verified in code before application; the example config ships with no credential-like defaults.

## 7. Limitations

No config file exists yet; key names here are the design contract, not the shipped schema. Log
retention is operator policy within the short-retention rule. Cover-traffic parameters for
`HIGH_ANONYMITY` remain open until benchmarked ([../routing/cover-traffic.md](../routing/cover-traffic.md)).

## 8. Test requirements

Config-load failure tests (corrupt, incomplete, unreadable key store → startup refused);
environment-variable surface test (no variable accepts secret material); directory-endpoint
rotation via signed config update; profile selection preserving the mandatory baseline
([../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/recovery.md](../testing/recovery.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — the configuration design
is canonical for v0.1.0; `node/config.example.toml` does not exist and the `node/` workspace is a
scaffold.

## 10. Related documents

- [installation.md](installation.md) · [provider-installation.md](provider-installation.md) ·
  [validator-installation.md](validator-installation.md) · [monitoring.md](monitoring.md) ·
  [troubleshooting.md](troubleshooting.md)
- [../nodes/operations.md](../nodes/operations.md) · [../nodes/discovery.md](../nodes/discovery.md) ·
  [../nodes/node-identity.md](../nodes/node-identity.md)
- [../clients/overview.md](../clients/overview.md) · [../clients/tunnel-management.md](../clients/tunnel-management.md) ·
  [../clients/kill-switch.md](../clients/kill-switch.md)
- [../security/node-security.md](../security/node-security.md) ·
  [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) ·
  [ADR-0019](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- WireGuard (minimal configuration precedent) — https://www.wireguard.com/
- Tor specifications (relay configuration hardening context) — https://spec.torproject.org/
- Avalanche L1s (chain identity parameters context) — https://build.avax.network/docs/avalanche-l1s
- FIPS 204 (identity keys referenced by config) — https://csrc.nist.gov/pubs/fips/204/final
