# Node Topology Diagram — Actors, Placement, and Operator Isolation

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §6

## 1. Purpose and scope

The physical/logical topology of StarsVPN: clients, entry/middle/exit providers, the signed directory
service, L1 validators, RPC endpoints, and the external P-Chain — plus the isolation rules that bind
combined operators (one entity running both a VPN node and an L1 validator).

## 2. Topology

```mermaid
flowchart TB
    CL["Platform clients - Android, Windows, Linux, iOS"]
    subgraph PRV["VPN provider layer - untrusted relays"]
        EN["Entry nodes"]
        MN["Middle nodes"]
        EX["Exit nodes"]
    end
    DIR["Directory service - signed snapshots, v1"]
    subgraph CH["StarsVPN L1"]
        VAL["L1 validators - AvalancheGo plus Subnet-EVM"]
        CON["On-chain contracts - registry, escrow, settlement"]
    end
    RPC["RPC endpoints - privacy exposure point"]
    PCH["P-Chain - external Avalanche infrastructure"]
    INET["Public internet"]

    CL -->|"onion packets"| EN
    EN --> MN
    MN --> EX
    EX -->|"destination only"| INET
    EN -.->|"signed announcements, all roles"| DIR
    DIR -.->|"signed snapshots"| CL
    CL -->|"STV transactions"| RPC
    RPC -->|"JSON-RPC"| CON
    VAL -->|"consensus"| CON
    CON -.->|"ACP-99 two-phase via Warp"| PCH
```

## 3. Combined-operator isolation

```mermaid
flowchart TB
    OP["Combined operator - one entity, two isolated mandates"]
    subgraph PS["Provider side"]
        PN["VPN node service - ML-DSA-65 identity keys"]
    end
    subgraph VS["Validator side"]
        VN["L1 validator service - validator keys only"]
    end

    OP -.->|"separate processes"| PN
    OP -.->|"separate permissions and records"| VN
    PN -.->|"no shared keys, interfaces, or cross-privileges"| VN
```

## 4. What the diagrams show

The first diagram places every actor. Clients connect only to their entry node; traffic chains entry →
middle → exit → internet with role-based knowledge separation (entry sees the client endpoint only,
middle sees adjacent hops only, exit sees the destination only). These are design goals, not
unconditional guarantees: multi-hop VPN does **not** guarantee anonymity against a global passive
adversary. Providers announce endpoints, capacity, prices, and liveness to the directory service under
ML-DSA-65 signatures; the directory serves signed snapshots anchored by the on-chain registry, which
stays authoritative for stake and eligibility. RPC endpoints are drawn outside the L1 on purpose: they
are a privacy exposure point — a third-party RPC provider can log client IPs and chain queries — and
self-hosted RPC or routing RPC traffic through the VPN itself are documented mitigations, not hidden
assumptions. L1 validators maintain consensus over the contracts; the only P-Chain interaction is
validator-set coordination via the ACP-99 two-phase pattern. The second diagram shows the combined-
operator rule: provider identities are separate from validator identities, and an operator running
both must isolate processes, keys, permissions, interfaces, and records — validator keys never sign
VPN control messages, node identity keys never live on validator infrastructure, and no automatic
cross-privileges exist in either direction (being a validator grants zero provider ranking or fee
advantages). Diversity-aware route selection additionally treats co-controlled nodes within one
operator group as a single ownership unit; ownership metadata is operator-declared in v1, an honest
limitation mitigated by stake tiers and evidence-based penalties.

## 5. Related documents

- [../architecture/network-topology.md](../architecture/network-topology.md) — authoritative topology and isolation rules
- [../architecture/security-boundaries.md](../architecture/security-boundaries.md) — knowledge matrix per actor
- [../nodes/overview.md](../nodes/overview.md) · [../nodes/entry.md](../nodes/entry.md) · [../nodes/middle.md](../nodes/middle.md) · [../nodes/exit.md](../nodes/exit.md) · [../nodes/node-identity.md](../nodes/node-identity.md) · [../nodes/discovery.md](../nodes/discovery.md)
- [../blockchain/rpc.md](../blockchain/rpc.md) · [../validators/overview.md](../validators/overview.md)
- [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md) · [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)
- Companion packs: [system-architecture.md](system-architecture.md) · [onion-routing.md](onion-routing.md) · [validator-lifecycle.md](validator-lifecycle.md)

## 6. Test requirements

Route-selection tests asserting diversity constraints (geography, AS, ownership) on seeded directories;
combined-operator isolation verification via deployment review checklist and automated configuration
checks; sybil-cluster handling and degraded-population behavior
([../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/anonymity-testing.md](../testing/anonymity-testing.md)).

## 7. Implementation status

**PROPOSED** — no providers, validators, or directories exist. Directory-service decentralization is
**RESEARCH REQUIRED**; the v1 signed directory is the accepted interim design
([SPEC-CANON.md](../../SPEC-CANON.md) §4).

## 8. References

- Tor specifications (relay diversity practice) — https://spec.torproject.org/
- Loopix (provider population and mixing context) — https://arxiv.org/abs/1703.00536
- Avalanche L1s (validator and RPC topology context) — https://build.avax.network/docs/avalanche-l1s
- ACP-77 (L1/P-Chain relationship) — https://build.avax.network/docs/acps/77-reinventing-subnets
- Outfox (route diversity research context) — https://arxiv.org/abs/2412.19937
