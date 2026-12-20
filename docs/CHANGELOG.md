# Changelog

All notable changes to StarsVPN are documented in this file. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). Pre-1.0 versions (0.y.z) are
pre-alpha: interfaces, candidate parameters, and file layouts may change without notice, and no
0.y.z state should be read as production-ready. Feature status uses the vocabulary of
[SPEC-CANON.md §0](../SPEC-CANON.md); this changelog never marks a feature `IMPLEMENTED` on the
basis of skeletons or documents alone. Per-release `Added` / `Changed` / `Fixed` headings repeat by
Keep a Changelog design, so the duplicate-heading rule is relaxed for this file only.

<!-- markdownlint-disable MD024 -->

## [Unreleased]

Preparation for milestone **M1 — Chain & STV** (master-spec Phases 4–5: sovereign L1 deployment,
genesis, validator management, native-STV staking, tokenomics finalization; see
[ROADMAP.md](ROADMAP.md)). Actual entries are recorded under this heading only when work merges;
planned work items are not recorded as changes in advance. All code listed below is **IMPLEMENTED
but unaudited**: no audit, deployment, or benchmark has occurred.

### Added

- ML-KEM-768, ChaCha20-Poly1305, HKDF-SHA-256, suite registry, hybrid handshake, and onion
  sealing at [stars-crypto](../node/crates/stars-crypto/src/lib.rs) — IMPLEMENTED (unaudited).
- ML-DSA-65 node-identity signatures (FIPS 204, hedged) at [mldsa.rs](../node/crates/stars-crypto/src/mldsa.rs);
  real signatures in the handshake; node identity carries both keys with separate 0o600 seed files — IMPLEMENTED (unaudited).
- AES-256-GCM AEAD (NIST TC13/TC14 vectors) at [aead_aesgcm.rs](../node/crates/stars-crypto/src/aead_aesgcm.rs);
  registry AEAD rows now selectable — IMPLEMENTED (unaudited).
- 16-byte packet header with `suite_id` plus onion `HopHint` and layer-body framing at
  [stars-wire](../node/crates/stars-wire/src/lib.rs) — IMPLEMENTED (unaudited).
- Canonical envelope, HopSetup (1325 B) / HopSetupAck codecs, and the 31-code error enum at
  [stars-proto](../node/crates/stars-proto/src/envelope.rs) — IMPLEMENTED (unaudited).
- Rekey epoch confirmation: `rekey_confirmation_tag`/`rekey_confirm` + the REKEY_SYNC codec
  (envelope type 5) at [rekey.rs](../node/crates/stars-proto/src/rekey.rs) — IMPLEMENTED (unaudited).
- ML-KEM-768 node identity (seed file mode 0o600) and a three-hop circuit integration test
  at [stars-node](../node/crates/stars-node/src/identity.rs) — IMPLEMENTED (unaudited).
- Invariant (8) and fuzz (14) suites at [InvariantTests.t.sol](../contracts/test/InvariantTests.t.sol)
  and [FuzzTests.t.sol](../contracts/test/FuzzTests.t.sol) — IMPLEMENTED (unaudited).
- Contract unit suites: [Vouchers](../contracts/test/Vouchers.t.sol) (14), [RewardsDistributor](../contracts/test/RewardsDistributor.t.sol) (19),
  [Treasury](../contracts/test/Treasury.t.sol) (14), [ERC1271Adapter](../contracts/test/ERC1271Adapter.t.sol) (14) — IMPLEMENTED (unaudited).
- Shared test fixture and system handler at [StarsFixture.sol](../contracts/test/StarsFixture.sol)
  and [StarsSystemHandler.sol](../contracts/test/StarsSystemHandler.sol) — IMPLEMENTED (unaudited).
- Nightly unseeded deep fuzz/invariant campaign workflow at
  [ci-fuzz-nightly.yml](../.github/workflows/ci-fuzz-nightly.yml) — IMPLEMENTED (unaudited).

### Changed

- Error-code registry frozen: decimal-only, [errors.md](api/errors.md) §4.2 the single numeric
  source, hex `0x0NNN` retired (suite-id collision), `3004` RESERVED — IMPLEMENTED (unaudited).
- `EscrowRefunded` aligned across [events.md](api/events.md) and code: single emitter
  `EscrowVault.refund()`, signature `(escrowId, client, amountWei)` — IMPLEMENTED (unaudited).
