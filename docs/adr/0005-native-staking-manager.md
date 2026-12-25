# ADR-0005: Native STV Validator Staking Manager

**Status:** Accepted, canonical for v0.1.0
**Date:** 2026-12-19
**Supersedes:** none

## Problem

L1 validators must stake STV so that validating is economically backed, but the staking manager
must be a real, audited implementation that actually supports native-coin staking on a sovereign
L1 with the configuration StarsVPN needs. This ADR selects the staking manager *candidate* and
defines what must be verified against the actual upstream interface before this decision can be
implemented. Scope: validator staking only — provider collateral (ADR-0006) and AVAX P-Chain
operational fees (ADR-0004) are out of scope.

## Requirements

- Use a supported, upstream icm-contracts staking manager — no invented, unsupported interfaces
  (`../SPEC.md` §4: "Do not invent unsupported contract interfaces").
- Stake is denominated in **native STV** (not an ERC-20, not wrapped STV — ADR-0003).
- Works with the ACP-99 ValidatorManager lifecycle from ADR-0004.
- Validator stake is kept separate from VPN provider collateral and from AVAX P-Chain
  operational fees (`SPEC-CANON.md` §2).
- Delegation is supported **only if the actual upstream implementation supports it**.
- Reward math must be exactly what the upstream implementation does — no home-rolled accrual
  formulas grafted onto upstream state.

## Research

The Avalanche staking and validator management material describes native-token staking for L1s:
validators stake the L1's own token through staking-manager contracts from the icm-contracts
repository, which pair with the ACP-99 ValidatorManager and use Warp-attested P-Chain
coordination for the two-phase lifecycle. The Validator Manager documentation describes the
manager contract interfaces and their integration points. The upstream family includes
PoA-style managers and native-token staking manager variants; StarsVPN's requirement matrix
(native coin, sovereign L1, ACP-99 lifecycle) matches the `NativeTokenStakingManager` variant,
which is why `SPEC-CANON.md` §2 records it as the *preferred candidate*. The decisive caveat:
the exact interface (minimum stake, weights, uptime accounting, reward accrual, delegation,
per-message costs) must be read from the actual icm-contracts release StarsVPN pins —
documentation summaries are not sufficient to commit to an interface.

### References

- Staking & validator management blog — https://build.avax.network/blog/staking-and-validator-management
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s

## Alternatives considered

1. **PoAValidatorManager (permissioned, no staking).** Simplest upstream option; rejected as the
   primary choice: unbacked validation is acceptable only for throwaway testnets, not for a chain
   settling VPN payments. Retained as the devnet/staging variant.
2. **Fork of NativeTokenStakingManager with custom reward logic.** Would let StarsVPN tune
   rewards freely; rejected: audit drift from upstream, and reward changes are better expressed
   through a separate, explicitly authorized rewards contract reading upstream stake state.
3. **ERC-20 staking manager + wrapped STV.** Rejected: contradicts ADR-0003 (STV is not an
   ERC-20) and inserts an approval/wrapper layer into validator stake — an unnecessary attack
   surface.
4. **No on-chain staking manager (manual weight administration).** Rejected: no economic
   security, no audited lifecycle, inconsistent with ADR-0004.

## Decision

**`NativeTokenStakingManager` (icm-contracts) is the preferred candidate** for native-STV
validator staking, paired with the ACP-99 ValidatorManager lifecycle (ADR-0004). The decision is
**contingent on verification against the actual pinned upstream release**: StarsVPN commits to
the candidate only to the extent the real interface supports the intended token configuration
(native STV), security policy (minimums, weights, churn), and reward model. **Delegation is
enabled only if the upstream implementation supports it**, with its parameters (delegation fee,
delegation limits) taken from upstream semantics, not invented. Validator stake is never
commingled with provider collateral or AVAX fee budgets.

**Open questions** (to be resolved against the pinned icm-contracts release before genesis;
candidate answers in parentheses):
- Exact minimum validator stake in STV and its conversion from AVAX-denominated upstream
  defaults (candidate: governance-set after simulation; no value fixed for v0.1.0).
