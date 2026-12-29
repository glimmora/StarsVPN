# Key Management — Hierarchy, Storage, Zeroization, Rotation, Revocation

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5, §10 · **Status:** PROPOSED

## 1. Purpose

Define the key hierarchy for the v1 suite: which keys exist, how long they live, where they are
stored, how they are erased, rotated, and revoked. Key management failures break otherwise sound
cryptography, so this file is normative for every consumer of the suite.

## 2. Scope

VPN node keys (identity, circuit, traffic, receipts) and a summary of wallet-tier keys. Wallet
key detail lives in [../quill/quill-keys.md](../quill/quill-keys.md); contract key ceremonies and
governance multisig handling live in [../contracts/overview.md](../contracts/overview.md).

## 3. Background & research

The hierarchy separates **long-lived, high-value, identity-bearing keys** (few, hardware-backed,
rotated slowly) from **short-lived, bulk-use, traffic keys** (many, memory-only, erased eagerly).
This mirrors the Tor/WireGuard operational lesson: forward secrecy and blast-radius control come
from minimizing the lifetime and exposure of every key, not from algorithm choice alone. Provider
and validator identities are separate (SPEC-CANON §4); combined operators must isolate keys with
no cross-privileges.

## 4. Design — the hierarchy

```mermaid
flowchart TB
    A["Node identity key - ML-DSA-65 (long-lived, hardware-backed where possible)"]
    A --> A1["Control-plane signatures: announcements, setup acks"]
    A --> A2["Usage receipts (settlement evidence)"]
    A --> A3["Configuration + release manifest signing"]
    S["Optional SLH-DSA anchor key (governance-approved artifacts only)"]
    C["Circuit ephemeral keys - hybrid X25519 + ML-KEM-768, per circuit per hop"]
    C --> D["HKDF-SHA-256 (transcript-bound, domain-separated)"]
    D --> T1["Entry hop traffic key (fwd + ret)"]
    D --> T2["Middle hop traffic key (fwd + ret)"]
    D --> T3["Exit hop traffic key (fwd + ret)"]
    T1 & T2 & T3 --> E["Per-hop AEAD layer + rekey chain (erased at teardown / rekey)"]
    W["Wallet keys per tier - CLASSICAL / HYBRID / PQ smart account"]
```

### 4.1 Node identity keys (ML-DSA-65)

- **Lifespan:** long-lived (months to years); the node's stable identity.
- **Storage:** hardware-backed (HSM/TEE) where the platform supports it; never in application
  databases, never exposed to public RPC, never in the repository (SPEC-CANON §10); generated from
  secure entropy at a documented generation ceremony for high-stakes nodes. Implemented today
  (unaudited) as software files: the node identity stores the ML-KEM-768 seed (64 B) and the
  ML-DSA-65 seed (32 B) in separate owner-only (`0o600`) seed files, created new and never
  replaced; hardware backing remains an assumption.
- **Usage:** control-plane messages, setup acknowledgments, usage receipts, configuration and
  release manifests ([authentication.md](authentication.md)).
- **Rotation:** via re-registration under the new key with an overlap window; the registry records
  the transition so in-flight sessions finish on the old identity.
- **Revocation:** registry/directory lists revoked identities; clients and relays must reject
  setup with revoked identities within a bounded staleness window (candidate parameter).

### 4.2 Circuit ephemeral keys (hybrid X25519 + ML-KEM-768)

- **Lifespan:** one circuit; created fresh at setup per hop
  ([hybrid-key-exchange.md](hybrid-key-exchange.md)).
- **Storage:** memory only; **wiped at circuit teardown** (secure zeroization, see §4.5).
- Never mixed with identity keys; never reused across circuits or hops.

### 4.3 Session / traffic keys

- **Lifespan:** one rekey epoch per hop (candidate interval in
  [forward-secrecy.md](forward-secrecy.md)).
- **Derivation:** HKDF-SHA-256 from the handshake-derived rekey chain, domain-separated by hop
  index, direction, and key purpose; each rekey erases the predecessor key.
- **Exposure rule:** traffic keys live only in the data-plane forwarding path and never leave
  process memory.

### 4.4 Receipt-signing keys

