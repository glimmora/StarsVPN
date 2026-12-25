# ACP-99 Integration — Upstream Interface Research and M1 Integration Plan

**Status:** PROPOSED (research/design; upstream contracts remain an `UPSTREAM DEPENDENCY` until
pinned) · **Date:** 2026-12-20 · **Vocabulary:** [SPEC-CANON.md §0](../../SPEC-CANON.md) ·
**Decisions governed by:** [ADR-0004](../adr/0004-validator-management.md),
[ADR-0005](../adr/0005-native-staking-manager.md)

## 1. Status and scope

This document records what ACP-99 and its reference implementation actually define so that M1
("two-phase registration/removal round-trips with the P-Chain via Warp",
[ROADMAP.md](../ROADMAP.md)) can be executed against verified names instead of a silhouette.
Bracketed markers such as [S4] cite the Sources section. Scope: the L1-side seam between
`ValidatorManager`, the staking manager, the Warp precompile, and P-Chain transactions. Out of
scope: STV tokenomics, provider staking, VPN-plane concerns.

Headline findings:

- ACP-99 ("Validator Manager Solidity Standard") is **Activated** (Best Practices track) and
  depends on ACP-77, which is also **Activated** [S1, S2].
- The reference implementation lives in `ava-labs/icm-contracts` under
  `contracts/validator-manager/` [S36]; the official docs page mirrors its README [S35].
  Latest tag `validator-manager-v2.1.0` (commit
  `4d5ab0b6dbc653770cfe9709878c9406eb28b71c`); the `main` branch (commit
  `0b68b03c906d17850712b49aa20f2dc18ed55568`) differs from that tag only in import remappings
  for the files compared [S4, S5, S9, S10, S18].
- The repository's `contracts/src/interfaces/IValidatorManager.sol` was a shape-only silhouette
  whose five functions **did not match** any upstream signature; it was rewritten on 2026-12-25 to
  mirror the verified upstream surface — the pin/verbatim verification requirement still applies
  before any integration code is written (§6, status update below).
- Upstream `NativeTokenStakingManager` mints rewards through the Contract Native Minter
  precompile, which conflicts with the repository's "no minting precompile" rule; this was the
  most consequential open question — **resolved 2026-12-25** by
  [ADR-0005](../adr/0005-native-staking-manager.md) §Conflict resolution (PoA manager +
  transfer-based distributor for v0.1.0; `NativeTokenStakingManager` blocked on a non-minting
  reward path) — details in §8 [S9, S17].

## 2. Upstream specification summary

ACP-99 defines the abstract standard `ACP99Manager` and its interface `IACP99Manager`. It
holds the L1 validator set, sends validator-set updates to the P-Chain as ACP-77
`AddressedCall` payloads, and interprets the P-Chain's notification messages [S1].

- **Types.** `enum ValidatorStatus { Unknown, PendingAdded, Active, PendingRemoved, Completed,
  Invalidated }`; `struct Validator` with `status`, `nodeID` (bytes), `startingWeight`,
  `sentNonce`, `receivedNonce`, `weight`, `startTime`, `endTime`; `struct PChainOwner { uint32
  threshold; address[] addresses; }`; `struct ConversionData` with `subnetID`,
  `validatorManagerBlockchainID`, `validatorManagerAddress`, `initialValidators` [S1, S6].
- **Identification.** A validator is keyed by `validationID`: the SHA-256 of the
  `RegisterL1ValidatorMessage` payload for post-conversion validators, or of the
  `ConvertSubnetToL1Tx` ID plus the validator index for initial ones (computed upstream as
  `sha256(abi.encodePacked(conversionData.subnetID, i))`) [S1, S4].
- **Public methods (ACP-99).** `subnetID()`, `getValidator(bytes32)`, `l1TotalWeight()`,
  `initializeValidatorSet(ConversionData, uint32 messageIndex)`,
  `completeValidatorRegistration(uint32 messageIndex) returns (bytes32 validationID)`,
  `completeValidatorRemoval(uint32 messageIndex) returns (bytes32 validationID)`,
  `completeValidatorWeightUpdate(uint32 messageIndex) returns (bytes32, uint64 nonce)` [S1].
