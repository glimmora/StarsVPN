# Invariant Testing — The Standing System-Invariant Catalog

**Status:** PARTIALLY IMPLEMENTED (8 invariant tests green in `contracts/test/InvariantTests.t.sol`; INV-1 forked-L1 leg and INV-7 governance-consumer half deferred, unaudited) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7, §10 · **Spec:** [../SPEC.md](../SPEC.md) §48 (Supply invariant), §51

## 1. Purpose

Catalog the standing invariants of the StarsVPN contract system — the properties that must hold in
**every** reachable state, under **every** interleaving of actions — and specify how each is
enforced as a Foundry invariant test. This is the flagship correctness suite: master spec §48
makes the supply invariant mandatory, and [../contracts/security.md](../contracts/security.md) §4.1
requires every listed invariant to be "implemented as executable tests, green in CI" before audit.

## 2. Scope

On-chain invariants of the contract system. Randomized campaign mechanics live in
[fuzzing.md](fuzzing.md); genesis-level supply enforcement lives in
[blockchain-testing.md](blockchain-testing.md) §4.2; economic abuse-resistance analysis (not an
invariant) lives in [../security/economic-attacks.md](../security/economic-attacks.md).

## 3. Background & research

Because STV is native and no mint path exists ([../blockchain/genesis.md](../blockchain/genesis.md)
§4.3–§4.4), every contract invariant is a conservation property: funds only move. The catalog below
consolidates the invariants already fixed by the contract design corpus
([../contracts/settlement.md](../contracts/settlement.md) §4.9,
[../contracts/security.md](../contracts/security.md) §4.1) into one test-owning document so each
invariant is enforced exactly once and referenced everywhere else.

## 4. Design

### 4.1 The invariant catalog

| ID | Invariant | Precise statement |
|---|---|---|
| INV-1 | STV supply cap | Σ account balances + Σ approved burns ≤ 21,000,000 × 10^18 wei at every block; no state action increases total supply ([../tokenomics/supply.md](../tokenomics/supply.md)) |
| INV-2 | Escrow conservation | per session and globally: Σ claimed + Σ refunded ≤ Σ escrowed; equivalently locked = claimed + refunded + held + remaining at every step ([../contracts/escrow.md](../contracts/escrow.md) §4.5) |
| INV-3 | Stake accounting | ProviderStaking balance ≥ Σ live stakes; staked = active + pendingUnbond; withdrawals occur only after unbonding elapses; provider and validator stakes never commingle ([../contracts/provider-staking.md](../contracts/provider-staking.md)) |
| INV-4 | No double settlement | each `batchId` executes ≤ once; each (session, provider) pair settles ≤ once ([../contracts/settlement.md](../contracts/settlement.md) §4.3) |
| INV-5 | No double reward claims | for every account: credited − claimed = claimable ≥ 0; distributor balance ≥ Σ claimable ([../contracts/rewards.md](../contracts/rewards.md)) |
| INV-6 | Registry role-state consistency | a provider's registry state, roles, stake tier, and eligibility predicates are mutually consistent in every reachable state; no action yields an eligible provider without the required stake for its role ([../contracts/provider-registry.md](../contracts/provider-registry.md)) |
| INV-7 | Parameter-range sanity | after any governance change: split shares sum to 100% with the documented residue rule; windows, delays, caps, and fee parameters remain within their recorded min/max bounds ([../contracts/governance.md](../contracts/governance.md)) |

### 4.2 How each is enforced in Foundry invariants

1. **Handler-based stateful testing:** bounded handler contracts expose randomized actions
   (lock, settle, refund, claim, pause, parameter change, register, unstake) to the invariant
   runner; raw entry points are not fuzzed directly, so call sequences stay realistic.
2. **Ghost variables:** handler state tracks aggregate sums (Σ escrowed, Σ claimed) so
   `afterInvariant` assertions can check INV-2/INV-5 against contract storage, not just events.
3. **Actor bounds:** a fixed candidate actor set (client, provider, guardian multisig, outsider)
   exercises the access-control matrix of [../contracts/security.md](../contracts/security.md) §4.2 —
   an operation outside the matrix is itself a finding.
4. **Per-invariant assertions:** each row in §4.1 maps to one `invariant_*` function asserting the
   stated relation after every sequence step; INV-1 is asserted in-memory as its proxy (no contract
   action creates or burns value). Its chain-level form — the supply sum over a forked local L1 where
   native balances are observable ([blockchain-testing.md](blockchain-testing.md)) — is **deferred**
   until the local devnet exists.
