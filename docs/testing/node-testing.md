# Node Testing — Rust Workspace Test Strategy

**Status:** test suites IMPLEMENTED (unaudited); fuzz targets, benchmarks, and multi-process
integration tests PROPOSED · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §0, §5 ·
**Spec:** [../SPEC.md](../SPEC.md) §47 · **Contribution rules:** [../CONTRIBUTING.md](../CONTRIBUTING.md)

## 1. Purpose

Describe how the Rust workspace under `node/` is tested: where tests live, what the current suites
contain, the commands that run them, what they prove and cannot prove, the determinism policy every
test must follow, the coverage gaps, and the checklist for adding a test.

## 2. Scope

The four workspace crates `stars-crypto`, `stars-wire`, `stars-proto`, and `stars-node`. Contract
tests are [blockchain-testing.md](blockchain-testing.md) and [contract-testing.md](contract-testing.md);
the per-component unit strategy is [unit-testing.md](unit-testing.md); the fuzzing strategy is
[fuzzing.md](fuzzing.md).

## 3. Background and research

CI ([ci-node.yml](../../.github/workflows/ci-node.yml)) runs format, lint, build, and test gates on
every change to `node/`. The numbers below were verified on 2026-12-20 by running
`cargo test --workspace` from `node/`: 265 tests passed, 0 failed.
Nothing in the workspace is audited, and no benchmark has been run.

## 4. Design

### 4.1 Test layout

- **In-crate unit tests.** Every `src/*.rs` module carries tests of its private internals:
  known-answer vectors, error paths, state machines, configuration validation.
- **Integration tests.** Each protocol crate exposes a `tests/` directory whose files use only the
  crate's public API: `stars-crypto/tests/hybrid_negative.rs` and
  `stars-crypto/tests/registry_conformance.rs`, `stars-proto/tests/proto_roundtrip.rs`, and
  `stars-wire/tests/wire_props.rs`.
- **Doc tests.** `stars-crypto` has 4 doc tests; the other library crates have none.
- **Binary crate.** `stars-node` has no library target, so all 83 of its tests live in-crate in the
  binary and cannot be reused from a `tests/` directory (`cargo test -p stars-node --doc` reports
  "no library targets found").

### 4.2 Current suite inventory

| Crate | Unit tests in `src/` | Integration tests in `tests/` | Doc tests |
|---|---|---|---|
| `stars-crypto` | 61 | `hybrid_negative` 27, `registry_conformance` 20 | 4 |
| `stars-proto` | 19 | `proto_roundtrip` 21 | 0 |
| `stars-wire` | 13 | `wire_props` 17 | 0 |
| `stars-node` (binary) | 83: `config` 31, `circuit` 26, `main` 16, `identity` 5, `role` 5 | none | none |
| **Total** | **176** | **85** | **4** (265 overall) |

What the suites cover:

- `stars-crypto`: ML-KEM-768, X25519, ChaCha20-Poly1305 (RFC 8439 §2.8.2 vector), AES-256-GCM
  (GCM specification sample vector), HKDF-SHA-256, ML-DSA-65 (crate-regression golden vectors, not
  ACVP vectors), replay windows, onion sealing and peeling, the suite registry, and the hybrid
  handshake. `hybrid_negative` asserts that tampered, reflected, replayed, downgraded, or truncated
  handshake inputs fail closed without panicking. `registry_conformance` pins the registry table
  and the error codes to [../cryptography/cryptographic-agility.md](../cryptography/cryptographic-agility.md)
  and [../api/errors.md](../api/errors.md) by reading both documents at compile time.
- `stars-wire`: byte-exact header and onion-framing roundtrips, fail-closed version and payload
  ceilings, canonical encoding.
- `stars-proto`: envelope, `HopSetup`/`HopSetupAck`, and `REKEY_SYNC` codec roundtrips and
  fail-closed decoding.
- `stars-node`: TOML configuration validation, role model, identity key handling, circuit key
  lifecycle, and a three-hop circuit test that runs in a single process.

### 4.3 Commands

Run from `node/`:

```sh
cargo test --workspace                             # all unit, integration, and doc tests
cargo clippy --workspace --all-targets -- -D warnings
cargo fmt --all --check
```

CI runs the equivalent gates `cargo fmt --all --check`, `cargo clippy --all-targets -- -D warnings`,
`cargo build --workspace --locked`, and `cargo test --workspace --locked`; in this virtual workspace `--all` and `--workspace` select
the same members.

Narrower runs:

```sh
cargo test -p stars-wire                            # one crate
cargo test -p stars-wire --test wire_props          # one integration test binary
cargo test -p stars-node circuit                    # tests whose names contain "circuit"
```

