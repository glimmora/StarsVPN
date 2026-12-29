# iOS Client — Swift + NetworkExtension

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §9 · **Decision:** [ADR-0020](../adr/0020-client-architecture.md)

## 1. Purpose

Specify the iOS StarsVPN client at design level: Swift architecture around a NetworkExtension
packet tunnel provider, keychain secure storage, PQ session negotiation on mobile, reconnect
behavior, notification constraints, and Apple review considerations.

## 2. Scope

iOS platform specifics only. The shared protocol is [client-protocol.md](client-protocol.md);
policies are [dns-protection.md](dns-protection.md), [kill-switch.md](kill-switch.md),
[tunnel-management.md](tunnel-management.md); wallet UX is [wallet-integration.md](wallet-integration.md).

## 3. Background & research

iOS permits exactly one sanctioned VPN mechanism: a NetworkExtension **packet tunnel provider**
— a separate, system-supervised process that receives all device traffic matched by its route
and DNS declarations and runs under strict system memory limits. This shape has two consequences
a design must accept: (a) while the tunnel is "connected", traffic that the provider does not
forward is **blackholed by construction** — the platform-native fail-closed baseline; and (b)
the provider is not the app — UI, wallet interaction, and user settings live in the container
app, with the provider doing only tunnel work. WireGuard's iOS client established this split as
the standard pattern for a protocol-complete tunnel in a provider.

## 4. Design

### 4.1 Architecture: container app + packet tunnel provider

- **Container app (Swift):** onboarding, connection controls, profiles and exit selection,
  wallet screens ([wallet-integration.md](wallet-integration.md)), the key-wrapping and tier
  displays, and the always-on/on-demand settings UI. Installs the VPN configuration
  (`NEVPNManager`) after user consent; the user authenticates the profile in Settings per
  platform rules.
- **Packet tunnel provider (Swift, separate process):** owns the tunnel state machine
  ([tunnel-management.md](tunnel-management.md) §4), the shared negotiation and framing
  ([client-protocol.md](client-protocol.md)), and the packet read/write loop. It holds session
  keys in memory only and persists nothing but wrapped, non-traffic state.
- The provider implements the same spec against **shared golden test vectors** as Android,
  Windows, and Linux ([ADR-0020](../adr/0020-client-architecture.md)) — no iOS protocol variant.

### 4.2 Tunnel configuration

`NEPacketTunnelNetworkSettings` declares: tunnel addresses; routes for **both IPv4 and IPv6** —
either family is tunneled, or captured and dropped inside the provider; **DNS settings with an
empty match-domain list**, forcing all system DNS through the tunnel-internal resolver
([dns-protection.md](dns-protection.md) §4.5); and the reduced interface MTU
([../architecture/data-plane.md](../architecture/data-plane.md) §4.4, candidate value). Because
route capture is all-or-nothing here, no route may be left outside the tunnel — excluding a
family would be a leak path, so unsupported families are captured and dropped instead.

### 4.3 Keychain secure storage

- Long-lived secrets (wrapped wallet-session material, provider configuration) use the keychain
  with device-only accessibility classes (candidate: after-first-unlock, this-device-only).
- Per-hop session keys are memory-only; teardown erases them.
- **Secure Enclave note (honesty):** the Secure Enclave cannot hold ML-DSA keys natively — it
  generates and uses specific EC key types. The candidate design therefore wraps PQ key material
  with a Secure-Enclave-protected key so any use requires on-device unwrapping, rather than
  claiming Enclave-resident PQ keys ([quill-wallet.md](quill-wallet.md) §4.3).

### 4.4 PQ session negotiation on mobile

Per-hop hybrid X25519 + ML-KEM-768 over the full transcript
([../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md)) runs inside
the provider; kilobyte-scale setup messages (FIPS 203 sizes) are streamed through the framing
rather than duplicated in memory, respecting provider memory limits. Classical-only offers are
silently refused (client-enforced downgrade refusal, [SPEC-CANON.md](../../SPEC-CANON.md) §5),
surfacing `POLICY_FLOOR_REFUSED` from the shared registry. Rekey epochs and heartbeat cadence
are candidate constants tuned with on-device battery benchmarks; **no battery or throughput
figures are claimed until measured**.

