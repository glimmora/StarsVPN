# Android Client — Kotlin + VpnService

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §9 · **Decision:** [ADR-0020](../adr/0020-client-architecture.md)

## 1. Purpose

Specify the Android StarsVPN client at design level: Kotlin application architecture,
`VpnService` tunnel lifecycle (builder configuration, always-on considerations), PQ handshake
integration, route/DNS management, kill switch semantics, notifications, hardware-backed local
storage, and background/battery behavior.

## 2. Scope

Android platform specifics only. The shared wire protocol is
[client-protocol.md](client-protocol.md); session behavior is
[tunnel-management.md](tunnel-management.md); leak and kill-switch policies are
[dns-protection.md](dns-protection.md) and [kill-switch.md](kill-switch.md); wallet UX is
[wallet-integration.md](wallet-integration.md).

## 3. Background & research

Android exposes exactly one sanctioned VPN capture API: `VpnService`, which binds a TUN file
descriptor to the app and routes matching traffic through it — the same mechanism WireGuard for
Android uses. The OS already provides an enforcement pair that a privacy product must build on
rather than fight: **always-on VPN** (system restarts the service after reboot and process death)
and **"Block connections without VPN"** (the OS drops any traffic that would leave outside the
tunnel) — the platform-native kill switch. PQ setup messages are kilobyte-scale per hop
(ML-KEM-768: 1,184-byte key, 1,088-byte ciphertext, FIPS 203), which is trivial for a modern
handset but must run off the UI thread and must not block packet forwarding.

## 4. Design

### 4.1 Architecture

Kotlin app with two processes responsibilities in one app: the UI (connection controls, profiles,
exit selection, wallet screens) and a **foreground service** hosting the `VpnService`. The
service owns the tunnel state machine ([tunnel-management.md](tunnel-management.md) §4),
implementing the shared negotiation and framing from [client-protocol.md](client-protocol.md)
against maintained crypto libraries. Route selection consumes signed directory snapshots verified
against the on-chain anchor ([../architecture/control-plane.md](../architecture/control-plane.md) §4.2).

### 4.2 VpnService lifecycle (builder, always-on)

- **Builder configuration at `establish()` time:** tunnel interface address(es); DNS server set
  to the tunnel-internal resolver ([dns-protection.md](dns-protection.md) §4.2); routes per the
  block-or-tunnel IPv6 policy; a **reduced interface MTU** so onion-encapsulated packets fit the
  path MTU without fragmentation
  ([../architecture/data-plane.md](../architecture/data-plane.md) §4.4 — exact reduction
  candidate); explicit session name shown in system UI.
- **`protect()` discipline:** the service's own sockets to node endpoints call `protect()` so
  they bypass the tunnel (otherwise they would loop back into it); nothing else is exempted.
- **Always-on:** the client requests the user enable always-on VPN plus "Block connections
  without VPN" during onboarding, explains both plainly, and detects the always-on state where
  the platform exposes it. With both enabled, the OS restarts the service after reboot/process
  death and drops traffic during any gap — system-enforced fail-closed
  ([kill-switch.md](kill-switch.md) §4.2).
