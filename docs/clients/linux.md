# Linux Client — Rust CLI-First Daemon over systemd + nftables

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §9 · **Decision:** [ADR-0020](../adr/0020-client-architecture.md)

## 1. Purpose

Specify the Linux StarsVPN client at design level: the Rust CLI and daemon split, the systemd
unit (auto-start, watchdog), the nftables kill switch, DNS protection per configuration system,
headless operation, firewall integration, and the node-operation mode relationship.

## 2. Scope

Linux platform specifics only. The shared protocol is [client-protocol.md](client-protocol.md);
policies are [dns-protection.md](dns-protection.md), [kill-switch.md](kill-switch.md),
[tunnel-management.md](tunnel-management.md); wallet UX is [wallet-integration.md](wallet-integration.md).

## 3. Background & research

Linux is the one target where the client and the node software share an ecosystem, a supervisor
(systemd), and a firewall (nftables) — so the client reuses the same operational discipline as
[../nodes/operations.md](../nodes/operations.md) (dedicated user, hardened unit, signed
manifests). Linux is also the only platform with no single DNS API: per-link DNS lives with
`systemd-resolved` on most modern distros and with `resolvconf` elsewhere, which is why DNS
enforcement is *config-driven plus firewall-enforced*, never config-driven alone
([dns-protection.md](dns-protection.md) §4.4). A VPN client on Linux must also be first-class on
headless servers — hence CLI-first.

## 4. Design

### 4.1 Architecture: CLI + privileged daemon

- **`stars-client` daemon (Rust):** owns the TUN device, the shared Rust core
  (crypto/session state machine, wire format, voucher accounting — shared with Windows per
  ADR-0020), the nftables kill-switch table, and the DNS configuration. Runs as a dedicated
  unprivileged-for-files, privileged-for-netcfg system user with the minimum capabilities
  required (TUN setup and netfilter access).
- **`stars-cli`:** user-facing verbs — `connect`, `disconnect`, `status`, `profile`, `rotate`,
  `balance` — talking to the daemon over a local UNIX socket with restrictive permissions
  (owner/group; candidate access model). Everything scriptable; no GUI required.
- **Configuration:** a TOML file (candidate format, mirroring the node config conventions of
  [../nodes/operations.md](../nodes/operations.md) §4.1): profile, exit policy, wallet/RPC
  settings, candidate chain parameters (chain ID 42661), RPC endpoints from deployment artifacts.

### 4.2 systemd unit: auto-start and watchdog

