# Provider Registration

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §7

## 1. Purpose

Describe how an operator becomes a StarsVPN provider: prerequisites, the on-chain registration
steps on the `ProviderRegistry` contract, the control-plane announcement that makes the node
usable, capacity advertisement, how the network verifies a new provider over time, and clean
deregistration.

## 2. Scope

The registration lifecycle from the operator's perspective. Stake amounts, tier choice, and
penalties are [provider-staking.md](provider-staking.md); identity keys are
[node-identity.md](node-identity.md); the discovery machinery that consumes announcements is
[discovery.md](discovery.md). Contract internals are design-level here; details live with the
contracts documentation ([../contracts/provider-registry.md](../contracts/provider-registry.md)).

## 3. Background & research

Providers anchor identity, stake, and metadata on the StarsVPN L1 so that eligibility is
verifiable without trusting a directory — while the data plane never consults the chain per
packet ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)). Tor's relay-operators onboarding
experience shows why published metadata (contacts, capacity, policies) must be part of
registration, not an afterthought.

## 4. Design

### 4.1 Prerequisites

| Requirement | Detail |
|---|---|
| STV wallet | Funds stake and gas; tier labeled per [SPEC-CANON.md](../../SPEC-CANON.md) §3 (`CLASSICAL` is quantum-vulnerable and shown as such) |
| Stake for the chosen tier | Candidate amounts: Starter 100 / Verified 500 / Professional 2,500 / Enterprise 10,000 STV; role-based minimums apply, exit highest ([provider-staking.md](provider-staking.md)) |
| Node identity key | ML-DSA-65, generated on the node, hardware-backed where possible ([node-identity.md](node-identity.md)) |
| Configured, reachable node | Role(s), listeners, resource profile, firewall per [operations.md](operations.md) |
| Honest metadata | Endpoint, jurisdiction/AS metadata (self-declared in v1 — an honest limitation), abuse contact |

### 4.2 On-chain registration (ProviderRegistry)

1. The wallet submits a registration transaction to the on-chain **`ProviderRegistry`**:
   node ML-DSA-65 public key, role set, endpoint metadata, jurisdiction/AS metadata, prices,
   and initial capacity declaration, plus the tier's stake lock (native STV).
2. The registry records the wallet ↔ node-identity binding and eligibility (tier, roles, not
   suspended). Registry state is the **authoritative anchor** for stake and eligibility;
   directories only aggregate it ([discovery.md](discovery.md)).
3. Chain parameters (candidate chain ID 42661, STV gas) are pinned in node configuration from
   genesis values.

The provider identity is deliberately separate from any L1 validator identity the operator
holds: no validator privileges arise from registration, and combined operators must isolate
processes, keys, permissions, interfaces, and records ([overview.md](overview.md) §4.3).

### 4.3 Control-plane announcement to the directory

Registration alone does not route traffic. The node signs an **announcement** with its ML-DSA-65
identity key — endpoints, roles, capacity, prices, liveness — and publishes it to the directory
service, which aggregates signed announcements into snapshots for client discovery. Heartbeats
keep the entry fresh ([monitoring.md](monitoring.md)).

### 4.4 Capacity advertisement

The announcement carries the operator's declared bandwidth and concurrent-session headroom,
consistent with the resource profile. Declaration is cheap; *credibility is earned* — see
[capacity.md](capacity.md) for how settlement history accrues reputation and what
over-advertising costs.

### 4.5 Verification by the network

There is no v1 "verification oracle" that instantly certifies a new provider — honestly:

- **At circuit setup:** clients verify registry-anchored eligibility (tier, role, not suspended)
  and the node's ML-DSA-65 authentication; nodes verify escrow authorization. Both are cached
  with a candidate TTL ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)).
- **Over time:** served circuits produce signed receipts, settlement history, and health
  aggregates; reputation accrues from that evidence ([capacity.md](capacity.md)).
- **Under penalty rules:** misbehavior is punished only on objective evidence plus an appeal
  process ([provider-staking.md](provider-staking.md)).

### 4.6 Deregistration

1. **Drain:** the node stops accepting new circuits (announcement withdrawn; active circuits
   run to teardown within the authorization window).
2. **Unbond:** the wallet requests unbonding; stake is released after the unbonding period
   (candidate parameter; emergency suspension can freeze this path).
3. **Withdraw:** stake returns to the wallet; the registry entry is removed and the next
   directory snapshot drops the node. Cached eligibility elsewhere expires within the TTL at
   most.

```mermaid
flowchart LR
    K["Generate ML-DSA-65 identity key"] --> N["Configure and harden node"]
    N --> R["Register on ProviderRegistry and lock stake"]
    R --> A["Announce to directory and serve"]
    A --> V["Reputation accrues from settlement history"]
    V --> D["Drain, unbond, withdraw"]
```

## 5. Dependencies

On-chain `ProviderRegistry` (settlement plane); the directory service (control plane); ML-DSA-65
identity; escrow checks at circuit setup.

## 6. Security assumptions

The registry correctly binds wallet, identity key, and stake; the announcement channel cannot
forge provider entries (each is individually signed); directory snapshots cannot override
registry eligibility.

## 7. Limitations

Jurisdiction/AS metadata is self-declared and not independently verified in v1; a determined
Sybil operator can under-declare common control (mitigated by tiered stake and diversity-aware
routing, not eliminated — [network-topology.md](../architecture/network-topology.md) §7). PQ
smart-account wallet operations are UPSTREAM DEPENDENCY on Quill.

## 8. Test requirements

Registration with each tier; exit-role minimum enforcement; announcement/signature mismatch
rejection; eligibility cache expiry within TTL; drain → unbond → withdraw sequencing;
suspension blocking new setups ([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/contract-testing.md](../testing/contract-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — no `ProviderRegistry`
contract or directory service exists; the design is canonical for v0.1.0. PQ smart-account
payment flows: **UPSTREAM DEPENDENCY** (Quill).

## 10. Related documents

- [overview.md](overview.md) · [provider-staking.md](provider-staking.md) ·
  [node-identity.md](node-identity.md) · [discovery.md](discovery.md) · [capacity.md](capacity.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) ·
  [../architecture/control-plane.md](../architecture/control-plane.md)
- [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Quill (PQ smart-account dependency) — https://www.avalanche.com/quill
- Tor specifications (relay onboarding precedent) — https://spec.torproject.org/
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
