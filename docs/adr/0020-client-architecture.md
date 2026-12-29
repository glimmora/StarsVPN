# ADR-0020: Client Architecture — Native Per-Platform Clients over One Shared Protocol

- **Status:** Accepted, canonical for v0.1.0
- **Date:** 2026-12-19
- **Purpose / Scope:** Defines the four platform clients (Android, Windows, Linux, iOS), the
  shared protocol/negotiation/ABI/ABI-format spec they must implement identically, the shared
  Rust core, and the rejected shortcuts. Per SPEC-CANON §9 and master spec Part XIII §30–§34.

## Problem

StarsVPN ships on four operating systems whose VPN integration APIs are fundamentally native
(VpnService on Android, WinTun on Windows, systemd/nftables on Linux, NetworkExtension on iOS).
The classic failure mode is a per-platform protocol fork: four wire formats, four crypto
negotiations, four bug surfaces — which for a *privacy* product means four sets of leaks.

## Requirements

- Native clients: **Android (Kotlin, VpnService)**, **Windows (Rust + WinTun)**,
  **Linux (Rust + systemd/nftables)**, **iOS (Swift, NetworkExtension)** (SPEC-CANON §9).
- One shared protocol (`docs/clients/client-protocol.md`), shared negotiation, shared ABIs,
  shared error codes, shared chain configuration; **no per-platform protocol forks**
  (master spec Part XIII §34).
- Mandatory leak protection on every platform: DNS, IPv4, IPv6; mandatory kill switch.
- Wallet tiers displayed honestly (CLASSICAL / HYBRID / POST-QUANTUM SMART ACCOUNT,
  SPEC-CANON §3); PQ session negotiation per ADR-0011/0018; downgrade refusal client-enforced.
- Cross-platform interoperability testing is mandatory (master spec Part VI §9.5).

## Research