```ini
[Unit]
Description=StarsVPN client daemon
After=network-online.target
Wants=network-online.target

[Service]
User=starsclient
ExecStart=/usr/local/bin/stars-client daemon --config /etc/starsvpn/client.toml
Type=notify
Restart=on-failure
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

`WatchdogSec` is a candidate value set with the heartbeat cadence during
implementation (omitted above until benchmarks fix it); the daemon sd-notifies its health. **Auto-start** is `systemctl enable` at
install time (user choice); on start the kill switch engages before any circuit exists, and on
crash-restart the same fail-closed ordering applies
([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.5).

### 4.3 nftables kill switch

The daemon owns a dedicated `inet starsvpn` table (covering IPv4 and IPv6 in one ruleset):

- While the kill switch is engaged (any pre-connect, between-circuits, or failure window): an
  output-chain **default-drop** policy for the host, with narrow permits for loopback,
  the daemon's own flows to node endpoints (UDP-first, TCP fallback per
  [ADR-0010](../adr/0010-vpn-transport.md)), and traffic on the tunnel interface.
- DNS: UDP/TCP 53 and DoT 853 are blocked to all non-tunnel interfaces — enforcement does not
  depend on applications honoring `resolv.conf`
  ([dns-protection.md](dns-protection.md) §4.4).
- Rules are installed before the first connection attempt and removed only on user-initiated
  disconnect ([kill-switch.md](kill-switch.md) §4.3); counters on the drop rules feed leak tests.

### 4.4 DNS protection strategy (per-config)

- **systemd-resolved systems (primary candidate):** the daemon sets per-link DNS on the tunnel
  interface pointing at the tunnel-internal resolver via the resolved D-Bus API; the global
  resolvers remain untouched.
- **resolvconf/other systems (fallback):** equivalent per-interface configuration through the
  local mechanism; where only global configuration exists, the daemon configures the system
  resolver to the tunnel resolver while connected and restores the previous setting on clean
  disconnect.
- In both cases the nftables port-53/853 block is the actual guarantee — DNS that ignores
  configuration is dropped, so resolution only ever happens at the exit
  ([dns-protection.md](dns-protection.md) §4.1).

### 4.5 Headless operation

No GUI is required for any client function. The CLI exposes the full session surface, exit
selection, and wallet reads; wallet signing for headless hosts uses local signer tooling or
WalletConnect where a display exists ([wallet-integration.md](wallet-integration.md) §4.3).
Logging follows the privacy-preserving defaults of master spec Part XVI §42: aggregate counters
and event classes to the journal — never destinations, DNS activity, or endpoints.

### 4.6 Firewall integration

The client table is additive and namespaced: it must coexist with operator-managed firewalls
(shipped units document the interaction; the daemon never flushes tables it does not own). When
the host also runs a node ("node-operation mode"), the client's rules must not gate the node's
listeners: combined operators keep the roles in separate services, users, and key stores
([SPEC-CANON.md](../../SPEC-CANON.md) §4), and the permits in §4.3 explicitly include configured
node listeners only when node-operation mode is enabled (candidate feature; see
[../nodes/operations.md](../nodes/operations.md)).

## 5. Dependencies

systemd; nftables; TUN kernel support; the shared Rust core (spec-conformance-tested against
[client-protocol.md](client-protocol.md)); maintained FIPS 203/204 libraries; `systemd-resolved`
or equivalent for the primary DNS path.

## 6. Security assumptions

Only the daemon user can mutate the starsvpn nftables table and the daemon socket; the CLI is
unprivileged; the supervisor restarts a dead daemon without removing filter enforcement; the
kill switch engages before tunnel-up in every code path (tested).

## 7. Limitations

Distro variance (resolved vs resolvconf vs none, nftables vs legacy iptables) is the main
support surface; the unit above is a baseline, not a complete lockdown; no binary, unit, or CLI
exists yet, and `clients/` holds no Linux code today.

## 8. Test requirements

Per [../testing/vpn-testing.md](../testing/vpn-testing.md): leak suites across steady state,
reconnect, network change, daemon crash/restart, and **boot** (auto-start ordering: filters
engaged before network-online); DNS tests on both resolved and resolvconf systems; kill-switch
bypass attempts from unprivileged users; rule-cleanup only on clean disconnect; golden-vector
conformance of the Rust core.

## 9. Implementation status

**PROPOSED** — design only; no `stars-client` binary, unit, or CLI exists (milestone M4,
[../ROADMAP.md](../ROADMAP.md)).

## 10. Related documents

- [overview.md](overview.md) · [client-protocol.md](client-protocol.md) ·
  [tunnel-management.md](tunnel-management.md) · [dns-protection.md](dns-protection.md) ·
  [kill-switch.md](kill-switch.md) · [windows.md](windows.md) (shared Rust core) ·
  [wallet-integration.md](wallet-integration.md)
- [../nodes/operations.md](../nodes/operations.md) ·
  [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/data-plane.md](../architecture/data-plane.md)
- [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md) ·
  [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md) ·
  [../SPEC.md](../SPEC.md) §32

## 11. References

- systemd — https://systemd.io/
- systemd-resolved — https://www.freedesktop.org/software/systemd/man/systemd-resolved.service.html
- nftables — https://netfilter.org/projects/nftables/
- WireGuard (operational-minimalism precedent on Linux) — https://www.wireguard.com/
- Tor specifications (relay hardening and logging discipline) — https://spec.torproject.org/