- **Internal methods (ACP-99).** `_initiateValidatorRegistration(bytes nodeID, bytes
  blsPublicKey, PChainOwner remainingBalanceOwner, PChainOwner disableOwner, uint64 weight)`,
  `_initiateValidatorRemoval(bytes32 validationID)`, `_initiateValidatorWeightUpdate(bytes32
  validationID, uint64 weight)`; the implementer defines the external interface that calls
  them [S1].
- **Events.** `RegisteredInitialValidator`, `InitiatedValidatorRegistration`,
  `CompletedValidatorRegistration`, `InitiatedValidatorRemoval`, `CompletedValidatorRemoval`,
  `InitiatedValidatorWeightUpdate`, `CompletedValidatorWeightUpdate` [S1, S6].
- **P-Chain side (ACP-77).** `RegisterL1ValidatorTx { BaseTx; Balance uint64; Signer [96]byte;
  Message warp.Message }` adds a validator; `Signer` is a BLS proof-of-possession for the
  `blsPublicKey` in the message; the message `expiry` must be at most 24 hours ahead; used
  `validationID`s are replay-protected [S2]. `SetL1ValidatorWeightTx { BaseTx; Message }`
  updates weight; `weight == 0` removes the validator, and the last validator cannot be
  removed; unspent balance goes to `RemainingBalanceOwner` [S2]. `DisableL1ValidatorTx` and
  `IncreaseL1ValidatorBalanceTx` act directly on the P-Chain without the L1 [S2].
- **Security model.** The P-Chain accepts a Warp message only with an aggregate BLS signature
  from at least 67% of the source chain's weight [S2]. Only the `ValidatorManager` owner (the
  staking manager or `PoAManager`) can initiate set changes, and `ValidatorManager`'s
  `complete*` functions are `onlyOwner`; `PoAManager` and the staking manager instead let
  anyone complete a change by supplying the P-Chain-signed message [S4, S10, S13, S14, S17].

## 3. Contract architecture

Upstream implements the ACP-99 multi-contract design [S1, S17]:

```text
IACP99Manager  <-- ACP99Manager (abstract)  <-- ValidatorManager (OwnableUpgradeable, proxy)
IStakingManager <-- NativeTokenStakingManager / ERC20TokenStakingManager (proxies)
IPoAManager    <-- PoAManager (proxy)
```

`ACP99Manager` is the abstract contract holding the three internal `_initiate*` hooks [S8].

- `ValidatorManager` stores `_validationPeriods[validationID]`, `_registeredValidators[nodeID]`,
  and the churn tracker; constants `REGISTRATION_EXPIRY_LENGTH = 1 days`,
  `MAXIMUM_CHURN_PERIOD_LENGTH = REGISTRATION_EXPIRY_LENGTH`, `MAXIMUM_CHURN_PERCENTAGE_LIMIT
  = 20`, `NODE_ID_LENGTH = 20`, `BLS_PUBLIC_KEY_LENGTH = 48`, `P_CHAIN_BLOCKCHAIN_ID =
  bytes32(0)` [S4]. `ValidatorManagerSettings { address admin; bytes32 subnetID; uint64
  churnPeriodSeconds; uint8 maximumChurnPercentage; }` with `0 < maximumChurnPercentage <= 20`
  and `churnPeriodSeconds <= 1 days` [S4].
- `ValidatorManager` is the Warp client: `WARP_MESSENGER = IWarpMessenger(0x0200000000000000
  0000000000000000000005)`; outbound messages go through `sendWarpMessage(bytes)`, inbound
  ones through `getVerifiedWarpMessage(uint32 index)`, which must return `valid == true`,
  `sourceChainID == 0`, and `originSenderAddress == address(0)` [S4, S28]; the vendored
  `@subnet-evm` remapping target [S22] and the npm `IWarpMessenger` imported by the tag [S29]
  are functionally identical.
