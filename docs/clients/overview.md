# Clients Overview — Four Native Clients over One Shared Protocol

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §3, §9 · **Decision:** [ADR-0020 — Client architecture](../adr/0020-client-architecture.md)

## 1. Purpose

Index the client documentation corpus and state the two rules that govern every StarsVPN platform
client: **native OS integration** and **one shared protocol**. This is the entry point to
`docs/clients/`; wire-level details live in [client-protocol.md](client-protocol.md) and platform
mechanics in the per-platform files.

## 2. Scope

Client design corpus only (the eleven files in §4.5). Node software is
[../nodes/overview.md](../nodes/overview.md); the planes the clients talk to are
[../architecture/control-plane.md](../architecture/control-plane.md),
[../architecture/data-plane.md](../architecture/data-plane.md), and
[../architecture/settlement-plane.md](../architecture/settlement-plane.md). No client code exists
today beyond the plan in [../../clients/README.md](../../clients/README.md).

## 3. Background & research

ADR-0020 selected four native clients over a single shared protocol spec, after rejecting the
Electron/web shortcut (browsers cannot own the OS network layer), per-platform protocol forks
(four wire formats mean four leak surfaces), and one GUI toolkit everywhere (it does not remove
the native work). WireGuard is the precedent: one precisely specified wire format, several small
native ports, conformance-tested against shared vectors. Tor shows the cost of drift without
shared test discipline. PQ handshake sizes (ML-KEM-768: 1,184-byte keys / 1,088-byte ciphertexts,
FIPS 203) are the reason framing and padding decisions are made once, centrally — not four times.

## 4. Design

### 4.1 Platform matrix

| Platform | Language | Tunnel integration | Kill-switch enforcement | UI shape |
|---|---|---|---|---|
| Android | Kotlin | `VpnService` packet capture | route capture + always-on "block connections without VPN" | GUI app + foreground service |
| Windows | Rust | WinTun ring-buffer TUN driver | Windows Filtering Platform (WFP) filters | GUI + privileged Windows service |
| Linux | Rust | TUN device, systemd-managed | nftables `inet` table owned by the daemon | CLI-first + daemon |
| iOS | Swift | NetworkExtension packet tunnel provider | full route capture + in-provider drop, on-demand rules | GUI container app + provider extension |

Windows and Linux additionally share **one Rust core** (crypto/session state machine, wire
format, negotiation, voucher accounting logic); Android and iOS implement the same spec against
shared golden test vectors, so all four clients are conformance-tested against identical fixtures.

### 4.2 Shared-protocol principle (no forks)

- **One protocol, one negotiation format, one contract ABI set, one error-code registry**
  ([client-protocol.md](client-protocol.md)); identical chain configuration everywhere
  (candidate chain ID 42661, STV, 18 decimals).
- Identical error for an identical condition on every platform; error-code parity is a release
  gate (ADR-0020 test requirements).
