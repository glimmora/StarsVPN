# System Architecture Diagram — End-to-End View

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2–§7

## 1. Purpose and scope

A single end-to-end view of StarsVPN: the client platforms, the three network planes (data, control,
settlement), the single StarsVPN L1 with its contracts, and the external Avalanche P-Chain reached via
Warp — plus a legend of the trust boundaries the arrows cross. The architecture documents remain
authoritative for detail; this pack consolidates their diagrams into one orientation view.

## 2. End-to-end system

```mermaid
flowchart TB
    subgraph CLI["Client devices - root of trust"]
        CL["Platform clients - Android, Windows, Linux, iOS"]
    end
    subgraph DP["Data plane - onion traffic, never on-chain"]
        EN["Entry node"]
        MN["Middle node"]
        EX["Exit node"]
        NET["Public internet"]
    end
    subgraph CP["Control plane"]
        DIR["Directory service - signed snapshots"]
    end
    subgraph SMP["Settlement plane"]
        VCH["Incremental vouchers and signed receipts"]
        ACC["Off-chain accounting"]
    end
    subgraph L1["StarsVPN L1 - AvalancheGo with Subnet-EVM, native STV"]
        MKT["Marketplace"]
        REG["Provider registry and staking"]
        ESC["Escrow"]
        SET["Settlement and rewards"]
        TRG["Treasury, governance, validator manager"]
    end
    PCH["P-Chain - external Avalanche infrastructure"]

    CL -->|"onion packets"| EN
    EN -->|"2 AEAD layers remain"| MN
    MN -->|"1 AEAD layer remains"| EX
    EX -->|"destination only"| NET
    CL -.->|"fetch snapshot, circuit setup"| DIR
    DIR -.->|"snapshot anchor"| REG
    CL -->|"quote request"| MKT
    CL -->|"authorize payment, lock STV"| ESC
    CL -.->|"incremental vouchers"| VCH
    EX -.->|"signed usage receipts from all roles"| ACC
    VCH -->|"verify and accumulate"| ACC
    ACC -->|"settlement batch"| SET
    ESC -->|"release within escrow cap"| SET
    SET -->|"payout split 85 / 7 / 3 / 3 / 2, candidate"| TRG
    TRG -.->|"two-phase validator changes via Warp"| PCH
```

## 3. Legend of trust boundaries

```mermaid
flowchart LR
    subgraph ZA["Zone A - client device, root of trust"]
        C["Wallet and VPN client"]
    end
    subgraph ZB["Zone B - untrusted VPN relays"]
        R["Entry, middle, exit providers"]
    end
    subgraph ZC["Zone C - network services, curious but honest"]
        S["Directory service and RPC endpoints"]
    end
    subgraph ZD["Zone D - StarsVPN L1, contract-enforced"]
        L["On-chain contracts and L1 validators"]
    end
    subgraph ZE["Zone E - external Avalanche infrastructure"]
        P["P-Chain"]
    end
    C -->|"onion packets cross the client boundary"| R
    C -.->|"signed snapshots and STV transactions"| S
    S -->|"anchors and transactions enter the chain"| L
    L -.->|"Warp validator messages"| P
```

| Element | Meaning |
|---|---|
| Solid arrow | Primary flow of traffic or value |
| Dashed arrow | Control or coordination interaction; carries no browsing data |
| Zone A | Root of trust; a compromised client defeats all downstream protections |
| Zone B | Relays are untrusted; role separation limits knowledge, collusion degrades it |
| Zone C | Directory freshness and RPC privacy are acknowledged trust points, not hidden |
| Zone D | Escrow, settlement and validator changes are contract-enforced, not operator-enforced |
| Zone E | The P-Chain is external infrastructure; StarsVPN registers into it, never operates it |

## 4. What the diagrams show

The first diagram traces a complete session end-to-end. The client (zone A) selects a route through the
signed directory, requests a quote from the marketplace, and locks STV into escrow before any traffic
flows. Only then does the data plane start: onion packets travel entry → middle → exit → internet,
with exactly one AEAD layer removed per hop and no blockchain interaction per packet. Usage is metered
locally: the client issues incrementally signed vouchers and providers emit signed receipts at teardown.
Off-chain accounting aggregates receipt and voucher chains into settlement batches; the Settlement
contract verifies signatures, enforces the escrow cap, and pays out the candidate 85 / 7 / 3 / 3 / 2
split. Escrow releases only within the locked cap, and unused funds return to the client after the
dispute window. The validator manager inside the L1 exchanges two-phase registration and removal
messages with the external P-Chain over Warp — the only depicted interaction with infrastructure
StarsVPN does not operate.

The second diagram is the legend: five trust zones with the boundaries every arrow crosses. Zone A is
the root of trust. Zone B relays are untrusted; knowledge separation (entry sees the client endpoint,
middle sees adjacent hops, exit sees the destination) is a design goal, not a guarantee — a global
passive adversary can still correlate timing and volume. Zone C services are honest v1 limitations: the
directory is a signed trust point for freshness, and RPC endpoints can observe client IPs. Zone D
concentrates trust in contracts and a small sovereign validator set. Zone E marks the P-Chain as
external. No arrow in either diagram carries browsing metadata on-chain.

## 5. Related documents

- [../architecture/system-overview.md](../architecture/system-overview.md) — authoritative whole-system description
- [../architecture/data-plane.md](../architecture/data-plane.md) · [../architecture/control-plane.md](../architecture/control-plane.md) · [../architecture/settlement-plane.md](../architecture/settlement-plane.md) — the three planes in detail
- [../architecture/security-boundaries.md](../architecture/security-boundaries.md) — trust-zone and knowledge-matrix detail
- [avalanche-l1.md](avalanche-l1.md) · [evm.md](evm.md) · [node-topology.md](node-topology.md) · [payment-flow.md](payment-flow.md) — companion diagram packs
- [../README.md](../README.md) — documentation index

## 6. Test requirements

Every Mermaid block in this pack must render in CI documentation builds, and each semantic change to a
plane must update this pack in the same change set (diagrams must never contradict the architecture
documents).

## 7. Implementation status

**PROPOSED** — this pack depicts a design corpus; nothing shown is implemented, deployed, audited, or
benchmarked. Quill-gated surfaces (ERC-1271 activation) are **UPSTREAM DEPENDENCY**; the payout split
shown is a **candidate parameter** ([SPEC-CANON.md](../../SPEC-CANON.md) §0, §3, §7).

## 8. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ACP-99 ValidatorManager — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Tor specifications (onion routing background) — https://spec.torproject.org/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
