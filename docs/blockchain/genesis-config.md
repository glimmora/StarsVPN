# Genesis Configuration — Parameter Register, Open Decisions, Release Triplet

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2 ·
**Design authority:** [genesis.md](genesis.md) — this register indexes its decisions and never
overrides them

## 1. Purpose

Serve as the single configuration register for the StarsVPN L1 genesis: every genesis-relevant
parameter with its value (or an explicit "open"), its status, and the repository file that owns it;
the register of decisions that are still open; the record of the upstream release triplet
(currently empty); and the reproducible-build and checksum policy that every genesis artifact must
satisfy. It is the document the Phase 4–5 implementation fills in. It defines no new parameter.

## 2. Scope

Chain identity, supply, allocation, fee, precompile, and validator-manager parameters that enter
the genesis build; the release-triplet record; the artifact policy. Out of scope: the genesis JSON
content and structure (owned by [genesis.md](genesis.md)); fee economics
([gas-and-fees.md](gas-and-fees.md)); the release-upgrade procedure ([upgrades.md](upgrades.md)).
AvalancheGo node configuration lives in AvalancheGo's own configuration surface and never in the
stars-node TOML ([../operations/configuration.md](../operations/configuration.md) §4.2), so this
register contains no node configuration keys. Executing the build is the local runbook
[../operations/local-l1.md](../operations/local-l1.md).

## 3. Background & research

The repository records **no** AvalancheGo, Subnet-EVM, or `icm-contracts` version today. Until a
compatible upstream triplet is pinned, the genesis cannot be built: the exact Subnet-EVM genesis
JSON keys, fee-field names, precompile section keys, and the ValidatorManager interface are
properties of the pinned releases ([subnet-evm.md](subnet-evm.md) §4.1,
[../contracts/validator-manager.md](../contracts/validator-manager.md) §4.4). What the repository
does record are the content decisions: chain identity, the 21,000,000 STV supply created entirely
at genesis, the candidate allocation, the no-minting rule, and candidate fee values. This register
separates three states explicitly — fixed, candidate, open — so that no reader mistakes a candidate
for a decision or an open cell for a value.

## 4. Design

### 4.1 Parameter register

Status vocabulary: **fixed** — fixed by the master specification (hard invariant, changeable only
by a consensus-rule change); **candidate** — a proposed value that still requires simulation and/or
governance ratification before the genesis freeze; **open** — no value is recorded anywhere in the
repository. Every row names its source file; the section numbers point at the authoritative
statement.