### 4.4 What the tests prove and cannot prove

- **Prove:** codecs roundtrip and reject malformed input; the handshake fails closed on adversarial
  input; registry and error identifiers match their documents; configuration fails closed; the
  in-process circuit key lifecycle behaves as specified.
- **Cannot prove:** cryptographic correctness of the composition (unaudited; known-answer vectors
  cover single primitives, not the hybrid combiner); side-channel resistance; any network behavior
  (no listener exists); interoperability with another implementation; performance.

### 4.5 Determinism policy

- Tests never draw from the operating system randomness source. `stars-crypto` unit tests inject
  `TestRng`, a counter-mode SHA-256 stream; `hybrid_negative` mirrors that generator; `wire_props`
  uses a fixed-seed linear congruential generator (`0x5eed_1234_abcd_0001`); ML-KEM keys derive
  from fixed seeds. Production code uses `getrandom::SysRng` behind the `rand_core` traits, which
  is what makes this injection possible.
- Tests never read the clock: a search of `node/crates` finds `std::time::Duration` values but no
  `SystemTime` or `Instant::now` call. Time-dependent behavior must be driven by an injected value.
- A failing test reproduces from its seed alone; a test that passes only sometimes is a defect.

### 4.6 Coverage gaps

- **No fuzz targets.** No `fuzz/` directory or `cargo-fuzz` target exists. Future work (PROPOSED):
  `cargo-fuzz` targets for the `stars-wire` and `stars-proto` decoders and the onion peeling path,
  the parsers that handle attacker-controlled bytes.
- **No benchmark suite.** The release profile settings in `node/Cargo.toml` are unmeasured defaults
  ([../ROADMAP.md](../ROADMAP.md) M3).
- **No multi-process integration test.** No test starts two node processes or opens a socket.
- **No coverage measurement.** No coverage tool is configured in CI; the inventory above counts
  tests, not covered lines.
- **No continuous fuzzing or cross-implementation interoperability run.**

### 4.7 Adding a test — checklist

Follows the pull-request checklist and Rust standards of
[../CONTRIBUTING.md](../CONTRIBUTING.md):

1. Open an issue first; branch as `test/<short-kebab-slug>`.
2. Put the test in the module's `#[cfg(test)]` block when it needs private internals, or in
   `crates/<crate>/tests/` when it exercises the public API or a protocol path.
3. Inject a seeded RNG; never call the OS randomness source or read the clock in a test.
4. Assert expected errors as returned values; never `unwrap` an expected failure, and avoid
   `#[should_panic]`.
5. Run `cargo test -p <crate>` first, then the three workspace gates of §4.3.
6. Label the behavior IMPLEMENTED (unaudited) only once the test runs, record it in
   [../CHANGELOG.md](../CHANGELOG.md), and list the testing performed in the pull request.
7. Cryptographic or protocol-format changes require an ADR and two approving reviews (candidate
   while the reviewer pool is small).

## 5. Dependencies and security assumptions

Stable Rust with `rustfmt` and `clippy`; no test-only external crates (the suites use `std`, the
workspace crates, and the already-reviewed cryptography crates). Test keys are fixed public seeds;
tests that touch the filesystem write only under `std::env::temp_dir()`; no secret enters the
repository.

## 6. Limitations

The inventory is a snapshot; `cargo test --workspace` prints the live counts. A passing suite is
evidence about the tested code paths on the tested inputs, nothing more. Nothing in the workspace
is audited, deployed, or benchmarked.

## 7. Test requirements

Every module carries unit tests; every protocol path carries an integration test; the three
workspace gates stay green on every pull request.

## 8. Implementation status

- Unit and integration suites: IMPLEMENTED (unaudited) — 265 tests, verified 2026-12-20.
- `cargo-fuzz` targets, benchmarks, two-process integration tests, coverage tooling: PROPOSED.

## 9. Related documents

- [unit-testing.md](unit-testing.md) · [fuzzing.md](fuzzing.md) · [blockchain-testing.md](blockchain-testing.md)
- [../CONTRIBUTING.md](../CONTRIBUTING.md) · [../CHANGELOG.md](../CHANGELOG.md) · [../ROADMAP.md](../ROADMAP.md)
- [../cryptography/overview.md](../cryptography/overview.md) ·
  [../cryptography/cryptographic-agility.md](../cryptography/cryptographic-agility.md) ·
  [../api/errors.md](../api/errors.md) · [../nodes/overview.md](../nodes/overview.md)
- [../../node/README.md](../../node/README.md)

## 10. References

- cargo-fuzz — https://github.com/rust-fuzz/cargo-fuzz
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
