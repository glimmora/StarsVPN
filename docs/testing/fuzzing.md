# Fuzzing — Randomized Testing Targets, Corpora, and CI Policy

**Status:** PARTIALLY IMPLEMENTED (14 Foundry property tests green in `contracts/test/FuzzTests.t.sol`; Rust `cargo-fuzz` targets not started; unaudited) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §10 · **Spec:** [../SPEC.md](../SPEC.md) §47 (Fuzzing, Invariant tests workflows)

## 1. Purpose

Define the fuzzing program: the target properties each fuzz harness must attack, the Rust-side
targets for node software, corpus management, and the CI policy that separates fast deterministic
PR gates from deep scheduled runs. Fuzzing is layer 2 of the contract testing strategy
([../contracts/security.md](../contracts/security.md) §4.3) and the discovery feed for the
regression corpus.

## 2. Scope

Foundry fuzz/invariant campaigns for `contracts/` and Rust fuzzing for `node/`. Stateful
system-level invariants are cataloged in [invariant-testing.md](invariant-testing.md); this file
owns the campaign mechanics (seeds, runs, depth, corpora, CI policy).

## 3. Background & research

Foundry supports property tests (`forge test` with bound parameters) and stateful invariant suites
(`forge test` invariant targets with configurable runs/depth); Rust exposes comparable harnesses
via `cargo-fuzz`/libFuzzer (candidate selection to be pinned when `node/` gains its first target).
The master spec lists fuzzing and invariant testing as mandatory CI workflows (§47). The Foundry
side now exists ([FuzzTests.t.sol](../../contracts/test/FuzzTests.t.sol), 14 properties) with its
campaign values ratified in [foundry.toml](../../contracts/foundry.toml); the Rust side does not.

## 4. Design

### 4.1 Foundry fuzz/invariant targets

| Target | Property | Owner document |
|---|---|---|
| Voucher nonce monotonicity | any action sequence cannot make a lower-nonce voucher beat a higher-nonce claim; `Vouchers__StaleNonce` always fires | [../contracts/micropayments.md](../contracts/micropayments.md) §4.4 |
| Escrow conservation | Σ payouts + Σ refunds ≤ Σ escrowed, per session and globally, for every reachable state | [../contracts/escrow.md](../contracts/escrow.md), [../contracts/settlement.md](../contracts/settlement.md) §4.9 |
| Settlement idempotency | no sequence re-executes a `batchId` or settles a (session, provider) pair twice | [../contracts/settlement.md](../contracts/settlement.md) §4.3 |
| Registry state machine | providers traverse only legal states (eligibility ↔ role ↔ stake tier consistent) | [../contracts/provider-registry.md](../contracts/provider-registry.md) |
| Split arithmetic | Σ shares = batch total for all uint256 inputs, including extreme values and rounding residue | [../tokenomics/fee-distribution.md](../tokenomics/fee-distribution.md) |

### 4.2 Rust fuzz targets

| Target | Attack surface |
|---|---|
| Packet parser | arbitrary byte strings: no panic, no unbounded allocation, strict rejection of malformed/truncated/oversized/wrong-version frames ([../routing/packet-format.md](../routing/packet-format.md)) |
| Replay window | arbitrary (counter, window) sequences: no accepted counter ever re-accepts; window advance matches [../cryptography/encryption.md](../cryptography/encryption.md) |
| Handshake messages (later) | version/suite fields: downgrade attempts fail closed ([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)) |

### 4.3 Corpus guidance and configuration candidates

- **Seed corpora:** committed fixtures built from unit-test vectors, published KAT/ACVP vectors
  where available ([pqc-interoperability.md](pqc-interoperability.md)), and every past failure —
  each bug fix lands with the crashing input in the corpus (regression discipline).
- **Foundry configuration (ratified in [foundry.toml](../../contracts/foundry.toml)):** PR gate —
  default profile, 5,000 runs per property and 200 runs / depth 50 for invariants,
  `fail_on_revert = false`; scheduled nightly — `nightly` profile, unseeded, 50,000 runs per
  property and 50,000 runs / depth 500 for invariants. The seed is deliberately not pinned in
  `foundry.toml`: a fixed `--fuzz-seed` is a PR-gate command-line option, and the nightly run
  passes none. The PR gate in [ci-contracts.yml](../../.github/workflows/ci-contracts.yml) pins
  the fixed seed `0x0000000000000000000000000000000000000000000000000000000000000001`, so a PR
  failure reproduces deterministically on any machine; local runs may pass any `--fuzz-seed`,
  while the nightly profile remains unseeded (`foundry.toml` keeps no seed). Values are
  re-baselined per release.