| Parameter | Value | Status | Source |
|---|---|---|---|
| Chain ID | `42661` (`0xa6a5`) | candidate — must be finalized in genesis before any public deployment | [SPEC-CANON.md](../../SPEC-CANON.md) §2 · [genesis.md](genesis.md) §4.1 |
| Native asset and decimals | STV, 18 decimals, native gas asset of the L1 | fixed | [SPEC-CANON.md](../../SPEC-CANON.md) §2 |
| Maximum supply | 21,000,000 STV = `21000000000000000000000000` wei | fixed — hard invariant | [SPEC-CANON.md](../../SPEC-CANON.md) §2 · [genesis.md](genesis.md) §4.2 |
| Supply created at genesis | 100% of the maximum supply, allocated to on-chain pools; emissions are pool releases | fixed | [SPEC-CANON.md](../../SPEC-CANON.md) §2 |
| Minting precompiles (native minter, contract native minter) | disabled — no mint authority exists anywhere | fixed | [subnet-evm.md](subnet-evm.md) §4.3 · [genesis.md](genesis.md) §4.3 |
| Warp messaging precompile | required — the ACP-99 ValidatorManager depends on it | fixed by design (integration PROPOSED) | [genesis.md](genesis.md) §4.3 · [subnet-evm.md](subnet-evm.md) §4.3 |
| Transaction and contract-deployer allow lists | not used at genesis (candidate: isolated dev/test environments only) | candidate | [subnet-evm.md](subnet-evm.md) §4.3 |
| Reward manager / fee-redirection precompile | deferred — default fee handling of the pinned release applies | open (governance decision) | [subnet-evm.md](subnet-evm.md) §4.3 · [gas-and-fees.md](gas-and-fees.md) §4.3 |
| Allocation — Provider rewards | 40% = `8400000000000000000000000` wei | candidate (ratification pending) | [allocation.md](../tokenomics/allocation.md) §4.1 · [genesis.md](genesis.md) §4.2 |
| Allocation — Ecosystem & community | 15% = `3150000000000000000000000` wei | candidate (ratification pending) | [allocation.md](../tokenomics/allocation.md) §4.1 · [genesis.md](genesis.md) §4.2 |
| Allocation — Treasury | 15% = `3150000000000000000000000` wei | candidate (ratification pending) | [allocation.md](../tokenomics/allocation.md) §4.1 · [genesis.md](genesis.md) §4.2 |
| Allocation — Team & contributors | 12% = `2520000000000000000000000` wei | candidate (ratification pending) | [allocation.md](../tokenomics/allocation.md) §4.1 · [genesis.md](genesis.md) §4.2 |
| Allocation — Early community | 10% = `2100000000000000000000000` wei | candidate (ratification pending) | [allocation.md](../tokenomics/allocation.md) §4.1 · [genesis.md](genesis.md) §4.2 |
| Allocation — Liquidity | 5% = `1050000000000000000000000` wei | candidate (ratification pending) | [allocation.md](../tokenomics/allocation.md) §4.1 · [genesis.md](genesis.md) §4.2 |
| Allocation — Security & research | 3% = `630000000000000000000000` wei | candidate (ratification pending) | [allocation.md](../tokenomics/allocation.md) §4.1 · [genesis.md](genesis.md) §4.2 |
| Allocation — total | 100% = `21000000000000000000000000` wei | exact-sum invariant of the rows above | [genesis.md](genesis.md) §4.2, §8 |
| Pool account addresses | open | open — produced by the reproducible build and recorded in the deployment artifacts | [genesis.md](genesis.md) §4.2 |
| Minimum gas price | 25 gwei STV (`25 × 10^9` wei) | candidate | [gas-and-fees.md](gas-and-fees.md) §4.2 |
| Minimum base fee | 25 gwei STV | candidate | [gas-and-fees.md](gas-and-fees.md) §4.2 |
| Target block gas | 8,000,000 gas | candidate | [gas-and-fees.md](gas-and-fees.md) §4.2 |
| Block gas limit | 15,000,000 gas | candidate | [gas-and-fees.md](gas-and-fees.md) §4.2 |
| Target block rate | 2 seconds | candidate | [gas-and-fees.md](gas-and-fees.md) §4.2 |
| Base-fee adjustment bounds | upstream default of the pinned release | open — read from the pinned release, never invented | [gas-and-fees.md](gas-and-fees.md) §4.2 |
| Hardfork / upgrade schedule | pinned release defaults; scheduled activations recorded at genesis | open — release-dependent | [genesis.md](genesis.md) §4.1 · [upgrades.md](upgrades.md) §4.1 |
| Genesis JSON keys and header fields | open — release-dependent schema | open — read from the pinned release | [genesis.md](genesis.md) §4.1 |
| Validator manager | ACP-99 `ValidatorManager` (icm-contracts), two-phase lifecycle, Warp coordination | candidate — integration PROPOSED; upstream contracts UPSTREAM DEPENDENCY | [validator-manager.md](validator-manager.md) §4.1 · [../contracts/validator-manager.md](../contracts/validator-manager.md) §4.1 |
| Staking manager | `NativeTokenStakingManager` | candidate — gated on the actual pinned upstream interface | [validator-manager.md](validator-manager.md) §4.4 · [ADR-0005](../adr/0005-native-staking-manager.md) |
| Minimum validator stake (STV) | open — no value is fixed in the repository | open | [ADR-0005](../adr/0005-native-staking-manager.md) open questions · [validator-manager.md](validator-manager.md) §4.4 |
| Delegation | open | open — candidate: disabled until upstream support is confirmed | [delegation.md](../validators/delegation.md) §4.1 · [ADR-0005](../adr/0005-native-staking-manager.md) |
| Churn parameters | open — names, units, and defaults belong to the pinned release | open | [validator-manager.md](validator-manager.md) §4.5 · [../contracts/validator-manager.md](../contracts/validator-manager.md) §4.5 |
| Release triplet (AvalancheGo, Subnet-EVM, icm-contracts) | none pinned | open — see §4.3 | [subnet-evm.md](subnet-evm.md) §4.1 · [upgrades.md](upgrades.md) §4.3 · [../contracts/validator-manager.md](../contracts/validator-manager.md) §4.4 |

