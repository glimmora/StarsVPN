# Quill Test Matrix

**Status:** PROPOSED (all tests) · **Spec:** [../SPEC.md](../SPEC.md) §49 · **Decisions:** [ADR-0007](../adr/0007-quill-integration.md), [ADR-0008](../adr/0008-evm-wallet-compatibility.md), [ADR-0009](../adr/0009-pq-wallet-migration.md)

## 1. Purpose

Enumerate the complete Quill test matrix required by master spec §49, extended with the tier, migration, and downgrade tests the ADRs mandate. **Every entry is PROPOSED until implemented** — no test below has been written, run, or passed, and no result below is fabricated.

## 2. Scope

Quill-specific tests only. General strategy: [../testing/contract-testing.md](../testing/contract-testing.md) and [../testing/quill-testing.md](../testing/quill-testing.md); gas and performance methodology: [../testing/performance.md](../testing/performance.md).

## 3. Background & research

Spec §49 lists thirteen mandatory Quill test areas. ADR-0007 adds conformance-to-official-semantics gating and negative tests proving adapters cannot authorize with classical signatures where policy requires PQ. ADR-0008 adds tier-classification and no-PQ-badge tests. ADR-0009 adds migration-preservation and hybrid-replay tests. Together they form the activation gate: the precompile cannot honestly be declared active until this matrix passes on isolated networks against the pinned official release ([mldsa-precompile.md](mldsa-precompile.md) §4.3).

## 4. Design — the matrix

Environments: **Unit** (Foundry, in-memory) · **Devnet** (isolated local network built from pinned upstream code — the only place ML-DSA paths can run today; never public infrastructure) · **Fuji** (public testnet, where applicable after an official release) · **Staging** (StarsVPN pre-production).

| ID | Test area | What it proves | Environment | Status |
|---|---|---|---|---|
| QT-1 | Quill key generation | ML-DSA-65 (candidate) keys are valid FIPS 204 key pairs from audited libraries with secure entropy; no key material ever appears in logs, exports, or dumps | Unit + client | PROPOSED |
| QT-2 | Verifier deployment | The official verifier deploys cleanly and its bytecode matches the pinned official source | Unit + Devnet | PROPOSED |
| QT-3 | Address-to-key binding | A deployed verifier binds exactly the provided key; the binding is readable and immutable | Unit + Devnet | PROPOSED |
| QT-4 | ML-DSA signature (valid) | A valid signature over the intended hash verifies and yields the EIP-1271 magic value `0x1626ba7e` | Devnet | PROPOSED |
| QT-5 | Invalid signature | Tampered and malformed signatures are rejected; no magic value | Devnet | PROPOSED |
| QT-6 | Wrong key | A signature valid under a different key is rejected | Devnet | PROPOSED |
| QT-7 | ERC-1271 flows | Consumers accept and reject correctly per operation class and policy, including classical fallback rules and PQ-required refusal | Unit + Devnet | PROPOSED |
| QT-8 | Safe owner integration | A Quill Verifier owner contributes threshold approval; mixed owner sets behave per tier | Devnet | PROPOSED |
| QT-9 | Unauthorized key replacement | No path — admin, governance, recovery, module, or proxy — replaces a deployed verifier's key | Unit + Devnet | PROPOSED |
| QT-10 | Account recovery | Recovery quorums and social mechanisms replace owners; timelocks enforced; the recovery invariant holds ([recovery.md](recovery.md) §4.1) | Devnet | PROPOSED |
| QT-11 | Replay protection | Chain-ID, nonce, and domain separation block cross-chain, cross-account, and cross-class replay; classical and PQ domains never cross | Unit + Devnet | PROPOSED |
| QT-12 | Gas costs | Measured verification gas per parameter set, recorded on the pinned official release; recorded as estimates — never as measurements — before it exists | Devnet | PROPOSED |
| QT-13 | Subnet-EVM compatibility | The full suite passes on the pinned Subnet-EVM/libevm release; address, formats, and gas match the official release notes | Devnet + Fuji | PROPOSED |
| QT-14 | Tier labeling | EOA → CLASSICAL with quantum-vulnerable label; mixed owner set → HYBRID; PQ-only → POST-QUANTUM SMART ACCOUNT; negative: no code path renders a PQ badge for a plain EOA | Unit + client | PROPOSED |
| QT-15 | Migration preservation | Balances, stakes, escrow, rewards, governance eligibility, and permissions are all preserved across migration; no duplication, no loss, no sweep | Devnet + Fuji | PROPOSED |
| QT-16 | Migration replay | Classical signatures invalid on smart-account paths and vice versa, with and without nonces, same-message cross-account included | Unit + Devnet | PROPOSED |
| QT-17 | Downgrade resistance | PQ-required configurations reject classical signatures; no silent fallback exists anywhere | Unit + Devnet | PROPOSED |

### 4.1 Execution rules

1. QT-4–QT-6 and QT-12 use official upstream test vectors where published; results are recorded, never asserted in advance.
2. Devnet runs use isolated networks built from pinned upstream code only; passing there never justifies deploying that build publicly ([mldsa-precompile.md](mldsa-precompile.md) §4.2).
3. No test outcome is published as a benchmark until measured on the pinned official release — never fabricate test results or performance numbers ([../SPEC.md](../SPEC.md) §51).
4. The matrix is an activation gate: QT-13 plus audit plus governance approval precede any "Quill active" label ([security-review.md](security-review.md) §4.4).

## 5. Dependencies

Foundry toolchain; pinned upstream builds for isolated devnets; official upstream test vectors when published; Safe contracts; client test harnesses for QT-1 and QT-14.

## 6. Security assumptions

Tests run in CI on the exact contract set they certify; isolated devnets cannot leak into public network configuration; test keys are generated for tests only and never reused or committed ([../../SPEC-CANON.md](../../SPEC-CANON.md) §13 rule 3 applies to test fixtures too).

## 7. Limitations

The ML-DSA rows cannot pass anywhere until an official release exists to pin. Fuji applicability depends on whether the official release reaches public testnets. Exact gas numbers are unknown and deliberately unestimated.

## 8. Test requirements

Self-referential by nature; additionally, CI must fail if any row is marked passed without a linked test-run artifact, and every audit finding must close with a regression row added here ([security-review.md](security-review.md) §4.4).

## 9. Implementation status

**PROPOSED** — the matrix is defined; zero tests exist; zero have passed. The upstream-gated rows are additionally **UPSTREAM DEPENDENCY** until the official ML-DSA precompile release ships.

## 10. Related documents

- [overview.md](overview.md) · [architecture.md](architecture.md) · [quill-keys.md](quill-keys.md) · [quill-verifier.md](quill-verifier.md) · [mldsa-precompile.md](mldsa-precompile.md) · [erc1271.md](erc1271.md) · [safe-integration.md](safe-integration.md) · [smart-account.md](smart-account.md) · [wallet-migration.md](wallet-migration.md) · [recovery.md](recovery.md)
- [../testing/quill-testing.md](../testing/quill-testing.md) · [../testing/contract-testing.md](../testing/contract-testing.md) · [../testing/performance.md](../testing/performance.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) · [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)

## 11. References

- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Quill — https://www.avalanche.com/quill
