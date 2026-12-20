# Data Plane — Onion Packet Path and Circuit Lifecycle

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4–§6

## 1. Purpose

Specify how VPN packets actually flow: the onion packet path, the circuit lifecycle, per-hop
processing, replay protection, rekeying, packet sizing, and failure semantics — plus the per-role
knowledge boundaries and the hard invariant that **forwarding never requires a per-packet blockchain
RPC**.

## 2. Scope

Data-plane design only. Circuit *setup handshakes* are specified in
[control-plane.md](control-plane.md); paying for usage is specified in
[settlement-plane.md](settlement-plane.md); byte-level packet layout is specified in
[../routing/packet-format.md](../routing/packet-format.md).

## 3. Background & research

Per ADR-0012, Sphinx-style per-packet Diffie–Hellman is economically incompatible with KEMs. Per
ADR-0011, StarsVPN establishes **per-hop keys at circuit setup** (hybrid X25519 + ML-KEM-768) and then
applies **symmetric onion layers per packet** (ChaCha20-Poly1305) with per-hop replay windows and
periodic rekeying. This keeps per-packet cost to symmetric operations only. Loopix-inspired cover
traffic is optional and off by default (privacy profiles).

## 4. Design

### 4.1 Circuit lifecycle

```mermaid
stateDiagram-v2
    [*] --> Construct : client selects route, runs setup handshakes
    Construct --> Active : all per-hop keys derived and bound
    Active --> Active : periodic rekey by schedule
    Active --> Teardown : close, budget exhausted, expiry, or failure
    Teardown --> [*] : keys erased, receipts handed to accounting
```

1. **Construct:** client picks a route (default 3-hop: entry → middle → exit; 2-hop permitted by
   policy) using control-plane discovery, then runs the versioned circuit-setup handshake
   ([control-plane.md](control-plane.md) §4.3) deriving independent keys per hop.
2. **Transfer:** client sends/receives onion packets; nodes forward; no node performs any blockchain
   operation per packet.
3. **Teardown:** client close, escrow-budget exhaustion, circuit expiry, or failure. Nodes erase
   session keys and short-lived state; usage counters are emitted as signed receipts to the
   settlement plane exactly once per circuit.

### 4.2 Onion packet path and per-hop processing

```mermaid
flowchart LR
    CL["Client - builds 3-layer onion packet"] -->|layer 1| EN["Entry - checks replay, peels layer 1"]
    EN -->|layer 2| MN["Middle - checks replay, peels layer 2"]
    MN -->|layer 3| EX["Exit - checks replay, peels layer 3"]
    EX -->|forwards to destination| NET["Public internet"]
```

Per relay, for each packet:

1. Read the per-circuit, per-hop tag and check it against the **per-hop replay window** (sliding
   window of recently seen packet indices; indices must fall strictly outside the window; window and
   circuit nonces are v1 protocol constants defined in the client protocol, candidate until frozen).
2. Authenticate-and-decrypt **its own layer only** (ChaCha20-Poly1305 with the hop key; associated
   data binds circuit ID and packet index).
3. Learn **only** the next hop (or, at exit, the destination) — never more layers than its own.
4. Update the replay window and local usage counters (bytes, duration).
5. Forward within the data plane. A packet that fails authentication or replay is dropped; there is
   no onion-level retransmission — reliability comes from the client's inner transport (for example
   TCP inside the tunnel), and drops feed node-health scoring.

The client constructs packets by encrypting outward layer-by-layer (exit first, entry last); return
traffic follows the same layers in reverse so each node can only peel what belongs to it.

### 4.3 Replay windows and rekey schedule

- **Replay:** every circuit carries a unique circuit nonce; packets carry a strictly increasing
  per-circuit counter; each node keeps a bounded sliding window (v1 constant, candidate). Packets
  below the window or inside it are rejected. This prevents capture-and-replay across the symmetric
  design (which, unlike per-packet DH, cannot rely on freshness from ephemeral public keys).
- **Rekey:** each hop key is forward-secure across epochs: the next epoch key is derived via
  HKDF-SHA-256 from the current epoch key material (key-evolution chain), on a v1 schedule (constant,
  candidate — to be fixed with benchmarks before interoperability freeze). After rekey, old epoch keys
  are erased, so recorded past traffic cannot be decrypted if a node key is later compromised (the
  key-evolution chain is implemented, unaudited: `stars-crypto::hybrid::HopKeyChain::advance` + the
  REKEY_SYNC epoch-confirmation codec in `stars-proto::rekey`; the rekey interval itself remains a
  candidate M3 constant).

### 4.4 MTU and packet sizing