- **Rust fuzzing (candidates):** corpus directories committed, minimized regularly; a crash is
  triaged the same day on scheduled runs; coverage-guided iteration on the pinned toolchain.

### 4.4 CI integration policy

1. **PR gate:** deterministic bounded fuzz (fixed seed, fixed runs) — a failure blocks merge.
2. **Scheduled deep runs:** nightly on `main` without fixed seeds; results recorded as issues with
   attached inputs; repeated crash types become new invariant rows
   ([invariant-testing.md](invariant-testing.md)).
3. **Honest reporting:** fuzz campaign statistics (runs, coverage, time) are recorded per run —
   never summarized as "fuzzing passed" without the artifact link (spec §51 anti-fabrication rule).
4. **Promotion:** any stateful invariant promoted from fuzz to the standing suite is added to the
   [invariant-testing.md](invariant-testing.md) catalog with a row.

## 5. Dependencies

Foundry and Rust toolchains pinned in CI; the property tests in
[FuzzTests.t.sol](../../contracts/test/FuzzTests.t.sol) (Rust targets: none yet); the invariant
handler pair ([StarsFixture.sol](../../contracts/test/StarsFixture.sol),
[StarsSystemHandler.sol](../../contracts/test/StarsSystemHandler.sol)) of
[invariant-testing.md](invariant-testing.md) §4.

## 6. Security assumptions

Fuzz fixtures contain no secrets; committed corpora are reviewed like code (they are inputs, not
junk); fuzzing complements but never replaces audit ([../contracts/security.md](../contracts/security.md) §4.3).

## 7. Limitations

Fuzzing proves the absence of counterexamples within the explored space only; it cannot establish
absence of bugs. The Foundry campaign has run green at the default depth only (nightly deep runs
have no recorded results yet); the Rust configuration numbers remain candidates. Upstream-gated
rows (ML-DSA verification) cannot fuzz against real semantics until the official precompile ships
([../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)) — mocked precompile results never
count as fuzz coverage of the real primitive.

## 8. Test requirements

Self-referential: §4.1–§4.2 define the mandatory targets; CI wiring per §4.4.

## 9. Implementation status

**PARTIALLY IMPLEMENTED** — fourteen stateless property tests are implemented in
[FuzzTests.t.sol](../../contracts/test/FuzzTests.t.sol) and green at 5,000 runs each. Every §4.1
row has at least one property: split arithmetic (85/7/3/3/2 with 20/25/55 role sub-split), voucher
chain rules (nonce monotonicity, expiry), escrow cap atomicity and conservation, registry role
floors / identity uniqueness / bounded reads, settlement idempotency (content-addressed `batchId`),
plus staking tier constants, price publication bounds, and emergency pause scope.

Campaign values are ratified in [foundry.toml](../../contracts/foundry.toml) (§4.3); the nightly
unseeded deep campaign runs via [ci-fuzz-nightly.yml](../../.github/workflows/ci-fuzz-nightly.yml).
The PR gate in [ci-contracts.yml](../../.github/workflows/ci-contracts.yml) runs `forge test` with
the §4.3 fixed seed, so contract-test failures there reproduce deterministically; the nightly
workflow remains unseeded by design.
Not implemented: Rust `cargo-fuzz` targets and committed seed corpora (the Foundry properties bound
their inputs through the fixture's `boundAmount` helper instead). Nothing here is audited.

## 10. Related documents

- [contract-testing.md](contract-testing.md) · [invariant-testing.md](invariant-testing.md) · [unit-testing.md](unit-testing.md) · [payment-testing.md](payment-testing.md) · [pqc-interoperability.md](pqc-interoperability.md)
- [../contracts/security.md](../contracts/security.md) · [../security/smart-contract-security.md](../security/smart-contract-security.md) · [../security/pqc-security.md](../security/pqc-security.md)
- [../README.md](../README.md) §testing

## 11. References

- Foundry book — https://getfoundry.sh/
- cargo-fuzz — https://github.com/rust-fuzz/cargo-fuzz
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
