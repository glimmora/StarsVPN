# Authentication — Signatures, Origin Verification, and Freshness

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5, §7 · **Status:** PROPOSED

## 1. Purpose

Specify how StarsVPN authenticates origins: node identity signatures over control-plane and
settlement artifacts, why AEAD alone cannot provide origin authentication across hops, and how
freshness (nonces, timestamps, replay windows) is enforced.

## 2. Scope

Authentication of control-plane messages, provider registration evidence, receipts, release
manifests, and configuration distribution. Packet-layer integrity is [encryption.md](encryption.md);
handshake transcript binding is [hybrid-key-exchange.md](hybrid-key-exchange.md); payment-voucher
authentication is [../adr/0016-micropayments.md](../adr/0016-micropayments.md).

## 3. Background & research

AEAD authenticates a message to the party holding the key. In an onion circuit, keys are
per-hop: the entry node holds a hop key the middle node does not. Tor's architecture shows the
consequence — an authentic packet from the entry's perspective proves nothing about who
constructed the original packet. Origin authentication across hops must therefore come from
public-key signatures (ML-DSA-65) verified against registered node identities, while per-hop AEAD
provides channel integrity ([ml-dsa.md](ml-dsa.md)).

## 4. Design

### 4.1 What ML-DSA-65 authenticates

| Artifact | Signed by | Verified by |
|---|---|---|
| Node discovery/announcement, setup acknowledgments | Node identity key | Clients, adjacent relays, directory |
| Provider registration evidence | Node identity key (registration records) | Registry / verification contracts, clients |
| Usage receipts (session, counters, interval, pricing version) — proposed | Node identity key ([../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)) | Clients, accounting, settlement |
| Release manifests — proposed | Node/governance identity key; SLH-DSA anchor where justified ([slh-dsa.md](slh-dsa.md)) | All clients at update time |
| Configuration distribution | Governance/config signing key | All nodes and clients |
| Handshake acknowledgments (inside transcript) — implemented, unaudited | Node identity key | Circuit peers, at setup |

Every signature carries its FIPS 204 context string and the suite identifier; unknown suite
identifiers fail closed. Implementation status per surface (see §9): only the setup-ack
handshake signature is implemented (unaudited, via `stars-crypto/src/mldsa.rs`); receipts,
manifests, and configuration signatures remain **PROPOSED**.

### 4.2 Why AEAD alone is insufficient for origin authentication across hops

1. **Shared-key symmetry:** any holder of a hop key can produce valid ciphertexts for that hop —
   including a compromised middle relay injecting packets toward the exit. AEAD proves "someone
   with the key", not "the claimed origin".
2. **No transitivity:** the exit authenticates the middle hop's layer key, which authenticates the
   client only if the middle hop is honest and the handshake bound identities correctly. A
   signature by the client (over, e.g., circuit setup acknowledgments within the transcript) is
   the origin proof.
3. **Cross-plane confusion prevented:** receipts and vouchers must not be forgeable by whoever
   controls a live hop key; settlement evidence therefore uses identity signatures, which live
   outside the data-plane key hierarchy ([key-management.md](key-management.md)).

### 4.3 Freshness — nonces, timestamps, replay windows

- **Circuit nonce:** a fresh per-circuit value bound into the handshake transcript and into
  receipts/vouchers — replaying a session's artifacts onto another circuit fails binding
  ([hybrid-key-exchange.md](hybrid-key-exchange.md)).
- **Per-hop sliding replay windows** (candidate size 64–128 packets) on the data plane
  ([encryption.md](encryption.md)); handshake replay is blocked by per-circuit handshake caches
  (each accepted handshake value used exactly once, as in Tor's CREATE replay caches).
- **Message nonces in control-plane requests:** challenge-response in registration and
  configuration fetch so stale responses cannot be replayed.
- **Timestamps + acceptance windows for distributed artifacts:** releases and configuration carry
  generation timestamps; consumers accept only within a candidate staleness window and reject
  silent rollback (older configs than currently known are refused).
- **Receipt freshness:** receipts carry usage intervals; settlement idempotency (each settlement
  ID and (session, provider) pair claimable exactly once) is the ultimate replay bound
  ([../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)).

### 4.4 Key substitution and identity binding

Node identities are verified against the provider registry at setup; the registry commitment is
inside the handshake transcript, so an attacker cannot splice an identity key onto a recorded
handshake. Clients refuse revoked identities within the revocation staleness window
([key-management.md](key-management.md)).

## 5. Dependencies

Audited ML-DSA-65 library (hedged signing per [ml-dsa.md](ml-dsa.md)); provider registry for
identity verification; synchronized-enough clocks for timestamp windows (candidate tolerance);
receipt/voucher plumbing per ADR-0016/0017.

## 6. Security assumptions

ML-DSA-65 unforgeability; registry integrity for identity↔node bindings; monotonic receipt
counters held honestly by providers (disputes resolved with objective evidence per ADR-0017);
clocks within tolerance for timestamp windows.

## 7. Limitations

No implementation exists. Timestamp windows require bounded clock skew — an operational
assumption. Signature size (~3.3 KB, [ml-dsa.md](ml-dsa.md)) makes per-packet signatures
uneconomical; they are reserved for control-plane and settlement artifacts. On-chain receipt
verification depends on the upstream precompile
([../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)).

## 8. Test requirements

Invalid-signature rejection corpus; context-string mismatch rejection; handshake replay-cache
single-use; receipt interval overlap and out-of-order rejection; settlement idempotency replay;
revoked-identity refusal within staleness window; clock-skew boundary tests at the timestamp
window edges ([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)).

## 9. Implementation status

**PARTIALLY IMPLEMENTED (unaudited)** — the setup-ack signature surface is implemented in
`node/crates/stars-crypto/src/mldsa.rs` with the pinned `starsvpn/identity/setup-ack` context
(§4.1); the receipt, manifest, and configuration signature surfaces remain **PROPOSED**. On-chain
verification paths are **UPSTREAM DEPENDENCY** (Quill precompile). Replay-window size, staleness
window, and clock tolerance are candidate parameters.

## 10. Related documents

- [overview.md](overview.md) · [ml-dsa.md](ml-dsa.md) · [hybrid-key-exchange.md](hybrid-key-exchange.md) ·
  [encryption.md](encryption.md) · [key-management.md](key-management.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../nodes/provider-registration.md](../nodes/provider-registration.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../SPEC.md](../SPEC.md) Part VI §9.2, Part IX · [../../SPEC-CANON.md](../../SPEC-CANON.md) §5, §7

## 11. References

- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Tor specifications — https://spec.torproject.org/
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- Quill — https://www.avalanche.com/quill