Each onion layer adds a fixed per-hop header plus one AEAD authentication tag, so a 3-hop circuit adds
three overhead blocks to every packet. The client therefore exposes a **reduced interface MTU** on its
virtual tunnel device so encapsulated packets fit the path MTU without fragmentation (fragmentation is
also a traffic-analysis signal). Padding policy is set by privacy profile: `LOW_LATENCY` minimal
padding, `BALANCED_PRIVACY` standard, `HIGH_ANONYMITY` additional padding to quantized sizes. Exact
overhead constants and the interface MTU are **candidate** values pending benchmark — no number is
claimed until measured.

### 4.5 Failure semantics

| Failure | Behavior |
|---|---|
| Single relay dies / stops responding | Circuit tears down; client rebuilds with a fresh route; kill switch blocks traffic meanwhile |
| Excess packet loss | Onion layer does not retransmit; inner transport copes; persistent loss lowers node health score |
| Authentication/replay failure | Drop packet; count as protocol violation if persistent |
| Exit cannot reach destination | Standard internet error surfaces to the client through the tunnel |
| Client crash | Nodes tear down on circuit-expiry timeout; kill switch prevents leaks on restart |
| Escrow budget exhausted | Settlement plane signals stop; circuit is torn down gracefully; refunds settle later |

### 4.6 What each node role can and cannot see

| Role | Sees | Cannot see |
|---|---|---|
| Entry | Client network endpoint, timing/volume to middle hop | Destination, content, full route |
| Middle | Adjacent hops (previous/next relay), timing/volume | Client endpoint, destination, content |
| Exit | Destination (and plaintext for traffic the client does not itself protect end-to-end), timing/volume | Client endpoint, full route, other circuits |

These are design goals, not unconditional guarantees; collusion and a global passive adversary degrade
them (see [security-boundaries.md](security-boundaries.md)).

### 4.7 The no-per-packet-RPC invariant

Nodes verify provider eligibility and payment authorization **once, at circuit setup**, using cached
on-chain state refreshed on a slow cycle. During transfer, nodes do not call any blockchain RPC: usage
is counted locally and reconciled later by signed receipts and batch settlement. This is a hard
invariant of the architecture (ADR-0019) and a testable property.

## 5. Dependencies

- Per-hop keys from the control-plane setup handshake (hybrid X25519 + ML-KEM-768, HKDF-SHA-256 over
  the full transcript) — [cryptographic-architecture.md](cryptographic-architecture.md).
- Control-plane directory for route selection; settlement-plane escrow for budgets.
- Maintained, audited crypto libraries (never hand-rolled PQC).

## 6. Security assumptions

- AEAD integrity per layer; KEM hybrid assumption (confidentiality holds unless *both* X25519 and
  ML-KEM-768 fall); replay protection via windows + circuit nonces; forward secrecy via rekey chains.
- Nodes are untrusted for confidentiality; they are trusted only to forward (misbehavior is detected
  via receipts, health scoring, and evidence-based penalties).

## 7. Limitations

- Low-latency design: timing and volume correlation by a global passive adversary is not prevented;
  padding and cover traffic (optional profiles) only raise the cost. No anonymity guarantee is claimed.
- All constants (replay window size, rekey interval, MTU overhead) are candidates until benchmarked.
- 2-hop circuits are weaker by construction; permitted only under explicit policy.

## 8. Test requirements

Multi-hop forwarding with zero per-packet RPC (asserted by network-level test instrumentation); replay
injection rejection; rekey continuity without circuit interruption; teardown on each failure class;
MTU/fragmentation checks; leak tests (DNS, IPv4/IPv6) and kill-switch tests per client platform
([../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/anonymity-testing.md](../testing/anonymity-testing.md),
[../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)).

## 9. Implementation status

**PROPOSED** — the data plane is fully designed; `node/` contains a Rust workspace scaffold only. No
protocol run, benchmark, or interop test has occurred. Cover traffic: **PROPOSED**, optional, off by
default. Rekey-chain epoch confirmation: IMPLEMENTED (unaudited) at the codec/derivation level;
rekey timers and the runtime flow do not exist.

## 10. Related documents

- [system-overview.md](system-overview.md) · [control-plane.md](control-plane.md) · [settlement-plane.md](settlement-plane.md)
- [../routing/onion-routing.md](../routing/onion-routing.md), [../routing/packet-format.md](../routing/packet-format.md),
  [../routing/failure-recovery.md](../routing/failure-recovery.md), [../routing/cover-traffic.md](../routing/cover-traffic.md)
- [../nodes/entry.md](../nodes/entry.md), [../nodes/middle.md](../nodes/middle.md), [../nodes/exit.md](../nodes/exit.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md),
  [../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md),
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- ChaCha20-Poly1305 / HKDF-SHA-256 usage per [SPEC-CANON.md](../../SPEC-CANON.md) §5
