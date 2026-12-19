# Upstream Compatibility — Monitoring and Release Pipeline

**Status:** UPSTREAM DEPENDENCY · **Decision:** [ADR-0007](../adr/0007-quill-integration.md) · **Spec:** [../SPEC.md](../SPEC.md) §8

## 1. Purpose

Define what StarsVPN monitors in upstream Avalanche post-quantum development and the release pipeline that turns an upstream change into a verified, governance-approved StarsVPN upgrade — with no automatic consensus-changing activation, ever.

## 2. Scope

Upstream tracking and the upgrade process. Precompile specifics: [mldsa-precompile.md](mldsa-precompile.md); network-upgrade mechanics: [../blockchain/upgrades.md](../blockchain/upgrades.md); operational monitoring: [../operations/monitoring.md](../operations/monitoring.md).

## 3. Background & research

StarsVPN is a sovereign Avalanche L1 built on AvalancheGo + Subnet-EVM ([../../SPEC-CANON.md](../../SPEC-CANON.md) §2), and its PQ account story depends on upstream work StarsVPN does not control (libevm PR #329 → an official release). The master spec ([../SPEC.md](../SPEC.md) §8, §8.1) requires an upstream compatibility and upgrade-monitoring system and a twenty-step update pipeline, with no unverified automatic production deployment. Sovereignty here means choosing **when** to adopt upstream — never silently diverging from it.

## 4. Design

### 4.1 What is monitored

| Source | Watch for |
|---|---|
| **AvalancheGo** (https://github.com/ava-labs/avalanchego) | Releases, consensus changes, security advisories |
| **Subnet-EVM** (https://github.com/ava-labs/subnet-evm) | Release lines, precompile additions and changes, upgrade schedules |
| **libevm** — the ML-DSA precompile line (PR #329 and successors) | Merge status, parameter sets, precompile address, gas, input formats |
| **Quill** announcements and PoC material | Verifier semantics, wallet guidance, ecosystem timelines |
| **ACPs** (https://github.com/avalanche-foundation/ACPs) | Proposals affecting accounts, signing, or upgrades (e.g., the ACP-99 validator-set pattern) |
| **Security advisories** for ava-labs repositories | Anything touching signing, keys, or consensus |
| **NIST PQC** (FIPS 203/204/205) | Parameter or guidance changes affecting ML-DSA |

Additional watch items per [../SPEC.md](../SPEC.md) §8: SLH-DSA support, P-Chain and X-Chain transaction signing, validator authentication, ML-DSA TLS certificates, hybrid signatures, Warp messaging, ICM, and future EVM transaction formats.

### 4.2 Release pipeline (SPEC §8.1, condensed)

```mermaid
flowchart TB
    D["Detect upstream update"] --> V["Verify release provenance - official sources, signatures, hashes"]
    V --> I["Inspect code, dependencies, advisories, consensus and cryptographic changes"]
    I --> B["Build reproducible artifacts"]
    B --> T["Test matrix - automated, local devnet, Fuji where applicable, staging, performance comparison"]
    T --> M["Migration and rollback plans"]
    M --> N["Notify validators, obtain required approval"]
    N --> U["Coordinated network upgrade"]
    U --> W["Verify - all validators upgraded, consensus, wallets, contracts, RPC, settlement"]
```

Each step produces an artifact (report, test run, plan, approval record). An upgrade that cannot show every artifact does not proceed ([../SPEC.md](../SPEC.md) §8.1: twenty explicit steps; the diagram condenses them without dropping any requirement).

### 4.3 The activation rule

**No automatic consensus-changing activation.** An upstream precompile arrival is an input to the pipeline, not an event that flips StarsVPN's status labels. Activation happens only after the pipeline completes, the [mldsa-precompile.md](mldsa-precompile.md) §4.1 checklist passes against the pinned release, the test matrix ([testing.md](testing.md)) passes on isolated networks, and governance approves a coordinated upgrade. Until then, every surface keeps stating that ML-DSA verification is not active.

## 5. Dependencies

Upstream repositories and their release processes; CI with reproducible builds and the Quill test matrix; the governance approval process; a validator notification channel.

## 6. Security assumptions

Release-provenance verification (official sources, signatures, hashes) is effective; the test matrix catches incompatibilities before staging; monitoring redundancy (repository watches plus release-note review) keeps advisory misses unlikely, though diff review — not release notes alone — is the defense against silent behavior changes.

## 7. Limitations

Monitoring cannot create upstream certainty: no release date for the ML-DSA precompile exists, and tracking cannot schedule what upstream has not scheduled. StarsVPN states activation timing as unknown rather than estimating it.

## 8. Test requirements

Compatibility suite on every pinned release ([testing.md](testing.md) QT-13); upgrade rehearsal on an isolated devnet; rollback drill; the post-upgrade verification checklist of pipeline step 9 ([../SPEC.md](../SPEC.md) §8.1).

## 9. Implementation status

**UPSTREAM DEPENDENCY** — monitoring is a defined process, not yet running tooling (**PROPOSED**); no upstream release carrying the ML-DSA precompile exists to integrate; StarsVPN runs no production network, so the upgrade pipeline has never executed.

## 10. Related documents

- [overview.md](overview.md) · [mldsa-precompile.md](mldsa-precompile.md) · [testing.md](testing.md) · [security-review.md](security-review.md)
- [../blockchain/upgrades.md](../blockchain/upgrades.md) · [../blockchain/subnet-evm.md](../blockchain/subnet-evm.md) · [../operations/monitoring.md](../operations/monitoring.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0002-subnet-evm-selection.md](../adr/0002-subnet-evm-selection.md)

## 11. References

- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- Quill — https://www.avalanche.com/quill
- ACPs repository — https://github.com/avalanche-foundation/ACPs
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
