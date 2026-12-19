# Onion Routing Diagram — Packet Build and Per-Hop Processing

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §5–§6

## 1. Purpose and scope

How a 3-layer onion packet is built and processed: the client seals the payload outward (exit first,
entry last); each relay authenticates and peels only its own layer, checks its replay window, and
forwards. Companion flow: the per-hop keys come from the hybrid circuit-setup handshake
([pq-key-exchange.md](pq-key-exchange.md)).

## 2. Packet build and forward path

```mermaid
flowchart TB
    subgraph BUILD["Client builds the onion packet - seals exit first, entry last"]
        PL["Payload - destination request"]
        L3["Layer 3 - exit hop key"]
        L2["Layer 2 - middle hop key"]
        L1["Layer 1 - entry hop key"]
        PL -->|"AEAD seal"| L3
        L3 -->|"AEAD seal"| L2
        L2 -->|"AEAD seal"| L1
    end
    EN["Entry node"]
    MN["Middle node"]
    EX["Exit node"]
    NET["Public internet"]

    L1 -->|"send"| EN
    EN -->|"replay check, peel layer 1, forward"| MN
    MN -->|"replay check, peel layer 2, forward"| EX
    EX -->|"replay check, peel layer 3"| NET
```

## 3. Per-packet sequence

```mermaid
sequenceDiagram
    participant Cl as Client
    participant En as Entry node
    participant Mi as Middle node
    participant Ex as Exit node
    participant Ne as Internet destination
    Cl->>En: Onion packet, 3 AEAD layers, per-circuit counter
    En->>En: Replay window check, authenticate and peel layer 1
    En->>Mi: Packet with 2 AEAD layers
    Mi->>Mi: Replay window check, authenticate and peel layer 2
    Mi->>Ex: Packet with 1 AEAD layer
    Ex->>Ex: Replay window check, authenticate and peel layer 3
    Ex->>Ne: Destination-bound packet
    Ne-->>Ex: Response
    Ex-->>Mi: Response sealed under the exit key
    Mi-->>En: Response sealed under exit and middle keys
    En-->>Cl: Response sealed under all three hop keys
```

## 4. What each node sees

| Role | Sees | Cannot see |
|---|---|---|
| Entry | Client endpoint, timing and volume toward the middle hop | Destination, content, full route |
| Middle | Adjacent hops, timing and volume | Client endpoint, destination, content |
| Exit | Destination, and plaintext of traffic the client does not itself protect end-to-end | Client endpoint, full route, other circuits |

## 5. What the diagrams show

Per ADR-0011 and ADR-0012, Sphinx-style per-packet Diffie–Hellman is economically incompatible with
KEMs, so StarsVPN establishes per-hop keys once at circuit setup (hybrid X25519 + ML-KEM-768) and each
packet carries only symmetric onion layers (ChaCha20-Poly1305). The client seals the payload outward —
exit layer first, entry layer last — so each relay can open exactly the layer addressed to it. Per
packet, each relay: (1) checks the per-circuit, per-hop tag against its sliding replay window (packet
indices must fall strictly outside the window; candidate window 64–128 packets, frozen after testing);
(2) authenticate-and-decrypts its own layer only, with associated data binding circuit ID and packet
index; (3) learns only the next hop (or, at exit, the destination); (4) updates its replay window and
local usage counters; (5) forwards within the data plane. A packet that fails authentication or replay
is dropped — there is no onion-level retransmission; the client's inner transport copes, and persistent
drops feed node health scoring. Return traffic follows the same layers in reverse, so every relay can
again peel only what belongs to it. Forwarding never requires a per-packet blockchain RPC — a hard
architectural invariant. Replay windows and circuit nonces compensate for the symmetric design's lack of
per-packet freshness. Honest limits: timing and volume correlation by a global passive adversary is not
prevented — padding and optional cover traffic only raise the cost; multi-hop VPN does **not** guarantee
anonymity against a global passive adversary; 2-hop circuits are weaker by construction and are
permitted only under explicit policy; the exit sees plaintext of any traffic that is not itself
end-to-end encrypted.

## 6. Related documents

- [../architecture/data-plane.md](../architecture/data-plane.md) — authoritative data-plane design
- [../routing/onion-routing.md](../routing/onion-routing.md) · [../routing/packet-format.md](../routing/packet-format.md) · [../routing/cover-traffic.md](../routing/cover-traffic.md)
- [../cryptography/encryption.md](../cryptography/encryption.md)
- [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md) · [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) · [../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md)
- [../nodes/entry.md](../nodes/entry.md) · [../nodes/middle.md](../nodes/middle.md) · [../nodes/exit.md](../nodes/exit.md)
- Companion packs: [pq-key-exchange.md](pq-key-exchange.md) · [node-topology.md](node-topology.md) · [recovery.md](recovery.md)

## 7. Test requirements

Replay-injection rejection at window boundaries, tampered-ciphertext rejection, MTU/fragmentation
checks, DNS/IPv4/IPv6 leak and kill-switch tests per client, and the zero-per-packet-RPC assertion under
network-level instrumentation ([../testing/vpn-testing.md](../testing/vpn-testing.md),
[../testing/anonymity-testing.md](../testing/anonymity-testing.md)).

## 8. Implementation status

**PROPOSED** — `node/` is a Rust scaffold; no protocol run, benchmark, or interoperability test has
occurred. Replay-window size, rekey interval, and padding constants are candidate parameters pending
benchmarks ([SPEC-CANON.md](../../SPEC-CANON.md) §5–§6).

## 9. References

- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