Usage receipts are signed under the node identity key (ML-DSA-65) per
[../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md). This binds receipts
to the registered identity, making them settlement evidence. **Open question (candidate):** whether
receipts should use a dedicated receipt subkey derived from the identity key to reduce signing-key
usage on the hot path — decided before implementation; the default remains the identity key to
avoid inventing a new trust root.

### 4.5 Wallet keys per tier

Wallet authorization follows the three tiers with honest labels — `CLASSICAL` (ECDSA EOA,
quantum-vulnerable, labeled), `HYBRID` (classical + PQ authorization policy),
`POST-QUANTUM SMART ACCOUNT` (Quill-compatible; upstream dependency). Vouchers are signed with the
client's wallet-tier credential ([../adr/0016-micropayments.md](../adr/0016-micropayments.md));
wallet key handling, recovery, and migration are specified in
[../quill/quill-keys.md](../quill/quill-keys.md).

### 4.6 Zeroization policy

1. Erase keys and secrets the moment their use ends (circuit teardown, rekey, process shutdown).
2. Erase by overwrite (not just by dropping references) using the audited library's wipe
   primitives; zeroization bugs are test targets, not assumptions.
3. Erase the rekey-chain predecessor immediately after deriving a successor.
4. Never page secrets to disk; disable core dumps in the data-plane process (operational control,
   tracked with node security docs).

### 4.7 Rotation and revocation summary

| Key | Rotation | Revocation |
|---|---|---|
| Node identity (ML-DSA-65) | Re-registration with overlap window | Registry listing, bounded staleness window (candidate) |
| Circuit ephemeral (hybrid KEM) | Not applicable — fresh per circuit | Circuit teardown erases |
| Traffic keys | Rekey epoch (candidate interval) | Erased at rekey/teardown |
| SLH-DSA anchor | Ceremony-driven rotation, governance-approved | Anchor retirement published with signed successor statement |
| Wallet keys | Tier migration ([../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)) | Smart-account recovery / EOA has none — labeled |

## 5. Dependencies

Hardware-backed key storage where available; audited wipe primitives; provider registry /
directory for identity revocation; wallet infrastructure per the Quill track.

## 6. Security assumptions

Secure entropy at generation; hardware backing resists extraction; zeroization is effective;
registry revocation propagates within the staleness window. Each is an operational assumption,
tracked and tested.

## 7. Limitations

No key-management implementation or ceremony tooling exists. The revocation-staleness window is a
candidate parameter (a longer window tolerates directory outages but extends revoked-node
exposure). Software-only identity keys on commodity VPS instances are a known weak tier —
hardware backing is "where possible", not guaranteed.

## 8. Test requirements

Teardown zeroization verification (memory scan in test builds); rekey predecessor erasure;
identity rotation overlap correctness; revoked-identity setup rejection within the staleness
window; hardware-backing absence must fail safe (never fail open to plaintext key storage);
receipt key-purpose separation if §4.4's candidate is adopted
([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)).

## 9. Implementation status

**PARTIALLY IMPLEMENTED (unaudited)** — identity-key generation and storage are implemented: the
node identity holds the ML-KEM-768 seed (64 B) and the ML-DSA-65 seed (32 B) in separate
owner-only (`0o600`) files (`identity-mlkem768.seed` / `identity-mldsa65.seed`) that are created
new and never replaced. Ceremony tooling and hardware integration remain unbuilt, and hardware
backing remains an assumption; revocation staleness window and receipt-subkey question are
candidate parameters/open questions.

## 10. Related documents

- [overview.md](overview.md) · [hybrid-key-exchange.md](hybrid-key-exchange.md) ·
  [encryption.md](encryption.md) · [forward-secrecy.md](forward-secrecy.md) ·
  [authentication.md](authentication.md)
- [../quill/quill-keys.md](../quill/quill-keys.md) ·
  [../nodes/node-identity.md](../nodes/node-identity.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)
- [../SPEC.md](../SPEC.md) Part VI, Part X · [../../SPEC-CANON.md](../../SPEC-CANON.md) §3–§5, §10

## 11. References

- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- Quill — https://www.avalanche.com/quill
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
