# Windows Client — Rust + WinTun

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §9 · **Decision:** [ADR-0020](../adr/0020-client-architecture.md)

## 1. Purpose

Specify the Windows StarsVPN client at design level: the Rust core plus WinTun tunnel, the
privileged-service / GUI split (auto-start and recovery), DNS and route management on Windows,
the WFP kill switch, the signed secure-update channel, and driver considerations.

## 2. Scope

Windows platform specifics only. The shared protocol is [client-protocol.md](client-protocol.md);
policies are [dns-protection.md](dns-protection.md), [kill-switch.md](kill-switch.md),
[tunnel-management.md](tunnel-management.md); wallet UX is [wallet-integration.md](wallet-integration.md).

## 3. Background & research

Windows has no VpnService-equivalent user API: a VPN client must create a virtual adapter itself
and enforce its own traffic policy. WinTun — the WireGuard project's open-source, ring-buffer TUN
driver for Windows — is the established precedent for exactly this shape (a userspace client
reading/writing a ring buffer against a signed kernel driver), and the WFP is the platform's
native in-kernel traffic-filtering surface, which is where a fail-closed kill switch belongs. The
Rust core shared with Linux ([ADR-0020](../adr/0020-client-architecture.md)) carries the
crypto/session state machine, wire format, and voucher logic, so Windows adds only the OS layer.

## 4. Design

### 4.1 Architecture: Rust core, privileged service, unprivileged GUI

- **Service (Rust, Windows service):** owns the WinTun adapter and ring sessions, applies routes,
  DNS settings, and WFP filters; runs under a dedicated local account with the minimum rights
  needed for driver/WFP operations.
- **GUI (Rust or thin native front end):** unprivileged; talks to the service over a named pipe
  with an ACL restricted to the interactive user and a **validated, closed message interface** —
  the GUI can never make the service execute arbitrary operations.
- The service is the *only* component that touches keys' runtime use: session keys live in the
  service process memory; persisted secrets wrap via **DPAPI** (candidate,
  [ADR-0020](../adr/0020-client-architecture.md) security consequences) under the service/host
  identity, never in world-readable storage.

### 4.2 Service integration: auto-start and recovery

- **Auto-start:** automatic (delayed) start via the Service Control Manager, enabled by the
  installer at the user's explicit choice; headless operation is thereby covered.
- **Recovery:** SCM failure actions restart the service (candidate: restart on first two
  failures with escalating delays); on restart the kill switch engages **before** any circuit
  exists — a restart never leaks ([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.5).
- **Watchdog:** the service self-reports health; a hung tunnel loop triggers a controlled
  restart with filters intact.

### 4.3 WinTun tunnel

The service creates the WinTun adapter, assigns the reduced interface MTU
([../architecture/data-plane.md](../architecture/data-plane.md) §4.4, exact value candidate),
and moves packets between the ring buffers and the shared onion layer engine
([../routing/packet-format.md](../routing/packet-format.md)) — never copying more than needed
per packet. Adapter lifecycle follows the session state machine of
[tunnel-management.md](tunnel-management.md) §4.

### 4.4 DNS and route management

- **Routes:** the service installs default-route coverage on the WinTun adapter (either
  `0.0.0.0/0` + `::/0` or the split `0.0.0.0/1` + `128.0.0.0/1` pattern to coexist with other
  VPN software; choice candidate, tested), with the tunnel interface metric preferred. The
  service's own node sockets bind explicitly and are exempted by WFP permit rules — not by route
  tricks.
- **DNS:** the WinTun adapter carries the tunnel-internal resolver exclusively; WFP blocks
  outbound UDP/TCP 53 and DoT 853 on all non-tunnel interfaces
  ([dns-protection.md](dns-protection.md) §4.3). Browser DoH to remote resolvers is *not* a leak
  — it rides the tunnel and resolves at the exit like any traffic.
- **IPv6:** either tunneled or WFP-blocked per the platform policy row — never silently leaked.

### 4.5 Kill switch via WFP

Fail-closed filter set, owned by the service: block-all outbound at the ALE connect layers,
with explicit permits only for (a) the service's own flows to node endpoints (by executable and
remote endpoint) and (b) traffic on the tunnel interface. Filters are installed **before** the
first connection attempt and removed **only** on user-initiated disconnect
([kill-switch.md](kill-switch.md) §4.2). **Boot-time filter objects** cover the window between
machine boot and service start ([kill-switch.md](kill-switch.md) §4.4). A GUI crash cannot weaken
the switch — the GUI does not own the filters.

