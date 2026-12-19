# Genesis Design — Subnet-EVM Genesis, STV Allocation, Supply Invariant

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2

## 1. Purpose

Define the StarsVPN L1 genesis: the Subnet-EVM genesis JSON structure, the STV allocation table
with exact wei amounts, the chain ID, the disabled-minting rule, and the mandatory supply-invariant
tests. The genesis is the most permanent artifact of the chain — every value here is finalized
before any public deployment and is then only changeable by a coordinated network upgrade.

## 2. Scope

Genesis structure and content: `config`, `alloc`, fee fields, precompile enablement, chain ID,
reproducibility, and invariant tests. Fee candidate values live in [gas-and-fees.md](gas-and-fees.md);
deployment procedure in [l1-deployment.md](l1-deployment.md); pool release schedules in
[../tokenomics/vesting.md](../tokenomics/vesting.md).

## 3. Background & research

Subnet-EVM uses the go-ethereum-style genesis JSON, extended with Subnet-EVM-specific configuration
sections (fee configuration, stateful-precompile enablement, upgrade scheduling). The exact field
names and required zero-value fields are **release-dependent** and must be read from the pinned
Subnet-EVM release at deployment time — this document fixes the *content decisions*, not the exact
JSON keys of a specific release. `SPEC-CANON.md` §2 fixes the supply policy: all 21,000,000 STV
exist at genesis, allocated to on-chain pools; no minting precompile is enabled; emissions are
scheduled releases from those pools; a supply invariant test is mandatory.

## 4. Design

### 4.1 Genesis JSON structure (release-dependent keys)

| Section | Content | StarsVPN decision |
|---|---|---|
| `config.chainId` | chain identity | **candidate `42661`** (`0xa6a5`) — must be finalized before any public deployment |
| `config` hardfork settings | activated EIP/hardfork schedule as supported by the pinned release | adopt the pinned release's defaults unless a deviation is justified and tested |
| `config` fee fields | Subnet-EVM fee configuration (base-fee parameters, minimum gas price, block gas targets) | exact keys read from the pinned release; candidate values in [gas-and-fees.md](gas-and-fees.md) |
| `config` precompile sections | stateful-precompile enablement and initial state | see 4.3 — the native-minter sections are disabled |
| `config` upgrade timestamps | scheduled future network upgrades recorded at genesis | see [upgrades.md](upgrades.md) |
| `alloc` | address → balance map (wei) | the STV allocation table below |
| header fields (`nonce`, `difficulty`, `mixHash`, `coinbase`, `extraData`, `gasLimit`, `timestamp`, …) | standard go-ethereum genesis fields | values as required by the pinned Subnet-EVM release |

The genesis build is **reproducible**: the artifact is generated from versioned inputs, checksummed,
and committed to the deployment records before any environment uses it.

### 4.2 STV allocation table (candidate percentages, exact wei)

All values are wei (18 decimals, 10^18 = 1 STV). Percentages are the candidate allocation from
`SPEC-CANON.md` §2, pending governance ratification. The sum is **exactly**
21,000,000 × 10^18 wei:

| Pool | Candidate share | STV | Wei (exact) |
|---|---|---|---|
| Provider rewards | 40% | 8,400,000 | 8400000000000000000000000 |
| Ecosystem & community | 15% | 3,150,000 | 3150000000000000000000000 |
| Treasury | 15% | 3,150,000 | 3150000000000000000000000 |
| Team & contributors | 12% | 2,520,000 | 2520000000000000000000000 |
| Early community | 10% | 2,100,000 | 2100000000000000000000000 |
| Liquidity | 5% | 1,050,000 | 1050000000000000000000000 |
| Security & research | 3% | 630,000 | 630000000000000000000000 |
| **Total** | **100%** | **21,000,000** | **21000000000000000000000000** |

Pool account addresses are fixed in the reproducible genesis build and recorded in the deployment
artifacts; they are controlled by pool contracts with documented authorization
([native-stv.md](native-stv.md)). No allocation exists as a bare externally-owned account balance
without a published release policy.

### 4.3 Precompile enablement at genesis

- **No minting precompile is enabled.** The native-minter stateful precompile sections of the
  Subnet-EVM genesis remain disabled — no address can mint STV, ever. Precompile addresses are not
  invented here; they are read from the pinned Subnet-EVM release.
- Warp messaging precompile support is required for the ACP-99 ValidatorManager
  ([validator-manager.md](validator-manager.md)).
- Allow-list style precompiles, if used at all in early environments, are an explicit genesis
  decision recorded in the artifacts and revisited before mainnet (candidate: disabled at mainnet
  unless a tested policy need exists).
- The Quill ML-DSA precompile is **not present** in current official Subnet-EVM releases — it is
  an UPSTREAM DEPENDENCY and must never be claimed active
  ([../quill/mldsa-precompile.md](../quill/mldsa-precompile.md)).

### 4.4 Supply invariant

At genesis and forever after: `sum(all account balances) + sum(burned-by-approved-mechanisms) ≤
21,000,000 × 10^18 wei`, with equality of total minted at exactly the genesis amount. Because no
mint path exists, circulating supply at any time is a pure function of the published pool release
schedules ([native-stv.md](native-stv.md)).

## 5. Dependencies

Pinned Subnet-EVM release (genesis schema, fee keys, precompile sections); pool contract design
([../tokenomics/allocation.md](../tokenomics/allocation.md), [../tokenomics/vesting.md](../tokenomics/vesting.md));
ValidatorManager deployment ([validator-manager.md](validator-manager.md)).

## 6. Security assumptions

- The genesis build tooling is the official upstream tooling; genesis artifacts are checksummed
  and reviewed by at least two independent reviewers before use in any public environment.
- Pool account control follows the immutable-first, documented-authorization policy of
  `SPEC-CANON.md` §10.

## 7. Limitations

- Genesis JSON keys are release-dependent: this document deliberately avoids hardcoding field
  names that can change between Subnet-EVM releases; the pinned release's schema is authoritative.
- The allocation percentages remain candidate parameters until governance ratification.
- No genesis has been built; the invariant test suite does not yet exist.

## 8. Test requirements

- **Alloc-sum test:** `alloc` balances sum to exactly 21000000000000000000000000 wei.
- **Reproducibility test:** identical checksum from identical inputs on independent machines.
- **Chain-ID test:** `42661` (once finalized) returned by `eth_chainId`.
- **Mint-negative tests:** any transaction or precompile call that would increase total supply
  reverts; the native-minter sections are absent/disabled in the built artifact.
- **Supply invariant over time:** invariant assertion across the full vesting/emission schedule in
  a forked local network.

## 9. Implementation status

**PROPOSED** — the genesis design is complete at the decision level; no genesis artifact has been
built, no chain ID has been finalized for a public deployment, and no invariant test has been run.

## 10. Related documents

- [overview.md](overview.md) · [native-stv.md](native-stv.md) · [gas-and-fees.md](gas-and-fees.md) ·
  [subnet-evm.md](subnet-evm.md) · [l1-deployment.md](l1-deployment.md)
- [../tokenomics/supply.md](../tokenomics/supply.md) · [../tokenomics/allocation.md](../tokenomics/allocation.md) ·
  [../tokenomics/vesting.md](../tokenomics/vesting.md)
- [ADR-0003 — Native STV architecture](../adr/0003-native-stv-architecture.md)
- [../testing/blockchain-testing.md](../testing/blockchain-testing.md) — genesis and invariant tests
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2 · [../SPEC.md](../SPEC.md) Part III

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Quill (upstream dependency context) — https://www.avalanche.com/quill
