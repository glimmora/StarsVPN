# Entry Node Role

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4–§6

## 1. Purpose

Specify the entry node role: accepting client connections with the post-quantum handshake,
what an entry node may learn (the client network endpoint) and must never learn (destinations),
the session state it keeps, its rate limits, and its resource profile.

## 2. Scope

Entry role behavior only. Middle and exit roles are [middle.md](middle.md) and
[exit.md](exit.md); identity, registration, and pricing are covered by
[node-identity.md](node-identity.md), [provider-registration.md](provider-registration.md), and
[pricing.md](pricing.md). The handshake's cryptographic core is specified in
[../architecture/control-plane.md](../architecture/control-plane.md) §4.3.

## 3. Background & research

The entry is the first relay of the default 3-hop circuit (entry → middle → exit; 2-hop
permitted by policy). Per [ADR-0011](../adr/0011-onion-routing.md), per-hop keys are established
at circuit setup via hybrid X25519 + ML-KEM-768 combined through HKDF-SHA-256 over the full
transcript; packets then carry symmetric onion layers. WireGuard's model — one setup handshake,
then pure symmetric traffic — is the performance precedent; Tor's guard-position relay is the
operational precedent. Entry and middle hops are selected randomly from eligible providers;
exit selection is client policy ([../routing/route-selection.md](../routing/route-selection.md)).

## 4. Design

### 4.1 Accepting client connections

1. The client completes the **versioned handshake v1** with the entry: hybrid KEM key
   establishment bound to a circuit nonce, with the entry authenticated by its **ML-DSA-65**
   identity key and registry-anchored eligibility verified against cached on-chain state
   (authorization TTL is a candidate parameter, [ADR-0019](../adr/0019-blockchain-vpn-separation.md)).
2. Transport is **UDP-first with controlled TCP fallback** — fallback exists for networks that
   block UDP and is policy-controlled, never a silent cryptographic downgrade
   ([ADR-0010](../adr/0010-vpn-transport.md)).
3. Successful setup derives the entry's own hop key only; the client keeps the deeper layers.

### 4.2 Knowledge boundary

| The entry node sees | The entry node never sees |
|---|---|
| Client network endpoint (IP/port) | Final destination or DNS activity |
| Timing and volume toward the middle hop | Content (payloads are under deeper layers) |
| Its own layer's authentication results | The rest of the route beyond the middle hop |

This is a design goal, not an unconditional guarantee: an entry colluding with an exit can
correlate client to destination, and multi-hop VPN does not guarantee anonymity against a
global passive adversary.

### 4.3 Forwarding to the middle hop

The entry authenticates and removes **its own onion layer only**, checks the per-hop replay
window, updates local usage counters (bytes, minutes), and forwards the remaining layers to the
middle hop. It performs **zero blockchain RPC on the packet path**; eligibility and escrow
existence were verified once at setup.

### 4.4 Session state kept

Per active circuit the entry holds: the current-epoch hop key (periodic rekeying via the
HKDF-derived key-evolution chain), the sliding replay window (candidate size 64–128 packets,
final value from testing), usage counters for receipts, and the next-hop address. Teardown —
client close, budget exhaustion, expiry, or failure — erases hop keys and circuit state, and
emits signed usage receipts exactly once per circuit
([settlement-plane.md](../architecture/settlement-plane.md)).

### 4.5 Rate limits

- **Handshake rate limits:** per-source-IP caps on setup attempts to blunt KEM-based CPU
  exhaustion (candidate values set by load testing).
- **Concurrent circuit caps:** per-profile ceilings consistent with the advertised capacity
  ([capacity.md](capacity.md)).
- **Per-circuit policing:** throughput beyond the provider's fair-share policy is dropped, not
  buffered — the onion layer does not retransmit; inner transports cope
  ([data-plane.md](../architecture/data-plane.md) §4.5).

### 4.6 Resource considerations

The KEM cost is paid per circuit setup, not per packet; steady-state forwarding is one
ChaCha20-Poly1305 pass plus a replay-window check. Entry nodes typically fit the `LIGHT` or
`STANDARD` resource profiles ([operations.md](operations.md) §4.2); no figures are claimed
until benchmarked.

## 5. Dependencies

`stars-crypto` (KEM/AEAD/HKDF), `stars-wire` (layer encoding), registry-anchored identity, the
directory's view of eligibility, escrow state cached at setup.

## 6. Security assumptions

The hybrid handshake binds transcript, nonce, and hop identity (prevents unauthorized relay
substitution and cross-circuit contamination); AEAD integrity prevents tampering; replay windows
plus circuit nonces prevent replay. The entry is assumed possibly curious; it is constrained by
what the construction lets it see, not by trust.

## 7. Limitations

Long-lived client endpoints are visible to the entry by definition; rekeying gives epoch-bounded
forward secrecy only. Rate-limit constants are candidates. A blocking adversary can deny service
regardless of correctness.

## 8. Test requirements

Setup handshake under attack (invalid ciphertexts, invalid signatures, replayed setups,
downgrade attempts — PQ-required clients refuse classical fallback silently); replay-window
boundary tests; teardown erasure verification; rate-limit behavior under synthetic floods;
interoperability with all client platforms ([../testing/vpn-testing.md](../testing/vpn-testing.md),
[../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — role design complete;
no entry code exists in the `stars-node` scaffold.

## 10. Related documents

- [overview.md](overview.md) · [middle.md](middle.md) · [exit.md](exit.md)
- [node-identity.md](node-identity.md) · [capacity.md](capacity.md) · [operations.md](operations.md)
- [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../architecture/control-plane.md](../architecture/control-plane.md)
- [../adr/0010-vpn-transport.md](../adr/0010-vpn-transport.md) ·
  [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md)

## 11. References

- WireGuard — https://www.wireguard.com/
- Tor specifications — https://spec.torproject.org/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Loopix (relay population context) — https://arxiv.org/abs/1703.00536
