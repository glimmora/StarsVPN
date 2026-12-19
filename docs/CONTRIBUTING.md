# Contributing Guide

## Purpose

This document is the canonical guide for contributing to StarsVPN: prerequisites, workflow,
per-language standards, review policy, and the honesty rules that apply to every change.

## Scope

All contributions to `github.com/glimmora/StarsVPN`: Solidity contracts (`contracts/`), Rust node
software (`node/`), platform clients (`clients/`, once started), documentation (`docs/`), ADRs,
CI configuration (`.github/`), and repository meta files. The shorter root
[CONTRIBUTING.md](../CONTRIBUTING.md) points here; this file is authoritative.

## Background

StarsVPN is pre-alpha (v0.1.0): the design corpus (master spec, canonical parameters, the
19-directory documentation tree, twenty ADRs) exists; skeleton code compiles under CI; nothing is
deployed, audited, or benchmarked. [SPEC-CANON.md](../SPEC-CANON.md) is the single coordination
artifact — if any file conflicts with it, SPEC-CANON wins until superseded by an accepted ADR.
Every feature must carry exactly one of the eight status labels of SPEC-CANON §0.

## Prerequisites

- Git and a UTF-8/LF editor that honors [`.editorconfig`](../.editorconfig).
- Solidity work: Foundry (`forge`).
- Rust work: the stable Rust toolchain (`cargo`, `rustfmt`, `clippy`).
- Docs work: any Markdown editor; Mermaid diagrams in simple, valid syntax only.
- All research sources are listed in SPEC-CANON §14 — cite those, and never invent sources.

## Workflow

1. **Issue first.** Open an issue describing the problem or change; complex changes are discussed
   there before code is written.
2. **Branch.** Branch from `main` as `<type>/<short-kebab-slug>` with types `feat`, `fix`,
   `docs`, `adr`, `test`, `chore`, `sec` — for example `adr/0021-pqc-library-selection`.
3. **Commits.** Conventional Commits style: `type(scope): imperative summary` (72 characters or
   fewer), one logical change per commit — for example `feat(contracts): add escrow draw-down
   path` or `docs(quill): clarify precompile status`.
4. **Pull request.** One concern per PR. The description states what changed, why, links the
   issue and any ADR, and lists the testing performed. CI must be green before review.
5. **ADR when architectural.** Any change to interfaces, cryptographic selections, economic
   parameters, chain configuration, or protocol formats requires an ADR following the template in
   [adr/0000-adr-template.md](adr/0000-adr-template.md); the PR references it.

## Pull-request checklist

- [ ] Documentation changes follow the documentation standard (SPEC-CANON §12): purpose, scope,
      background, design, dependencies, security assumptions, limitations, test requirements,
      implementation status, related documents, references — short documents may merge related
      sections.
- [ ] Architectural changes reference an ADR; the ADR follows the mandatory structure of
      master-spec Part XVIII.
- [ ] Tests: `forge test` (contracts) and `cargo test` (node) pass, and new behavior is covered.
- [ ] No secrets, tokens, private keys, or credential-like strings anywhere; gitleaks runs in CI.
- [ ] Honest status labels from SPEC-CANON §0; candidate parameters labeled "candidate"; no claim
      that anything is deployed, audited, or production-ready.
- [ ] English, UTF-8, `.editorconfig`-conformant; relative Markdown links valid.

## Per-language standards

### Solidity (`contracts/`)

- NatSpec (`///`) comments on every contract, external/public function, event, and error.
- Custom errors instead of revert strings.
- Immutable-first: minimal mutable state; no proxy/upgradeability without an accepted ADR.
- No new external dependencies without maintainer approval; document the audit surface.
- Explicit authorization on every administrative function; events for all state transitions.
- Security-relevant invariants (for example the 21,000,000 STV maximum supply) get Foundry
  invariant tests.

### Rust (`node/`)

- `cargo fmt --all -- --check` clean; `cargo clippy --all-targets -- -D warnings` clean.
- Unit tests for every module; integration tests for protocol paths.
- No `unsafe` without an inline justification comment and explicit reviewer sign-off.
- Cryptography only from maintained, reviewed crates — never hand-rolled, per SPEC-CANON §5.

### Markdown (`docs/`)

- SPEC-CANON §12 structure and honesty rules; ~400–800 words for standard documents (indexes
  and glossaries differ).
- Relative links only; every document lists related documents and real references with URLs from
  SPEC-CANON §14.
- Simple, valid Mermaid where a diagram adds value; no marketing language; no unverifiable
  claims. Any anonymity-related statement must repeat the SPEC-CANON §6 honesty clause:
  multi-hop VPN does not guarantee anonymity against a global passive adversary.

## Review policy

- At least one approving review is required; security-sensitive paths (contracts, cryptography,
  CI, chain configuration) require two — candidate while the reviewer pool is small.
- Reviews check correctness, test coverage, honesty of status labels, security assumptions, and
  documentation-standard compliance; style is enforced by editors and CI, not reviewers.
- Design disagreements are settled by evidence and, where needed, an ADR decision — not by
  seniority or volume.

## Pre-alpha caveats

- Nothing is deployed, audited, or benchmarked; skeletons are not products. Do not describe any
  component as ready, secure, or anonymous.
- All economic and cryptographic numbers not fixed by the master spec are candidate parameters
  and must be labeled as such everywhere they appear.
- The ML-DSA precompile for Quill is an upstream dependency (ava-labs/libevm PR #329): never
  claim it is active, and never deploy an unaudited experimental fork — see
  [quill/upstream-compatibility.md](quill/upstream-compatibility.md).

## Conduct

Professional conduct is expected in all issues, reviews, and discussions: precise, technical,
respectful. Harassment and personal attacks are unacceptable. Keep disputes on-topic and
evidence-based, and take design disputes to ADRs.

## Implementation status

PROPOSED — this process is in force from v0.1.0; CI enforcement exists for contracts, node,
documentation checks, and secret scanning; the two-review rule for security-sensitive paths is
candidate until the reviewer pool grows.

## Related documents

- [SPEC-CANON.md](../SPEC-CANON.md) — canonical parameters, §12 documentation standard, §13 rules
- [SPEC.md](SPEC.md) — verbatim master engineering specification
- [adr/README.md](adr/README.md) — ADR index and process
- [../CONTRIBUTING.md](../CONTRIBUTING.md) — root pointer to this guide
- [../SECURITY.md](../SECURITY.md) — security reporting (never via public issues)
- [CHANGELOG.md](CHANGELOG.md) · [ROADMAP.md](ROADMAP.md) · [README.md](README.md)

## References

- Avalanche L1 documentation: https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM: https://github.com/ava-labs/subnet-evm
- FIPS 203 (ML-KEM): https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA): https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA): https://csrc.nist.gov/pubs/fips/205/final
