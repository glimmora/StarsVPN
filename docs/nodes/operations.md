# Node Operations

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §10

## 1. Purpose

Specify operating a StarsVPN node at design level: installation and service lifecycle, resource
profiles, firewall rules, signed upgrades, privacy-preserving logging defaults, key rotation
procedure, and backup/recovery expectations.

## 2. Scope

Operator-facing practice for the VPN node binary. Identity keys are
[node-identity.md](node-identity.md); monitoring is [monitoring.md](monitoring.md); failure and
incident handling are [recovery.md](recovery.md). AvalancheGo validator operations are separate
([../validators/overview.md](../validators/overview.md)).

## 3. Background & research

Master spec §35 requires installation, configuration, CLI, service lifecycle, health checks,
monitoring, secure upgrade, backup, recovery, firewall, resource controls, key rotation, and
privacy-preserving logs — and forbids exposing private keys or signing operations through public
RPC. Master spec §36 defines resource profiles and forbids fabricated performance figures. The
design below follows WireGuard's operational minimalism (small config, few moving parts) and
standard hardened-service practice.

## 4. Design

### 4.1 Installation (design level)

- One static binary, `stars-node`, plus an example configuration file shipped in the repository
  at `node/config.example.toml` (planned artifact; the `node/` workspace is a scaffold today).
  Operators copy it to a deployment config and set at minimum: `role`
  (`entry`/`middle`/`exit`; `combined` deployments run one instance per role), `resource_profile`,
  listener bindings, identity key store path, chain parameters (candidate chain ID 42661), and
  directory endpoints.
- The service runs as a dedicated unprivileged user under systemd; a `combined` role set means
  **multiple isolated service units**, one per role, with separate configs, keys, and listeners.

```ini
[Unit]
Description=StarsVPN node (role from config)
After=network-online.target

[Service]
User=starsnode
ExecStart=/usr/local/bin/stars-node --config /etc/starsvpn/node.toml
Restart=on-failure
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

### 4.2 Resource profiles

| Profile | Shape (qualitative) | Typical fit |
|---|---|---|
| `LIGHT` | Low resource use, limited concurrent sessions, basic bandwidth | Entry/middle trials, small hosts |
| `STANDARD` | Balanced CPU, memory, bandwidth | Middle relays, typical entries |
| `HIGH-CAPACITY` | Greater concurrency, higher bandwidth, advanced monitoring | Busy middles, exits |
| `VALIDATOR` | Separate profile for an AvalancheGo host | Combined operators' consensus side |

Profiles gate **concurrency defaults and advertised headroom** ([capacity.md](capacity.md)), not
cryptographic behavior. No throughput or session-count numbers are claimed until real workloads
are benchmarked — a pre-mainnet requirement (master spec §36).

### 4.3 Firewall rules

1. **Inbound default-deny**; allow only the configured data-plane listener (UDP-first) and the
   control-plane port. No management interface on public addresses.
2. **Outbound:** allow relay/egress traffic; combined operators keep provider and validator
   listeners on separate interfaces.
3. **No chain dependency on the forwarding path:** the node caches eligibility at setup
   ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)); an RPC endpoint is configured for
   registration/monitoring only and is never required to forward a packet.

### 4.4 Upgrades — signed release manifests

- Release manifests (binary hashes, versions, config-format versions) are **signed** with the
   project's release key (ML-DSA-65; optional SLH-DSA long-lived anchor — FIPS 205); the node
   refuses unsigned or malformed upgrades ([../architecture/control-plane.md](../architecture/control-plane.md) §4.6).
- Procedure: verify manifest → schedule maintenance window → drain ([recovery.md](recovery.md)
  §4.3) → replace binary → restart → verify health. Protocol versions are negotiated, so
  upgrades within handshake v1 are coordinated client/node releases, not chain events
  ([ADR-0010](../adr/0010-vpn-transport.md)).

### 4.5 Logs — privacy-preserving defaults

- **Default: no traffic logging.** No browsing data, no DNS activity, no client endpoints, no
  per-circuit records — routine operational telemetry is aggregate counters and event classes
  only (master spec §42).
- Events include: process lifecycle, config load results, setup handshake counts/outcomes
  (aggregate), replay/auth violations (counts), rekey events, resource alerts. **Never**:
  private keys, key material, endpoints, destinations, payloads.
- Retention is short (operator policy), access-restricted, and redaction is unnecessary because
  sensitive data was never written.

### 4.6 Key rotation procedure

Identity-key rotation follows [node-identity.md](node-identity.md) §4.3: generate successor
on-node → wallet re-binds in the registry → announce under the new key → retire the old.
Circuit-epoch rekeying is automatic and independent of this procedure.

### 4.7 Backup and recovery

- **Back up:** the identity key store (encrypted, offline), deployment config, and firewall
  rules. **Do not back up:** session state — it is disposable by design ([recovery.md](recovery.md) §4.1).
- **Recovery:** provision a fresh host, restore config and identity, re-announce; circuits are
  rebuilt by clients, not by the operator.

## 5. Dependencies

Signed release infrastructure; systemd (or equivalent supervisor) on Linux hosts; encrypted
backup storage; the registry for rebinding after rotation.

## 6. Security assumptions

The service user cannot read other roles' key stores (enforced by unit separation and file
permissions); release-signature verification is part of upgrade tooling, not operator diligence.

## 7. Limitations

`node/config.example.toml` does not exist yet — section 4.1 is the design contract for it.
Firewall specifics vary by platform (Linux/nftables assumed for servers; client platforms are
out of scope here). Hardening options shown are a baseline, not a complete lockdown.

## 8. Test requirements

Service lifecycle (start/stop/drain/restart) with state erasure on stop; upgrade-manifest
signature verification (unsigned refused); log-content tests asserting no endpoints/destinations
in any default log line; backup-restore drill bringing a node back to serving
([../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/recovery.md](../testing/recovery.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — no binary, config
file, service unit, or release pipeline exists; the `node/` workspace is a scaffold.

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
- systemd hardening practice context: Tor specifications (relay hardening) — https://spec.torproject.org/
- FIPS 205 (SLH-DSA release anchors) — https://csrc.nist.gov/pubs/fips/205/final
- FIPS 204 (ML-DSA manifests) — https://csrc.nist.gov/pubs/fips/204/final