### 4.2 Open-decisions register

Every row is a decision the genesis build needs that the repository does not yet answer. "Owning
document" is where the decision will be recorded; the "candidate posture" is the current leaning,
not a decision.

| Decision | Why it is open | Owning document / ADR | Candidate posture |
|---|---|---|---|
| Release-triplet versions (AvalancheGo, Subnet-EVM, icm-contracts) | No release has been selected, provenance-checked, or compatibility-checked; the repository records none | [subnet-evm.md](subnet-evm.md) §4.1 · [upgrades.md](upgrades.md) §4.3 · [../contracts/validator-manager.md](../contracts/validator-manager.md) §4.4 | none pinned; record through the pinning procedure in §4.3 of this file |
| Pool account addresses | Addresses come out of the reproducible genesis build and the pool-contract deployment; none exist | [genesis.md](genesis.md) §4.2 · [allocation.md](../tokenomics/allocation.md) §4.1 | fixed in the reproducible build and recorded in the deployment artifacts; no bare externally-owned balances without a published release policy |
| Minimum validator stake in STV | Upstream defaults are AVAX-denominated; the STV conversion needs simulation and governance; no value is fixed | [ADR-0005](../adr/0005-native-staking-manager.md) open questions · [validator-manager.md](validator-manager.md) §4.4 | governance-set after simulation |
| Delegation support | Depends on whether the pinned icm-contracts release supports delegation at all; unverified | [delegation.md](../validators/delegation.md) §4.1 · [ADR-0005](../adr/0005-native-staking-manager.md) | disabled until upstream support is confirmed; upstream parameters verbatim if enabled |
| Uptime semantics | What the pinned upstream implementation records, and whether L1-side uptime meets the honesty bar for any consequence, is unknown | [ADR-0005](../adr/0005-native-staking-manager.md) · [validator-manager.md](validator-manager.md) §4.6 · [uptime.md](../validators/uptime.md) | upstream semantics verbatim; never a penalty on raw uptime alone |
| Validator emission tranche | The candidate allocation names no validator pool; source pool, size, and schedule are unresolved (RESEARCH REQUIRED) | [validator-rewards.md](../tokenomics/validator-rewards.md) §4.1 · [SPEC-CANON.md](../../SPEC-CANON.md) §7 | release from an existing genesis pool; requires simulation and governance ratification before mainnet; no guaranteed yields |
| Churn parameters | Names, units, and defaults belong to the pinned icm-contracts release | [validator-manager.md](validator-manager.md) §4.5 · [../contracts/validator-manager.md](../contracts/validator-manager.md) §4.5 | candidate configuration read from the pinned release before mainnet |
| Exact genesis JSON schema | Subnet-EVM genesis keys drift between releases; hardcoding them is forbidden | [genesis.md](genesis.md) §3, §4.1 | read from the pinned release at build time, never from documentation |
| Fee-revenue direction and burn | A monetary-policy act that requires governance; the reward-manager precompile is deferred | [gas-and-fees.md](gas-and-fees.md) §4.3 · [subnet-evm.md](subnet-evm.md) §4.3 | no burn at genesis; upstream default fee handling; a treasury share only as a timelocked governance decision after interface verification |
| Allocation ratification | The required supply/incentive simulation has not been run; governance ratification is pending | [allocation.md](../tokenomics/allocation.md) §4.4 · [SPEC-CANON.md](../../SPEC-CANON.md) §2 | candidate percentages; parameter edits before genesis, a network upgrade after |
| Circulating-supply metric | The precise definition (which pool balances, locked stakes, and escrow are excluded) is undecided | [supply.md](../tokenomics/supply.md) §4.4 | fixed before launch dashboards ship |
| Bootstrap validator set | No operators are selected; a small set carries elevated collusion and censorship risk | [l1-deployment.md](l1-deployment.md) §4.2 · [consensus.md](consensus.md) | candidate: five nodes on the local devnet only; the mainnet set is an explicitly authorized decision |
| Which official deployment tool gets pinned | `avalanche-deploy` and the earlier `avalanche-cli` are both recognized upstream material; one must be chosen | [../operations/l1-deployment.md](../operations/l1-deployment.md) §3 | pin one official tool at M1 and record it in the deployment artifacts |
| Vesting constants | Cliff, linear-release durations, claim caps, and claim windows are candidate modeling inputs | [vesting.md](../tokenomics/vesting.md) §4.1–§4.3 | candidate: 12-month cliff then 36-month linear release for the team pool; fixed at the genesis freeze |
| Devnet gas funding for test actors | The canonical allocation assigns no externally-owned balances, yet local test transactions need STV for gas | [genesis.md](genesis.md) §4.2 · [blockchain-testing.md](../testing/blockchain-testing.md) §4.3 | candidate: explicitly flagged test-funding entries in a devnet-only genesis build, never promoted to any other environment; alternative: fund test actors only through pool release paths |

