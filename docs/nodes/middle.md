# Middle Node Role

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4–§6

## 1. Purpose

Specify the middle node role: relaying onion-layered packets at high throughput, knowing only
adjacent hops, enforcing replay windows and rekey epochs, and running with deliberately minimal
logging.

## 2. Scope

Middle role behavior only. Entry and exit roles are [entry.md](entry.md) and [exit.md](exit.md);
the packet path shared by all roles is [../architecture/data-plane.md](../architecture/data-plane.md).

## 3. Background & research

The middle is the second relay of the default 3-hop circuit. It is the role with the strictest
knowledge boundary — neither client endpoint nor destination is ever addressed to it — and
therefore the role whose entire job is symmetric-crypto throughput. Per
[ADR-0011](../adr/0011-onion-routing.md), rejecting Sphinx-style per-packet public-key tricks
under KEM economics is precisely what makes a cheap, fast middle tier possible: keys are
established once per circuit at setup, and every packet costs one AEAD operation. Tor's relay
cells are the closest deployed precedent for setup-time keys with symmetric per-packet layers.

## 4. Design

### 4.1 Relaying onion-layered packets

For each packet the middle node:

1. Looks up the circuit by its per-circuit, per-hop tag and checks the **per-hop replay window**
   (bounded sliding window of recently seen packet indices; candidate size 64–128 packets,
   frozen by tests; indices must fall strictly outside the window).
2. Authenticates and removes **its own layer only** (ChaCha20-Poly1305 with the hop key;
   associated data binds circuit ID and packet index).
3. Learns only the next hop; forwards within the data plane with **zero blockchain RPC**.
4. Updates the replay window and local usage counters (bytes, minutes) for receipts.

A packet failing authentication or replay is dropped silently; there is no onion-level
retransmission — reliability belongs to the client's inner transport, and persistent failure
feeds health scoring ([data-plane.md](../architecture/data-plane.md) §4.2).

### 4.2 Knowledge boundary

| The middle node sees | The middle node never sees |
|---|---|
| Previous relay (entry) and next relay (exit) addresses | Client network endpoint |
| Timing and volume between the two adjacent hops | Final destination, DNS activity, content |
| Its own layer's authentication results | Any other circuit's plaintext |

Adjacent colluding pairs are needed to link client to destination — and even that is subject to
the mandatory honest claim: multi-hop VPN does not guarantee anonymity against a global passive
adversary.

### 4.3 Replay windows and rekey epochs

Every circuit carries a unique circuit nonce; packet counters are strictly increasing; the
sliding window rejects echoes and stale captures across the symmetric design (which cannot rely
on per-packet ephemeral keys). Each hop key rekeys periodically through the HKDF-SHA-256
key-evolution chain (candidate interval; WireGuard's 120-second cycle is the design reference —
final value from benchmarks); old epoch keys are erased, giving epoch-bounded forward secrecy.

### 4.4 High-throughput symmetric requirements

- **One AEAD pass per packet** on the hot path; no public-key operations per packet; no chain
  interaction per packet.
- Per-circuit state is small (current-epoch key, replay window, counters), so thousands of
  concurrent circuits must fit in bounded memory.
- The forwarding path is designed for line-rate UDP with controlled TCP fallback
  ([ADR-0010](../adr/0010-vpn-transport.md)); per-circuit policing drops excess rather than
  buffering it.
- `STANDARD` and `HIGH-CAPACITY` resource profiles are the expected fit
  ([operations.md](operations.md) §4.2). No throughput figures are claimed until benchmarked —
  benchmarks are a pre-mainnet requirement, not a post-deployment exercise (master spec §36).

### 4.5 Minimal logging

Because the middle role holds neither client endpoints nor destinations, there is almost
nothing sensitive to record — and the node records almost nothing: aggregate counters (packets,
bytes, circuits), error classes, and replay-violation counts. No per-circuit endpoint logs, no
payload bytes, no private keys, ever ([operations.md](operations.md) §4.5, master spec §42).
Heartbeats to the directory carry signed load aggregates only ([monitoring.md](monitoring.md)).

## 5. Dependencies

Per-circuit hop keys from the setup handshake (relayed under the client's transcript);
`stars-wire` layer encoding; `stars-crypto` AEAD; receipt handoff at teardown.

## 6. Security assumptions

AEAD integrity per layer; replay windows plus circuit nonces bound injection; transcript binding
prevents key substitution and cross-circuit contamination. The middle is assumed possibly
curious or malicious; the construction limits what it can learn and what damage misforwarding
can hide (verifiable via client probes and health scoring).

## 7. Limitations

A malicious middle can drop, delay, or reorder — degrading service, not reading content;
detection is statistical (health scoring), and penalties still require objective evidence plus
an appeal process ([provider-staking.md](provider-staking.md)). Replay-window and rekey
constants are candidates pending tests.

## 8. Test requirements

Replay injection and window wrap; rekey continuity without interruption; cross-circuit
contamination attempts; sustained-throughput runs at candidate circuit counts (pre-mainnet
benchmark requirement); drop/misforward detection feeding health scores
([../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/performance.md](../testing/performance.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — role design complete;
no middle code exists in the `stars-node` scaffold.

## 10. Related documents

- [overview.md](overview.md) · [entry.md](entry.md) · [exit.md](exit.md)
- [../architecture/data-plane.md](../architecture/data-plane.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md)
- [../cryptography/encryption.md](../cryptography/encryption.md) ·
  [../cryptography/forward-secrecy.md](../cryptography/forward-secrecy.md)

## 11. References

- Sphinx packet format (per-packet DH and why it was not adopted) — https://arxiv.org/abs/2312.08028
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