- Whether the pinned release supports delegation at all, and its fee/limit parameters
  (candidate: disabled until confirmed).
- Uptime tracking semantics and whether L1-side uptime meets StarsVPN's honesty bar for any
  validator-side consequence (candidate: use upstream semantics verbatim).
- How the validator reward share (3% of service fees plus the governance-defined emission
  tranche from `SPEC-CANON.md` §7) integrates with upstream accrual math without double-counting
  (candidate: separate authorized rewards distributor reading upstream stake state).
- Compatible Subnet-EVM/AvalancheGo/icm-contracts release triplet for the genesis pin.

## Security consequences

Using an upstream, audited manager minimizes bespoke staking code; stake locked via the manager
follows Warp-verified lifecycle transitions (ADR-0004). Contingency risk: if verification
reveals interface gaps, proceeding anyway would be an invented-interface violation — the fallback
is PoA-manager staging while re-opening this ADR.

## Privacy consequences

Stake balances and validator identities are public settlement-plane data; no client data is
involved. Delegation (if enabled) is likewise public.

## Performance consequences

Manager operations occur at lifecycle cadence, not per block or per packet. Reward accrual cost
follows upstream design and must be measured on the pinned release before mainnet; no figures are
claimed yet.

## Economic consequences

Native-STV staking concentrates validator economic security in the same asset as fees and
collateral. The validator emission tranche remains an open tokenomics question that must be
resolved by simulation before mainnet (`SPEC-CANON.md` §7); no guaranteed yields are promised.

## Migration requirements

The manager (or its PoA devnet variant) deploys at genesis with the ValidatorManager; switching
manager variants after public deployment is a network upgrade — hence verification must complete
before genesis.

### Test requirements

- Interface conformance tests against the pinned icm-contracts release (every function this
  decision relies on must exist with the assumed semantics).
- Stake lock/unbond/withdraw path tests with native STV on a local network with P-Chain simulator.
- Separation tests: no path moves provider collateral or AVAX fee budgets through the manager.
- Reward distribution integration tests (3% share + tranche) without double-counting.

## Rejected alternatives

- PoAValidatorManager for mainnet: rejected — no economic backing (kept for devnet/staging only).
- Custom fork with modified accrual: rejected — audit drift.
- ERC-20/wrapped-STV staking: rejected — contradicts ADR-0003.
- Manual weight administration: rejected — no audited lifecycle or security.
- Delegation with invented parameters: rejected — only upstream-supported delegation counts.

## Related ADRs / documents

- [ADR-0003 — Native STV architecture](0003-native-stv-architecture.md)
- [ADR-0004 — Validator management](0004-validator-management.md)
- [ADR-0006 — Provider staking](0006-provider-staking.md)
- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §2, §7 · [`../SPEC.md`](../SPEC.md) §4, §23

## Implementation status

PROPOSED — with an UPSTREAM DEPENDENCY element. **v0.1.0 path:** upstream `PoAValidatorManager`
as the validator-set manager plus the transfer-only, genesis-pool-funded
`ValidatorRewardsDistributor` (Conflict resolution, 2026-12-25); the distributor design is
PROPOSED and no manager is deployed. **Mainnet path:** `NativeTokenStakingManager` remains the
preferred candidate, **conditional on a non-minting reward path** (upstream or a governed,
re-audited patch), to be decided at pinned-release verification.

## Conflict recorded 2026-12-20

The upstream verification pass recorded in
[../validators/acp-99-integration.md](../validators/acp-99-integration.md) surfaced a conflict
this ADR did not anticipate: the upstream `NativeTokenStakingManager` **mints validator rewards
through the Native Minter precompile on every withdrawal**, while this repository forbids
enabling any minting precompile and fixes the STV maximum supply at 21,000,000 created entirely
at genesis ([SPEC-CANON.md](../../SPEC-CANON.md) §2, [../ROADMAP.md](../ROADMAP.md) M1 exit
criteria: "no minting precompile enabled").

