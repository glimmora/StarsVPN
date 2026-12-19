# Quill Security — Post-Quantum Account-Stack Risks and Upstream Dependence

**Status:** UPSTREAM DEPENDENCY (account PQ inactive until the official precompile ships) · **Decision:** [ADR-0007](../adr/0007-quill-integration.md) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §3

## 1. Purpose

Analyze the security risks specific to Quill integration — the ML-DSA account architecture
(Quill Keys, Verifier contracts, ERC-1271 validation, Safe integration, and the future ML-DSA
precompile) — state the mitigations, and be explicit about what remains upstream-dependent and
therefore outside StarsVPN's control.

## 2. Scope

The account/authorization stack. The review-and-activation plan is
[../quill/security-review.md](../quill/security-review.md) (checkpoints, misuse-case matrix);
contract-side seams are [smart-contract-security.md](smart-contract-security.md); the general PQ
implementation risks are [pqc-security.md](pqc-security.md). This file owns the Quill threat
analysis.

## 3. Background & research

Quill is Avalanche's post-quantum smart-account architecture: ML-DSA (FIPS 204) keys, on-chain
verification via an official EVM precompile (upstream engineering: ava-labs/libevm PR #329), Quill
Verifier contracts binding an address to its key, ERC-1271 (https://eips.ethereum.org/EIPS/eip-1271)
signature validation, and Safe smart-account integration. The binding rule of
[SPEC-CANON.md](../../SPEC-CANON.md) §3: never claim ML-DSA verification is active before an
official compatible Subnet-EVM/libevm release ships, and never deploy an unaudited experimental
fork. **Integrating Quill does not make the blockchain fully post-quantum** — CLASSICAL (ECDSA)
accounts remain quantum-vulnerable and must be labeled as such until they migrate.

## 4. Design — risk register

| Risk | Attack path | Mitigation | Upstream-dependent residual |
|---|---|---|---|
| **Verifier binding bypass** | Reach the bound address→key mapping through any path (admin, governance, recovery, module, proxy) to swap the ML-DSA key | Immutable verifier semantics with minimal mutable state; misuse-case tests attempt replacement via every reachable path and must all fail ([../quill/security-review.md](../quill/security-review.md) §4.2.1) | Verifier bytecode is pinned from upstream; its exact surface is only enumerable after the official release |
| **Unauthorized key replacement** | Compromised Safe owner/module replaces the Quill Verifier as owner, silently changing the authorization path | Owner-set/threshold/module configuration audited per account (checkpoint C); timelocked rotations; recovery modules reviewed before shipping (checkpoint E) | Safe and recovery-module behavior is upstream code — StarsVPN inherits its review, and cannot substitute its own |
| **Migration phishing** | Imitation "migration" front-end tricks users into authorizing asset moves to attacker accounts | No forced/automatic transfers ever ([ADR-0009](../adr/0009-pq-wallet-migration.md)); canonical tooling; pre-published destination addresses; client-side destination verification; user education | **User-targeted risk persists** — social engineering defeats tooling; documented honestly |
| **ERC-1271 signature confusion** | Feed consumers a hash of a different domain/operation than intended; pass raw messages where a prehash is required; reuse signatures across operation classes | Per-operation hashing discipline at every consumer; domain separation (chain ID, contract, nonce, authorization type); bounded input validation against gas griefing; misuse-case tests ([../quill/erc1271.md](../quill/erc1271.md) §4.4) | Adapter semantics must conform to the official implementation's exact call convention — verifiable only at pin time |
| **Downgrade to classical-only where PQ required** | Cause a PQ-tier account to accept a classical ECDSA authorization (silent fallback) | Policy floor: adapters structurally refuse classical signatures where policy requires ML-DSA; unknown suites fail closed; negative tests prove the refusal ([../testing/quill-testing.md](../testing/quill-testing.md)) | The precompile's presence/absence is upstream state; until activation, everything is CLASSICAL-tier honestly labeled |
| **Precompile activation risks** | Coordinated upgrade goes wrong: consensus incompatibility, unexpected gas costs, determinism divergence, wallet/RPC breakage | Activation checklist: official release pinned → integration checklist → full test matrix on isolated networks → external audit (checkpoints A/B/D) → governance-approved coordinated upgrade ([../quill/security-review.md](../quill/security-review.md) §4.4); never automatic | **Entirely upstream-gated**: no official release = no activation, no exceptions; gas costs are estimates until measured on the pinned release |
| **Hybrid-era replay** | Classical signature valid on the migrated smart account (or vice versa) | Every authorization bound to (chain ID, target contract, account nonce, authorization-type domain separator) ([ADR-0009](../adr/0009-pq-wallet-migration.md)) | Replay windows are only as good as consumer-side verification — audited at checkpoint B |

### 4.1 What remains upstream-dependent (honest inventory)

1. The ML-DSA precompile shipping in an official Subnet-EVM/libevm release (PR #329 is research
   work, not a product).
2. Precompile address, gas cost, input encoding, and parameter semantics — read from release
   notes at activation, never assumed.
3. Quill Verifier reference implementation and Safe integration behavior — StarsVPN pins rather
   than forks ([ADR-0007](../adr/0007-quill-integration.md) rejected the fork explicitly).
4. Upgrade timing and coordinated-upgrade mechanics of the L1 stack
   ([blockchain-security.md](blockchain-security.md) §4.5).

Until all four resolve and the activation criteria complete, **every StarsVPN surface states that
ML-DSA account verification is not active**, and no PQ badge is shown merely because a wallet uses
an EVM address ([SPEC-CANON.md](../../SPEC-CANON.md) §3).

## 5. Dependencies

Upstream releases (libevm/Subnet-EVM, Safe); ERC-1271 adapter contracts; the wallet-tier labeling
system; the cryptographic-agility registry row for wallet signing
([ADR-0018](../adr/0018-cryptographic-agility.md)); the activation governance process.

## 6. Security assumptions

Official upstream code is reviewed and audited upstream; adapter seams add no malleability; wallet
UIs display honest tier labels; users control custody throughout migration.

## 7. Limitations

No Quill feature exists to test: no verifier, adapter, Safe configuration, or migration tooling,
and no audit. Upstream semantics may shift before any release; this register will be revised at pin
time. Residual risk after full activation is non-zero (implementation risk), as for any deployed
cryptography.

## 8. Test requirements

The misuse-case matrix in [../quill/testing.md](../quill/testing.md): binding-bypass attempts,
ERC-1271 confusion cases, downgrade refusals, replay across domains, migration preservation and
no-sweep invariants — all on isolated devnets, plus Fuji rehearsal where applicable
([../quill/security-review.md](../quill/security-review.md) §8).

## 9. Implementation status

**UPSTREAM DEPENDENCY** — account-level PQ verification cannot activate until the official
ML-DSA precompile ships; the ERC-1271 adapters and tier labels are PROPOSED. No deployment, no
audit, no benchmark (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [threat-model.md](threat-model.md) · [smart-contract-security.md](smart-contract-security.md) ·
  [pqc-security.md](pqc-security.md) · [overview.md](overview.md)
- [../quill/security-review.md](../quill/security-review.md) · [../quill/quill-verifier.md](../quill/quill-verifier.md) ·
  [../quill/erc1271.md](../quill/erc1271.md) · [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md) ·
  [../quill/wallet-migration.md](../quill/wallet-migration.md) · [../quill/recovery.md](../quill/recovery.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) ·
  [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) ·
  [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)
- [../../SECURITY.md](../../SECURITY.md)

## 11. References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
