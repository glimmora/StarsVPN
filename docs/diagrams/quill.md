# Quill Diagram — Post-Quantum Smart-Account Flow

**Status:** PROPOSED (diagram pack; the depicted ML-DSA precompile is UPSTREAM DEPENDENCY) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §3

## 1. Purpose and scope

The Quill smart-account authorization flow: a Quill Key (ML-DSA, FIPS 204) signs a message; the Safe
smart account exposes ERC-1271 `isValidSignature`; the Quill Verifier — which cryptographically binds
the account address to its ML-DSA public key — verifies through the official ML-DSA EVM precompile.
The precompile is an upstream dependency (ava-labs/libevm PR #329) and is **not active** in any
StarsVPN network; no experimental fork is deployed.

## 2. Quill key, verifier binding, and Safe account

```mermaid
flowchart LR
    QK["Quill Key - ML-DSA key pair, FIPS 204"]
    MSG["Session or payment authorization message"]
    SIG["ML-DSA signature over the message hash"]
    SF["Safe smart account"]
    QV["Quill Verifier - binds the account address to its ML-DSA public key"]
    PC["ML-DSA EVM precompile - upstream dependency, not active yet"]
    OK["Authorized action - escrow lock, payment, governance"]

    QK -->|"signs"| SIG
    MSG -->|"hashed"| SIG
    SIG -->|"travels with the call"| SF
    SF -->|"ERC-1271 isValidSignature"| QV
    QV -->|"verify via"| PC
    PC -->|"valid or invalid"| QV
    QV -->|"magic value or revert"| SF
    SF -->|"executes"| OK
```

## 3. End-to-end authorization sequence

```mermaid
sequenceDiagram
    participant U as Account owner
    participant SF as Safe smart account
    participant QV as Quill Verifier
    participant PC as ML-DSA precompile
    participant CT as StarsVPN contract via ERC-1271 adapter
    U->>SF: Sign payment authorization with the Quill Key
    SF->>QV: isValidSignature with hash and signature
    QV->>PC: Verify the ML-DSA signature
    PC-->>QV: Verification result
    QV-->>SF: Magic value when valid, revert otherwise
    SF-->>CT: Escrow or settlement call with the signature attached
    CT->>SF: Contract re-validates through the ERC-1271 adapter
    SF->>QV: Same validation path
    QV-->>CT: Signature valid
    CT-->>SF: Authorization accepted, funds move per contract rules
```

## 4. What the diagrams show

Quill is Avalanche's post-quantum smart-account architecture, and these diagrams show where each piece
sits in an authorization. The Quill Key is an ML-DSA (FIPS 204) key pair; the signature it produces is
kilobyte-scale, so gas cost and client signing time are measurably heavier than ECDSA — both are
estimates until measured on the pinned upstream release. The signature travels with a call to the Safe
smart account, which exposes the standard ERC-1271 interface (`isValidSignature`); this is the seam
StarsVPN contracts code against, so they never need to know the account type. The Quill Verifier
cryptographically binds the account address to its ML-DSA public key with immutable, minimal-state
semantics: no unauthorized key replacement, small audit surface. Verification itself goes through the
official ML-DSA EVM precompile — consensus-deterministic verification, never a Solidity approximation.
StarsVPN builds the upgrade-ready ERC-1271 adapter now and activates PQ verification only when an
official compatible Subnet-EVM/libevm release ships; the exact precompile address, gas cost, parameter
set, and input formats are read from the official release notes at activation time, not assumed now.
Until then, every user-facing surface states that ML-DSA account verification is not active, and
classical accounts remain quantum-vulnerable (harvest-now-decrypt-later) — an honestly documented
residual risk. In the sequence, note that the verifying contract re-runs the same ERC-1271 path before
moving funds: there is exactly one validation logic, in the account, behind a stable interface.

## 5. Related documents

- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) · [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)
- [../quill/overview.md](../quill/overview.md) · [../quill/quill-keys.md](../quill/quill-keys.md) · [../quill/quill-verifier.md](../quill/quill-verifier.md) · [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md) · [../quill/erc1271.md](../quill/erc1271.md) · [../quill/safe-integration.md](../quill/safe-integration.md) · [../quill/upstream-compatibility.md](../quill/upstream-compatibility.md) · [../quill/security-review.md](../quill/security-review.md)
- [../contracts/quill-integration.md](../contracts/quill-integration.md)
- Companion packs: [wallet-authorization.md](wallet-authorization.md) · [evm.md](evm.md)

## 6. Test requirements

On an isolated devnet: Quill Verifier binding immutability, ERC-1271 flows with Safe, tampered and
replayed ML-DSA signature rejection, downgrade resistance, and conformance to official precompile
semantics (address, gas, formats) at activation ([../quill/testing.md](../quill/testing.md),
[../testing/quill-testing.md](../testing/quill-testing.md)).

## 7. Implementation status

**PROPOSED** for the ERC-1271 adapter design and this diagram pack; **UPSTREAM DEPENDENCY** for the
depicted ML-DSA EVM precompile (ava-labs/libevm PR #329) — it has not shipped in an official
Subnet-EVM/libevm release and must never be claimed active ([SPEC-CANON.md](../../SPEC-CANON.md) §0, §3).

## 8. References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