- `NativeTokenStakingManager` wraps `ValidatorManager`: it locks `msg.value`, converts it with
  `valueToWeight` (`weight = value / weightToValueFactor`, must be `> 0` and fit `uint64`),
  and calls the manager as its owner [S9, S10]. `StakingManagerSettings` carries `manager`,
  `minimumStakeAmount`, `maximumStakeAmount`, `minimumStakeDuration`,
  `minimumDelegationFeeBips`, `maximumStakeMultiplier`, `weightToValueFactor`,
  `rewardCalculator`, `uptimeBlockchainID`; initialization requires `minimumDelegationFeeBips`
  in `[1, 10000]`, `minimumStakeDuration >= manager.getChurnPeriodSeconds()`, and a non-zero
  `uptimeBlockchainID` [S10, S11].
- Warp payload codecs (type IDs): `SubnetToL1ConversionMessage` (0), `RegisterL1ValidatorMessage`
  (1), `L1ValidatorRegistrationMessage` (2, 39 bytes: codecID, typeID, validationID,
  `registered` bool), `L1ValidatorWeightMessage` (3, 54 bytes: codecID, typeID, validationID,
  nonce, weight) [S2, S7].

## 4. Two-phase registration and removal walkthrough

Registration (PoS, verified against the upstream e2e flow [S25, S26]):

1. Operator calls `NativeTokenStakingManager.initiateValidatorRegistration(nodeID, blsPublicKey,
   remainingBalanceOwner, disableOwner, delegationFeeBips, minStakeDuration, rewardRecipient)`
   with `msg.value` as stake. The manager validates stake bounds, locks funds, and the
   `ValidatorManager` sets status `PendingAdded` with `startTime = 0`, emits
   `InitiatedValidatorRegistration`, and submits the `RegisterL1ValidatorMessage` to the Warp
   precompile; `registrationExpiry` equals `block.timestamp + 1 days` [S4, S9, S10].
2. An off-chain relayer collects the `SendWarpMessage` log from the receipt, aggregates BLS
   signatures from the L1 validator set, and submits the signed message inside a P-Chain
   `RegisterL1ValidatorTx` together with the BLS proof-of-possession (`Signer`) and the AVAX
   `Balance` [S2, S25, S34].
3. After the P-Chain accepts the transaction it signs an `L1ValidatorRegistrationMessage`
   (`registered = true`). The relayer obtains the aggregate signature via the ACP-118
   `SignatureRequest` with a `RegisterL1ValidatorMessage` justification, driven in the
   upstream harness by its `SignatureAggregator.CreateSignedMessage` helper [S3, S26, S27].
4. Anyone calls `StakingManager.completeValidatorRegistration(uint32 messageIndex)`; the
   signed Warp message is supplied in the transaction access list at the Warp precompile
   address (predicate storage key), so `messageIndex` is `0` [S26]. The manager moves the
   validator to `Active`, sets `startTime`, and emits `CompletedValidatorRegistration`; stake
   rewards start accruing [S4, S17].

Removal:

1. The validator owner calls `StakingManager.initiateValidatorRemoval(validationID,
   includeUptimeProof, messageIndex)`; `ValidatorManager.initiateValidatorRemoval` sets
   `PendingRemoved`, records `endTime`, and sends an `L1ValidatorWeightMessage` with weight `0`;
   the staking manager enforces owner, `minStakeDuration`, and uptime-reward eligibility
   (`forceInitiateValidatorRemoval` skips only the eligibility check); the optional uptime
   proof is a 46-byte `ValidationUptimeMessage` signed by the L1 itself [S4, S10, S16].
2. The relayer delivers the signed weight message in a P-Chain `SetL1ValidatorWeightTx`; the
   P-Chain removes the validator and signs `L1ValidatorRegistrationMessage(registered =
   false)` [S2, S17].
3. Anyone calls `StakingManager.completeValidatorRemoval(uint32 messageIndex)`; the manager
   sets `Completed` and the staking manager unlocks `weightToValue(startingWeight)` to the
   owner, paying rewards only when status is `Completed` [S4, S10].

An expired, never-registered validator is cleaned by `completeValidatorRemoval`, which moves
`PendingAdded` to `Invalidated` and returns the stake [S4, S17].

