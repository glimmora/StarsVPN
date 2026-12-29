# Forward Secrecy — Model, Rekeying, Erasure, and Limits

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5 · **Status:** PROPOSED

## 1. Purpose

State precisely what forward secrecy StarsVPN provides, per hop and per epoch, and what it
deliberately does not provide. Forward secrecy (FS) here means: compromise of long-term secrets
today does not expose past traffic; compromise of a current traffic key exposes only traffic until
the next erasure point.

## 2. Scope

Data-plane key erasure and rekey epochs, session independence, and the honest boundary of the
model. Key derivation mechanics are [hybrid-key-exchange.md](hybrid-key-exchange.md); AEAD
mechanics [encryption.md](encryption.md); key lifecycles [key-management.md](key-management.md).

## 3. Background & research

Sphinx gives per-packet FS via per-packet ephemeral DH — rejected for StarsVPN because it is
quantum-vulnerable and KEM-incompatible at VPN economics ([../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md)).
WireGuard demonstrates the accepted trade: session keys from ephemeral exchange, then a periodic
rekey cycle that bounds exposure per key. Tor's per-circuit keys + erasure at circuit close are
the layered precedent. StarsVPN's FS is therefore **epoch-based, not per-packet** (ADR-0011).

## 4. Design

### 4.1 Per-circuit ephemeral keys

Each hop handshake generates fresh X25519 + ML-KEM-768 ephemeral key material **per circuit**.
Long-term node identity keys never enter key derivation (they only sign the transcript), so a
later identity-key compromise cannot decrypt any past circuit — including recorded traffic
("harvest now, decrypt later" fails for handshakes, per [threat-model.md](threat-model.md)).

### 4.2 Periodic rekeying (epoch-based FS)

- Every per-hop key chain rekeys on a **candidate interval** (inspired by WireGuard's 120-second
  cycle; final value set by benchmarks — no StarsVPN measurements exist) or on nonce-limit
  proximity, whichever comes first.
- Successor keys derive from the handshake-derived rekey chain via HKDF-SHA-256 (epoch counter in
  the `info` string); the predecessor key is erased at switch.
- Consequence: a traffic key compromised at time t exposes at most the current epoch's traffic for
  that hop layer; earlier epochs remain protected.

### 4.3 Key erasure at teardown

Circuit teardown erases all per-hop state for that circuit — current and predecessor chain keys,
replay windows, counters. Relays retain no unnecessary session metadata (ADR-0011). Teardown
erasure is verified behavior, not a courtesy ([key-management.md](key-management.md) §4.6).

### 4.4 Session independence

Compromise of one circuit must not affect others. This holds by construction:

1. Fresh ephemerals per circuit (no key reuse across circuits).
2. HKDF domain separation binds every derived key to the circuit nonce, hop index, direction, and
   key purpose — cross-circuit or cross-hop reuse of derived material is a construction violation
   and a test target.
3. Replay windows and circuit nonces prevent cross-circuit contamination (packet replays onto
   another circuit fail AEAD associated-data binding, [encryption.md](encryption.md)).

```mermaid
flowchart LR
    HS["Handshake secret chain (per circuit, per hop)"] --> E1["epoch 0 key"] -->|"HKDF, erase E0"| E2["epoch 1 key"] -->|"HKDF, erase E1"| E3["epoch 2 key ..."]
    E3 -->|teardown| W["zeroize all state"]
```

### 4.5 Layered scope of exposure

Because layers are independent per-hop keys, compromising the exit's layer does not help with the
entry's layer. Full circuit compromise requires compromising every layer's current epoch — or the
adjacent-collusion correlation channel, which is a traffic-analysis problem, not a cryptographic
one ([../research/traffic-analysis.md](../research/traffic-analysis.md)).

## 5. Dependencies

HKDF-SHA-256 rekey chains; audited wipe primitives; per-circuit nonce uniqueness; rekey timers in
client and relay implementations.

## 6. Security assumptions

Ephemeral keys are truly ephemeral (generated, used, erased — never persisted, logged, or
checkpointed); erasure is effective; the handshake secret chain itself resists compromise for as
long as recorded traffic matters (its exposure collapses all epochs of that circuit).

## 7. Limitations — honest boundaries

1. **Long-lived node identity keys are not forward-secret by design.** ML-DSA-65 identity key
   compromise allows future forgery (impersonation, fake receipts) until revocation/rotation;
   past artifacts cannot be un-signed, so trust in historical receipts relies on receipt
   intervals plus settlement idempotency, not on FS.
2. **Epoch granularity:** traffic within a compromised epoch (up to one candidate interval) is
   exposed; per-packet FS is explicitly not claimed.
3. **Handshake-chain exposure:** compromise of the rekey chain root exposes the whole circuit's
   epochs derived from it (not other circuits).
4. FS says nothing about traffic analysis, endpoint compromise, or exit visibility
   ([threat-model.md](threat-model.md) non-goals).

## 8. Test requirements

Erase-then-verify: after teardown, memory scans in test builds must not locate circuit keys;
rekey-chain forward-secrecy verification (compromise of epoch n must not decrypt epoch n−1);
cross-circuit independence under fault injection; epoch-boundary replay rejection; nonce-limit
forced rekey; long-lived-session rekey across hours (master spec Part VI §9.5)
([../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** — FS model canonical for v0.1.0; no implementation exists. The rekey interval is a
candidate parameter pending benchmarks; epoch-based (not per-packet) FS is the accepted design
per ADR-0011.

## 10. Related documents

- [overview.md](overview.md) · [hybrid-key-exchange.md](hybrid-key-exchange.md) ·
  [encryption.md](encryption.md) · [key-management.md](key-management.md) ·
  [threat-model.md](threat-model.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md)
- [../research/traffic-analysis.md](../research/traffic-analysis.md)
- [../SPEC.md](../SPEC.md) Part VI §9.1 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §5

## 11. References

- WireGuard — https://www.wireguard.com/
- Tor specifications — https://spec.torproject.org/
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
