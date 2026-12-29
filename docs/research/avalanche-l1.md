# Research Summary: The Avalanche L1 Model (ACP-77)

**Purpose / scope.** Summarizes the official Avalanche L1 model — sovereign validator sets,
P-Chain coordination, continuous validator fees, Warp/ICM interoperability, and the L1 lifecycle —
as documented by Ava Labs, and records what StarsVPN adopts and rejects. This file describes an
external, upstream platform; StarsVPN's decision record is
[ADR-0001](../adr/0001-avalanche-l1-selection.md) and the lifecycle policy is
[ADR-0004](../adr/0004-validator-management.md).

## What it is

ACP-77 ("Reinventing Subnets") defines Avalanche L1s: sovereign application chains run by
AvalancheGo that define their own validator set, their own gas token and fee economics, and their
own admission rules — without staking on the Avalanche Primary Network. The Primary Network and
P-Chain remain external infrastructure: the P-Chain is the source of truth for L1 validation
membership and weights, and the venue where L1 validators register.

## Core mechanisms

- **Sovereign validator sets.** Membership is tracked by an on-chain `ValidatorManager` contract
  on the L1 (the ACP-99 pattern), with the P-Chain mirroring the set. L1 validators are not
  Primary Network validators: no 2,000 AVAX staking requirement applies to them.
- **P-Chain coordination.** Registration and removal are two-phase and coordinated through Warp
  messaging: per the corpus's canonical description (ADR-0004), a registration starts pending on
  the L1, and the L1 finalizes membership only after the P-Chain validator-addition transaction
  confirms and its Warp message is verified; removal mirrors the flow. Warp messages carry BLS
  multi-signatures aggregated across the source chain's validators and verified by AvalancheGo.
- **Continuous validator fees.** Instead of a Primary Network stake, L1 validators pay a
  continuous, AVAX-denominated fee to the P-Chain for the time they are registered. Fee amounts
  are live network parameters that can change; StarsVPN reads them at runtime and never hardcodes
  a monthly or annual figure.
- **Warp/ICM interoperability.** Subnet-EVM exposes a Warp Messenger precompile for sending and
  verifying cross-chain messages; the ICM contracts repository provides the reference
  `ValidatorManager` implementations (including staking-manager variants, ADR-0005) and
  higher-level messaging contracts.
- **L1 lifecycle.** Create the L1 (subnet) on the P-Chain; define the chain's genesis (VM, chain
  ID, fee configuration); deploy the `ValidatorManager` on the L1; register validators; operate;
  upgrade only through coordinated network upgrades. Lifecycle steps follow the official L1
  documentation and tooling — specifics are verified against the pinned toolchain, not assumed.

```mermaid
flowchart LR
  L1[StarsVPN L1: AvalancheGo + Subnet-EVM] -- Warp / ICM messages --> P[P-Chain: external]
  P -- validator membership attestations --> L1
  V[L1 validators] -- continuous AVAX fees, runtime-read --> P
```

## Security model

Sovereignty is double-edged. Positive: StarsVPN controls validator admission through its own
ACP-99 policy, so security is not delegated to foreign tokenholders. Negative: security is not
inherited — the L1 must attract and retain enough honest validators itself, and a small early set
is a real risk. The P-Chain is a trusted external dependency for lifecycle messaging; Warp
signature verification makes forged or replayed validator registrations infeasible without
P-Chain signing power, and fee non-payment ends validation.

## What StarsVPN adopts

Exactly one sovereign L1 (ADR-0001): native STV as the gas asset, the official ACP-99
`ValidatorManager` pattern (preferred staking-manager candidate: `NativeTokenStakingManager`,
ADR-0005), the two-phase Warp-coordinated lifecycle (ADR-0004), runtime-read fee parameters, and
settlement-plane-only usage — VPN traffic and per-packet metadata never touch the chain
(ADR-0019). L1 validator identity stays separate from VPN provider identity
([`../../SPEC-CANON.md`](../../SPEC-CANON.md) §4).

## What StarsVPN rejects

A second StarsVPN chain or sidechain; custom validator-admission code instead of the official
contracts; hardcoded fee amounts; conflating L1 validators with Primary Network validators;
unaudited forks of AvalancheGo, Subnet-EVM, or icm-contracts.

## Open questions

- Exact continuous-fee parameter semantics (accrual granularity, minimum registration duration)
  must be read from live P-Chain parameters and the pinned icm-contracts release at
  implementation time. Confidence: the continuous-fee mechanism is well documented upstream;
  amounts are intentionally not stated here.
- Early-validator-set size and churn policy (ADR-0004) remain an operations risk.
- Whether ICM messaging to other Avalanche chains is ever needed for StarsVPN: not in v1; any
  wrapped-STV proposal is deferred to governance.

## Test requirements

Reproducible genesis build; full validator-lifecycle state-machine tests on a local network with
a P-Chain simulator; forged/stale Warp-message rejection; runtime fee-read assertions (tests must
not assert hardcoded fee values).

## Implementation status

PROPOSED — the upstream platform exists and is maintained by Ava Labs, but StarsVPN's use of it
(the L1, its genesis, its validator manager) is design-only per ADR-0001/0004; nothing is
deployed, registered, or audited.

## Related documents

- [subnet-evm.md](subnet-evm.md) · [quill.md](quill.md)
- [ADR-0001](../adr/0001-avalanche-l1-selection.md) · [ADR-0004](../adr/0004-validator-management.md) ·
  [ADR-0005](../adr/0005-native-staking-manager.md) · [ADR-0019](../adr/0019-blockchain-vpn-separation.md)
- [../architecture/avalanche-l1.md](../architecture/avalanche-l1.md) ·
  `../blockchain/validator-manager.md` (planned)

## References

- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- AvalancheGo — https://github.com/ava-labs/avalanchego
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