## 5. Local devnet procedure

The verified procedure is the upstream e2e harness; StarsVPN's runbook
([local-l1.md](../operations/local-l1.md)) should pin the same triplet as its first candidate.

- **Versions pinned by icm-contracts `main`:** `github.com/ava-labs/avalanchego v1.14.0`,
  `github.com/ava-labs/subnet-evm v0.8.0` [S19]. Latest tags observed with `git ls-remote` on
  2026-12-20: avalanchego `v1.15.4`, subnet-evm `v0.8.0`, icm-services
  `signature-aggregator-v0.5.1-fuji` (the harness default) [S20]; the pinned `avalanchego
  v1.14.0` contains `RegisterL1ValidatorTx`, `SetL1ValidatorWeightTx`, and
  `ConvertSubnetToL1Tx` [S31, S32, S33].
- **Genesis flags (from the harness template):** `config.warpConfig { blockTimestamp,
  requirePrimaryNetworkSigners }` and `config.contractNativeMinterConfig { blockTimestamp: 0,
  adminAddresses: [...] }` [S23]; Subnet-EVM's `warpConfig` fields are `quorumNumerator` and
  `requirePrimaryNetworkSigners` [S30]. StarsVPN adds `chainId: 42661` (candidate) and its STV
  allocation.
- **Commands (verified to exist in the repository):** `scripts/e2e_test.sh --components
  validator-manager` installs the pinned binaries, copies the subnet-evm binary to
  `plugins/srEXiWaHuhNyGwPUi444Tu47ZEDwxTWrbQiuD7FmgSAQ6X7Dy`, installs the signature
  aggregator, runs `forge build --skip test`, then `go run github.com/onsi/ginkgo/v2/ginkgo
  build ./tests/suites/validator-manager` and executes the test binary with `RUN_E2E=true` and
  `SIG_AGG_PATH` [S21]. The suite boots two L1s (`EVMChainID` 12345 and 54321, two nodes each,
  `RequirePrimaryNetworkSigners: true`) and runs the "Native token staking manager" flow
  [S24, S25].