### 4.3 Release-triplet record

| Component | Official source | Tag | Commit | Provenance | Date | Compatibility source |
|---|---|---|---|---|---|---|
| AvalancheGo | https://github.com/ava-labs/avalanchego |  |  |  |  |  |
| Subnet-EVM | https://github.com/ava-labs/subnet-evm |  |  |  |  |  |
| icm-contracts (ACP-99 ValidatorManager, staking managers) | https://build.avax.network/docs/cross-chain/icm-contracts/overview |  |  |  |  |  |

**No versions are pinned.** The tag, commit, provenance, date, and compatibility-source cells are
intentionally empty: the repository records no AvalancheGo, Subnet-EVM, or icm-contracts release
today, and no value may be written into this table from memory or from documentation summaries.

Pinning procedure (the only way the table above gets filled):

1. Select official upstream releases only — for each component record repository, tag, and
   **commit hash**. No forks, no local consensus-affecting patches, no patched copies of the
   manager contracts ([subnet-evm.md](subnet-evm.md) §4.1,
   [../contracts/validator-manager.md](../contracts/validator-manager.md) §4.4).
2. Run the release-tracking pipeline on the candidate: verify release provenance (official
   repositories, signed releases), inspect changes and security advisories, identify consensus and
   cryptographic changes ([upgrades.md](upgrades.md) §4.3).
3. Confirm upstream compatibility — the AvalancheGo and Subnet-EVM releases must be a compatible
   pair per the official L1 documentation, and the icm-contracts release must be compatible with
   the pinned Subnet-EVM release; record the compatibility source in the table. Mismatches are
   rejected by tests before deployment ([subnet-evm.md](subnet-evm.md) §4.1).
4. Build reproducibly, run the automated suite, and boot the local network
   ([../operations/local-l1.md](../operations/local-l1.md)).
5. Record the triplet in the deployment manifest and in the reproducible genesis artifacts; the
   AvalancheGo and Subnet-EVM pins are recorded together at genesis
   ([../contracts/validator-manager.md](../contracts/validator-manager.md) §4.4,
   [subnet-evm.md](subnet-evm.md) §4.1).
