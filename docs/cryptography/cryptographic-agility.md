# Cryptographic Agility — Suite Registry, Negotiation, and Downgrade Policy

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5, §10 · **Status:** PROPOSED
**Authoritative ADR:** [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 1. Purpose

Define the agility framework that lets StarsVPN replace any cryptographic algorithm without
ecosystem redesign and without silent downgrade. This file is the cryptography-directory
companion to ADR-0018, which is the accepted decision record.

## 2. Scope

The versioned suite registry, negotiation rules, suite lifecycle, the policy engine, and
per-primitive migration paths. Wire-format version fields are [protocol-versioning.md](protocol-versioning.md);
wallet-tier agility specifics are [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md).

## 3. Background & research

Post-quantum standards are young: FIPS 203/204/205 are final, but cryptanalysis continues and
parameter/successor revisions are expected over StarsVPN's lifetime. WireGuard proves the cost of
agility done wrong: a tight, unversioned protocol requires redesign for any algorithm change.
ADR-0018 rejected hard-coded suites, unbounded negotiation, big-bang migration, and config-only
agility, choosing instead: explicit suite identifiers on the wire, a registry, a policy floor, and
announced deprecation schedules.

## 4. Design

### 4.1 Versioned suite registry (v1)

One table maps every cryptographic context to its allowed suites and policy floor
(enforced by code and tests once implemented; today it is canonical documentation):

| Context | v1 suite | Policy floor |
|---|---|---|
| VPN transport: hop KEM | Hybrid X25519 + ML-KEM-768, HKDF-SHA-256 over transcript | PQ required |
| VPN transport: per-packet AEAD | ChaCha20-Poly1305 (AES-256-GCM where hardware-justified) | Classical-symmetric OK |
| Node identity & control-plane auth | ML-DSA-65 | PQ required |
| Long-lived anchor signatures (optional) | SLH-DSA (parameter set open) | PQ required |
| Wallet signing | ECDSA (CLASSICAL) / Quill ML-DSA via ERC-1271 (PQ tier) | Tier-honesty rules |
| Service receipts | ML-DSA-65 (node identity) | PQ required |
| Release/config signing | ML-DSA-65; SLH-DSA where justified | PQ required |
| Cross-chain messaging (Warp) | Upstream-defined | External dependency, tracked |

### 4.2 Negotiation rules

1. Every handshake, signature, and credential carries an explicit suite/version identifier
   ([protocol-versioning.md](protocol-versioning.md)).
2. Peers negotiate to the **highest mutually supported** suite for each context.
3. **Unknown suites fail closed** — reject, never guess, never fall back to a default.
4. Offered suite lists are inside the authenticated transcript
   ([hybrid-key-exchange.md](hybrid-key-exchange.md)) so stripping cannot succeed silently.
5. The AEAD choice (ChaCha20-Poly1305 vs AES-256-GCM) is a per-node policy option with identical
   security floors — it is never a downgrade vector ([encryption.md](encryption.md)).

### 4.3 Lifecycle: ACTIVE → SOFT-DEPRECATED → REJECTED

- **ACTIVE:** selected for new use, fully supported.
- **SOFT-DEPRECATED:** announced date passed; existing verifications keep working, new selections
  exclude it (e.g., live circuits may finish; new circuits must not pick it).
- **REJECTED:** refused outright after the announced cutover; artifacts still verifiable only via
  explicit offline migration tooling, if provided.
- Every registry row carries its deprecation dates; test suites must reject builds whose rows lack
  them (ADR-0018). The Quill precompile row stays **UPSTREAM DEPENDENCY** until an official
  compatible Subnet-EVM/libevm release ships.

### 4.4 Policy engine (per-context requirements)

A per-context check with three inputs: local config, peer's offered suites, and the registry row.
Outputs are select/refuse. The core rule: **clients configured to require PQ silently refuse
classical-only fallback** — no dialog, no "accept the risk" button, no social-engineering surface.

### 4.5 What must never be silently downgraded

1. The hop-KEM context from hybrid to classical-only (PQ-required floor).
2. Node identity, receipts, and release/config signing from ML-DSA-65 to ECDSA.
3. Any context's PQ-required floor negotiated away at runtime — floors change only by
   governance (multisig + timelock, SPEC-CANON §10) with coordinated release windows.
4. Wallet tier labels (CLASSICAL must never acquire PQ display; SPEC-CANON §3).

### 4.6 Migration paths per primitive class

| Class | Migration path |
|---|---|
| KEM (hop establishment) | Hybrid v1 → hybrid with new PQ KEM (v2) → PQ-only candidate once maturity justifies; per-circuit rollout, no live-circuit impact |
| Signatures (identity/receipts) | ML-DSA-65 → revised ML-DSA or successor; identity re-registration with overlap window ([key-management.md](key-management.md)); receipts verify old-signed-then-new-signed during window |
| Anchors | SLH-DSA parameter-set change or algorithm retirement via signed rotation ceremony ([slh-dsa.md](slh-dsa.md)) |
| AEAD | ChaCha20-Poly1305 ↔ AES-256-GCM are already peer options; a successor AEAD = new registry row + negotiation version |
| KDF/hash | HKDF-SHA-256 → successor KDF/hash; requires handshake version bump because transcript hashes are version-bound |
| Wallets | ECDSA → Quill via dual-verification windows and tier migration ([../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)) |

Adding a suite = registry row + negotiation version + tests + deprecation dates — never a fork of
the wire format ([protocol-versioning.md](protocol-versioning.md)).

## 5. Dependencies

Versioned wire formats everywhere (handshake, packets, signatures, credentials); governance
(multisig + timelock) for registry changes; test infrastructure for downgrade matrices.

## 6. Security assumptions

Registry integrity (governance-controlled); negotiation happens inside authenticated transcripts;
fail-closed parsing discipline; announced deprecation dates are honored by clients.

## 7. Limitations

No policy-engine code exists — the registry today is documentation plus planned tests. Agility
adds code surface (each suite must be reviewed) and suite identifiers leak client-version
fingerprints on the wire (mitigated by coordinated migration windows, per ADR-0018's privacy
consequences). Dual-stack verification during migrations costs CPU where active.

## 8. Test requirements

Downgrade-attempt rejection per context; unknown-suite fail-closed; SOFT-DEPRECATED
non-selection with continued verification; REJECTED refusal; transcript-bound negotiation
verification; registry completeness (every crypto use site resolves to a row); documentation
lint: nothing non-PQ labeled post-quantum (ADR-0018 test requirements).

## 9. Implementation status

**PROPOSED** — framework canonical for v0.1.0 via ADR-0018; no registry encoding, policy engine,
or tests exist. Quill precompile row: **UPSTREAM DEPENDENCY**.

## 10. Related documents

- [overview.md](overview.md) · [protocol-versioning.md](protocol-versioning.md) ·
  [hybrid-key-exchange.md](hybrid-key-exchange.md) · [encryption.md](encryption.md) ·
  [ml-dsa.md](ml-dsa.md) · [slh-dsa.md](slh-dsa.md) · [key-management.md](key-management.md)
- [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md) (authoritative)
- [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md) ·
  [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md)
- [../SPEC.md](../SPEC.md) Part V §8.2, Part VI §9.4 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §3, §5, §10

## 11. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- WireGuard — https://www.wireguard.com/
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Quill — https://www.avalanche.com/quill
