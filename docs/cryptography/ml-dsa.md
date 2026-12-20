# ML-DSA (FIPS 204) — Module-Lattice Digital Signature in StarsVPN

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5 · **Status:** IMPLEMENTED (unaudited) for off-chain node-identity signing; on-chain verification is an **UPSTREAM DEPENDENCY**

## 1. Purpose

Document the signature layer of the v1 suite: the ML-DSA-65 interface, why it is the node identity
primitive, the hedged-signing requirement, size/cost expectations, and what on-chain verification
depends on.

## 2. Scope

ML-DSA-65 for node identity and control-plane signatures. Wallet-tier signatures (Quill /
ERC-1271) are covered in [../quill/quill-keys.md](../quill/quill-keys.md) and
[../quill/mldsa-precompile.md](../quill/mldsa-precompile.md); the optional anchor scheme in
[slh-dsa.md](slh-dsa.md); hop key establishment in [ml-kem.md](ml-kem.md).

## 3. Background & research

FIPS 204 defines ML-DSA (derived from CRYSTALS-Dilithium) at Categories 1/3/5 via parameter sets
ML-DSA-44, -65, and -87. StarsVPN selects **ML-DSA-65** for node identity, control-plane messages,
provider registration evidence, receipts, release manifests, and configuration distribution
(master spec Part VI §9.2). Signature artifacts are kilobyte-scale — roughly an order of magnitude
above classical ECDSA — which is acceptable at control-plane rates (circuit setup, receipts,
releases) but materially different from ECDSA for on-chain verification economics.

## 4. Design

### 4.1 Signing interface (per FIPS 204)

- **KeyGen** → verification key `vk` (1,952 bytes published FIPS 204 size) + signing key `sk`
  (4,032 bytes published size).
- **Sign(sk, M, ctx, ξ)** → signature σ (3,309 bytes, published FIPS 204 size) over message `M`
  under context string `ctx` and optional randomizer `ξ` (see hedged signing, §4.3).
- **Verify(vk, M, ctx, σ)** → accept/reject.

The FIPS 204 context string is mandatory StarsVPN practice: every signature binds a
domain-separation context (e.g., `starsvpn/identity/setup-ack`, `starsvpn/receipt`), preventing
cross-protocol signature replay between handshake acknowledgments, receipts, and manifests.

### 4.2 Why ML-DSA-65 for node identity

1. **Category alignment:** Category 3 matches ML-KEM-768 — one security target across the suite
   ([threat-model.md](threat-model.md)).
2. **Cost balance:** ML-DSA-44 is smaller/slower-to-verify per security level; ML-DSA-87 doubles
   artifacts for Category 5. Identity keys are long-lived and high-value, but signatures are
   verified in bulk at the client, so verification cost matters as much as signing cost.
3. **Ecosystem fit:** ML-DSA is also the Quill wallet algorithm, aligning tooling and library
   maturity across the project (Quill's on-chain variant remains an upstream dependency, §4.4).

### 4.3 Hedged signing requirement (deterministic vs randomized)

FIPS 204 permits both deterministic signing (fixed nonce derived from the key and message) and a
**hedged** variant that mixes fresh randomness `ξ` into the per-signature nonce derivation.
StarsVPN **requires the hedged variant** for node identity signing:

- Deterministic-only signing is vulnerable to fault-injection and some side-channel attacks that
  recover the key from repeated nonces across faulted signatures of one message.
- The hedged variant keeps the deterministic fallback (if `ξ` quality fails, security degrades to
  deterministic, not to nonce-reuse catastrophe).
- Requirement: the selected library must support the FIPS 204 hedged signing mode; test vectors
  must cover both hedged and deterministic verification interop.

### 4.4 Sizes and verification cost (qualitative)

Public keys ~2 KB, signatures ~3.3 KB — about an order of magnitude above P-256 ECDSA. For the
control plane this is negligible (handshake bytes are already kilobyte-scale due to ML-KEM). For
**on-chain** verification the size is the obstacle: EVM-native ML-DSA verification is far too
expensive in pure EVM bytecode, so on-chain use (receipt/settlement verification, wallet tiers)
depends on the upstream precompile — see [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)
(UPSTREAM DEPENDENCY; never claimed active before an official Subnet-EVM/libevm release).
Off-chain ML-DSA verification is unproblematic for clients at control-plane rates; receipt batch
settlement amortizes on-chain cost ([../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)).

## 5. Dependencies

Audited FIPS 204 library with hedged-signing support; node identity key management
([key-management.md](key-management.md)); Quill precompile for on-chain contexts only.

## 6. Security assumptions

ML-DSA-65 EUF-CMA security (Module-SIS/Module-LWE-type hardness); library fault resistance and
constant-time code; secure entropy for the hedged randomizer; correct context-string discipline.

## 7. Limitations

No implementation or benchmarks exist. Signature size inflates every signed control message;
receipt gas economics depend on the upstream precompile and are unquantified. Deterministic-sole
mode is forbidden by policy (§4.3). Key rotation is a re-registration flow
([key-management.md](key-management.md)), not an in-protocol switch.

## 8. Test requirements

Cross-library ML-DSA interoperability; hedged and deterministic signing verification interop;
invalid-signature rejection (bit-flip corpus); context-string mismatch rejection; fault-injection
signing simulation where feasible; on-chain verification tests gated on the upstream precompile
([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — off-chain node-identity signing is coded in
`node/crates/stars-crypto/src/mldsa.rs`, which wraps the maintained `ml-dsa` 0.1 crate (FIPS 204)
with hedged signing, 32-byte seed key files, and the pinned `starsvpn/identity/setup-ack` context.
The on-chain verification path remains an **UPSTREAM DEPENDENCY** (Quill precompile,
[../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)).

## 10. Related documents

- [overview.md](overview.md) · [slh-dsa.md](slh-dsa.md) · [authentication.md](authentication.md) ·
  [key-management.md](key-management.md)
- [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md) ·
  [../quill/quill-keys.md](../quill/quill-keys.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../SPEC.md](../SPEC.md) Part VI §9.2 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §3, §5

## 11. References

- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Quill — https://www.avalanche.com/quill
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
