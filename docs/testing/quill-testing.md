# Quill Testing — The §49 Matrix Inside the StarsVPN Test Program

**Status:** PROPOSED · **Upstream gate:** ML-DSA precompile ([../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)) · **Spec:** [../SPEC.md](../SPEC.md) §49

## 1. Purpose

Carry the master-spec §49 Quill test matrix (key generation, verifier deployment, address-key
binding, valid/invalid ML-DSA signatures, wrong key, ERC-1271 flows, Safe owner integration,
unauthorized key replacement, account recovery, replay protection, gas costs, Subnet-EVM
compatibility) inside this directory so sibling test documents link here uniformly — while the
detailed matrix, execution rules, and environment definitions remain owned by
[../quill/testing.md](../quill/testing.md) (rows QT-1…QT-17). Every row is **PROPOSED**; rows that
exercise ML-DSA verification are additionally **UPSTREAM DEPENDENCY** — all gated on the official
precompile release, never an experimental fork.

## 2. Scope

The account-stack seam tests: Quill Verifier contracts, the ERC-1271 adapter in `contracts/`, and
wallet-tier behavior. Adapter negative cases shared with [contract-testing.md](contract-testing.md)
§4.2; gas-recording methodology shared with [performance.md](performance.md); migration/downgrade
rows live only in [../quill/testing.md](../quill/testing.md).

## 3. Background & research

Spec §49 fixes thirteen mandatory test areas; ADR-0007/0008/0009 extend them with conformance
gating, tier labels, and migration preservation; the resulting full matrix is
[../quill/testing.md](../quill/testing.md) §4 (QT-1…QT-17) with the execution rules in its §4.1
(official vectors where published; isolated devnets only; no fabricated gas numbers; activation
gate before any "Quill active" label). StarsVPN's canonical rule holds: never claim the ML-DSA
precompile is active until an official compatible Subnet-EVM/libevm release ships
([SPEC-CANON.md](../../SPEC-CANON.md) §3).

## 4. Design

### 4.1 Matrix — status per test (aligned with [../quill/testing.md](../quill/testing.md))

| §49 area | Covered by | Environment | Status |
|---|---|---|---|
| Quill key generation | QT-1 | Unit + client | PROPOSED |
| Verifier deployment | QT-2 | Unit + Devnet | PROPOSED |
| Address-to-key binding | QT-3 | Unit + Devnet | PROPOSED |
| Valid ML-DSA signature | QT-4 | Devnet | PROPOSED + UPSTREAM DEPENDENCY |
| Invalid signature | QT-5 | Devnet | PROPOSED + UPSTREAM DEPENDENCY |
| Wrong key | QT-6 | Devnet | PROPOSED + UPSTREAM DEPENDENCY |
| ERC-1271 flows | QT-7 | Unit + Devnet | PROPOSED |
| Safe owner integration | QT-8 | Devnet | PROPOSED + UPSTREAM DEPENDENCY |
| Unauthorized key replacement | QT-9 | Unit + Devnet | PROPOSED |
| Account recovery | QT-10 | Devnet | PROPOSED |
| Replay protection | QT-11 | Unit + Devnet | PROPOSED |
| Gas costs (recording, never asserting in advance) | QT-12 | Devnet | PROPOSED + UPSTREAM DEPENDENCY |
| Subnet-EVM compatibility | QT-13 | Devnet + Fuji | PROPOSED + UPSTREAM DEPENDENCY |

Extended rows beyond §49 — tier labeling (QT-14), migration preservation (QT-15), migration replay
(QT-16), downgrade resistance (QT-17) — are owned by [../quill/testing.md](../quill/testing.md) and
cited here by identifier only, to keep one authoritative matrix.

### 4.2 Program integration rules

1. **Single source of truth:** any test case added, renamed, or re-statused is edited in
   [../quill/testing.md](../quill/testing.md); this file updates identifiers only.
2. **CI wiring:** QT-1/QT-3/QT-7/QT-9/QT-11/QT-14/QT-16/QT-17 run as Foundry/client unit suites
   in the contracts and client workflows; QT-2…QT-13 run only on isolated devnets built from
   pinned upstream code (never public infrastructure, [../quill/testing.md](../quill/testing.md) §4.1).
3. **Gas recording:** measured verification gas is recorded per parameter set on the pinned
   official release and filed under [performance.md](performance.md) reporting standards —
   recorded as estimates until then.
4. **Adapter seam:** the ERC-1271 adapter rows double as the seam tests of
   [../contracts/quill-integration.md](../contracts/quill-integration.md); a failing PQ-required
   refusal (QT-17) also blocks settlement voucher verification rows in
   [payment-testing.md](payment-testing.md).
5. **Activation gate:** QT-13 + external audit + governance approval precede any "Quill active"
   label ([../quill/security-review.md](../quill/security-review.md) §4.4); passing on an isolated
   devnet never justifies public deployment.

## 5. Dependencies

Official upstream releases (Subnet-EVM/libevm) for all ML-DSA rows; official test vectors where
published; Safe contracts; the Foundry toolchain; client test harnesses for QT-1/QT-14.

## 6. Security assumptions

Devnets are isolated and disposable; test keys are generated per run and never committed
([SPEC-CANON.md](../../SPEC-CANON.md) §13 rule 3); mocked precompile results never substitute for
official-release runs.

## 7. Limitations

The UPSTREAM DEPENDENCY rows cannot pass anywhere until an official release exists to pin; Fuji
applicability depends on whether the release reaches public testnets; exact gas costs are
deliberately unestimated ([../quill/testing.md](../quill/testing.md) §7).

## 8. Test requirements

Self-referential via [../quill/testing.md](../quill/testing.md) §8: CI must fail if any row is
marked passed without a linked test-run artifact; audit findings close with regression rows there.

## 9. Implementation status

**PROPOSED** — all rows; the ML-DSA verification rows are additionally **UPSTREAM DEPENDENCY**
until the official precompile ships (vocabulary per [SPEC-CANON.md](../../SPEC-CANON.md) §0).

## 10. Related documents

- [../quill/testing.md](../quill/testing.md) (authoritative matrix) · [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md) · [../quill/erc1271.md](../quill/erc1271.md) · [../quill/safe-integration.md](../quill/safe-integration.md) · [../quill/recovery.md](../quill/recovery.md) · [../quill/wallet-migration.md](../quill/wallet-migration.md)
- [contract-testing.md](contract-testing.md) · [payment-testing.md](payment-testing.md) · [pqc-interoperability.md](pqc-interoperability.md) · [performance.md](performance.md)
- [../contracts/quill-integration.md](../contracts/quill-integration.md) · [../security/quill-security.md](../security/quill-security.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) · [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)

## 11. References

- Quill — https://www.avalanche.com/quill
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
