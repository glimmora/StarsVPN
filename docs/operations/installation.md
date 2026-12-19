# Operator Installation — Prerequisites for Every Role

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §11 ·
**Hardware profiles:** [../nodes/operations.md](../nodes/operations.md) §4.2

## 1. Purpose

Provide one prerequisite inventory for anyone joining StarsVPN as an operator or developer:
an L1 validator operator, a VPN provider, or a client developer. It fixes hardware profiles, OS
support, the firewall baseline, the tooling to install, and the verification steps that prove a
working setup before any role-specific runbook begins.

## 2. Scope

Role-agnostic preparation only. Role-specific procedures live in
[validator-installation.md](validator-installation.md),
[provider-installation.md](provider-installation.md), [l1-deployment.md](l1-deployment.md), and
the client set ([../clients/overview.md](../clients/overview.md)). Client end-user installation is
out of scope (each platform client documents its own).

## 3. Background & research

Master spec §35–36 require standalone node services with resource profiles and forbid fabricated
performance figures ([../SPEC.md](../SPEC.md) Part XIV). The node software is the Rust workspace
`node/` (scaffold today); the chain is AvalancheGo + Subnet-EVM; official Avalanche L1 tooling
becomes operationally relevant **when M1 ships** ([../ROADMAP.md](../ROADMAP.md)). Nothing below
is executable today — it is the checklist that becomes executable as milestones deliver, and every
step says so honestly.

## 4. Design

### 4.1 Hardware profiles

Profiles follow [../nodes/operations.md](../nodes/operations.md) §4.2. They gate concurrency
defaults and advertised capacity headroom — never cryptographic behavior. No throughput or
session-count numbers are claimed until real workloads are benchmarked (pre-mainnet requirement).

| Profile | Shape (qualitative) | Typical fit |
|---|---|---|
| `LIGHT` | low resource use, limited concurrent sessions | entry/middle trials, small hosts |
| `STANDARD` | balanced CPU, memory, bandwidth | middle relays, typical entries |
| `HIGH-CAPACITY` | greater concurrency, higher bandwidth, advanced monitoring | busy middles, exits |
| `VALIDATOR` | AvalancheGo host profile | the consensus side of a combined operator |

### 4.2 OS support

- **Servers** (L1 validators and VPN providers): Linux with systemd; nftables assumed for server
  firewalls; encrypted disk for key directories; NTP-class time synchronization — consensus and
  replay windows require accurate clocks.
- **Client developers:** Android (Kotlin, VpnService toolchain), Windows (Rust + WinTun, WFP
  tooling), Linux desktop, iOS (Swift, NetworkExtension) per
  [../clients/overview.md](../clients/overview.md).

### 4.3 Firewall baseline

From [../nodes/operations.md](../nodes/operations.md) §4.3, applied to every server role:

1. Inbound **default-deny**; allow only the configured data-plane listener (UDP-first) and the
   control-plane port. No management interface on public addresses.
2. Outbound: allow relay/egress traffic; combined operators keep provider and validator listeners
   on separate interfaces.
3. No chain dependency on the forwarding path — the RPC endpoint is for registration and
   monitoring only ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)).

### 4.4 Tooling inventory

| Tool | Used by | When |
|---|---|---|
| `git` | all roles | now |
| Rust toolchain, version pinned by the `node/` workspace | providers, client developers (Rust platforms) | now (build checks) / when node software ships |
| Foundry (`forge`, `cast`, `anvil`) | contract and chain work in `contracts/` | now (build checks) / when M1 ships |
| Official Avalanche L1 tooling (`avalanche-deploy` path per the official docs; the earlier `avalanche-cli` is recognized upstream material) | L1 deployers, validators | **when M1 ships** — exact tool pinned then |
| AvalancheGo binary + Subnet-EVM artifacts of the pinned release | L1 validators | when M1 ships |
| Official Avalanche wallet tooling (hardware-backed where possible) | validator operators, provider wallets | when first registrations occur |
| `gitleaks` (CI-enforced) | all roles — repository secret scanning | now, via CI |
| Monitoring agent / metrics scraper | all operator roles | when monitoring stack is stood up ([monitoring.md](monitoring.md)) |

### 4.5 Verification steps

1. Clone the repository; work only from a clean tree.
2. Build and test the node workspace: `cargo build --workspace && cargo test --workspace` in
   `node/` (green on the scaffold today).
3. Build and test contracts: `forge build && forge test` in `contracts/`.
4. Confirm CI is green, including secret scanning.
5. **When M1 ships:** confirm the pinned AvalancheGo / Subnet-EVM / icm-contracts release triplet
   and the pinned official L1 tooling version, then boot the local L1 per
   [l1-deployment.md](l1-deployment.md).
6. **When the node software ships:** verify the signed release manifest before installing the
   `stars-node` binary, then load the config file — the node refuses invalid config (fail closed,
   [recovery.md](recovery.md) §4.4).
7. Verify the firewall: only the declared listeners are reachable from outside.

## 5. Dependencies

Released `stars-node` binary and signed manifests ([upgrades.md](upgrades.md)); pinned upstream
releases when M1 ships; systemd/nftables on server hosts; the monitoring stack when stood up.

## 6. Security assumptions

Dedicated unprivileged service users per role; key directories readable only by the owning unit;
manifest verification is part of tooling, not operator diligence
([../nodes/operations.md](../nodes/operations.md) §4.4, §6).

## 7. Limitations

No binary, config file, or release pipeline exists; profiles are unbenchmarked; tool versions are
pinned at milestone time, not asserted here. Firewall specifics vary by platform; client platforms
follow their own documents.

## 8. Test requirements

Workspace/contract build gates green in CI; config-load failure test (fail closed); firewall
exposure test (only declared ports reachable); manifest-verification refusal test
([../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/recovery.md](../testing/recovery.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — the inventory is design;
the `node/` workspace is a scaffold, no release tooling is pinned, and no StarsVPN network exists.
The Avalanche tooling element is an **UPSTREAM DEPENDENCY** until M1 pins an official release.

## 10. Related documents

- [l1-deployment.md](l1-deployment.md) · [validator-installation.md](validator-installation.md) ·
  [provider-installation.md](provider-installation.md) · [configuration.md](configuration.md) ·
  [monitoring.md](monitoring.md) · [upgrades.md](upgrades.md)
- [../nodes/operations.md](../nodes/operations.md) · [../clients/overview.md](../clients/overview.md) ·
  [../ROADMAP.md](../ROADMAP.md)

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment (avalanche-deploy) — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- WireGuard (operational minimalism precedent) — https://www.wireguard.com/
- Tor specifications (relay hardening context) — https://spec.torproject.org/