### 4.6 Secure update channel

Release manifests (binary hashes, versions, config-format versions) are **signed** with the
project release key (ML-DSA-65; optional SLH-DSA long-lived anchor), mirroring the node upgrade
design ([../architecture/control-plane.md](../architecture/control-plane.md) §4.6,
[../nodes/operations.md](../nodes/operations.md) §4.4). The service verifies the manifest before
any binary is executed and refuses unsigned or malformed updates — including the driver. Updates
apply as: verify manifest → stop tunnel with kill switch engaged → replace files → restart →
health check, with rollback on failure. App binaries are additionally code-signed per standard
Windows distribution practice; the signing infrastructure is a launch dependency (candidate
pipeline, not yet built).

### 4.7 Driver considerations

WinTun ships as a kernel-mode driver maintained and signed by the WireGuard project; the client
pins a reviewed driver version rather than fetching whatever is newest, verifies the driver
signature at install, and treats driver installation as a privileged, MSI-installer-owned step.
Driver absence, an out-of-date driver, or a Windows update that invalidates the driver is a
surfaced error (`TUNNEL_INTERFACE_ERROR` class), never a silent fall-back to unprotected
networking.

## 5. Dependencies

WinTun driver (reviewed pinned release); WFP; the shared Rust core (spec-conformance-tested
against [client-protocol.md](client-protocol.md)); signed release infrastructure; DPAPI.

## 6. Security assumptions

The service account's privileges cannot be assumed by unprivileged processes; WFP filters
persist per policy until removed; manifest signature verification is part of the update path,
not operator diligence; DPAPI-wrapped storage resists other local users.

## 7. Limitations

No installer, service, or GUI code exists; WFP interaction with third-party security software
(conflicting filter sets) is a known deployment risk requiring a compatibility test matrix;
the split-route-vs-default-route choice interacts with other VPN products and is decided by
test, not decree.

## 8. Test requirements

Per [../testing/vpn-testing.md](../testing/vpn-testing.md): leak suites (DNS/IPv4/IPv6) across
steady state, reconnect, network change, service crash/restart, and **reboot** (boot-time filter
coverage asserted); kill-switch bypass attempts from unprivileged processes; downgrade-refusal
vectors; unsigned-update refusal; driver-signature checks; golden-vector conformance of the Rust
core.

## 9. Implementation status

**PROPOSED** — design only; no Windows code, installer, or driver integration exists
(milestone M4, [../ROADMAP.md](../ROADMAP.md)).

## 10. Related documents

- [overview.md](overview.md) · [client-protocol.md](client-protocol.md) ·
  [tunnel-management.md](tunnel-management.md) · [dns-protection.md](dns-protection.md) ·
  [kill-switch.md](kill-switch.md) · [linux.md](linux.md) (shared Rust core) ·
  [wallet-integration.md](wallet-integration.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) §4.6 ·
  [../routing/packet-format.md](../routing/packet-format.md)
- [../nodes/operations.md](../nodes/operations.md) (signed-manifest upgrade precedent)
- [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md) ·
  [../SPEC.md](../SPEC.md) §31

## 11. References

- WinTun — https://www.wintun.net/
- WireGuard (precedent for the WinTun + service split) — https://www.wireguard.com/
- Windows Filtering Platform — https://learn.microsoft.com/en-us/windows/win32/fwp/windows-filtering-platform
- FIPS 204 (ML-DSA, signed manifests) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA, optional long-lived anchors) — https://csrc.nist.gov/pubs/fips/205/final
