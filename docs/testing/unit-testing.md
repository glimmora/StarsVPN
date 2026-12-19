# Unit Testing — Per-Component Strategy for Node Software and Contracts

**Status:** PROPOSED (no unit suite exists beyond skeleton compilation) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §12, §13 · **Spec:** [../SPEC.md](../SPEC.md) Part XXI

## 1. Purpose

Define the unit-testing strategy for the smallest independently testable units of StarsVPN: which
components carry which unit responsibilities, which toolchain runs them, what coverage the project
demands (all thresholds are candidates), and where property-based tests replace enumerative
case lists. Unit tests are the first gate of the layered strategy in
[../contracts/security.md](../contracts/security.md) §4.3; they never substitute for
[fuzzing.md](fuzzing.md), [invariant-testing.md](invariant-testing.md), or integration suites.

## 2. Scope

Unit-level behavior of the Rust node workspace (`node/`), the Foundry contract project
(`contracts/`), and — from Phase 12 — the platform clients. Cross-contract, chain-level,
protocol-level, and end-to-end testing live in the sibling files of this directory (index:
[../README.md](../README.md) §testing).

## 3. Background & research

The master spec mandates unit tests for contracts and nodes in CI (Part XXI §47) and forbids
fabricated results (§51). The v0.1.0 repository contains interface-level skeletons only
([../CHANGELOG.md](../CHANGELOG.md) 0.1.0), so today's compile-level CI proves nothing about behavior;
this file specifies what the real suites must contain once implementation phases begin (M1+,
[../ROADMAP.md](../ROADMAP.md)).

## 4. Design

### 4.1 Scope per component

| Component | Unit-test scope | Design source |
|---|---|---|
| Crypto primitives | Library-wrapper correctness: ML-KEM-768 encapsulate/decapsulate; ML-DSA-65 sign/verify; hybrid X25519 + ML-KEM-768 transcript combination via HKDF-SHA-256; ChaCha20-Poly1305/AES-256-GCM nonce discipline; rekey derivation chains. KAT vectors where published | [../cryptography/overview.md](../cryptography/overview.md), [hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md) |
| Wire format | Packet parse/serialize round-trips; versioned suite identifiers; malformed, truncated, oversized, and wrong-version input rejection | [../routing/packet-format.md](../routing/packet-format.md) |
| Replay windows | Per-hop window accept/reject logic; in-order, delayed, reordered, replayed, and wrap-around sequences; circuit-nonce binding | [../cryptography/encryption.md](../cryptography/encryption.md) |
| Voucher math | Cumulative-amount monotonicity, nonce ordering, expiry, escrow-cap arithmetic in wei, EIP-712 digest construction | [../payments/micropayments.md](../payments/micropayments.md) §4 |
| Route selection logic | Policy filters (random/fixed/country/city/exact-IP/rotating/session-pinned/custom), eligibility gating, diversity constraints (geo/AS/ownership/capacity/reputation/latency) | [../routing/route-selection.md](../routing/route-selection.md), [exit-selection.md](../routing/exit-selection.md) |
| Contracts | Per-contract behavior: constructor wiring, access-control modifiers, state transitions, custom-error reasons, event emission | [../contracts/overview.md](../contracts/overview.md) |

### 4.2 Language tooling

- **Rust (`node/`):** `cargo test`; coverage via `cargo-llvm-cov` and lint gates via `clippy`
  (candidate selections, pinned in CI). Property-based tests via `proptest` (candidate).
- **Solidity (`contracts/`):** Foundry `forge test`; coverage via `forge coverage`; pure-function
  property checks run as bounded Foundry fuzz tests (see [fuzzing.md](fuzzing.md)).
- **Clients (later, Phase 12):** JUnit for Android (Kotlin), XCTest for iOS (Swift); Windows/Linux
  clients reuse the Rust crates and their `cargo test` suites.

### 4.3 Coverage targets (candidates — no measurements exist)

| Area | Candidate target |
|---|---|
| Crypto and wire-format crates | ≥ 95% line / branch |
| Replay-window and voucher-math modules | ≥ 95% line / branch |
| Control-plane and route-selection crates | ≥ 90% line / branch |
| Contracts — value-moving paths | ≥ 90% line / branch via `forge coverage` |

These are candidate thresholds to be ratified by governance before they gate merges; coverage is a
floor, not a goal — security-relevant branches require explicit negative tests regardless of the
percentage.

### 4.4 Property-based unit-test guidance

Prefer properties over exhaustive cases where a law holds: packet round-trip
(`parse(serialize(p)) == p`); replay-window monotonicity (no accepted counter ever repeats);
voucher digest determinism; split-arithmetic closure (Σ shares = input, [fee-distribution.md](../tokenomics/fee-distribution.md));
route-policy totality (eligible set never empty without an explicit error). Every property test
must fix its seed in CI for reproducibility and run unseeded nightly ([fuzzing.md](fuzzing.md) §4.3).

## 5. Dependencies

Implementing code (none beyond skeletons today); pinned Foundry and Rust toolchains in CI;
official test vectors where published ([pqc-interoperability.md](pqc-interoperability.md)).

## 6. Security assumptions

Unit fixtures contain no secrets and no production keys; test vectors are generated per run;
library wrappers fail closed on error rather than defaulting.

## 7. Limitations

Unit tests cannot see consensus, cross-contract composition, P-Chain/Warp behavior, real network
timing, or platform OS integration — each is covered by its sibling file. No suite exists yet; any
"coverage" number quoted today would be fabricated.

## 8. Test requirements

This file is the requirement source for unit scope; per-contract specifics live in each
[../contracts/](../contracts/overview.md) design document's test section.

## 9. Implementation status

**PROPOSED** — the strategy is specified; CI today exercises skeleton compilation only
(vocabulary per [SPEC-CANON.md](../../SPEC-CANON.md) §0).

## 10. Related documents

- [contract-testing.md](contract-testing.md) · [fuzzing.md](fuzzing.md) · [invariant-testing.md](invariant-testing.md) · [pqc-interoperability.md](pqc-interoperability.md) · [performance.md](performance.md)
- [../contracts/security.md](../contracts/security.md) · [../cryptography/overview.md](../cryptography/overview.md) · [../routing/packet-format.md](../routing/packet-format.md)
- [../README.md](../README.md) §testing · [../ROADMAP.md](../ROADMAP.md)

## 11. References

- Foundry book — https://getfoundry.sh/
- Rust / cargo — https://doc.rust-lang.org/cargo/
- proptest — https://proptest-rs.github.io/proptest/intro-props.html
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
