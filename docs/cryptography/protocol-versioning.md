# Protocol Versioning — Handshake and Packet Version Semantics

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5, §9 · **Status:** PROPOSED

## 1. Purpose

Define where protocol versions appear on the wire, what v1 means, how compatibility is governed,
how a v2 would be negotiated, how version mismatches fail, and the cross-platform consistency rule.

## 2. Scope

Version fields and negotiation semantics for the VPN transport (handshake and packet headers) and
the versioned-artifact conventions for signatures/credentials. Algorithm agility policy is
[cryptographic-agility.md](cryptographic-agility.md); shared client wire details live in
[../clients/client-protocol.md](../clients/client-protocol.md).

## 3. Background & research

ADR-0018 rejected unversioned protocols because algorithm substitution would then force a
breaking fork of the whole ecosystem. ADR-0012 requires relay software to reject unknown packet
versions rather than guess. The one-protocol rule (SPEC-CANON §9, ADR-0020): all four clients
(Android/Kotlin, Windows/Rust, Linux/Rust, iOS/Swift) share one protocol, one negotiation, one set
of error codes — no per-platform forks.

## 4. Design

### 4.1 Where versions live

| Surface | Version carrier |
|---|---|
| Handshake (per hop) | Handshake header: protocol version + suite identifiers, inside the transcript ([hybrid-key-exchange.md](hybrid-key-exchange.md)) |
| Packet headers | Packet header: protocol version + suite identifier per circuit, protected as AEAD associated data ([encryption.md](encryption.md)) |
| Signatures | Signature envelope: suite identifier (algorithm + version); FIPS 204 context strings domain-separate purposes ([ml-dsa.md](ml-dsa.md)) |
| Credentials/manifests/config | Artifact header: format version + signing suite identifier |

### 4.2 v1 semantics

- v1 = the frozen suite of [overview.md](overview.md): hybrid X25519 + ML-KEM-768 hop
  establishment, ML-DSA-65 identity, ChaCha20-Poly1305/AES-256-GCM AEAD, HKDF-SHA-256, per-hop
  replay windows. v1 is the initial protocol; nothing older exists.
- v1 handshakes bind the full version and suite list into the KDF transcript: flipping any
  version byte changes derived keys — downgrade attempts fail rather than degrade.
- v1 packets on a v1 circuit: relays process only the version their negotiated circuit established.

### 4.3 Compatibility matrix policy

- A maintained **compatibility matrix** (client versions × node versions × suites) is part of the
  registry; it is test-enforced and published per release.
- Rules: peers negotiate the highest mutually supported protocol version per context; unknown
  versions/suites fail closed; SOFT-DEPRECATED suites stop being offered but continue to verify
  ([cryptographic-agility.md](cryptographic-agility.md)); REJECTED suites are refused.
- Mixed versions across hops are forbidden: one circuit runs one negotiated suite set end-to-end,
  established per hop from the same client capability statement.

### 4.4 How v2 negotiation would work (forward design)

1. A client's handshake offer advertises its supported protocol versions and suite lists for each
   context; the reply advertises the relay's. Both lists sit inside the authenticated transcript.
2. Both sides select the highest common version whose suites satisfy the policy floor
   (PQ-required contexts may never select a classical-only suite set — silently refused).
3. The selection, not merely the offer, is transcript-bound: an attacker cannot strip v2/v1
   elements without changing derived keys.
4. Migration windows: dual-stack support during SOFT-DEPRECATED overlap, so coordinated client +
  node releases move the ecosystem without forking ([cryptographic-agility.md](cryptographic-agility.md)).
5. On-chain consumers (settlement verification) follow the same registry so a transport v2 never
  strands receipt verification ([../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)).

### 4.5 Version mismatch errors

- **Fail closed, always.** Unknown protocol version, unknown suite identifier, or a peer offering
  only suites below the policy floor → the connection or artifact is rejected; the implementation
  never guesses a downgrade.
- Error semantics (exact numeric codes defined in the shared error registry of
  [../api/errors.md](../api/errors.md) §4.2 — the only numeric source):
  `HANDSHAKE_VERSION_UNSUPPORTED` (peer version unknown), `SUITE_UNSUPPORTED` (suite identifier
  unknown), `POLICY_FLOOR_REFUSED` (only below-floor suites offered; PQ-required clients refuse
  silently — no user-facing accept-risk path), and `ARTIFACT_VERSION_UNSUPPORTED`
  (manifest/config/release version unknown).
- Distinguish, for operators: mismatch diagnostics must not leak as distinct wire responses that
  fingerprint old clients beyond the version fields that are public by design (ADR-0018 privacy
  note).

### 4.6 Cross-platform consistency requirement

All four client platforms and the Rust node implement **one** protocol specification with shared
negotiation logic, shared suite identifiers, and shared error-code vocabulary; cross-platform
interoperability (each client × node) is a release-gate test ([../adr/0020-client-architecture.md](../adr/0020-client-architecture.md)).
Per-platform protocol forks are prohibited by policy (SPEC-CANON §9).

## 5. Dependencies

Versioned wire formats in all four clients + node; the suite registry
([cryptographic-agility.md](cryptographic-agility.md)); the shared error-code registry; CI
cross-platform interoperability tests ([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)).

## 6. Security assumptions

Version fields are authenticated (transcript-bound in handshakes, associated-data-bound in
packets); parsers fail closed; the compatibility matrix is test-enforced so declared support
matches actual behavior.

## 7. Limitations

No implementation exists; the version field sizes/offsets are wire-format details frozen in the
client protocol specification, not here. Suite identifiers remain visible on the wire — old-client
fingerprinting during migration windows is an accepted, documented residual (ADR-0018).

## 8. Test requirements

Unknown-version and unknown-suite rejection across every context; mismatch error emission with
the canonical registry codes; SOFT-DEPRECATED/REJECTED lifecycle behavior; mixed-hop version refusal;
transcript-bound negotiation (strip-a-component vectors); 4-client × node interoperability matrix
per release ([../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** — versioning design canonical for v0.1.0; v1 is design-only (no code, no wire
artifacts, no benchmarks). The error-code names above are defined by the shared error registry
([../api/errors.md](../api/errors.md) §4.2).

## 10. Related documents

- [overview.md](overview.md) · [cryptographic-agility.md](cryptographic-agility.md) ·
  [hybrid-key-exchange.md](hybrid-key-exchange.md) · [encryption.md](encryption.md) ·
  [authentication.md](authentication.md) · [threat-model.md](threat-model.md)
- [../clients/client-protocol.md](../clients/client-protocol.md) ·
  [../routing/packet-format.md](../routing/packet-format.md) · [../api/errors.md](../api/errors.md)
- [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md) ·
  [../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md) ·
  [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md)
- [../SPEC.md](../SPEC.md) Part VI §9.4 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §5, §9

## 11. References

- WireGuard — https://www.wireguard.com/
- Tor specifications — https://spec.torproject.org/
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