5. **Promotion rule:** any fuzz-discovered property ([fuzzing.md](fuzzing.md) §4.4) that qualifies as
   state-held is promoted to a numbered row here with its owning document.
6. **CI gate:** the suite runs on every PR at the default depth (see [fuzzing.md](fuzzing.md) §4.3)
   and nightly at full depth; a violated invariant blocks all deployment labels and files a
   security finding ([../security/smart-contract-security.md](../security/smart-contract-security.md)).

### 4.3 What invariants cannot cover

Not listed: anonymity (unprovable, [anonymity-testing.md](anonymity-testing.md)), liveness under
P-Chain outage ([../validators/lifecycle.md](../validators/lifecycle.md)), economic optimality
(simulation-gated, [../tokenomics/overview.md](../tokenomics/overview.md)), and upstream
ValidatorManager internals (pinned icm-contracts release is authoritative).

## 5. Dependencies

Contract code in `contracts/src/` (unaudited; feature status per the owning design document); Foundry
invariant runner with the handler pair `contracts/test/StarsFixture.sol` +
`contracts/test/StarsSystemHandler.sol`; the forked local L1 for INV-1 (deferred); the parameter
registry of [../contracts/governance.md](../contracts/governance.md) for INV-7.

## 6. Security assumptions

Handlers under-approximate the real call surface honestly (documented exclusions); ghost sums are
derived only from actions the handlers actually performed; the actor set covers the full
authorization matrix.

## 7. Limitations

Stateful invariants explore reachable states of the *tested* contracts only — they cannot speak
for the EVM precompile configuration (chain-level INV-1 enforcement), Warp semantics, or client
behavior. All numeric bounds in INV-7 refer to candidate parameters pending governance ratification
([SPEC-CANON.md](../../SPEC-CANON.md) §7). The suite has run green only on the in-memory Foundry
EVM at the default campaign depth; nothing has been audited.

## 8. Test requirements

Self-referential: §4.1 is the requirement catalog; §4.2 is the enforcement mechanism.

## 9. Implementation status

**PARTIALLY IMPLEMENTED** — eight invariant tests are implemented in
[InvariantTests.t.sol](../../contracts/test/InvariantTests.t.sol) and green, driven by the shared
[StarsFixture.sol](../../contracts/test/StarsFixture.sol) and
[StarsSystemHandler.sol](../../contracts/test/StarsSystemHandler.sol) handler pair:

| Row | Test function |
|---|---|
| INV-1 | `invariant_noValueCreationByContracts` (in-memory proxy) |
| INV-2 | `invariant_escrowGlobalConservation`, `invariant_escrowPerSessionConservation` |
| INV-3 | `invariant_stakeAccounting` |
| INV-4 | `invariant_noDoubleSettlement` |
| INV-5 | `invariant_rewardClaimAccounting` |
| INV-6 | `invariant_registryRoleStateConsistency` |
| INV-7 | `invariant_parameterRegistrySanity` (enforceable subset) |

Campaign: the default profile in [foundry.toml](../../contracts/foundry.toml) runs 200 runs × depth 50
with `fail_on_revert = false` on every PR (~17 s locally); the nightly unseeded deep campaign runs
via [ci-fuzz-nightly.yml](../../.github/workflows/ci-fuzz-nightly.yml) (`nightly` profile,
50,000 runs × depth 500).

**Explicitly deferred:** (a) the INV-1 forked-L1 leg, which needs the local devnet to observe
native supply; (b) the INV-7 governance-consumer gap — `StarsGovernor` parameters are mechanics only
and live consumers still read candidate constants from `StarsConfig`, so "after any governance change"
cannot yet be exercised end to end. Nothing here is audited.

## 10. Related documents

- [fuzzing.md](fuzzing.md) · [contract-testing.md](contract-testing.md) · [payment-testing.md](payment-testing.md) · [blockchain-testing.md](blockchain-testing.md) · [recovery.md](recovery.md)
- [../contracts/security.md](../contracts/security.md) · [../contracts/settlement.md](../contracts/settlement.md) · [../contracts/escrow.md](../contracts/escrow.md) · [../contracts/rewards.md](../contracts/rewards.md) · [../contracts/governance.md](../contracts/governance.md)
- [../blockchain/genesis.md](../blockchain/genesis.md) §4.4 · [../tokenomics/supply.md](../tokenomics/supply.md) · [../tokenomics/vesting.md](../tokenomics/vesting.md)
- [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Foundry book — https://getfoundry.sh/
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