- **Candidate StarsVPN adaptation (not yet executed):** place both proxies in the genesis
  `alloc`, initialize `ValidatorManager` (owner = staking manager) and the staking manager
  (`manager` = `ValidatorManager`, `uptimeBlockchainID` = the L1's own chain ID), issue
  `ConvertSubnetToL1Tx` naming the `ValidatorManager`, then call
  `initializeValidatorSet(conversionData, 0)` with the P-Chain-signed conversion message
  [S17, S26].

## 6. Repo interface gap analysis

`contracts/src/interfaces/IValidatorManager.sol` (repo) versus upstream `IACP99Manager` /
`IValidatorManager` at `validator-manager-v2.1.0` [S5, S6, S18]:

| Repo function | Upstream signature | Verdict |
|---|---|---|
| `initializeRegistration(uint64 registrationExpiry, bytes blsPublicKey, uint64 weight, bytes blsSignature)` | `initiateValidatorRegistration(bytes nodeID, bytes blsPublicKey, PChainOwner remainingBalanceOwner, PChainOwner disableOwner, uint64 weight) returns (bytes32)` | Mismatch: wrong name; missing `nodeID` and both `PChainOwner`s; expiry is set by the contract, not the caller; `blsSignature` belongs to the P-Chain tx, not this call; missing return value |
| `completeRegistration(uint32 messageIndex, bytes signedMessage) returns (uint64 endTime)` | `completeValidatorRegistration(uint32 messageIndex) returns (bytes32 validationID)` | Mismatch: wrong name; `signedMessage` is delivered via the access list, not calldata; wrong return type |
| `initializeRemoval(address nodeID)` | `initiateValidatorRemoval(bytes32 validationID)` | Mismatch: wrong name; keyed by `bytes32 validationID`, not `address` |
| `completeRemoval(uint32 messageIndex, bytes signedMessage)` | `completeValidatorRemoval(uint32 messageIndex) returns (bytes32)` | Mismatch: wrong name; extra parameter; missing return value |
| `getValidationPeriod(address nodeID) returns (ValidationPeriod {startTime, endTime})` | `getValidator(bytes32 validationID) returns (Validator memory)`; `getNodeValidationID(bytes nodeID) returns (bytes32)` | Mismatch: wrong name and key; upstream returns status, nonces, and weight |
| absent | `initializeValidatorSet`, `completeValidatorWeightUpdate`, `initiateValidatorWeightUpdate`, `l1TotalWeight()`, `subnetID()`, `resendRegisterValidatorMessage`, `resendValidatorRemovalMessage`, `getChurnPeriodSeconds()`, `isValidatorSetInitialized()` | Missing |
| absent | all seven ACP-99 events and the `ValidatorStatus` enum | Missing |

Verdict: the repo interface is not a subset of upstream and cannot be used for integration;
replace it with imports of `IACP99Manager`, `IValidatorManager`, `IStakingManager`, and
`INativeTokenStakingManager` from the pinned release [S5, S6, S11, S12]. The repo name
`ValidationPeriod` also collides with the upstream message-packing struct of the same name in
`ValidatorMessages` [S7].

**Status update (2026-12-25).** `contracts/src/interfaces/IValidatorManager.sol` was rewritten on
2026-12-25 to mirror the upstream surface recorded in this table: the five mismatched functions
and the name-colliding `ValidationPeriod` struct are gone, replaced by the `IACP99Manager`
function set, the concrete manager's views (`getNodeValidationID`, `getChurnPeriodSeconds`,
`isValidatorSetInitialized`), the seven ACP-99 events, and the `ValidatorStatus`/`Validator`/
`PChainOwner`/`ConversionData` types, with an interface-conformance scaffold at
`contracts/test/ValidatorManagerInterface.t.sol`. The verdict above still stands: this mirror
is NOT verbatim upstream code — pinning and verbatim re-verification against the pinned
release ([../contracts/validator-manager.md](../contracts/validator-manager.md) §4.4/§4.5)
remain mandatory before any integration.

## 7. Test plan for M1 exit

A passing M1 test, mirroring the upstream flow [S25, S26], asserts:

- `InitiatedValidatorRegistration` is emitted with the expected `validationID`, `weight ==
  valueToWeight(stake)`, and `registrationExpiry` about one day ahead; `getValidator` reports
  `PendingAdded` with `startTime == 0`.
- The P-Chain accepts `RegisterL1ValidatorTx` carrying the aggregated `RegisterL1ValidatorMessage`
  and a valid proof-of-possession.
- `completeValidatorRegistration(0)` succeeds only with a valid P-Chain-signed
  `L1ValidatorRegistrationMessage`; afterward `getValidator` reports `Active`, `startTime > 0`,
  and `l1TotalWeight()` increases by the registered weight.
- `initiateValidatorRemoval` followed by `SetL1ValidatorWeightTx(weight 0)` and
  `completeValidatorRemoval(0)` yields `Completed`, returns `weightToValue(startingWeight)`
  to the owner, and decreases `l1TotalWeight()`.
- Negative cases: an unsigned or wrongly sourced Warp message reverts with `InvalidWarpMessage`
  or `InvalidWarpSourceChainID`; a second registration for the same node reverts with
  `NodeAlreadyRegistered`; exceeding `maximumChurnPercentage` reverts with `MaxChurnRateExceeded`
  [S4].

## 8. Open questions

1. **Minting conflict — resolved 2026-12-25.** Upstream `NativeTokenStakingManager._reward` calls
   `NATIVE_MINTER.mintNativeCoin` (`0x0200000000000000000000000000000000000001`) on every
   reward withdrawal, even for zero amounts, while
   [genesis-config.md](../blockchain/genesis-config.md) fixes "no minting precompile"
   [S9, S10, S15]. Resolved 2026-12-25: see
   [ADR-0005](../adr/0005-native-staking-manager.md) §Conflict resolution (PoA manager +
   transfer-based distributor for v0.1.0; `NativeTokenStakingManager` blocked on a non-minting
   reward path).
