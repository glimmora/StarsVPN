# SLH-DSA (FIPS 205) — Stateful-Hash-Based Anchor Signatures in StarsVPN

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5 · **Status:** PROPOSED · **Use:** optional

## 1. Purpose

Define the deliberately narrow role of SLH-DSA in StarsVPN: hash-based signatures as conservative
defense-in-depth for a small set of long-lived anchor keys — and nothing else in v1.

## 2. Scope

SLH-DSA (FIPS 205) as the optional long-lived anchor signature scheme (SPEC-CANON §5). Everyday
identity signing stays with ML-DSA-65 ([ml-dsa.md](ml-dsa.md)); SLH-DSA is not used for transport,
receipts, or wallets.

## 3. Background & research

FIPS 205 defines SLH-DSA (derived from SPHINCS+), a **stateless** hash-based signature scheme.
Its security rests on minimal assumptions: the underlying hash function behaving as expected
(preimage/second-preimage resistance) — no lattices, no structured assumptions, no number-theoretic
conjectures. In a young PQ landscape, that makes SLH-DSA the most conservative choice available:
hash functions are the best-studied primitives in cryptography. The trade-off is cost: signatures
are kilobyte-scale (roughly 8 KB to nearly 50 KB across the FIPS 205 parameter sets — published
parameter sizes), while public keys are tiny (tens of bytes). Parameter sets exist at NIST
Categories 1, 3, and 5, each with a "small-signature" (`s`) and "fast" (`f`) variant trading
signature size against signing time.

## 4. Design

### 4.1 The narrow use case

SLH-DSA is reserved for **long-lived anchor keys** — root keys for long-lived manifests, release
roots, or configuration trust anchors whose verification is rare and whose compromise lifetime
spans decades. The justification is defense-in-depth: if a lattice weakness ever emerges against
ML-DSA, artifacts anchored by SLH-DSA survive, because their security depends only on the hash
function. StarsVPN uses it **only where that insurance justifies the cost**:

- Signing frequency must be low (anchor rotations, major releases) — SLH-DSA signing is
  expensive and slow in `s`-variants.
- Verification must be acceptable to all clients — SLH-DSA verification is comparatively cheap but
  signatures are large.
- Explicit governance approval per artifact class is required before introducing an SLH-DSA
  anchor; the default remains ML-DSA-65 everywhere.

No StarsVPN artifact is bound to SLH-DSA in v0.1.0; the slot is optional and reserved by policy.

### 4.2 Where SLH-DSA is forbidden

Not for: per-hop establishment (KEM domain), per-circuit acknowledgments, usage receipts
(high-frequency signing; ML-DSA-65 under node identity per
[../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)), wallet signatures
(wallet tiers follow SPEC-CANON §3), or any latency-sensitive path.

### 4.3 Parameter set selection — open question

**Open question:** which SLH-DSA parameter set anchors should use. Candidates and the trade-off
axes:

| Axis | Options | Considerations |
|---|---|---|
| Security category | Category 1 / 3 / 5 | Anchors are the longest-lived keys in the system; Category 3 (matching ML-KEM-768/ML-DSA-65) is the working candidate, with Category 5 as the long-horizon conservative option |
| Variant | `s` (smaller signature, slow signing) vs `f` (larger signature, faster signing) | Anchor signing is rare → slow signing may be acceptable; candidate direction: Category 3 `s`-variant for smaller anchors, decided by governance before first use |

Selection is deferred until a concrete artifact exists and libraries are benchmarked; no numbers
are claimed ahead of measurement. The suite registry records the choice when made
([cryptographic-agility.md](cryptographic-agility.md)).

### 4.4 Key lifecycle

Anchor keys are the longest-lived keys in the ecosystem; generation, ceremony, storage, and
revocation follow [key-management.md](key-management.md) with the strictest tier. Because anchor
keys outlive algorithm generations, the agility plan must define anchor **rotation** before any
deprecation lands ([cryptographic-agility.md](cryptographic-agility.md)).

## 5. Dependencies

Audited FIPS 205 library; governance process for anchor approval; key ceremony tooling
(proposed, none exists).

## 6. Security assumptions

Only the hash function's standard properties (per FIPS 205's parameter sets using SHA-2/SHAKE
families). Stateless operation removes the fatal state-management failure mode of classic
Merkle-tree schemes — but the number of signatures per key is still bounded in the FIPS 205
security argument; anchors must enforce per-key signing quotas as a defensive invariant.

## 7. Limitations

SLH-DSA is not placed in any concrete artifact yet — usage is a governance decision pending.
Signature size (up to tens of KB) makes it unusable for bulk signing. Benchmark gap: no signing or
verification timings on target hardware exist; the parameter-set question (§4.3) blocks first use.

## 8. Test requirements

Cross-library FIPS 205 interoperability (once a library is selected); invalid-signature rejection;
per-key signing quota enforcement; anchor rotation and multi-anchor verification during migration;
registry rows for the chosen parameter set ([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)).

## 9. Implementation status

**PROPOSED** (optional slot) — no SLH-DSA implementation, library selection, anchor artifact, or
benchmarks exist. Parameter set selection is an explicit open question (§4.3), candidate direction
Category 3.

## 10. Related documents

- [overview.md](overview.md) · [ml-dsa.md](ml-dsa.md) · [authentication.md](authentication.md) ·
  [key-management.md](key-management.md) · [cryptographic-agility.md](cryptographic-agility.md)
- [../research/post-quantum.md](../research/post-quantum.md)
- [../SPEC.md](../SPEC.md) Part VI §9.2 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §5

## 11. References

- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