- **WireGuard** (https://www.wireguard.com/): the strongest precedent — a single precisely
  specified protocol with small, auditable per-platform implementations sharing one
  conformance-tested wire format; demonstrates that "one spec, many native ports" scales.
- **Tor specifications** (https://spec.torproject.org/): the deployed example of strict protocol
  specification discipline across multiple independent implementations — with the counter-lesson
  that implementation drift is a constant engineering cost requiring shared test vectors.
- **Avalanche L1 docs** (https://build.avax.network/docs/avalanche-l1s): one chain configuration
  (Chain ID candidate 42661), one ABI set, one RPC configuration — centralized in the shared
  spec so all four clients inherit identical chain parameters.
- **FIPS 203** (https://csrc.nist.gov/pubs/fips/203/final): handshake sizes (ML-KEM-768:
  1,184-byte keys / 1,088-byte ciphertexts) matter for mobile handshake UX and TCP buffering —
  one shared negotiation format avoids four divergent MTU/padding decisions (ADR-0012).

## Alternatives considered

1. **Cross-platform web/Electron shortcut** — rejected: browsers/Electron cannot implement the
   OS tunnel capture, kill switch, or DNS/firewall control the platform APIs provide; large
   memory footprint; no VpnService/NetworkExtension/WinTun equivalents. A VPN client must own
   the OS network layer.
2. **Per-platform protocol forks** — rejected: drift produces platform-specific privacy leaks
   and triples security review; explicitly forbidden by master spec Part XIII §34.
3. **One cross-platform GUI toolkit everywhere** — rejected: still needs OS-native tunnel and
   service integration per platform, so it only adds an abstraction layer on top of native work
   without removing it.
4. **One Rust core on all four platforms** (Android via JNI/NDK, iOS via FFI) — considered
   seriously; rejected for v0.1.0 as the default because Android/iOS mandate Kotlin/Swift
   lifecycles and their networking/crypto APIs, and the FFI/bridge surface grows large; kept as
   a revisitable candidate if maintenance evidence favors it.

## Decision

- **Four native clients** implementing one shared protocol specification
  (`docs/clients/client-protocol.md`, one negotiation format, one ABI set, shared error codes
  and chain configuration):
  - **Android — Kotlin + VpnService**: VPN lifecycle, PQ handshake, node selection, wallet
    integration, STV payment, route management, DNS/IPv4/IPv6 leak prevention, kill switch,
    reconnection, notifications, secure local storage, background reliability.
  - **Windows — Rust + WinTun**: tunnel management, service integration, node selection, wallet,
    kill switch, DNS leak protection, secure updates, service recovery.
  - **Linux — Rust + systemd/nftables**: systemd service, CLI, headless operation, autostart,
    firewall integration, DNS protection, route management, wallet integration; node operation
    where appropriate.
  - **iOS — Swift + NetworkExtension**: VPN lifecycle, secure key storage, wallet, PQ session
    negotiation, route selection, DNS protection, reconnection, notifications where supported.
- **Shared Rust core reused by Windows and Linux**: crypto/session state machine, wire
  format, negotiation, voucher accounting logic — identical logic on both desktop platforms;
  Android and iOS implement the same wire format against the shared spec and **shared golden test
  vectors** published with the protocol spec, so every platform is conformance-tested against
  the same fixtures.
- **Interoperability gates:** CI must run cross-client tests (each client against node
  reference vectors, plus negative vectors: invalid ciphertexts, replayed nonces, downgrade
  attempts) before release — per master spec Part VI §9.5.
- **Wallet integration** follows [ADR-0008 — EVM wallet compatibility](0008-evm-wallet-compatibility.md)
  (EVM wallets) and [ADR-0009 — PQ wallet migration](0009-pq-wallet-migration.md);
  tier labels are shared UI copy across platforms to avoid divergent honesty.

## Security consequences

Native implementations gain platform-attested storage (Keychain, Keystore, DPAPI/libsecret
candidates) for keys; the cost is four security-review surfaces mitigated by the shared spec and
golden vectors. Kill-switch and leak-protection semantics must be tested per platform — they are
OS-specific and are exactly where forks would leak. Shared Rust core minimizes the
highest-risk logic (crypto/session) to one auditable implementation on desktop.

## Privacy consequences

One negotiation format means one set of wire-format fingerprints; padding/framing decisions are
made once (ADR-0012) so no platform emits a distinguishable variant. Client telemetry follows
the logging policy (master spec Part XVI §42) — no browsing history in client logs, identical
policy text enforced across platforms.

## Performance consequences

Native tunnel stacks avoid interpreter/runtime overhead (contrast the rejected Electron path);
PQ handshakes (KEM-sized messages) are implemented once per platform against the shared
framing. Startup/battery characteristics differ per platform and must be benchmarked per
platform before release claims (no figures claimed now).

## Economic consequences

Four parallel implementations raise maintenance cost; the shared protocol spec, golden vectors,
and the desktop Rust core concentrate effort where risk is highest. Cost is accepted explicitly
to avoid the privacy/security costs of forks; release cadence is governed by the
slowest-platform conformance gate, which must be planned for.

## Migration requirements

Protocol version negotiation (ADR-0018) is identical on all platforms; a new suite or wire
format version ships in the shared spec first, then to all clients in lockstep within a
migration window (candidate cadence by governance). A platform falling behind blocks the
protocol bump for all — release engineering must plan for that. `docs/clients/client-protocol.md`
is the single source of truth; the Rust core cannot diverge from it (spec-conformance tests).

## Rejected alternatives

- Cross-platform web/Electron shortcuts; per-platform protocol forks; single GUI toolkit for
  all platforms; Rust core everywhere by default (all above).
- "Shared core first, figure out native later" staging (rejected: OS tunnel integration is the
  schedule-critical path, not an afterthought).

## Test requirements

Per-platform: DNS/IPv4/IPv6 leak tests (including reconnection and kill-switch states), tunnel
lifecycle, PQ handshake with invalid-ciphertext/replay/downgrade vectors, wallet tier display
accuracy. Cross-platform: golden-vector conformance, client↔node interoperability, error-code
parity (identical error for identical condition on every platform).

## Related ADRs/documents

- [ADR-0011 — Onion routing](0011-onion-routing.md) and [ADR-0012 — Sphinx vs Outfox](0012-sphinx-vs-outfox.md)
  — the wire format clients implement.
- [ADR-0018 — Cryptographic agility](0018-cryptographic-agility.md) — client-enforced downgrade refusal.
- [ADR-0008 — EVM wallet compatibility](0008-evm-wallet-compatibility.md),
  [ADR-0009 — PQ wallet migration](0009-pq-wallet-migration.md) — wallet integration.
- [../SPEC.md](../SPEC.md) Part XIII §29–§34, Part VI §9.5; [../../SPEC-CANON.md](../../SPEC-CANON.md) §3, §9.

## Implementation status

**PROPOSED** — architecture canonical for v0.1.0; no client code exists yet
(`clients/` platform directories are scaffolded only). `docs/clients/client-protocol.md` and the
golden test vectors are required deliverables of Phase 12 (Clients, master spec Part XXII).

## References

- WireGuard — https://www.wireguard.com/
- Tor specifications — https://spec.torproject.org/
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
