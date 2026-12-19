# Kill Switch — Fail-Closed Protection on Every Platform

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §9 · **Decision:** [ADR-0020](../adr/0020-client-architecture.md)

## 1. Purpose

Specify the client kill switch: trigger conditions, fail-closed semantics, per-platform
enforcement mechanics (Android `VpnService` rules, WFP on Windows, nftables on Linux,
NetworkExtension rules on iOS), always-on modes, and test requirements. The kill switch is
mandatory on every platform ([SPEC-CANON.md](../../SPEC-CANON.md) §9).

## 2. Scope

Kill-switch policy and enforcement only. DNS/IPv6 leak mechanics are
[dns-protection.md](dns-protection.md); session timing is [tunnel-management.md](tunnel-management.md);
failure classes are [../architecture/data-plane.md](../architecture/data-plane.md) §4.5 and
[../routing/failure-recovery.md](../routing/failure-recovery.md).

## 3. Background & research

A privacy client's most dangerous moment is the gap: between circuits, during rekeys, after a
crash — precisely when a naive stack falls back to the physical network and leaks identity. The
routing design already mandates fail-closed behavior between failure detection and a new
Active circuit ([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.5); this file
defines how each platform's OS-level primitives enforce it, including the windows *around* the
client process (boot, crash, service restart) that application code alone cannot cover. Each
platform offers a different primitive set — and that is exactly where a per-platform protocol
fork would leak; the *policy* is therefore shared and only the *mechanism* is native.

## 4. Design

### 4.1 Triggers (identical conditions, all platforms)

1. Tunnel down: relay death, teardown, circuit expiry.
2. Node failure detected (heartbeat/idle timeout, adjacent-hop liveness).
3. Rekey failure (epoch mismatch or derivation failure → teardown, not degrade).
4. Network change (Wi-Fi↔cellular, DHCP renewal changing the underlying network).
5. Escrow budget exhaustion (graceful teardown, switch stays engaged until user acts).
6. Client crash/restart and boot: the switch engages **before** any circuit exists.
7. User-initiated connect: engaged from the first setup attempt until Active.

### 4.2 Fail-closed semantics

- From any trigger until a circuit is **Active**: zero packets leave the device outside a live
  circuit — no DNS fallback, no IPv4/IPv6 egress, no ICMP side-channel.
- The switch engages by default on startup and on crash-restart; applications observe a
  blackholed network rather than an open one.
- Rules are removed **only** on user-initiated disconnect — never on failure, never on process
  death where the platform supports persistence.
- The switch state is always user-visible (notification/UI/indicator) and test-assertable
  ([tunnel-management.md](tunnel-management.md) §4.5).

### 4.3 Platform enforcement mechanics

| Platform | Mechanism | Notes |
|---|---|---|
| Android | `VpnService` route capture + forwarding gate; OS "Block connections without VPN" (always-on pair) | while the service runs, app traffic is captured; the service forwards nothing without a live circuit; the OS-level block covers service death and reboot when enabled |
| Windows | WFP filters at the ALE connect layers owned by the service; **boot-time filter objects** | block-all with narrow permits (service→node endpoints; tunnel interface); boot-time objects cover the boot→service-start window; a GUI crash cannot weaken the switch |
| Linux | nftables `inet` table (v4+v6) owned by the privileged daemon | default-drop output policy with permits for node endpoints and the tunnel interface; installed before first connection; removed only on clean disconnect ([linux.md](linux.md) §4.3) |
| iOS | NetworkExtension capture + in-provider drop | included routes deliver all traffic to the provider; the provider forwards only into a live circuit; capture semantics make gaps blackholes by construction ([ios.md](ios.md) §4.2) |

Permit discipline is narrow and explicit: only the client's own authenticated flows to node
endpoints (and, where enabled, configured node listeners in Linux node-operation mode) may
bypass the block; permits are endpoint- and process-scoped, not wildcard rules.

### 4.4 Always-on modes

- **Android:** user enables always-on VPN + "Block connections without VPN"; the client
  requests, explains, and where possible verifies these settings; the system then restarts the
  service after reboot/process death and drops traffic during gaps.
- **Windows:** service auto-start (delayed) plus boot-time WFP filters; SCM failure actions
  restart the service into an engaged state.
- **Linux:** `systemctl enable` + unit ordering after `network-online.target`; filters engage
  before any tunnel work at daemon start.
- **iOS:** on-demand rules (candidate policy: connect on any network) keep the tunnel coming
  back; the system VPN indicator shows state.

### 4.5 Interaction with escrow and wallet states

Budget exhaustion is a trigger (§4.1.5): the client stops forwarding and surfaces the honest
state; topping up escrow is the user's action
([wallet-integration.md](wallet-integration.md) §4.4). No trigger ever permits degraded
unprotected operation — availability is deliberately traded for leak-safety
([../routing/failure-recovery.md](../routing/failure-recovery.md) §7).

## 5. Dependencies

Per-platform enforcement primitives (§4.3); session-state feedback from
[tunnel-management.md](tunnel-management.md) §4.1 (a circuit is Active or it is not);
heartbeat/liveness detection ([client-protocol.md](client-protocol.md) §4.6).

## 6. Security assumptions

Unprivileged applications cannot bypass each platform's enforcement (route capture, WFP,
nftables, NE capture); the enforcement owner is the privileged component (service/daemon/
provider), not user-facing UI; boot-time coverage exists where the platform provides it
(Windows filters, Android OS block, Linux unit ordering, iOS on-demand).

## 7. Limitations

Application-level capture on Android depends on the user enabling the OS-level pair (requested,
not force-able); iOS offers no boot-time filter primitive — protection before first unlock
relies on on-demand rules and system behavior, tested as such; third-party security software on
Windows can conflict with WFP filter sets (compatibility matrix required); none of this is
implemented today.

## 8. Test requirements

Per [../testing/vpn-testing.md](../testing/vpn-testing.md), each platform runs the trigger
matrix (§4.1) and asserts zero non-tunnel egress during every engaged window, including: crash
and crash-restart; reboot/always-on start; network-change races (change events during
handshake); rekey-failure teardown; service/daemon death with the UI killed; and rule cleanup
only on clean disconnect. Negative tests attempt bypass from unprivileged processes/users.
Enforcement counters (nftables, WFP) are asserted empty of leaks in every state.

## 9. Implementation status

**PROPOSED** — kill-switch design is canonical for all four clients; no platform enforcement
code exists (milestone M4, [../ROADMAP.md](../ROADMAP.md)).

## 10. Related documents

- [overview.md](overview.md) · [dns-protection.md](dns-protection.md) · [tunnel-management.md](tunnel-management.md) ·
  [client-protocol.md](client-protocol.md) · [android.md](android.md) · [windows.md](windows.md) ·
  [linux.md](linux.md) · [ios.md](ios.md)
- [../routing/failure-recovery.md](../routing/failure-recovery.md) ·
  [../architecture/data-plane.md](../architecture/data-plane.md) §4.5
- [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md) ·
  [../SPEC.md](../SPEC.md) §30–§34

## 11. References

- Android `VpnService` — https://developer.android.com/reference/android/net/VpnService
- Windows Filtering Platform — https://learn.microsoft.com/en-us/windows/win32/fwp/windows-filtering-platform
- nftables — https://netfilter.org/projects/nftables/
- Apple NetworkExtension — https://developer.apple.com/documentation/networkextension
- WireGuard (native kill-switch precedent) — https://www.wireguard.com/
- Tor specifications (fail-closed relay behavior) — https://spec.torproject.org/
