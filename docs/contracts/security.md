# Contract Security Program — Invariants, Access Control, Testing, Audit Readiness

**Status:** PROPOSED — **not yet audited, not deployed** · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §10 · **Spec:** [../SPEC.md](../SPEC.md) Part XII §28

## 1. Purpose

Define the security program for the StarsVPN contract system: the invariants every contract must
preserve, the access-control matrix, the layered testing strategy, the upgrade policy, the
emergency-pause scope, and the audit-readiness checklist that gates any deployment.

## 2. Scope

The contract system (`contracts/`, all designs in this directory). Quill-specific security:
[../quill/security-review.md](../quill/security-review.md); economic abuse:
[../security/economic-attacks.md](../security/economic-attacks.md); chain-level security:
[../security/blockchain-security.md](../security/blockchain-security.md).

## 3. Background & research

The master spec (Part XII §28) requires access control, reentrancy protection, replay protection,
safe arithmetic, bounded loops, event emission, explicit invariants, emergency pause, upgrade
controls, timelocks, and multisig administration — and forbids unnecessary upgradeability. STV is
native (no ERC-20 surface), which removes an entire class of approval/allowance exploits by
construction; the same design makes every STV movement a payable-flow discipline that must be
invariant-checked. The program's executable layers (unit, fuzz, invariant) are in force in CI;
static analysis and the external audit are not yet — the audit-readiness checklist (§4.6) tracks the
remaining items.

## 4. Design

### 4.1 Invariant list (each is an executable invariant test)

The eight invariants of `contracts/test/InvariantTests.t.sol` run on every contract CI job and the
nightly fuzz profile; the mapping to this list is given per item.

1. **STV supply:** total balances never exceed 21,000,000 × 10^18 wei; no mint path exists
   ([../blockchain/genesis.md](../blockchain/genesis.md) §4.4). Contract-level proxy:
   `invariant_noValueCreationByContracts` (no StarsVPN contract increases total system balance).
2. **Escrow conservation:** Σ payouts + Σ refunds ≤ Σ escrowed, globally and per session
   ([settlement.md](settlement.md) §4.9). `invariant_escrowGlobalConservation`,
   `invariant_escrowPerSessionConservation`.
3. **Stake accounting:** the provider staking contract's STV balance ≥ Σ recorded live stakes;
   withdrawals only after unbonding; provider and validator stakes never commingle
   ([provider-staking.md](provider-staking.md), [native-staking.md](native-staking.md)).
   `invariant_stakeAccounting`.
4. **No double settlement:** each settlement ID executes at most once; each (session, provider)
   pair settles at most once ([settlement.md](settlement.md) §4.3). `invariant_noDoubleSettlement`.
5. **No double claims:** for every account, credited − claimed = claimable ≥ 0, and the
   distributor's STV balance ≥ Σ claimable across all accounts ([rewards.md](rewards.md) §4.3).
   `invariant_rewardClaimAccounting`.
6. **Split closure:** per settled batch, Σ shares = batch total, modulo the documented rounding
   residue ([settlement.md](settlement.md) §4.4). Fuzzed by `test_splitAmounts_closure` and
   `test_providerRoleShare_closure` (`FuzzTests.t.sol`); the basis-point table itself is pinned by
   `invariant_parameterRegistrySanity` and the unit test `test_split_math_candidate_constants`.

Two further invariants guard the registry and the parameter registry:
`invariant_registryRoleStateConsistency` (eligibility agrees with registry role/state) and
`invariant_parameterRegistrySanity` (split closure, `DISPUTE_WINDOW ≤ LOCK_TIMEOUT` and
`≤ UNBOND_DELAY`, Governor version mirroring).

### 4.2 Access-control matrix