- Protocol versions ship in the shared spec first, then to all clients in lockstep within a
  governance-defined migration window; the slowest platform blocks the bump
  ([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §4.3).

### 4.3 Feature baseline (mandatory on every platform)

1. **PQ session negotiation:** hybrid X25519 + ML-KEM-768 per hop over the full transcript
   ([../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md)); clients
   requiring PQ silently refuse classical-only fallback.
2. **Leak protection:** DNS, IPv4, and IPv6 leak prevention — no silent leak of any family
   ([dns-protection.md](dns-protection.md)).
3. **Kill switch:** fail-closed on every trigger condition ([kill-switch.md](kill-switch.md)).
4. **Privacy profiles:** `LOW_LATENCY`, `BALANCED_PRIVACY`, `HIGH_ANONYMITY` and the exit
   selection policies of [../routing/exit-selection.md](../routing/exit-selection.md).
5. **Honest wallet tiers:** `CLASSICAL`, `HYBRID`, `POST-QUANTUM SMART ACCOUNT` always visible;
   never a PQ badge for a plain EVM address
   ([wallet-integration.md](wallet-integration.md), [quill-wallet.md](quill-wallet.md)).
6. **Honest claims:** multi-hop VPN does not guarantee anonymity against a global passive
   adversary ([SPEC-CANON.md](../../SPEC-CANON.md) §6); no performance figures claimed.

### 4.4 Session behavior

Tunnel lifecycle, reconnection, profile-driven behavior, and error surfacing are defined once in
[tunnel-management.md](tunnel-management.md) and instantiated per platform.

### 4.5 Directory index

| File | Contents |
|---|---|
| [overview.md](overview.md) | this file — matrix, shared-protocol principle, baseline, index |
| [android.md](android.md) | Android: Kotlin + `VpnService` lifecycle, storage, notifications, battery |
| [windows.md](windows.md) | Windows: Rust + WinTun, service integration, WFP kill switch, signed updates |
| [linux.md](linux.md) | Linux: Rust CLI + daemon, systemd, nftables, DNS per-config, headless mode |
| [ios.md](ios.md) | iOS: Swift NetworkExtension, keychain, reconnect, Apple review considerations |
| [wallet-integration.md](wallet-integration.md) | EVM wallets, chain add (42661 candidate), tiers, tx status, events |
| [quill-wallet.md](quill-wallet.md) | post-quantum wallet experience, key ceremonies, migration, honest status |
| [tunnel-management.md](tunnel-management.md) | session lifecycle, reconnect policies, profiles, rotation UX |
| [dns-protection.md](dns-protection.md) | exit-resolved DNS design, per-platform enforcement, IPv6 policy |
| [kill-switch.md](kill-switch.md) | triggers, fail-closed semantics, per-platform enforcement, always-on |
| [client-protocol.md](client-protocol.md) | shared negotiation, framing, session binding, heartbeats, error codes |

## 5. Dependencies

Signed directory snapshots and node identity (control plane); escrow authorization (settlement
plane); maintained FIPS 203/204 crypto libraries (never hand-rolled, [SPEC-CANON.md](../../SPEC-CANON.md) §5);
platform SDKs: Android `VpnService`, WinTun driver, systemd/nftables, Apple NetworkExtension.

## 6. Security assumptions

Platform secure-storage APIs (Keystore, DPAPI/libsecret candidates, keychain) resist the local
adversary model; per-platform kill-switch mechanisms cannot be bypassed by ordinary applications;
the shared protocol needs security review once and conformance testing everywhere.

## 7. Limitations

Nothing is implemented; all runtime constants (heartbeat, rekey, replay window, MTU) are
candidates pending benchmarks. Four native clients mean four review surfaces — mitigated by the
shared spec and golden vectors, not eliminated. OS-vendor policy (notably Apple review for the
NetworkExtension entitlement) can gate releases; ADR-0020 accepts the slowest platform as the
release-gating conformance surface.

## 8. Test requirements

Per-platform: DNS/IPv4/IPv6 leak tests and kill-switch tests across reconnect, network-change,
and crash-restart states ([../testing/vpn-testing.md](../testing/vpn-testing.md)). Cross-platform:
golden-vector conformance, 4-client × node interoperability matrix, error-code parity, and
negative vectors (invalid ciphertext, replay, downgrade attempts) per
[../adr/0020-client-architecture.md](../adr/0020-client-architecture.md) and master spec Part VI §9.5.

## 9. Implementation status

**PROPOSED** — all eleven documents are design-level. No client code exists beyond the plan in
[../../clients/README.md](../../clients/README.md); clients are a Phase 12 deliverable
(milestone M4, [../ROADMAP.md](../ROADMAP.md)).

## 10. Related documents

- [client-protocol.md](client-protocol.md) · [tunnel-management.md](tunnel-management.md) ·
  [dns-protection.md](dns-protection.md) · [kill-switch.md](kill-switch.md) ·
  [wallet-integration.md](wallet-integration.md) · [quill-wallet.md](quill-wallet.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md) ·
  [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)
- [../SPEC.md](../SPEC.md) Part XIII §29–§34

## 11. References

- WireGuard — https://www.wireguard.com/
- Tor specifications — https://spec.torproject.org/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Android `VpnService` — https://developer.android.com/reference/android/net/VpnService
- Apple NetworkExtension — https://developer.apple.com/documentation/networkextension
- WinTun — https://www.wintun.net/
