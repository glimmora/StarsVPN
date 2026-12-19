# DNS Protection — Exit-Resolved DNS and Per-Platform Leak Prevention

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §9 · **Decision:** [ADR-0020](../adr/0020-client-architecture.md)

## 1. Purpose

Specify DNS leak prevention design for all four clients: the exit-resolved principle (DNS
handled inside the tunnel), the per-platform enforcement mechanics, the IPv6 policy (block or
tunnel — never silently leak), and the leak-test requirements.

## 2. Scope

DNS and address-family leak policy only. Kill-switch triggers and enforcement are
[kill-switch.md](kill-switch.md); session behavior is [tunnel-management.md](tunnel-management.md);
platform internals are in [android.md](android.md), [windows.md](windows.md), [linux.md](linux.md),
[ios.md](ios.md).

## 3. Background & research

Two classical DNS leak classes exist: (a) queries that bypass the tunnel entirely (OS or app
resolvers reaching a physical interface), and (b) queries inside the tunnel that reveal
destinations to an untrusted observer. StarsVPN's design resolves both with one principle:
**DNS is handled inside the tunnel and resolved at the exit** — the exit already sees
destinations by role ([../architecture/data-plane.md](../architecture/data-plane.md) §4.6), so
exit-side resolution adds no new knowledge, while no ISP or on-path observer ever sees a query.
This also satisfies the mandatory DNS-leak-prevention requirement of
[SPEC-CANON.md](../../SPEC-CANON.md) §9 and master spec §30–§33, and matches the role boundary
that the entry node sees the client endpoint only.

## 4. Design

### 4.1 The exit-resolved principle

1. While a circuit is Active, the tunnel interface advertises a **tunnel-internal resolver
   address** as the system's DNS; all application queries ride the onion circuit and are
   resolved by the exit.
2. Enforcement never depends on applications honoring configuration: every platform also
   **blocks** DNS (UDP/TCP 53, DoT 853) to any non-tunnel interface, so a resolver that ignores
   the configured path is dropped, not leaked.
3. Between circuits (kill switch engaged), all egress — including DNS — is blocked: there is no
   DNS fallback, ever ([kill-switch.md](kill-switch.md) §4.2).
4. Encrypted DNS *inside* the tunnel (browser DoH to a remote resolver) is tunneled traffic,
   not a leak: it exits at the exit like any other flow.

### 4.2 Android

`VpnService.Builder` sets the tunnel DNS server to the tunnel-internal resolver; full-tunnel
route capture directs all application DNS into the tunnel. The OS `Private DNS` setting
(strict hostname mode) interplay is verified per Android release and covered by tests; where a
configuration cannot be guaranteed to route inside the tunnel, the client surfaces it and
fails closed ([android.md](android.md) §4.4).

### 4.3 Windows

The WinTun adapter carries the tunnel-internal resolver exclusively; WFP blocks port 53 and
853 on all non-tunnel interfaces ([windows.md](windows.md) §4.4). System-wide resolvers remain
configured but unreachable outside the tunnel; resolution happens only at the exit.

### 4.4 Linux

No single DNS API exists, so enforcement is per configuration system plus firewall
([linux.md](linux.md) §4.4):

- `systemd-resolved` systems: **per-link DNS** on the tunnel interface (primary candidate) via
  the resolved D-Bus API; global resolver configuration untouched.
- `resolvconf`-style systems: equivalent per-interface configuration, with the previous global
  setting restored on clean disconnect where per-interface configuration is unavailable.
- In all cases the nftables `inet starsvpn` table blocks 53/853 to non-tunnel interfaces — the
  actual guarantee, independent of application behavior.

### 4.5 iOS

`NEPacketTunnelNetworkSettings` DNS settings use an **empty match-domain list**, which forces
all system DNS through the specified tunnel resolver; the tunnel-internal resolver resolves via
the circuit at the exit ([ios.md](ios.md) §4.2).

### 4.6 IPv6 handling — block or tunnel, never silently leak

Per-platform policy, one rule: an address family is either **tunneled** or **hard-blocked**, and
which one is a tested property, not a default accident.

| Platform | Mechanism |
|---|---|
| Android | IPv6 either tunneled via builder routes, or captured with routes and dropped inside the service — never left outside |
| Windows | IPv6 tunneled, or WFP-blocked on physical interfaces |
| Linux | `inet` family nftables table covers v4 and v6 in one ruleset; v6 is tunneled or dropped by the same policy |
| iOS | v6 routes are included (tunneled) or captured and dropped by the provider — **excluded routes are forbidden** (exclusion is a leak path) |

Dual-stack circuits (v6 carried end-to-end) are a candidate capability pending benchmarks; until
then every platform blackholes v6 rather than leaking it.

## 5. Dependencies

Per-platform enforcement primitives (builder/`Private DNS` behavior, WFP, nftables, NE DNS
settings); the client kill switch for between-circuit windows; exit nodes resolving at the data
plane's exit role.

## 6. Security assumptions

Platform DNS-capture semantics hold while a tunnel is Active; enforcement blocking (53/853)
cannot be bypassed by unprivileged applications per platform; the tunnel-internal resolver
rejects queries that do not originate inside the tunnel.

## 7. Limitations

`Private DNS` and third-party security-software interactions vary per OS release and require a
per-release compatibility matrix; split-DNS/enterprise scenarios are not special-cased in v1
(enterprise DNS that bypasses the tunnel is blocked, which may surprise enterprise users — an
honest, documented trade-off); no enforcement is implemented anywhere yet.

## 8. Test requirements

Per [../testing/vpn-testing.md](../testing/vpn-testing.md), every platform runs the leak suites
in at least these states: steady state; user-driven queries via OS resolver and application
resolvers; reconnection window; network change; crash-restart; boot/always-on start; kill-switch
engaged. Assertions: no DNS packet leaves a non-tunnel interface (enforcement counters);
no IPv4/IPv6 packet leaves outside a live circuit; resolver responses traceable to
exit-resolution. Negative vectors: hardcoded-resolver applications, DoT attempts on 853,
v6-only destinations under the blocked-v6 policy.

## 9. Implementation status

**PROPOSED** — design only; no enforcement code exists on any platform (milestone M4,
[../ROADMAP.md](../ROADMAP.md)).

## 10. Related documents

- [overview.md](overview.md) · [kill-switch.md](kill-switch.md) · [tunnel-management.md](tunnel-management.md) ·
  [android.md](android.md) · [windows.md](windows.md) · [linux.md](linux.md) · [ios.md](ios.md)
- [../architecture/data-plane.md](../architecture/data-plane.md) §4.6 ·
  [../routing/failure-recovery.md](../routing/failure-recovery.md) §4.5
- [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md) ·
  [../SPEC.md](../SPEC.md) §30–§34

## 11. References

- Android `VpnService` — https://developer.android.com/reference/android/net/VpnService
- Apple NetworkExtension — https://developer.apple.com/documentation/networkextension
- Windows Filtering Platform — https://learn.microsoft.com/en-us/windows/win32/fwp/windows-filtering-platform
- nftables — https://netfilter.org/projects/nftables/
- systemd-resolved — https://www.freedesktop.org/software/systemd/man/systemd-resolved.service.html
- WireGuard (full-tunnel route precedent) — https://www.wireguard.com/