| Actor | On-chain powers |
|---|---|
| Client (session wallet) | lock escrow; sign vouchers; claim refunds after expiry; raise disputes |
| Provider (registered) | manage own registry data; stake/unstake own stake; submit own settlement batches; claim rewards; raise disputes |
| Settlement contract | verify batches; mark sessions; instruct escrow; credit RewardsDistributor |
| RewardsDistributor | book balances; pay pull-based claims |
| Treasury multisig (candidate 3-of-5) | queue treasury spends and releases (timelocked) |
| Governance multisig + timelock | parameter changes; verifier registration; adapter activation ([governance.md](governance.md)) |
| Guardian (launch: same multisig) | scoped, bounded pause of marketplace/escrow/settlement |
| Anyone | read state; independently verify batches and events; move no funds |

Every administrative operation has a documented authorization policy (SPEC-CANON §10); the matrix
is normative — an operation outside it is a bug.

### 4.3 Testing strategy (layers, in order)

1. **Unit** — per-contract behavior: escrow lock/refund, batch gates, split arithmetic, pause
   scopes, timelock ordering ([../testing/contract-testing.md](../testing/contract-testing.md)).
2. **Fuzz** — voucher/receipt/batch fields, split percentages around candidate values, cap and
   size boundaries ([../testing/fuzzing.md](../testing/fuzzing.md)).
3. **Invariant** — the §4.1 list as persistent suites running long randomized action sequences,
      including hostile provider/client interleavings
      ([../testing/invariant-testing.md](../testing/invariant-testing.md)).
4. **Static analysis** — CI gate on every change; findings triaged before merge; the toolchain is
      pinned with the rest of `contracts/`. **NOT YET IN FORCE:** contract CI currently runs
      `forge build` + `forge test` (deterministic fuzz seed) and a nightly extended fuzz profile;
      no Solidity static analyzer is wired into CI yet.
5. **Audit** — external review of the full system before any mainnet deployment, explicitly
      including the ERC-1271 adapter and ZK registry seams; no contract goes to production
      unaudited. **NOT STARTED.**

Layers 1–3 are implemented: seven unit suites (`ProviderRegistry.t.sol`, `ProviderStaking.t.sol`,
`Vouchers.t.sol`, `EscrowSettlement.t.sol`, `RewardsDistributor.t.sol`, `Treasury.t.sol`,
`ERC1271Adapter.t.sol`), 14 fuzz campaigns (`FuzzTests.t.sol`), and 8 invariants
(`InvariantTests.t.sol`), all green in CI.

### 4.4 Upgrade policy

Immutable-first; **no proxies in v1**. The only expectation-of-change seams are the ERC-1271
adapter ([quill-integration.md](quill-integration.md)) and the ZK verifier registry
([zk-verification.md](zk-verification.md)), both governed and timelocked. A v2 migration is: new
immutable deployment → timelocked migration plan → documented deprecation window → explicit
switch of flows; historical claims are never rewritten; users get an observation window before any
funds-bearing action moves ([../blockchain/upgrades.md](../blockchain/upgrades.md)).

### 4.5 Emergency pause scope

Per [governance.md](governance.md) §4.5: pause halts new quotes, new escrow locks, and new batch
submission/finalization only; permissionless refunds after window expiry, claims of booked
balances, and settled marks keep working; the pause is bounded and auto-lapses. A pause can never
move funds or change parameters.

**Implemented (skeleton) vs target:** the owner-gated `Pausable` guard on `EscrowVault` halts new
locks and activations (`lockEscrow`, `activate`) and on `Settlement` halts `submitBatch` and
`finalizeBatch`; `refund`, `claim`, and escrow release/payout paths carry no pause guard
(`test_refundNeverPausable` in the fuzz suite). The Governor's scope flags
(`ContractPaused`/`ContractUnpaused`/`PauseLapsed`) are recorded but not yet consumed by any contract,
and a Marketplace quote pause is not implemented ([governance.md](governance.md) §4.5).

### 4.6 Audit-readiness checklist

- All §4.1 invariants implemented as executable tests, green in CI.
- Every STV-moving entry point: reentrancy guard, checked arithmetic, events.
- Bounded loops proven (batch caps enforced; no iteration over unbounded sets).
- Authorization matrix (§4.2) implemented and negative-tested for every row.
- Events catalogued per contract and covered by tests (full reconstruction of balances from
  events is demonstrated).
