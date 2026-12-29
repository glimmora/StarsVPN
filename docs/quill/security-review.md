# Quill Security Review — Audit Plan, Misuse Cases, Activation Criteria

**Status:** PROPOSED (plan only; no audit has occurred) · **Spec:** [../SPEC.md](../SPEC.md) §7.2–§7.6 · **Decision:** [ADR-0007](../adr/0007-quill-integration.md)

## 1. Purpose

Define the security review plan for everything Quill touches in StarsVPN: audit checkpoints, misuse cases to test against, what is explicitly not done yet, and the criteria that must **all** hold before StarsVPN claims any Quill feature active.

## 2. Scope

Account-stack security review. Broader threat-model context: [../security/quill-security.md](../security/quill-security.md), [../security/threat-model.md](../security/threat-model.md), and [../security/smart-contract-security.md](../security/smart-contract-security.md).

## 3. Background & research

The Quill stack puts new cryptographic and authorization code adjacent to the chain's most sensitive operations — treasury, governance, escrow administration, emergency controls. The security posture from [../../SPEC-CANON.md](../../SPEC-CANON.md) §0/§3 is unambiguous: nothing is deployed, no audit has occurred, no benchmarks have been run, and the precompile is an upstream dependency. This review plan exists so that the path from "designed" to "active" is auditable — not to imply any of it has happened.

## 4. Design

### 4.1 Audit checkpoints

| Checkpoint | Reviews | When |
|---|---|---|
| **A — Verifier conformance** | Pinning of the official verifier (bytecode/source equality), binding immutability, ABI surface enumeration | After an official release exists; before activation |
| **B — Adapter and consumers** | ERC-1271 adapter, verification seam and router, hashing discipline at every consumer, replay bindings | Before adapter deployment to any public network |
| **C — Safe configuration** | Owner sets, thresholds, modules, timelocks for treasury, governance, validator, escrow, and reward accounts | Before each account goes live |
| **D — Migration tooling** | Migration-aware functions, preservation guarantees, no-sweep and no-forced-transfer invariants | Before any migration capability is published |
| **E — Recovery modules** | Social and multisig recovery, timelocked rotation, guardian mechanics | Before recovery ships |
| **F — Activation delta** | The seam switch itself, status-label changes, gas measurements on the pinned release | Immediately before activation |

External independent audit is required at checkpoints A, B, and D at minimum before any mainnet activation; internal review never substitutes for it ([../../SPEC-CANON.md](../../SPEC-CANON.md) §10 posture: immutable-first, documented authorization for every administrative operation).

### 4.2 Misuse cases (tested, never assumed away)

1. **Verifier binding bypass.** Attempt key replacement via every reachable path — admin, governance, recovery, module, proxy. All must fail ([testing.md](testing.md) QT-9).
2. **ERC-1271 signature confusion.** Feed consumers hashes of different domains or operations than intended; pass original messages where a prehash is required; reuse signatures across operation classes. All must be structurally rejected ([erc1271.md](erc1271.md) §4.4).
3. **Downgrade to classical-only.** Attempt classical ECDSA authorization where policy requires ML-DSA; attempt silent fallback toggling. Must revert, never downgrade ([testing.md](testing.md) QT-17).
4. **Replay.** Cross-chain, cross-account, cross-nonce, and cross-domain replays of both classical and PQ authorizations ([testing.md](testing.md) QT-11, QT-16).
5. **Migration phishing.** Imitation "migration" front-ends — mitigated by canonical, pre-published destination addresses and client-side destination verification ([wallet-migration.md](wallet-migration.md) §4.2); residual user-targeted risk documented in user material.
6. **Gas griefing.** Oversized or malformed signatures forcing excessive gas — bounded input validation at the seam.

### 4.3 Explicitly NOT done (current state)

- **No audit** of any StarsVPN Quill-related design or code has occurred.
- **No deployment** to any network — production, public testnet, or public devnet.
- **No benchmarks**; no measured gas numbers exist.
- **No claim** that ML-DSA account verification is active anywhere.
- No verifier, adapter, Safe, recovery module, or migration contract exists to review.

### 4.4 Activation criteria (all required before any "Quill active" claim)

1. An official Subnet-EVM/libevm release ships the ML-DSA precompile; StarsVPN pins the exact release.
2. The integration checklist ([mldsa-precompile.md](mldsa-precompile.md) §4.1) completes against that release.
3. The full test matrix ([testing.md](testing.md)) passes on isolated networks, plus Fuji rehearsal where applicable.
4. External audit (checkpoints A, B, D at minimum) completes with findings resolved.
5. Governance approves a coordinated upgrade; validators upgrade; consensus, wallets, contracts, RPC, and settlement are verified ([upstream-compatibility.md](upstream-compatibility.md) §4.2).
6. Only then are status labels changed and the PQ tier enabled in production.

## 5. Dependencies

External auditors independent of the code's authors; the upstream release; the test matrix; the governance process; the incident-response procedure ([../security/incident-response.md](../security/incident-response.md)).

## 6. Security assumptions

Review independence holds; upstream precompile correctness is inherited from upstream review, not assumed by StarsVPN; misuse-case tests are maintained as the stack evolves rather than written once.

## 7. Limitations

A plan cannot certify: the first audit may restructure designs; upstream semantics may shift before any release; activation criteria may tighten as learning accumulates — they may never loosen.

## 8. Test requirements

Every misuse case maps to a matrix row ([testing.md](testing.md) QT-9, QT-11, QT-16, QT-17); every audit finding closes with a regression test added to the matrix.

## 9. Implementation status

**PROPOSED** — this is a review plan, nothing more: no audit has occurred, nothing is deployed, and no Quill feature may be claimed active until §4.4 completes in full.

## 10. Related documents

- [overview.md](overview.md) · [quill-verifier.md](quill-verifier.md) · [erc1271.md](erc1271.md) · [mldsa-precompile.md](mldsa-precompile.md) · [testing.md](testing.md) · [upstream-compatibility.md](upstream-compatibility.md) · [recovery.md](recovery.md)
- [../security/quill-security.md](../security/quill-security.md) · [../security/smart-contract-security.md](../security/smart-contract-security.md) · [../security/incident-response.md](../security/incident-response.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../../SECURITY.md](../../SECURITY.md)

## 11. References

- Quill — https://www.avalanche.com/quill
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
