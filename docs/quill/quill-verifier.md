# Quill Verifier — Design Principles StarsVPN Must Preserve

**Status:** UPSTREAM DEPENDENCY · **Decision:** [ADR-0007](../adr/0007-quill-integration.md) · **Spec:** [../SPEC.md](../SPEC.md) §7.2

## 1. Purpose

State the Quill Verifier's design principles, why StarsVPN treats official verifier semantics as immutable-in-practice, and what integration tests must pin so that any deviation from official behavior is caught before it can matter.

## 2. Scope

The verifier contract itself. The verification primitive it calls is [mldsa-precompile.md](mldsa-precompile.md); the account layer that composes verifiers is [safe-integration.md](safe-integration.md); the signature surface it answers is [erc1271.md](erc1271.md).

## 3. Background & research

A Quill Verifier is the contract that cryptographically binds a blockchain address to its Quill Key (ML-DSA public key) and answers signature-validity queries through the official precompile. Avalanche's published Quill material presents the verifier as deliberately minimal; the master spec ([../SPEC.md](../SPEC.md) §7.2) requires StarsVPN to use the official implementation and compatible interfaces and forbids silently modifying official verifier semantics. ADR-0007 records the security rationale: an immutable binding is the mechanism that prevents unauthorized key replacement — the single property on which the whole account-tier story rests.

## 4. Design

### 4.1 Principles StarsVPN preserves verbatim

1. **Immutable key binding.** The address-to-key binding is fixed at deployment. No update path, no admin override, no migration hook inside the verifier.
2. **No unauthorized key replacement.** Corollary of immutability: no role — including StarsVPN governance — can replace a key within a deployed verifier. Key change means deploying a new verifier plus an account-level owner swap ([quill-keys.md](quill-keys.md) §4.5).
3. **No unnecessary administrative privileges.** No pausing, no fee-taking, no upgradeability proxy, no privileged role that could be attacked or coerced.
4. **Minimal mutable state.** The verifier stores the public key and at most read-only metadata; anything more widens the audit surface without security benefit.
5. **Small audit surface.** The contract must remain reviewable in a single focused pass; this is treated as a requirement, not a preference.
6. **Correct signature validation.** Validation semantics come from the official precompile; the verifier adds only the binding and the ERC-1271 answer.

### 4.2 Why StarsVPN must not silently modify official semantics

- **Interop.** Wallets, Safes, indexers, and future Avalanche tooling expect official verifier behavior. A "small improvement" makes StarsVPN accounts behave differently from every other Quill account in the ecosystem — an invisible incompatibility.
- **Consensus-adjacent risk.** Verification sits inside the authorization path of treasury, governance, and escrow operations; semantic drift there is a consensus-adjacent change wearing a contract hat.
- **Audit economics.** Official semantics inherit upstream review; modified semantics would need re-auditing from scratch and would still be a fork.
- **Upgrade alignment.** Divergent verifiers break against future official precompile releases.

If StarsVPN genuinely needs different behavior, the change happens **outside** the verifier — in adapters, policy contracts, or the account layer — or goes upstream as a proposal. Never as a private edit of verifier semantics.

### 4.3 What integration tests must pin

- **Binding immutability:** deployment binds address and key; no subsequent call, from any role, alters either ([testing.md](testing.md) QT-2, QT-3, QT-9).
- **Validation exactness:** valid signatures verify; invalid, tampered, and wrong-key signatures are rejected ([testing.md](testing.md) QT-4–QT-6), checked against official upstream test vectors where published.
- **No hidden paths:** an exhaustive call over the ABI proves no admin, upgrade, or replace functions exist.
- **ERC-1271 answer:** success returns exactly the EIP-1271 magic value `0x1626ba7e`; failures never do.
- **Equivalence:** behavior identical to the official reference implementation on an isolated devnet built from the pinned upstream release.

## 5. Dependencies

Official verifier reference implementation and interfaces; the official precompile ([mldsa-precompile.md](mldsa-precompile.md)); ERC-1271 consumer contracts; reproducible-build CI that verifies the deployed bytecode matches the pinned source.

## 6. Security assumptions

The deployed bytecode is the reviewed source (reproducible builds, CI verification); the precompile answers correctly; the account layer never assumes verifier capabilities beyond signature validation.

## 7. Limitations

The official verifier is still upstream research material at PoC stage; StarsVPN cannot pin exact ABI or byte-level behavior until an official compatible release ships. Until then, tests run against the upstream PoC on isolated devnets only ([mldsa-precompile.md](mldsa-precompile.md) §4.2).

## 8. Test requirements

[testing.md](testing.md) QT-2, QT-3, QT-4–QT-6, QT-9; plus a CI job that fails on any diff between the pinned official verifier source and the vendored copy.

## 9. Implementation status

**UPSTREAM DEPENDENCY** — no verifier contract is deployed anywhere by StarsVPN; official semantics are preserved on paper and will be pinned byte-for-byte when the official release ships. Any StarsVPN-specific wrapper or policy contract is **PROPOSED** and lives strictly outside the verifier.

## 10. Related documents

- [overview.md](overview.md) · [architecture.md](architecture.md) · [mldsa-precompile.md](mldsa-precompile.md) · [erc1271.md](erc1271.md) · [safe-integration.md](safe-integration.md) · [security-review.md](security-review.md)
- [../contracts/quill-integration.md](../contracts/quill-integration.md) · [../security/quill-security.md](../security/quill-security.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md)

## 11. References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