- Wire packet header 14 → 16 bytes (added `suite_id`) at
  [stars-wire](../node/crates/stars-wire/src/lib.rs) — IMPLEMENTED (unaudited).
- Contract test suite now 112 tests (90 unit + 8 invariant + 14 fuzz) — IMPLEMENTED (unaudited).
- PR fuzz gate in [ci-contracts.yml](../.github/workflows/ci-contracts.yml) pinned to a fixed
  seed (reproducible failures); the nightly campaign stays unseeded — IMPLEMENTED (unaudited).

### Fixed

- HKDF output longer than 255 × HashLen is refused with `OutputTooLong` instead of panicking
  at [kdf_hkdf.rs](../node/crates/stars-crypto/src/kdf_hkdf.rs) — IMPLEMENTED (unaudited).
- Stale implementation-status statements in the testing and contract docs corrected to the
  current suites (51 contract tests green, 113 Rust tests green) — documentation fix.

## [0.1.0] - 2026-12-19

First tagged state of the repository: the **foundation** milestone M0 — master-spec Phases 1–3
(repository audit, research, architecture) delivered as a design corpus plus skeleton code.
Nothing in this release is deployed to any network, audited, or benchmarked.

### Added

- Repository bootstrap: front-page [README](../README.md), MIT [LICENSE](../LICENSE),
  security policy ([SECURITY.md](../SECURITY.md)), contributing guide
  ([CONTRIBUTING.md](../CONTRIBUTING.md) → [CONTRIBUTING.md](CONTRIBUTING.md)),
  [`.editorconfig`](../.editorconfig), `.gitignore` with secret-exclusion patterns, and GitHub
  issue/PR templates.
- Verbatim master engineering specification at [SPEC.md](SPEC.md) — the single source of truth
  for project scope (25 parts, including the documentation tree in Part XVII and the 16 mandatory
  phases in Part XXII).
- Canonical parameters and coordination rules at [SPEC-CANON.md](../SPEC-CANON.md): identity and
  language, blockchain layer, Quill status, network planes, VPN cryptography suite v1, routing
  and privacy policy, economics, ZK policy, clients, governance controls, documentation standard
  (§12), build-agent rules (§13), and the core reference list (§14).
- Twenty architecture decision records covering the mandatory decision areas of master-spec
  Part XVIII (ADR-0001 … ADR-0020), plus the ADR template (ADR-0000) and the
  [ADR index](adr/README.md) with process and supersession rules.
- Full documentation corpus across all 19 subject directories (`research/`, `architecture/`,
  `blockchain/`, `validators/`, `quill/`, `tokenomics/`, `contracts/`, `nodes/`, `routing/`,
  `cryptography/`, `zero-knowledge/`, `payments/`, `clients/`, `security/`, `testing/`,
  `operations/`, `api/`, `diagrams/`, `adr/`), indexed in [README.md](README.md).
- Foundry contracts skeleton in `contracts/`: compilable native-STV Subnet-EVM contracts for the
  provider registry, provider staking, escrow, payment vouchers, batch settlement, rewards,
  treasury, governance, and an upgrade-ready ERC-1271 signature adapter. Status: **PROPOSED** —
  skeleton interfaces only; no protocol logic is implemented and no bytecode is deployed.
- Rust node workspace skeleton in `node/`: crates for VPN cryptography, the wire format, the
  control plane, and the node binary. Status: **PROPOSED** — scaffold only; no VPN transport
  logic is implemented.
- GitHub Actions CI: contracts workflow (forge build/test), node workflow (cargo build/test,
  fmt, clippy), documentation workflow (structure and link checks), and security workflow
  (gitleaks secret scanning).
- Security and hygiene configuration: secret scanning in CI, `.gitignore` secret patterns, and
  root `.editorconfig` (UTF-8, LF, 2-space text / 4-space Rust and Solidity).

## Related documents

- [ROADMAP.md](ROADMAP.md) — milestone plan behind the Unreleased section
- [README.md](README.md) — full documentation index
- [../SPEC-CANON.md](../SPEC-CANON.md) — status vocabulary used throughout this file

---

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) · Versioning:
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). Given the pre-alpha stage, 0.x minor
versions track the milestone roadmap in [ROADMAP.md](ROADMAP.md).

<!-- markdownlint-enable MD024 -->