### 4.5 Reconnect behavior

Network changes are observed inside the provider (candidate: `NWPathMonitor`) and trigger a
**fresh circuit** — new route, new nonce, new keys ([../routing/failure-recovery.md](../routing/failure-recovery.md) §4.6).
Between failure detection and the new circuit reaching Active, the provider forwards nothing:
device traffic is blackholed, which is exactly the fail-closed requirement
([kill-switch.md](kill-switch.md) §4.2). **On-demand rules** (candidate policy: connect on any
network, optional trusted-Wi-Fi exceptions off by default) implement always-on; the system VPN
indicator shows state to the user.

### 4.6 Notification constraints

The provider cannot post arbitrary user notifications; the container app may show local
notifications for state transitions (kill switch engaged, reconnecting, escrow budget low), and
the system already displays the VPN status icon. There is no persistent background execution
outside the NE session — reconnect work happens inside the provider, not in the app. UI state
surfaces must therefore treat notifications as best-effort, with the in-app state as the source
of truth.

### 4.7 Apple review considerations

- The NetworkExtension entitlement requires Apple approval; review can reject or delay — iOS is
  plausibly the ADR-0020 "slowest platform" release gate, planned for explicitly.
- App Review requires a privacy policy and accurate data-use disclosure; StarsVPN's logging
  policy (no browsing history, no DNS activity, no endpoints in logs — master spec Part XVI §42)
  must be stated in the App Store privacy declarations exactly as implemented.
- Wallet tiers are labeled honestly per [quill/smart-account.md](../quill/smart-account.md) —
  the no-PQ-badge-for-EOA rule is a correctness requirement on every store surface.
- Subscription/paid-services rules do not apply to the STV payment flow (in-app purchases are not
  used); this boundary is documented in review notes (candidate submission materials).

## 5. Dependencies

Apple SDK (NetworkExtension, keychain, Secure Enclave); maintained FIPS 203/204 libraries with
Swift bindings; signed directory snapshots; escrow authorization via the settlement plane.

## 6. Security assumptions

Keychain-backed storage resists the local adversary model; route+DNS capture semantics hold
while the tunnel is connected; the provider process enforces its forwarding gate (nothing leaves
outside a live circuit); wrapped-key unwrapping is device-bound.

## 7. Limitations

No entitlement, app, or provider code exists. Provider memory limits cap headroom and must be
validated with the real PQ handshake sizes on target devices. App Store acceptance timing is
outside project control and is a release-scheduling risk, not an engineering uncertainty.

## 8. Test requirements

Per [../testing/vpn-testing.md](../testing/vpn-testing.md): DNS/IPv4/IPv6 leak suites across
steady state, reconnect, network change (Wi-Fi↔cellular), provider crash/restart, and
tunnel-reconfiguration states; DNS-capture assertion (empty match-domains); memory-limit
headroom tests in the provider; downgrade-refusal vectors; on-demand rule behavior; notification
content checks (no traffic details).

## 9. Implementation status

**PROPOSED** — design only; no iOS code exists (`clients/` scaffolded; milestone M4,
[../ROADMAP.md](../ROADMAP.md)).

## 10. Related documents

- [overview.md](overview.md) · [client-protocol.md](client-protocol.md) ·
  [tunnel-management.md](tunnel-management.md) · [dns-protection.md](dns-protection.md) ·
  [kill-switch.md](kill-switch.md) · [wallet-integration.md](wallet-integration.md) ·
  [quill-wallet.md](quill-wallet.md)
- [../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md) ·
  [../routing/failure-recovery.md](../routing/failure-recovery.md)
- [../quill/smart-account.md](../quill/smart-account.md)
- [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md) ·
  [../SPEC.md](../SPEC.md) §33

## 11. References

- Apple NetworkExtension — https://developer.apple.com/documentation/networkextension
- WireGuard (precedent for the container/provider split) — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