The two candidate resolutions, neither adopted yet:

1. **Keep the upstream manager and fund rewards from a pre-allocated on-chain pool** — requires
   overriding the upstream reward source (a fork or a wrapper), which reintroduces audit drift.
2. **Keep the no-minting rule and use a non-minting staking manager** — accept that rewards are
   paid from the genesis rewards pool through a StarsVPN-owned distribution path, and treat
   upstream's mint-on-withdraw as a rejected deviation to be documented in the pinned-release
   verification.

*Status of this record: resolved 2026-12-25 — see [Conflict resolution (2026-12-25)](#conflict-resolution-2026-12-25)
below. The two candidates above were left unadopted until then; the reading that paragraph
called for has been performed and its outcome is recorded below.*

## Conflict resolution (2026-12-25)

The reward-calculation and withdrawal path of the pinned release (`validator-manager-v2.1.0`) has
now been read: `_reward` calls `NATIVE_MINTER.mintNativeCoin` on **every** reward withdrawal —
including zero amounts — so minting sits on the withdrawal code path itself, not behind a
configurable reward source
([../validators/acp-99-integration.md](../validators/acp-99-integration.md) §8.1). The conflict
recorded above is resolved as follows.

**Decision:** the no-minting rule and the fixed 21,000,000 STV supply
([SPEC-CANON.md](../../SPEC-CANON.md) §2; [../ROADMAP.md](../ROADMAP.md) M1 exit criterion "no
minting precompile enabled") **win over verbatim upstream usage** — they are hard invariants and
exit criteria, not preferences. Upstream `NativeTokenStakingManager` verbatim is therefore
**unusable on a no-minter genesis**: with the Native Minter precompile disabled, its withdrawal
path reverts — a code-path fact, not a configuration choice. Candidate 2 above is adopted in
substance; candidate 1 stays rejected (overriding the upstream reward source is audit drift
unless re-opened as the explicitly governed deviation described below).

**Resolution for v0.1.0:**

- The L1 validator-set manager is the upstream **`PoAValidatorManager`** — the devnet/staging
  variant this ADR already retained (no invented interfaces, no fork).
- Validator rewards — the 3% service-fee share plus the governance-defined tranche
  ([SPEC-CANON.md](../../SPEC-CANON.md) §7) — are paid by a StarsVPN-owned
  **`ValidatorRewardsDistributor`** contract that reads validator/staking state and pays
  **exclusively from the genesis-allocated rewards pool by transfer — never by minting**.
- Delegation stays disabled by policy for v0.1.0 (open question above, unchanged).

**Mainnet path (blocked):** native-STV PoS staking through `NativeTokenStakingManager` stays
**blocked** until either (a) upstream ships a transfer-based (non-minting) reward path, or
(b) StarsVPN adopts a governed, re-audited, one-function reward-source patch as an explicitly
documented deviation. The choice is made at pinned-release verification; (b) is a candidate
fallback only — **not adopted for v0.1.0**. Whether the genesis rewards pool is sized to pay
validator rewards for the intended horizon remains the open tokenomics question of
[SPEC-CANON.md](../../SPEC-CANON.md) §7 (no guaranteed yields).

**Consequences:**

- Economic security of the v0.1.0 validator set is **PoA + reputation, with no staking and no
  slashing** — stated honestly; no staked-security claim is made for v0.1.0.
- The `ValidatorRewardsDistributor` is StarsVPN-owned code and must be reviewed, tested, and
  audited like any other StarsVPN contract; it is transfer-only and cannot mint (no minting
  precompile exists at all).
- The rejected-alternatives list above stays intact: no fork of the upstream manager is adopted.
- Enforcement of the winning invariant is
  [scripts/devnet/check_genesis.py](../../scripts/devnet/check_genesis.py) — check (b) exact
  21,000,000 STV allocation sum and check (c) no minting precompile — which is what blocks any
  verbatim `NativeTokenStakingManager` deployment.