- Gas for maximal batches and pause/unpause paths measured on the pinned Subnet-EVM release and
  recorded.
- No hand-rolled cryptography anywhere — especially no Solidity ML-DSA
  ([../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)).
- Dependencies pinned and reviewed; storage layouts documented; natSpec complete.
- Quill activation checklist tracked separately ([../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)
  §4.1) so the audit scope extends to it at activation time.

Current state: invariants executable (done, §4.1); reentrancy guards, checked arithmetic, and events
on every STV-moving entry point (done, unit-tested); bounded loops (`MAX_BATCH` = 64, `MAX_PAGE` =
100, enforced by tests); authorization negative tests (done in the unit suites); events catalogued in
[../api/events.md](../api/events.md). **Open:** gas for maximal batches and pause paths has not been
measured and recorded; dependencies are pinned but not externally reviewed; the audit has not
started.

## 5. Dependencies

All contracts in this directory; Foundry toolchain (build, fuzz, invariant suites) pinned in
`contracts/`; the pinned Subnet-EVM release for gas and semantics; CI with secret scanning
(SPEC-CANON §10).

## 6. Security assumptions

Multisig signer hygiene holds (candidate threshold above compromise of a minority); the timelock
delay gives all users an observation window; node identity and wallet keys are isolated from
application systems; upstream Subnet-EVM consensus determinism holds on the pinned release.

## 7. Limitations

**No audit has occurred and no contract is deployed to any network.** The executable layers of the
program (unit, fuzz, invariant) are in force in CI; the static-analysis gate and the external audit
are not. Economic parameters (bonds, windows, splits) remain candidates whose abuse-resistance must
be validated by simulation ([../security/economic-attacks.md](../security/economic-attacks.md)).

## 8. Test requirements

Cross-references of §4.3; per-contract test requirements live in each design document; supply
invariant across the full pool-release schedule ([../blockchain/genesis.md](../blockchain/genesis.md)
§8).

## 9. Implementation status

**IMPLEMENTED (unaudited) for the executable layers — not yet audited, not deployed.** The
invariants are executable tests (8 in `InvariantTests.t.sol`), the fuzz campaign has 14 tests
(`FuzzTests.t.sol`), and every implemented contract has a unit suite (`ProviderRegistry.t.sol`,
`ProviderStaking.t.sol`, `Vouchers.t.sol`, `EscrowSettlement.t.sol`, `RewardsDistributor.t.sol`,
`Treasury.t.sol`, `ERC1271Adapter.t.sol`); `forge build` + `forge test` and the nightly fuzz profile
are CI gates. **NOT IMPLEMENTED:** a Solidity static-analysis CI gate, recorded gas measurements,
and the external audit. Market-level abuse analysis (bonds, windows, splits) remains simulation
work ([../security/economic-attacks.md](../security/economic-attacks.md)).

## 10. Related documents

- [settlement.md](settlement.md) · [rewards.md](rewards.md) · [escrow.md](escrow.md) ·
  [disputes.md](disputes.md) · [treasury.md](treasury.md) · [governance.md](governance.md) ·
  [quill-integration.md](quill-integration.md) · [zk-verification.md](zk-verification.md)
- [../security/smart-contract-security.md](../security/smart-contract-security.md) ·
  [../security/economic-attacks.md](../security/economic-attacks.md) ·
  [../security/incident-response.md](../security/incident-response.md)
- [../testing/contract-testing.md](../testing/contract-testing.md) ·
  [../testing/fuzzing.md](../testing/fuzzing.md) ·
  [../testing/invariant-testing.md](../testing/invariant-testing.md) ·
  [../testing/payment-testing.md](../testing/payment-testing.md)
- [../blockchain/genesis.md](../blockchain/genesis.md) · [../blockchain/upgrades.md](../blockchain/upgrades.md)
- [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- EIP-1271 (adapter seam security) — https://eips.ethereum.org/EIPS/eip-1271
- Quill (upstream PQ verification context) — https://www.avalanche.com/quill
- ZK reference — https://zkproof.org/
