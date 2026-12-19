# The ML-DSA EVM Precompile — Upstream Status and Integration Policy

**Status:** UPSTREAM DEPENDENCY · **Decision:** [ADR-0007](../adr/0007-quill-integration.md) · **Spec:** [../SPEC.md](../SPEC.md) §7.3

## 1. Purpose

Document the upstream state of the ML-DSA EVM precompile, the checklist StarsVPN must complete before integrating it, and the mandatory policy for as long as it is unavailable.

## 2. Scope

The verification primitive only. Account composition: [safe-integration.md](safe-integration.md); adapter and seam design: [architecture.md](architecture.md); release monitoring and activation mechanics: [upstream-compatibility.md](upstream-compatibility.md).

## 3. Background & research

On-chain ML-DSA verification is being built by Ava Labs as an EVM precompile. The upstream engineering work is visible as **ava-labs/libevm PR #329**, and Avalanche has published a working proof of concept of post-quantum signature verification in an Avalanche EVM environment (References). A precompile — native code at a fixed address with a consensus gas schedule — is the only honest way to put ML-DSA verification in consensus: a Solidity implementation would be gas-prohibitive, determinism-risky, and unaudited relative to consensus requirements ([ADR-0007](../adr/0007-quill-integration.md)).

**Upstream status at the time of this document: research / proof of concept.** No official Subnet-EVM or libevm release line has shipped the ML-DSA precompile. Upstream has promised no activation date; StarsVPN does not assume one.

## 4. Design

### 4.1 What must be verified before integration

Every item is read from the **official release notes and source of the shipping release**, pinned to an exact version, and never assumed in advance ([../SPEC.md](../SPEC.md) §7.3):

1. **Subnet-EVM compatibility** — which Subnet-EVM release line carries the precompile and its minimum AvalancheGo version.
2. **Exact precompile address** — the fixed address contracts must call; tests pin it and fail on mismatch.
3. **Activation requirements** — network/genesis configuration and upgrade process; default-on or opt-in.
4. **Supported ML-DSA parameter sets** — which of 44/65/87; the ML-DSA-65 preference is a candidate until confirmed supported.
5. **Input formats** — argument encoding for public key, signature, and message hash; the hashing discipline expected of callers.
6. **Gas requirements** — exact pricing per parameter set, measured on the pinned release.
7. **Error handling** — failure modes, return/revert conventions, partial-input behavior.
8. **Consensus determinism** — identical outcomes across nodes and platforms; any upstream caveats recorded here.
9. **Quill Verifier compatibility** — the official verifier's expectations match the precompile interface exactly.

### 4.2 Policy while the precompile is unavailable (mandatory)

- **Do not claim Quill is active.** No StarsVPN surface, document, or interface states or implies that ML-DSA account verification exists on any StarsVPN network.
- **Do not deploy unaudited forks.** No experimental libevm fork and no ad-hoc Solidity ML-DSA verifier on any production or public network ([../../SPEC-CANON.md](../../SPEC-CANON.md) §3).
- **Do not treat a Solidity implementation as equivalent.** Gas and determinism make it not equivalent.
- **Build upgrade-ready adapters.** Consumers depend on the narrow seam of [architecture.md](architecture.md) §4.2; activation swaps the seam's backing implementation, not the consumers.
- **Test on isolated networks only.** Conformance and integration rehearsal runs on local devnets built from pinned upstream research code; those devnets are never public infrastructure and are never claimed to be anything else.
- **Document the missing dependency.** This file, [overview.md](overview.md), and every status label carry UPSTREAM DEPENDENCY until the §4.1 checklist completes against a real release.

### 4.3 Activation posture

When an official compatible release ships: complete §4.1 against the pinned release → run the full test matrix ([testing.md](testing.md)) on isolated networks → close the audit delta ([security-review.md](security-review.md)) → governance-approved, coordinated network upgrade ([upstream-compatibility.md](upstream-compatibility.md) §4.2) → then, and only then, update status labels and enable the ML-DSA seam in production.

## 5. Dependencies

ava-labs/libevm (PR #329 and its release successors); the Subnet-EVM release line; the paired AvalancheGo release; the official Quill Verifier reference implementation.

## 6. Security assumptions

The shipping precompile is correct and constant-time per upstream review; the pinned address cannot be spoofed (tests assert it); StarsVPN adds no cryptography of its own anywhere in this path.

## 7. Limitations

Activation cannot be scheduled (no upstream date exists); gas and performance numbers are unknown until the pinned release is measured; parameter-set support may differ from the ML-DSA-65 preference, in which case the parameter-set candidate is revisited openly.

## 8. Test requirements

Subnet-EVM compatibility suite ([testing.md](testing.md) QT-13); address and format pinning; valid/invalid/wrong-key matrix (QT-4–QT-6); gas recording (QT-12); determinism checks across repeated runs and across nodes.

## 9. Implementation status

**UPSTREAM DEPENDENCY** — explicitly: the ML-DSA precompile is not active in any StarsVPN network; StarsVPN has not deployed any fork anywhere; the integration checklist is unexecuted because the release it targets does not exist yet. The adapters behind which everything waits are **PROPOSED**.

## 10. Related documents

- [overview.md](overview.md) · [architecture.md](architecture.md) · [quill-verifier.md](quill-verifier.md) · [upstream-compatibility.md](upstream-compatibility.md) · [testing.md](testing.md) · [security-review.md](security-review.md)
- [../blockchain/subnet-evm.md](../blockchain/subnet-evm.md) · [../blockchain/upgrades.md](../blockchain/upgrades.md) · [../research/quill.md](../research/quill.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0002-subnet-evm-selection.md](../adr/0002-subnet-evm-selection.md)

## 11. References

- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill — https://www.avalanche.com/quill
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- AvalancheGo — https://github.com/ava-labs/avalanchego
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