6. Fill this table in the same change set. A later change is a re-pin through the release-tracking
   pipeline, never an ad-hoc binary swap ([upgrades.md](upgrades.md) §4.4).

### 4.4 Reproducible-build and artifact-checksum policy

- **Versioned inputs only.** The artifact is generated from the inputs recorded in §4.1 and §4.3;
  it is never hand-edited ([genesis.md](genesis.md) §4.1).
- **Checksum before use.** The artifact is checksummed and the checksum committed to the deployment
  records before any environment uses it ([genesis.md](genesis.md) §4.1).
- **Independent review.** At least two independent reviewers check the artifact before it is used
  in any public environment ([genesis.md](genesis.md) §6).
- **Cross-machine check.** Identical inputs must produce identical checksums on independent
  machines; a mismatch discards the artifact ([genesis.md](genesis.md) §8).
- **Rebuild, never patch.** An artifact that fails any check is discarded and rebuilt from the
  source of truth ([l1-deployment.md](l1-deployment.md) §4.3).
- **Local execution.** The build and its checks run first on the local devnet
  ([../operations/local-l1.md](../operations/local-l1.md)).

### 4.5 Supply-invariant statement

At genesis and forever after:
`sum(all account balances) + sum(burned-by-approved-mechanisms) ≤ 21,000,000 × 10^18 wei`, with
total ever created equal to exactly the genesis amount
([genesis.md](genesis.md) §4.4). For the built artifact this yields four mandatory checks:

1. **Alloc sum equals total wei:** the allocation balances sum to exactly
   `21000000000000000000000000` wei, and each pool matches the table in §4.1 wei for wei.
2. **Chain-ID check:** `eth_chainId` returns `42661` once the candidate is finalized.
3. **Mint-negative tests:** any transaction or precompile call that would increase total supply
   reverts, and the native-minter sections are absent or disabled in the built artifact.
4. **Cross-machine checksum:** the reproducibility check of §4.4 passes.

The checks above are the test set of [genesis.md](genesis.md) §8 and
[blockchain-testing.md](../testing/blockchain-testing.md) §4.2; none has been executed.

### 4.6 Configuration-surface boundary

AvalancheGo configuration lives in AvalancheGo's own configuration surface under the validator's
service user; the VPN node's TOML lives under the provider's. Never shared files, directories,
users, or key stores. Chain-identity parameters (chain ID, manager addresses) are pinned from
genesis values at deployment, never hand-copied between environments
([../operations/configuration.md](../operations/configuration.md) §4.2). Consequently this
register records chain parameters only and no stars-node configuration keys.

## 5. Dependencies

The pinned release triplet (none recorded yet — §4.3); the genesis design
([genesis.md](genesis.md)); tokenomics sources ([allocation.md](../tokenomics/allocation.md),
[vesting.md](../tokenomics/vesting.md), [validator-rewards.md](../tokenomics/validator-rewards.md));
[ADR-0004](../adr/0004-validator-management.md) and [ADR-0005](../adr/0005-native-staking-manager.md);
one pinned official deployment tool (`avalanche-deploy` or `avalanche-cli`,
[../operations/l1-deployment.md](../operations/l1-deployment.md) §3); official upstream genesis
build tooling.

## 6. Security assumptions

- Only official upstream releases with verified provenance enter the triplet table.
- Genesis artifacts are checksummed and independently reviewed before use.
- Pool account control follows the immutable-first, documented-authorization policy of
  `SPEC-CANON.md` §10.
- This register holds addresses, tags, and checksums only — never keys or credentials.

## 7. Limitations

- The release-triplet table is empty; the register cannot be turned into a genesis artifact until
  it is filled.
- Subnet-EVM genesis keys are release-dependent and deliberately absent here.
- Every economic value (allocation, fees, minimums) is a candidate parameter pending simulation
  and governance ratification.
