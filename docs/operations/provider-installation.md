# VPN Provider Installation Runbook

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §7 ·
**Registration design:** [../nodes/provider-registration.md](../nodes/provider-registration.md)

## 1. Purpose

Define the operator runbook for becoming a StarsVPN VPN provider: choosing a role, installing the
node software, staking, registering in the on-chain `ProviderRegistry`, announcing to the
directory, advertising capacity, going live, and deregistering cleanly. It becomes executable when
the node software ships (roadmap M3); until then it is the binding design contract.

## 2. Scope

VPN provider nodes (entry/middle/exit). L1 validators follow
[validator-installation.md](validator-installation.md); a combined operator must isolate
processes, keys, permissions, interfaces and records — no automatic cross-privileges
([SPEC-CANON.md](../../SPEC-CANON.md) §4).

## 3. Background & research

Providers anchor identity, stake and metadata on the StarsVPN L1 so eligibility is verifiable
without a trusted directory, while the data plane never consults the chain per packet
([ADR-0019](../adr/0019-blockchain-vpn-separation.md)). Node software is the Rust workspace
`node/` producing one static binary, `stars-node`, plus a planned example config at
`node/config.example.toml` ([../nodes/operations.md](../nodes/operations.md) §4.1).

## 4. Design

### 4.1 Choosing a role

| Role | What it sees | Obligations |
|---|---|---|
| `entry` | client endpoint only | relay capacity, PQ handshake termination |
| `middle` | adjacent hops only | relay capacity |
| `exit` | destination only | highest stake minimum (candidate: at or above Professional), abuse handling ([../nodes/exit.md](../nodes/exit.md) §4.4) |

A `combined` operator runs **one isolated service instance per role** — separate configs, keys,
listeners and service users ([../nodes/operations.md](../nodes/operations.md) §4.1).

### 4.2 Installing the node software

1. Build the Rust workspace (`cargo build --release` in `node/`) or install a release binary
   after verifying its signed manifest ([upgrades.md](upgrades.md) §4.2).
2. Create a deployment config from `node/config.example.toml`; set role, resource profile,
   listeners, keys directory, chain parameters (candidate chain ID 42661), directory endpoints
   ([configuration.md](configuration.md)).
3. Install the systemd unit (dedicated `starsnode` user, hardening directives per
   [../nodes/operations.md](../nodes/operations.md) §4.1); apply the firewall baseline
   ([installation.md](installation.md) §4.3).
4. Generate the ML-DSA-65 identity key **on the node**; hardware-backed where possible
   ([../nodes/node-identity.md](../nodes/node-identity.md) §4.2).

### 4.3 Staking (tier candidates)

| Tier | Stake (candidate) | Buys |
|---|---|---|
| Starter | 100 STV | entry-level eligibility, smallest advertisement headroom |
| Verified | 500 STV | broader eligibility |
| Professional | 2,500 STV | high-capacity advertisement; candidate exit-role floor |
| Enterprise | 10,000 STV | largest advertisement headroom |

Tiers buy eligibility and headroom — never privileges, ranking, or fee advantages. Amounts are
candidates pending simulation and governance ([../nodes/provider-staking.md](../nodes/provider-staking.md) §4.1).

### 4.4 Registering in `ProviderRegistry`

From the STV wallet, submit the registration transaction carrying: the node's ML-DSA-65 public
key, role set, endpoint metadata, jurisdiction/AS metadata (self-declared in v1), prices, initial
capacity declaration, and the tier's stake lock. The registry — not any directory — is the
authoritative eligibility anchor. Provider identity is separate from any validator identity.

### 4.5 Directory announcement

Registration alone routes no traffic. The node signs an **announcement** (endpoints, roles,
capacity, prices, liveness) with its identity key and publishes it to the directory service;
signed heartbeats keep the entry fresh ([../nodes/provider-registration.md](../nodes/provider-registration.md) §4.3).

### 4.6 Capacity advertisement

Declared bandwidth and session headroom must be consistent with the resource profile
([../nodes/capacity.md](../nodes/capacity.md)). Declaration is cheap; credibility accrues only
from settlement history, and over-advertising has defined costs.

### 4.7 Going-live checklist

1. Config loads and the node fails closed on errors ([configuration.md](configuration.md)).
2. Firewall exposes only the declared listeners.
3. Identity key generated on-node; encrypted offline backup made ([backup.md](backup.md)).
4. Stake locked; registry entry shows the intended tier and roles.
5. Signed announcement accepted by the directory; first heartbeats green.
6. Monitoring enabled: metrics localhost-bound, registry watcher running ([monitoring.md](monitoring.md)).
7. A test circuit through the node completes end-to-end.

### 4.8 Deregistration and unstaking

1. **Drain:** stop accepting new circuits; withdraw the announcement; active circuits run to
   teardown within the authorization window.
2. **Unbond:** the wallet requests unbonding; stake is released after the unbonding period
   (candidate duration, governance-controlled; a live dispute can freeze this path).
3. **Withdraw:** stake returns to the wallet; the registry entry is removed; cached eligibility
   elsewhere expires within the TTL at most.

## 5. Dependencies

`stars-node` binary and signed manifests; the on-chain `ProviderRegistry`; the directory service;
an STV wallet for stake and gas; the monitoring stack.

## 6. Security assumptions

The registry binding is honest; a wallet compromise is a registry-management compromise, not a
traffic compromise; a host compromise yields only a relay-impersonation key
([../nodes/node-identity.md](../nodes/node-identity.md) §4.5).

## 7. Limitations

No binary, registry contract, or directory service exists; all stake amounts and windows are
candidates; jurisdiction/AS metadata is self-declared in v1.

## 8. Test requirements

Registration per tier; exit-role minimum enforcement; announcement signature checks; drain →
unbond → withdraw sequencing; suspension blocking new setups
([../testing/contract-testing.md](../testing/contract-testing.md),
[../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — no provider has been
installed, registered, or served; `stars-node` is a scaffold crate.

## 10. Related documents

- [installation.md](installation.md) · [configuration.md](configuration.md) ·
  [monitoring.md](monitoring.md) · [backup.md](backup.md) · [recovery.md](recovery.md) ·
  [troubleshooting.md](troubleshooting.md)
- [../nodes/provider-registration.md](../nodes/provider-registration.md) ·
  [../nodes/provider-staking.md](../nodes/provider-staking.md) ·
  [../nodes/node-identity.md](../nodes/node-identity.md) ·
  [../nodes/operations.md](../nodes/operations.md) · [../nodes/capacity.md](../nodes/capacity.md)
- [../contracts/provider-registry.md](../contracts/provider-registry.md)
- [ADR-0006](../adr/0006-provider-staking.md) ·
  [ADR-0019](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- FIPS 204 (ML-DSA identity keys) — https://csrc.nist.gov/pubs/fips/204/final
- Tor specifications (relay onboarding precedent) — https://spec.torproject.org/
- WireGuard (operational minimalism precedent) — https://www.wireguard.com/
- Quill (separate wallet-tier context) — https://www.avalanche.com/quill
