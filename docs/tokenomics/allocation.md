# Allocation — Genesis Distribution of the 21,000,000 STV

**Status:** PROPOSED (entire allocation pending governance ratification) ·
**Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §7

## 1. Purpose

Present the full genesis allocation table with rationale per bucket — who each bucket serves,
its release authority, and its initial lock state — plus the design considerations behind the
split and the explicit candidate status requiring ratification.

## 2. Scope

The composition and justification of the seven genesis pools. Wei-exact values are fixed in
[../blockchain/genesis.md](../blockchain/genesis.md) §4.2; release timing is
[vesting.md](vesting.md) and [emissions.md](emissions.md); treasury spending policy is
[treasury.md](treasury.md).

## 3. Background & research

`SPEC-CANON.md` §2 fixes the candidate allocation; [ADR-0003](../adr/0003-native-stv-architecture.md)
records why it is pool-based: with all STV created at genesis and no mint path, the allocation
**is** the monetary policy — the only lever that exists afterwards is schedule discipline inside
each pool. Master spec Part III §6 (tokenomics research) requires the allocation to be analyzed
for circulating supply, unlock schedules, incentive alignment, and governance risk before it can
be treated as final. That analysis (simulation) has not been run; this document records the
design rationale, not validation results.

## 4. Design

### 4.1 Allocation table (candidate percentages, exact wei)

| Pool | Share | STV | Wei (exact) | Initial lock state | Release authority |
|---|---|---|---|---|---|
| Provider rewards | 40% | 8,400,000 | 8400000000000000000000000 | fully pool-locked at genesis | published reward-distributor schedule |
| Ecosystem & community | 15% | 3,150,000 | 3150000000000000000000000 | pool-locked | grants/programs under documented governance authorization |
| Treasury | 15% | 3,150,000 | 3150000000000000000000000 | pool-locked | governance multisig + timelock drawdowns |
| Team & contributors | 12% | 2,520,000 | 2520000000000000000000000 | pool-locked behind vesting contracts | immutable vesting schedule — no admin reallocation |
| Early community | 10% | 2,100,000 | 2100000000000000000000000 | pool-locked | claim schedule fixed in the pool contract |
| Liquidity | 5% | 1,050,000 | 1050000000000000000000000 | pool-locked | published liquidity plan releases |
| Security & research | 3% | 630,000 | 630000000000000000000000 | pool-locked | bounty/research funding schedule under governance |
| **Total** | **100%** | **21,000,000** | **21000000000000000000000000** | — | — |

No allocation exists as a bare externally-owned-account balance without a published release
policy ([../blockchain/genesis.md](../blockchain/genesis.md) §4.2).

### 4.2 Per-bucket rationale

- **Provider rewards (40%).** Serves the operators carrying traffic — the largest bucket aligns
  the token with the service the network sells. Released only against measured,
  receipt-verified service ([provider-incentives.md](provider-incentives.md)); it is a bootstrap
  top-up for the 85% fee share, never a second payment for the same service.
- **Ecosystem & community (15%).** Serves users, builders, integrations, and community programs.
  Grants require documented authorization; the candidate principle is that this bucket funds
  people who do not draw a team salary.
- **Treasury (15%).** Serves development, security, audits, grants, and operations
  ([treasury.md](treasury.md)). Controlled by multisig + timelock at launch, with transparency
  reporting; its size is a deliberate runway choice, pending simulation.
- **Team & contributors (12%).** Serves the builders. Locked behind immutable cliff + linear
  vesting ([vesting.md](vesting.md) §4.1) precisely so it cannot be a launch dump; no
  administrative path can accelerate it.
- **Early community (10%).** Serves early testnet participants, early client users, and
  community contributors, so that value accrues to people outside the founding team
  ([vesting.md](vesting.md) §4.2).
- **Liquidity (5%).** Serves market bootstrapping only — listings, depth, migration paths. The
  release plan is published before any use; the size of any day-one unlocked tranche is an open
  question (candidate: small tranche, remainder scheduled).
- **Security & research (3%).** Serves audits, bounties, and post-quantum/privacy research. Its
  small size reflects the candidate posture that security work is primarily a treasury-funded
  operating cost, with this pool as a committed floor.

### 4.3 Design considerations

- **Alignment:** the 40% provider bucket plus the 85% fee share both pay the workers who provide
  the service; treasury and team buckets fund the ability to build and secure it.
- **Sybil resistance:** allocation alone grants no admission — providers additionally post tiered
  stake ([staking-economics.md](staking-economics.md)) and are paid only against
  client-authorized, escrow-bounded usage ([provider-incentives.md](provider-incentives.md) §4.3).
- **Fairness:** early community and ecosystem buckets counterbalance insider weight; combined
  team + treasury + ecosystem = 42% is a concentration that the candidate mitigations —
  timelocks, immutable vesting, transparency, progressive decentralization — must address, and
  which simulation must stress-test.
- **Verifiability:** each pool's schedule is published before genesis and enforced by
  immutable-first contracts ([vesting.md](vesting.md) §4.4).

### 4.4 Candidate status — ratification required

The entire table is a **candidate allocation**: it is not approved, not final, and not deployed.
It must be (a) stress-tested by the required supply/incentive simulations (future work, not yet
performed) and (b) ratified by governance before the genesis freeze. Before genesis, changes are
parameter edits; after genesis, the allocation is effectively immutable — altering it requires a
network upgrade ([supply.md](supply.md) §4.5).

## 5. Dependencies

Genesis build ([../blockchain/genesis.md](../blockchain/genesis.md)); pool/vesting contracts
([vesting.md](vesting.md)); reward distributors ([emissions.md](emissions.md)); governance
ratification process ([governance.md](governance.md)).

## 6. Security assumptions

Pool account control follows the immutable-first, documented-authorization policy of
`SPEC-CANON.md` §10; genesis artifacts are checksummed and independently reviewed
([../blockchain/genesis.md](../blockchain/genesis.md) §6).

## 7. Limitations

Rationale is qualitative; the quantitative case (circulating-supply curves, unlock cliffs,
incentive adequacy) is unverified until simulation. Percentages may change during ratification;
this document must then be updated in the same change set.

## 8. Test requirements

Alloc-sum equality (21,000,000 STV exactly); per-pool balance conformance against the published
schedules; no-release-without-authorization tests; vesting-contract immutability tests
([vesting.md](vesting.md) §8).

## 9. Implementation status

**PROPOSED** — allocation accepted only as a candidate for v0.1.0; nothing is ratified, built,
or deployed (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [supply.md](supply.md) · [vesting.md](vesting.md) ·
  [emissions.md](emissions.md) · [treasury.md](treasury.md) · [governance.md](governance.md)
- [../blockchain/genesis.md](../blockchain/genesis.md) ·
  [../blockchain/native-stv.md](../blockchain/native-stv.md)
- [ADR-0003](../adr/0003-native-stv-architecture.md) ·
  [ADR-0006](../adr/0006-provider-staking.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2 · [../SPEC.md](../SPEC.md) Part III §6

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- VPN0 paper — https://arxiv.org/abs/1910.00159