- No genesis build toolchain exists in the current sandbox; the checks in §4.5 and §8 are
  requirements, not results.
- After genesis, the allocation can only change through a network upgrade
  ([supply.md](../tokenomics/supply.md) §4.5).

## 8. Test requirements

Verification checklist to execute once a real toolchain exists (none of it has been run):

- **Triplet validation:** each component's repository, tag, and commit hash resolve to the official
  source; provenance is verified; the AvalancheGo/Subnet-EVM pair and the icm-contracts release are
  confirmed compatible against the recorded compatibility source; the triplet appears in the
  deployment manifest and in the genesis artifacts.
- **Genesis checks:** alloc sum equals `21000000000000000000000000` wei with per-pool wei-for-wei
  conformance; `eth_chainId` returns `42661`; native-minter sections absent or disabled; the Warp
  precompile is reachable by the ValidatorManager; fee fields present and STV-denominated; the
  checksum matches on independent machines.
- **ADR-0005 `NativeTokenStakingManager` interface verification:** every item of the mandatory
  checklist in [../contracts/validator-manager.md](../contracts/validator-manager.md) §4.5 against
  the pinned icm-contracts release — contract presence and artifact provenance, initialization
  parameters for native-coin staking, every function StarsVPN tooling calls, minimum-stake/weight/
  churn names and units, uptime semantics, delegation support, Warp formats, indexer event
  signatures, audit status — including the **two-phase lifecycle drill** on a local network with
  P-Chain simulation, with forgery/replay and non-atomic phase-abuse tests.
- **Devnet runtime checks:** native STV gas (fees paid in STV, balance decrements exactly by the
  fee); base-fee behavior matches the pinned fee configuration; RPC conformance across all nodes;
  consistent block production and finality across the candidate five-node set; validator
  registration and removal round trips ([blockchain-testing.md](../testing/blockchain-testing.md) §4.3).
- **Checklist failure:** re-opens [ADR-0004](../adr/0004-validator-management.md) /
  [ADR-0005](../adr/0005-native-staking-manager.md); proceeding on an assumed interface is forbidden.

## 9. Implementation status

**PROPOSED** — no AvalancheGo, Subnet-EVM, or icm-contracts release is present or pinned in the
sandbox, no release triplet is recorded, no genesis artifact has been built or checksummed, no
manager interface has been verified, and no test in §8 has been executed.

## 10. Related documents

- [genesis.md](genesis.md) — genesis content decisions (design authority for this register) ·
  [gas-and-fees.md](gas-and-fees.md) · [subnet-evm.md](subnet-evm.md) · [upgrades.md](upgrades.md) ·
  [validator-manager.md](validator-manager.md) · [l1-deployment.md](l1-deployment.md)
- [../operations/local-l1.md](../operations/local-l1.md) — local devnet runbook ·
  [../operations/l1-deployment.md](../operations/l1-deployment.md) — environment progression ·
  [../operations/configuration.md](../operations/configuration.md) §4.2 — configuration boundary
- [../contracts/validator-manager.md](../contracts/validator-manager.md) — pinning policy and
  release-verification checklist
- [../tokenomics/allocation.md](../tokenomics/allocation.md) · [../tokenomics/supply.md](../tokenomics/supply.md) ·
  [../tokenomics/vesting.md](../tokenomics/vesting.md) · [../tokenomics/validator-rewards.md](../tokenomics/validator-rewards.md)
- [../validators/delegation.md](../validators/delegation.md) · [../validators/uptime.md](../validators/uptime.md)
- [../testing/blockchain-testing.md](../testing/blockchain-testing.md) — genesis and devnet tests
- [ADR-0004 — Validator management](../adr/0004-validator-management.md) ·
  [ADR-0005 — Native staking manager](../adr/0005-native-staking-manager.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 11. References

- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- L1 deployment (avalanche-deploy) — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
