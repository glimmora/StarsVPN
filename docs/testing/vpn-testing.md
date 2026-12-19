# VPN Testing — End-to-End Transport, Routing, Leak Protection, Cross-Platform

**Status:** PROPOSED (no VPN session has ever run) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §6, §9 · **Spec:** [../SPEC.md](../SPEC.md) §50

## 1. Purpose

Define the end-to-end VPN test program: real client-to-node connectivity, multi-hop routing with
entry/middle/exit separation verification, exit selection policies including exact exit IP, route
diversity, node failure and recovery, DNS and IPv4/IPv6 leak tests, kill-switch enforcement, PQ
handshake completion, session rekeying, and cross-platform compatibility. These tests run against
a controlled lab network of real nodes and real clients — they certify the VPN as a product, not
as code units.

## 2. Scope

The integrated data and control planes. Cryptographic conformance is
[pqc-interoperability.md](pqc-interoperability.md); node units are [unit-testing.md](unit-testing.md);
measurement methodology is [performance.md](performance.md); adversarial-privacy evaluation is
[anonymity-testing.md](anonymity-testing.md); failure drills are [recovery.md](recovery.md).

## 3. Background & research

Master spec §50 lists the mandatory end-to-end areas. The transport design (per-hop keys at circuit
setup, symmetric onion layers, replay windows, rekeying) is
[../routing/onion-routing.md](../routing/onion-routing.md) and
[ADR-0011](../adr/0011-onion-routing.md); selection policies are
[../routing/exit-selection.md](../routing/exit-selection.md); the separation of roles' knowledge is
a design goal with a mandatory honest caveat — these tests verify implementation behavior, they do
not prove anonymity ([SPEC-CANON.md](../../SPEC-CANON.md) §6).

## 4. Design

### 4.1 Connectivity and routing

| Test | Verification |
|---|---|
| Real client-to-node connectivity | a client establishes a circuit and passes traffic to a destination through real nodes on the lab network ([../clients/client-protocol.md](../clients/client-protocol.md)) |
| Multi-hop routing | default 3-hop (entry → middle → exit) circuits; 2-hop where policy permits; each hop decodes only its layer |
| Entry/middle/exit separation | instrumented captures at every hop: entry sees only the client endpoint, middle sees only adjacent hops, exit sees only the destination — no role observes more than its slice ([../nodes/entry.md](../nodes/entry.md), [../nodes/middle.md](../nodes/middle.md), [../nodes/exit.md](../nodes/exit.md)) |
| Exact exit IP pinning | traffic egresses from the pinned exit IP, and only from it |
| Country/city selection | selection policies (random/fixed/country/city/exact-IP/rotating/session-pinned/custom) resolve to compliant exits ([../routing/exit-selection.md](../routing/exit-selection.md)) |
| Route diversity | generated routes satisfy the diversity constraints — geography, AS, ownership, capacity, reputation, latency, cost ([../routing/route-diversity.md](../routing/route-diversity.md)) |

### 4.2 Resilience and rekeying

- **Node failure and recovery:** killing any hop triggers fail-closed teardown and circuit rebuild
  per [../routing/failure-recovery.md](../routing/failure-recovery.md) §4.5; the kill switch stays
  engaged throughout the gap (client-side assertion).
- **PQ handshake completion:** every circuit setup completes the hybrid X25519 + ML-KEM-768
  handshake with ML-DSA-65 identity verification; PQ-required clients refuse classical-only
  fallback (also [pqc-interoperability.md](pqc-interoperability.md) §4.4).
- **Session rekeying:** periodic rekey rotates per-hop keys with flow continuity; pre-rekey traffic
  fails under post-rekey keys ([../cryptography/forward-secrecy.md](../cryptography/forward-secrecy.md)).

### 4.3 Leak protection and kill switch (per platform, mandatory)

| Test | Requirement |
|---|---|
| DNS leak | all DNS resolves inside the tunnel; no plaintext resolver query egresses ([../clients/dns-protection.md](../clients/dns-protection.md)) |
| IPv4/IPv6 leak | dual-stack clients leak no packet outside the circuit on either family — including during rekey, network change, and teardown gaps |
| Kill switch | every trigger of [../clients/kill-switch.md](../clients/kill-switch.md) §4.1 (tunnel down, node failure, rekey failure, network change, escrow exhaustion, crash/restart, boot) results in zero packets outside a live circuit; rules persist per platform mechanics; state is user-visible |

Leak assertions are packet-level: the lab network records every egress packet per test run, and any
packet outside a live circuit to a node endpoint fails the run.

### 4.4 Cross-platform compatibility

Each release candidate runs the full matrix above on Android (VpnService), Windows (Rust +
WinTUn), Linux (Rust + systemd/nftables), iOS (NetworkExtension) against the **same** node
release and the one shared client protocol ([SPEC-CANON.md](../../SPEC-CANON.md) §9) — no
per-platform protocol forks, verified by negotiation tests
([../adr/0020-client-architecture.md](../adr/0020-client-architecture.md)).

### 4.5 Blockchain-separation assertion

Per [../ROADMAP.md](../ROADMAP.md) M3: instrumentation proves packet forwarding performs **no
per-packet blockchain RPC** and stores no VPN activity on-chain (the lab RPC endpoint is
must-fail-instrumented during forwarding tests; ADR-0019).

## 5. Dependencies

Node software and all four clients (M3–M4 scope); the lab network topology with instrumented
captures; escrow/test-payment funding on the devnet for realistic session setup
([payment-testing.md](payment-testing.md)).

## 6. Security assumptions

Lab nodes and clients run the release-candidate builds with test-only keys; the capture
infrastructure itself is trusted to record egress truthfully.

## 7. Limitations

A lab cannot reproduce geographic latency, ISP interference, or hostile middleboxes exhaustively;
role-separation captures verify what compliant nodes emit, not what a compromised node might do
([../security/routing-security.md](../security/routing-security.md)); multi-hop routing is not
anonymity ([anonymity-testing.md](anonymity-testing.md)). No VPN session has run; nothing below is
measured.

## 8. Test requirements

Self-referential: §4.1–§4.5 is the matrix; M4 exit requires it executed with honest results
including failures ([../ROADMAP.md](../ROADMAP.md) M4).

## 9. Implementation status

**PROPOSED** — the end-to-end program is defined; zero tests have run and zero results exist.

## 10. Related documents

- [pqc-interoperability.md](pqc-interoperability.md) · [anonymity-testing.md](anonymity-testing.md) · [performance.md](performance.md) · [recovery.md](recovery.md) · [payment-testing.md](payment-testing.md) · [unit-testing.md](unit-testing.md)
- [../routing/onion-routing.md](../routing/onion-routing.md) · [../routing/exit-selection.md](../routing/exit-selection.md) · [../routing/route-diversity.md](../routing/route-diversity.md) · [../routing/failure-recovery.md](../routing/failure-recovery.md) · [../routing/packet-format.md](../routing/packet-format.md)
- [../clients/kill-switch.md](../clients/kill-switch.md) · [../clients/dns-protection.md](../clients/dns-protection.md) · [../clients/client-protocol.md](../clients/client-protocol.md) · [../clients/overview.md](../clients/overview.md)
- [../nodes/overview.md](../nodes/overview.md) · [../architecture/data-plane.md](../architecture/data-plane.md) · [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) · [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Tor specifications (leak-testing reference practice) — https://spec.torproject.org/
- WireGuard (transport benchmark context) — https://www.wireguard.com/
- Loopix — https://arxiv.org/abs/1703.00536
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
