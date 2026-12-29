# Network Topology — Actors, Diversity, and Operator Isolation

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §6

## 1. Purpose

Describe the physical/logical topology of StarsVPN: which classes of actors exist, how they connect,
the diversity requirements applied to route selection, and the isolation rules for operators that
combine roles (validator + provider).

## 2. Scope

System topology and placement/diversity policy. Trust-boundary analysis per actor is
[security-boundaries.md](security-boundaries.md); protocol-level routing is
[../routing/overview.md](../routing/overview.md).

## 3. Background & research

Privacy in multi-hop systems depends not only on cryptography but on **who runs the relays and where**.
Tor's relay-diversity lessons and the master spec's diversity requirements (geography, autonomous
system, ownership, capacity, reputation, latency, cost) drive this document. StarsVPN additionally
has two classes of infrastructure operators that conventional VPNs do not: **L1 validators** and
**RPC providers**, and it explicitly permits **combined operators** — which requires written
isolation rules.

## 4. Design

### 4.1 Topology diagram

```mermaid
flowchart TB
    subgraph CL["Client layer"]
        C1["Android"]
        C2["Windows"]
        C3["Linux"]
        C4["iOS"]
    end
    subgraph PR["Provider layer"]
        EN["Entry nodes"]
        MN["Middle nodes"]
        EX["Exit nodes"]
    end
    subgraph SV["Network services"]
        DIR["Directory service"]
        RPC["RPC providers"]
    end
    subgraph L1["StarsVPN L1"]
        VAL["L1 validators - AvalancheGo plus Subnet-EVM"]
        SEVM["On-chain contracts"]
    end
    PCH["P-Chain - external Avalanche infrastructure"]
    INET["Public internet"]

    C1 --> EN
    C2 --> EN
    C3 --> EN
    C4 --> EN
    EN --> MN
    MN --> EX
    EX --> INET
    PR -.->|signed announcements| DIR
    DIR -.->|signed snapshots| CL
    C1 -->|STV transactions| RPC
    RPC --> SEVM
    VAL -->|consensus| SEVM
    SEVM -.->|ACP-99 two-phase via Warp| PCH
    PCH -.->|validator set updates| SEVM
```

### 4.2 Actor inventory

| Actor | Role | Notes |
|---|---|---|
| Clients (4 platforms) | Consume VPN service, pay STV | One shared client protocol; mandatory kill switch and leak protection |
| Entry providers | First relay | See client endpoint only |
| Middle providers | Relay | See adjacent hops only |
| Exit providers | Last relay to internet | See destination only; highest role-based stake minimum |
| Directory service (v1) | Signed discovery snapshots | Anchored by on-chain registry; decentralization is future work |
| L1 validators | AvalancheGo + Subnet-EVM consensus | Sovereign validator set; pay P-Chain AVAX operational fees |
| RPC providers | JSON-RPC access to the L1 | May be third-party; a privacy exposure point for clients |
| P-Chain (external) | L1 registration + validator coordination | Not a StarsVPN chain |

### 4.3 Combined-operator isolation rules

An operator may run both VPN nodes and an L1 validator, but provider identities are **separate from
validator identities** and the operator must isolate:

1. **Processes** — separate binaries/services, no shared runtime state.
2. **Keys** — separate key stores; the node's ML-DSA-65 identity keys never live on validator
   infrastructure, and validator keys never sign VPN control messages.
3. **Permissions** — no shared OS accounts or privileges.
4. **Network interfaces** — distinct endpoints; no shared relay/consensus listeners.
5. **Interfaces** — providers cannot call validator-only operations and vice versa.
6. **Records** — separate economic records (stake, rewards, receipts) and separate monitoring.

**No automatic cross-privileges:** being a validator grants zero provider advantages (no ranking,
routing, or fee boost), and vice versa. The registry enforces identity separation; diversity-aware
route selection additionally treats co-controlled nodes within a single operator group as one
ownership unit (see §4.4).

### 4.4 Diversity requirements

Route selection (entry and middle chosen randomly from eligible providers; exit per policy) applies:

- **Geography** — spread hops across jurisdictions;
- **Autonomous system** — avoid multiple hops inside one AS;
- **Ownership** — avoid co-controlled nodes in one circuit when ownership information is available;
- **Capacity, reputation, latency, cost** — load and quality balancing.

Diversity metadata comes from signed provider announcements (control plane) and must be treated as
operator-declared: geographic claims are not independently verified in v1 — an honest limitation.
Requirements are policy weights, not hard guarantees; a small provider population degrades achievable
diversity, which the route planner reports to the client as a route-quality signal.

## 5. Dependencies

- Control-plane discovery and announcements ([control-plane.md](control-plane.md)).
- On-chain registry for provider identity/stake anchoring ([evm.md](evm.md)).
- Avalanche P-Chain as external infrastructure for validator lifecycle ([avalanche-l1.md](avalanche-l1.md)).

## 6. Security assumptions

- A circuit through entry/middle/exit nodes in distinct ownership, AS, and jurisdictions resists
  *partial* collusion; the design does not assume all three are honest.
- Validator-set separation from providers means VPN-side compromise does not imply consensus
  compromise.
- RPC providers are assumed curious-but-honest; they can log client IPs and chain queries
  (limitation, not a hidden risk).

## 7. Limitations

- v1 ownership metadata is self-declared; sybil operators can under-declare common control
  (mitigated by stake tiers and evidence-based penalties, not eliminated).
- Diversity is best-effort at low network size; early-network circuits may be geographically weak.
- A global passive adversary correlating entry and exit traffic is not stopped by topology diversity
  alone — timing/volume correlation remains possible (no anonymity guarantee).

## 8. Test requirements

Route-selection tests asserting diversity constraints (geo/AS/ownership) on seeded directories;
combined-operator isolation tests (no shared keys/processes/permissions — verified by deployment
review checklist and automated config checks); sybil-cluster handling; degraded-population behavior
([../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/anonymity-testing.md](../testing/anonymity-testing.md)).

## 9. Implementation status

**PROPOSED** — topology and policies are design artifacts; no providers, validators, or directories
exist. The directory service decentralization is RESEARCH REQUIRED (v1 signed directory accepted as
interim).

## 10. Related documents

- [system-overview.md](system-overview.md) · [security-boundaries.md](security-boundaries.md) · [control-plane.md](control-plane.md)
- [../nodes/overview.md](../nodes/overview.md), [../nodes/provider-registration.md](../nodes/provider-registration.md)
- [../routing/route-diversity.md](../routing/route-diversity.md), [../routing/route-selection.md](../routing/route-selection.md)
- [../validators/overview.md](../validators/overview.md), [../blockchain/rpc.md](../blockchain/rpc.md)
- [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md),
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Tor specifications (relay diversity practice) — https://spec.torproject.org/
- Loopix (provider population and mixing context) — https://arxiv.org/abs/1703.00536
- Avalanche L1s (validator/RPC topology context) — https://build.avax.network/docs/avalanche-l1s
- ACP-77 (L1/P-Chain relationship) — https://build.avax.network/docs/acps/77-reinventing-subnets
- Outfox (route diversity research context) — https://arxiv.org/abs/2412.19937
