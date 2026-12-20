# Contract Testing — Foundry Suites for the StarsVPN Contract System

**Status:** PARTIALLY IMPLEMENTED (51 tests green: 29 unit + 8 invariant + 14 fuzz; forked-L1 and gas rows open; unaudited) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7, §10 · **Spec:** [../SPEC.md](../SPEC.md) Part XII §28

## 1. Purpose

Specify the Foundry contract-test program: the per-contract positive and negative case matrix for
the StarsVPN contract skeleton (registry, staking, escrow, vouchers, settlement, rewards, treasury,
governor, ERC-1271 adapter), the test environments, and the honest boundary between what today's
skeleton tests cover and what the future suite must add. The in-memory Foundry layers now run
(§9); this file defines what must pass before any deployment milestone.

## 2. Scope

The Solidity application layer in `contracts/`. System-level properties belong to
[invariant-testing.md](invariant-testing.md); randomized inputs to [fuzzing.md](fuzzing.md);
payment-flow scenarios to [payment-testing.md](payment-testing.md); Quill-specific rows to
[quill-testing.md](quill-testing.md); chain-level behavior to [blockchain-testing.md](blockchain-testing.md).

## 3. Background & research

The contract inventory is fixed by [../contracts/overview.md](../contracts/overview.md) §4.1 and the
layered strategy by [../contracts/security.md](../contracts/security.md) §4.3 (unit → fuzz →
invariant → static analysis → audit). The v0.1.0 skeleton is interface-level scaffolding
([../CHANGELOG.md](../CHANGELOG.md) 0.1.0): its CI proves compilation and, at most, that
constructors deploy on a blank EVM. **No behavioral claim can honestly be made about that release.**
This document is the specification of the real suite that Phase 7 (M2) must deliver; its
in-memory unit, fuzz, and invariant layers now exist (§9), the forked-L1 layers do not.

## 4. Design

### 4.1 Test environment

| Environment | Use | Status |
|---|---|---|
| Foundry in-memory EVM (`forge test`) | Unit and negative tests; fast CI gate on every PR | available with the toolchain |
| Forked local StarsVPN L1 (`forge test --fork-url`) | Genesis-anchored behavior, native-STV semantics, gas measurement on the pinned Subnet-EVM release | available once the local devnet of [blockchain-testing.md](blockchain-testing.md) exists |

STV is native: all value tests use `deal`-style balance manipulation on the forked L1 only; the
in-memory environment cannot observe precompile configuration (no-mint, chain ID), which is tested
at chain level.

### 4.2 Per-contract positive/negative matrix

| Contract | Positive cases | Negative cases |
|---|---|---|
| `ProviderRegistry` | register with valid stake/endpoint/geo tags; update own record; role changes fire events | unregistered caller acts; non-owner edits another provider; duplicate identity; invalid endpoint/geo fields ([../contracts/provider-registry.md](../contracts/provider-registry.md)) |
| `ProviderStaking` | stake at tier (100/500/2,500/10,000 STV candidates); unbond after window; withdraw | under-tier stake; withdraw before unbond elapses; penalty without objective evidence; reentrancy on payout ([../contracts/provider-staking.md](../contracts/provider-staking.md)) |
| `EscrowVault` | lock for a session; refund unused balance after window; exact per-session accounting | lock without value; refund above balance; double refund; refund during dispute hold ([../contracts/escrow.md](../contracts/escrow.md)) |
| `Vouchers` | valid EOA voucher (`ecrecover`) verifies; highest-nonce wins; expiry honored | stale/lower nonce; forged signature; wrong session binding; over-cap claim ([../contracts/micropayments.md](../contracts/micropayments.md)) |
| `Settlement` | batch verifies and executes once; split books 85/7/3/3/2 (candidate) with role sub-split 20/25/55; dispute window gates payout; permissionless refund after finalization | replayed `batchId`; duplicate (session, provider) claim; cap breach; malformed batch; oversized batch ([../contracts/settlement.md](../contracts/settlement.md) §4.2–§4.7) |
| `Rewards` | pull-based claim of booked balance | claim above credit; double claim; claim during pause of new flows ([../contracts/rewards.md](../contracts/rewards.md)) |
| `Treasury` | timelocked release executes after delay | early execution; non-multisig caller ([../contracts/treasury.md](../contracts/treasury.md)) |
| `StarsGovernor` | parameter change via multisig + timelock; parameter version recorded; scoped emergency pause halts only new quotes/locks/batches | unauthorized parameter change; pause that blocks permissionless refunds or moves funds (forbidden by design, [../contracts/governance.md](../contracts/governance.md) §4.5) |
| ERC-1271 adapter | valid smart-account signature accepted via `isValidSignature` | wrong signer; malformed payload; adapter accepts a classical signature where policy requires PQ ([../contracts/quill-integration.md](../contracts/quill-integration.md)) |

