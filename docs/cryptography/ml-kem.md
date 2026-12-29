# ML-KEM (FIPS 203) — Module-Lattice Key Encapsulation in StarsVPN

**Canonical parameters:** [../../SPEC-CANON.md](../../SPEC-CANON.md) §5 · **Status:** PROPOSED

## 1. Purpose

Document the KEM layer of the v1 suite: the ML-KEM-768 interface, why it is the per-hop key
establishment primitive, its cost/size profile, decapsulation semantics, and the pitfalls any
implementation must avoid.

## 2. Scope

ML-KEM-768 as used at circuit setup, composed with X25519 in the hybrid construction
([hybrid-key-exchange.md](hybrid-key-exchange.md)). Signature algorithms are covered in
[ml-dsa.md](ml-dsa.md) and [slh-dsa.md](slh-dsa.md). Packet-layer symmetric cryptography is covered
in [encryption.md](encryption.md).

## 3. Background & research

FIPS 203 defines ML-KEM (derived from CRYSTALS-Kyber) in three parameter sets: ML-KEM-512, -768,
and -1024, targeting NIST security Categories 1, 3, and 5. StarsVPN selects **ML-KEM-768**. Per
ADR-0011/ADR-0012, the KEM's kilobyte-scale artifacts are precisely why Sphinx-style per-packet
Diffie–Hellman was rejected: an ML-KEM-768 encapsulation pair would add ≈2.2 KB of key material
per hop per packet, versus 32 bytes for an X25519 public key (estimate from published FIPS 203
parameter sizes). StarsVPN therefore pays the KEM cost **once per hop at circuit setup** and uses
symmetric onion layers per packet.

## 4. Design

### 4.1 KEM interface (per FIPS 203)

- **KeyGen** → encapsulation key `ek` (1,184 bytes) + decapsulation key `dk` (2,400 bytes);
  published FIPS 203 parameter sizes.
- **Encaps(ek)** → shared secret `K` (32 bytes) + ciphertext `ct` (1,088 bytes).
- **Decaps(dk, ct)** → shared secret `K`, or an implicit-rejection value (see 4.3).

Only maintained, audited FIPS 203 implementations are used (library policy in
[overview.md](overview.md)); the raw `K` never becomes a traffic key directly — it feeds the
HKDF-SHA-256 combiner with the full handshake transcript.

### 4.2 Why ML-KEM-768 for hop keys

1. **Security category balance:** Category 3 matches ML-DSA-65 (the identity layer), giving the
   v1 suite a uniform target rather than a weakest-link mismatch.
2. **Size/CPU trade-off:** ML-KEM-512 is smaller and faster but Category 1; ML-KEM-1024 roughly
   doubles artifacts for Category 5. Since circuit setup amortizes the cost over a whole session,
   the 768 set buys Category 3 at modest setup cost (qualitative; no benchmarks exist yet).
3. **PQ floor:** classical-only X25519 is forbidden by policy for hop establishment, so the KEM
   component is mandatory, never optional ([threat-model.md](threat-model.md)).

### 4.3 Decapsulation failure semantics

FIPS 203 ML-KEM has a **negligible but nonzero** decryption-failure probability (a lattice decoding
phenomenon, kept cryptographically negligible by the standard's parameters). Crucially, ML-KEM
handles failure by **implicit rejection**: when decapsulation of a malformed ciphertext fails
internally, the algorithm still returns a pseudorandom 32-byte value derived from the
decapsulation key and the ciphertext — it does **not** signal an error. Two consequences:

- Chosen-ciphertext adversaries learn nothing from failure vs success (CCA security by design);
  implementations must not add their own error signaling on top of decapsulation outcomes.
- Handshake code must treat the derived traffic key as authenticated **only through the
  transcript mechanism** (AEAD on the first confirmed messages under transcript-derived keys), not
  by inspecting KEM outputs.

### 4.4 Cost profile (qualitative)

Encapsulation/decapsulation are vector operations over module lattices — fast for public-key
cryptography but heavier than X25519 and far heavier than symmetric AEAD. The published artifact
sizes (≈2.3 KB per one-way exchange per hop: ek + ct) dominate the setup message budget. No
StarsVPN benchmarks exist; latency/throughput figures must precede the interoperability freeze
([overview.md](overview.md) §7).

### 4.5 Misuse pitfalls (implementation checklist)

1. Never implement sampling, encoding, or the number-theoretic transform by hand — audited
   libraries only.
2. Never use a raw ML-KEM shared secret as an AEAD key — always through HKDF with domain
   separation.
3. Never branch visibly on decapsulation outcomes (see implicit rejection, §4.3).
4. Generate encapsulation keys from high-quality entropy (seed handling per FIPS 203); weak seed
   reuse across keys is catastrophic.
5. Bind `ek` to the node identity and transcript to prevent key-substitution and
   identity-misbinding attacks.
6. Reject ciphertexts of unexpected length before decapsulation; do not "guess" encodings.
7. Wipe `dk` and `K` from memory after use ([key-management.md](key-management.md)).

## 5. Dependencies

Audited FIPS 203 library (selection at implementation time); HKDF-SHA-256 combiner; ML-DSA-65
identity verification at setup. No on-chain use — KEMs never touch the L1.

## 6. Security assumptions

ML-KEM-768 IND-CCA security (Module-LWE-type hardness), correct implicit-rejection handling in
the library, and secure entropy at keygen. Compromise of these voids hop-key confidentiality.

## 7. Limitations

No benchmarks; setup cost on low-power client hardware is unmeasured. Decapsulation failure
probability, while negligible, is not zero by construction. Lattice cryptanalysis is young — the
hybrid X25519 component is the mitigation ([hybrid-key-exchange.md](hybrid-key-exchange.md)).

## 8. Test requirements

FIPS 203 known-answer vectors from the library's test suite; cross-library encapsulate/decapsulate
interoperability; malformed-ciphertext handling (implicit rejection, no oracle);
truncated/oversized ciphertext rejection; seed-entropy failure injection; hybrid composition
tests per [../testing/pqc-interoperability.md](../testing/pqc-interoperability.md).

## 9. Implementation status

**PROPOSED** — ML-KEM-768 is the canonical v1 selection; no StarsVPN implementation, integration,
or benchmarks exist. Libraries are selected at implementation time from the maintained, audited
set.

## 10. Related documents

- [overview.md](overview.md) · [hybrid-key-exchange.md](hybrid-key-exchange.md) ·
  [encryption.md](encryption.md) · [key-management.md](key-management.md) ·
  [threat-model.md](threat-model.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md)
- [../SPEC.md](../SPEC.md) Part VI §9.1 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §5

## 11. References

- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- WireGuard — https://www.wireguard.com/