2. **Delegation.** ADR-0005 asks whether delegation exists upstream; it does
   (`initiateDelegatorRegistration`, delegation fees in bips). Candidate answer: keep it
   disabled operationally for v0.1.0 by policy, not by code [S12, S17].
3. **Reward parameterization.** `weightToValueFactor` and stake bounds must be set for 18-decimal
   STV. Candidate answer: `weightToValueFactor = 10^18` so that 1 STV is weight 1 [S10].
4. **Naming drift in repo docs.** ADR-0004 cites a P-Chain `AddValidatorTx`; post-ACP-77 the
   transaction is `RegisterL1ValidatorTx` [S2]. Candidate answer: correct the ADR at the next
   revision. **RESOLVED 2026-12-25:** ADR-0004's Research section now reads
   `RegisterL1ValidatorTx`, with a dated pointer to this section
   ([ADR-0004](../adr/0004-validator-management.md)).
5. **Initial validator set.** Initial validators are PoA-like and reward-ineligible upstream.
   Candidate answer: bootstrap validators register through the PoS path after conversion [S17].

## 9. Sources

All URLs fetched successfully on 2026-12-20.

- [S1] https://raw.githubusercontent.com/avalanche-foundation/ACPs/main/ACPs/99-validatorsetmanager-contract/README.md
- [S2] https://raw.githubusercontent.com/avalanche-foundation/ACPs/main/ACPs/77-reinventing-subnets/README.md
- [S3] https://raw.githubusercontent.com/avalanche-foundation/ACPs/main/ACPs/118-warp-signature-request/README.md
- [S4] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/ValidatorManager.sol
- [S5] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/interfaces/IValidatorManager.sol
- [S6] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/interfaces/IACP99Manager.sol
- [S7] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/ValidatorMessages.sol
- [S8] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/ACP99Manager.sol
- [S9] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/NativeTokenStakingManager.sol
- [S10] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/StakingManager.sol
- [S11] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/interfaces/IStakingManager.sol
- [S12] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/interfaces/INativeTokenStakingManager.sol
- [S13] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/interfaces/IPoAManager.sol
- [S14] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/PoAManager.sol
- [S15] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/ExampleRewardCalculator.sol
- [S16] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/UptimeMessageSpec.md
- [S17] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/validator-manager/README.md
- [S18] https://raw.githubusercontent.com/ava-labs/icm-contracts/validator-manager-v2.1.0/contracts/validator-manager/ValidatorManager.sol
- [S19] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/go.mod
- [S20] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/scripts/versions.sh
- [S21] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/scripts/e2e_test.sh
- [S22] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/remappings.txt
- [S23] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/tests/utils/warp-genesis-template.json
- [S24] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/tests/suites/validator-manager/validator_manager_suite_test.go
- [S25] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/tests/flows/validator-manager/native_token_staking.go
- [S26] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/tests/utils/validator_manager.go
- [S27] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/tests/utils/signature_aggregator.go
- [S28] https://raw.githubusercontent.com/ava-labs/icm-contracts/main/contracts/subnet-evm/IWarpMessenger.sol
- [S29] https://unpkg.com/@avalabs/subnet-evm-contracts@1.2.2/contracts/interfaces/IWarpMessenger.sol
- [S30] https://raw.githubusercontent.com/ava-labs/subnet-evm/v0.8.0/precompile/contracts/warp/config.go
- [S31] https://raw.githubusercontent.com/ava-labs/avalanchego/v1.14.0/vms/platformvm/txs/register_l1_validator_tx.go
- [S32] https://raw.githubusercontent.com/ava-labs/avalanchego/v1.14.0/vms/platformvm/txs/set_l1_validator_weight_tx.go
- [S33] https://raw.githubusercontent.com/ava-labs/avalanchego/v1.14.0/vms/platformvm/txs/convert_subnet_to_l1_tx.go
- [S34] https://raw.githubusercontent.com/ava-labs/avalanchego/v1.14.0/wallet/chain/p/wallet/wallet.go
- [S35] https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- [S36] https://github.com/ava-labs/icm-contracts/tree/main/contracts/validator-manager