### 4.3 Current coverage vs future suite — the honest boundary

- **Tests today:** 51 green on the in-memory EVM (§9): behavioral unit suites for `ProviderRegistry`,
  `ProviderStaking`, and `EscrowVault` + `Settlement` (with `Vouchers` and the ERC-1271 adapter on
  the settlement path), 14 bounded property tests, and 8 stateful invariants. `Rewards`, `Treasury`,
  and `StarsGovernor` are exercised only through settlement, handler, and fuzz paths — no dedicated
  unit suite exists for them, and nothing has run on a forked L1.
- **Future suite (this matrix):** every row above, plus fuzzed arithmetic and the standing
  invariants of [invariant-testing.md](invariant-testing.md); gas for maximal batches and
  pause/unpause measured on the pinned release and recorded
  ([../contracts/security.md](../contracts/security.md) §4.6).
- **Gate:** a contract may not be labeled `PARTIALLY IMPLEMENTED` until its rows here and its
  design document's test section pass in CI (vocabulary per [SPEC-CANON.md](../../SPEC-CANON.md) §0).

## 5. Dependencies

Foundry toolchain pinned in `contracts/`; contract design documents; the local devnet fork
environment ([blockchain-testing.md](blockchain-testing.md)); Safe-compatible accounts for adapter
rows ([../quill/safe-integration.md](../quill/safe-integration.md)).

## 6. Security assumptions

Tests run against the exact contract set they certify in CI; fixtures hold no real keys; forked
tests pin the same Subnet-EVM release targeted for deployment.

## 7. Limitations

The ML-DSA rows of the adapter remain `UPSTREAM DEPENDENCY` until the official precompile ships
([../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)); gas numbers are unknown until
measured on the pinned release; economic parameters are candidates pending simulation
([../security/economic-attacks.md](../security/economic-attacks.md)).

## 8. Test requirements

Self-referential: §4.2 is the requirement matrix; the audit-readiness checklist in
[../contracts/security.md](../contracts/security.md) §4.6 consumes its results.

## 9. Implementation status

**PARTIALLY IMPLEMENTED** — 51 tests are green on the in-memory Foundry EVM (`forge test -vvv` in
[ci-contracts.yml](../../.github/workflows/ci-contracts.yml); nightly deep campaign in
[ci-fuzz-nightly.yml](../../.github/workflows/ci-fuzz-nightly.yml)):

| Layer | Tests | Files |
|---|---|---|
| Unit | 29 (EscrowSettlement 9, ProviderRegistry 12, ProviderStaking 8) | [EscrowSettlement.t.sol](../../contracts/test/EscrowSettlement.t.sol), [ProviderRegistry.t.sol](../../contracts/test/ProviderRegistry.t.sol), [ProviderStaking.t.sol](../../contracts/test/ProviderStaking.t.sol) |
| Invariant | 8 | [InvariantTests.t.sol](../../contracts/test/InvariantTests.t.sol) |
| Fuzz | 14 (5,000 runs each) | [FuzzTests.t.sol](../../contracts/test/FuzzTests.t.sol) |
| Shared helpers | — | [StarsFixture.sol](../../contracts/test/StarsFixture.sol), [StarsSystemHandler.sol](../../contracts/test/StarsSystemHandler.sol) |

Still open: dedicated unit rows for `Vouchers` (beyond the settlement path), `Rewards`, `Treasury`,
and the ERC-1271 adapter; the forked-L1 environment of §4.1; gas measurement on the pinned
release. Nothing here is audited.

## 10. Related documents

- [unit-testing.md](unit-testing.md) · [fuzzing.md](fuzzing.md) · [invariant-testing.md](invariant-testing.md) · [payment-testing.md](payment-testing.md) · [quill-testing.md](quill-testing.md) · [blockchain-testing.md](blockchain-testing.md) · [recovery.md](recovery.md)
- [../contracts/security.md](../contracts/security.md) · [../contracts/overview.md](../contracts/overview.md) · [../security/smart-contract-security.md](../security/smart-contract-security.md)
- [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Foundry book — https://getfoundry.sh/
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