- **Restart semantics:** a restart after crash begins with the kill switch engaged until the
  first circuit reaches Active ([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.5).

### 4.3 PQ handshake integration

Per-hop hybrid X25519 + ML-KEM-768 over the full transcript
([../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md)) runs on a
background dispatcher; the packet read/write loops never wait on it. Downgrade policy is
client-enforced: classical-only offers are silently refused
([SPEC-CANON.md](../../SPEC-CANON.md) §5) and surface as
`POLICY_FLOOR_REFUSED` from the shared registry ([client-protocol.md](client-protocol.md) §4.7).
Rekeying follows the v1 schedule (candidate constant) with epoch-derived keys, transparently to
the UI.

### 4.4 Route and DNS management

Full-tunnel routing (default policy): IPv4 default route captured via the builder; IPv6 either
tunneled or captured-and-dropped per the platform policy row in
[dns-protection.md](dns-protection.md) §4.6 — never left outside the tunnel silently. All
application DNS is forced through the tunnel: the OS routes queries to the VPN DNS server the
builder configured; resolution happens at the exit. The `Private DNS` OS setting interplay is
documented per Android release and covered by tests; when it cannot be guaranteed, the client
fails closed.

### 4.5 Kill switch semantics

The service never forwards packets from the TUN interface to the network while no live circuit
exists — between circuits, during rebuilds, and during rekey failures, device traffic is
blackholed at the service. Combined with "Block connections without VPN" (OS) this yields
fail-closed behavior across app death, reboot, and radio changes
([kill-switch.md](kill-switch.md) §4.2). The kill-switch state is always visible in the
notification and UI.

### 4.6 Notifications

The foreground service carries the mandatory persistent notification (OS requirement for
VPN-type services); the client adds a status channel for connection state changes: connected
(exit role/country honest label), reconnecting, kill switch engaged, escrow-budget-low, and
tier-labeled wallet events ([wallet-integration.md](wallet-integration.md)). Notifications are
concise, carry no traffic details (logging policy, master spec Part XVI §42), and are
suppressible without stopping the VPN.

### 4.7 Secure local storage

- **Hardware-backed where possible:** key material that must persist (long-lived app secrets,
  wrapped wallet-session data) uses Android Keystore with StrongBox where the device offers it;
  per-hop session keys are memory-only and erased at teardown.
- Wallet private keys are **not held by the client** for the CLASSICAL tier — external wallet
  apps sign via WalletConnect/deep links ([wallet-integration.md](wallet-integration.md) §4.3);
  the post-quantum tier's Quill Key ceremonies are specified in [quill-wallet.md](quill-wallet.md).
- Nothing key-like in logs, analytics, or crash reports
  ([SPEC-CANON.md](../../SPEC-CANON.md) §10).

### 4.8 Background reliability and battery

Reconnect attempts ride WorkManager with exponential backoff (candidates), plus
`ConnectivityManager` network callbacks to rebuild promptly on Wi-Fi↔cellular changes.
Battery discipline: no wake locks held across idle periods, heartbeat/keepalive cadence is a
single candidate constant tuned with battery benchmarks, packet processing avoids per-packet
allocations where feasible, and idle circuits rely on scheduled keepalives rather than busy
polling. **No battery or throughput figures are claimed until measured** (master spec §36).

## 5. Dependencies

Android SDK (`VpnService`, Keystore, WorkManager); maintained FIPS 203/204 libraries with Kotlin
bindings; signed directory snapshots; escrow authorization via the settlement plane.

## 6. Security assumptions

Keystore-backed storage resists the local adversary model; "Block connections without VPN"
provides OS-level blocking when enabled; the service's forwarding gate cannot be bypassed by
other apps (all their traffic is captured by `VpnService`).

## 7. Limitations

`VpnService` gives no per-app routing granularity finer than builder rules (per-app allow/deny
lists exist but are not used by the default policy); `Private DNS` behavior varies across
Android versions and must be tested per release; battery impact of a 3-hop onion data path on
low-end hardware is unmeasured.

## 8. Test requirements

Per [../testing/vpn-testing.md](../testing/vpn-testing.md): DNS/IPv4/IPv6 leak suites across
steady state, reconnect, network change, kill-switch states, and reboot (always-on); builder
route assertions; `protect()` loop-prevention tests; downgrade-refusal vectors
(`POLICY_FLOOR_REFUSED` emitted identically to other platforms); notification content checks
(no traffic details); storage isolation (no key material in logs/dumps).

## 9. Implementation status

**PROPOSED** — design only; no Android code exists (`clients/` is scaffolded; milestone M4,
[../ROADMAP.md](../ROADMAP.md)).

## 10. Related documents

- [overview.md](overview.md) · [client-protocol.md](client-protocol.md) ·
  [tunnel-management.md](tunnel-management.md) · [dns-protection.md](dns-protection.md) ·
  [kill-switch.md](kill-switch.md) · [wallet-integration.md](wallet-integration.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md)
- [../routing/failure-recovery.md](../routing/failure-recovery.md)
- [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md) ·
  [../SPEC.md](../SPEC.md) §30

## 11. References

- Android `VpnService` — https://developer.android.com/reference/android/net/VpnService
- WireGuard (precedent for a minimal, native `VpnService` client) — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Tor specifications (circuit lifecycle precedent) — https://spec.torproject.org/
