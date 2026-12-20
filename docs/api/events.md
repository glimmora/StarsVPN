# Contract Event Catalog — Names, Parameters, Semantics, Indexing Guidance

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7, §10

## 1. Purpose

Enumerate the on-chain events of the StarsVPN contract system with parameter tables and semantics,
as implemented in `contracts/` and specified by the per-contract design documents (the code wins
where they differ; candidate-only events are marked NOT IMPLEMENTED), and tell wallets, clients, and
explorers which events to watch. Events are the only public read-model for settlement history: the security
program requires full balance reconstruction from events
([../contracts/security.md](../contracts/security.md) §4.6).

## 2. Scope

Application-contract events only. Functions that emit them: [contracts.md](contracts.md);
subscription mechanics: [rpc.md](rpc.md) §4.3; design rationale per contract:
[../contracts/overview.md](../contracts/overview.md).

## 3. Background & research

The corpus rule is fixed in the per-contract docs: **events for every state transition, carrying
amounts and hashes only — never route, destination, or usage rows** ([../contracts/escrow.md](../contracts/escrow.md)
§4.7). On-chain state is deliberately aggregate-only
([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.2), so the catalog
below is the maximum public resolution — anything finer is off-chain by design.

## 4. Design

### 4.1 ProviderRegistry — [provider-registry.md §4.9](../contracts/provider-registry.md)

| Event | Parameters | Semantics |
|---|---|---|
| `ProviderRegistered` | provider, roles | provider registered (state `Registered`; call `activate()` to become `Active`); roles: entry/middle/exit flags |
| `ProviderActivated` | provider | `Registered -> Active` transition; Marketplace eligibility requires the `Active` state |
| `ProviderUpdated` | provider, kind | consolidated per-field update (kind in Roles, EndpointCommitment, Capacity, Prices, GeoTags, PayoutAddress, Reputation) — replaces the candidate per-field events `RolesUpdated`/`EndpointCommitmentUpdated`/`CapacityUpdated`/`PricesPublished`/`GeoTagsUpdated`/`PayoutAddressChanged`; the record itself stays readable through the registry getters |
| `ProviderSuspended` | provider, causeRef | governance suspension (documented cause); ProviderRegistry is the sole emitter |
| `ProviderReinstated` | provider | governance reinstatement (ProviderRegistry is the sole emitter) |
| `ProviderDeregistered` | provider | exit after unbonding completes |
| `StakingWired` | staking | one-time owner wiring of ProviderStaking (lifecycle event, absent from the candidate catalog) |

### 4.2 ProviderStaking — [provider-staking.md §4.7](../contracts/provider-staking.md)

| Event | Parameters | Semantics |
|---|---|---|
| `StakeLocked` | provider, tier, amountWei | `lock(uint8 tier)` payable, exact tier value |
| `TierIncreased` | provider, newTier, addedAmountWei | paid difference |
| `UnbondInitiated` | provider, eligibleAt | starts the unbonding delay (`initiateUnbonding()`; `UNBOND_DELAY` ≥ dispute window); the candidate name `UnbondRequested` is not used |
| `StakeWithdrawn` | provider, amountWei | stake out to the payout address once `eligibleAt` has passed |
| `PayoutAddressUpdated` | provider, newPayout | staking withdrawal destination change (`ProviderStaking.setPayoutAddress`, cooldown-bound); the registry-side payout change is `ProviderUpdated(PayoutAddress)` (§4.1) |
| `StakeSlashed` | provider, amount, disputeRef | **NOT IMPLEMENTED** — no slashing entry point exists (errors.md code 3004 is RESERVED, never reassigned) |

### 4.3 Marketplace — [marketplace.md §4.6](../contracts/marketplace.md)

**No events implemented.** Marketplace emits nothing by design: quotes are informational and
recomputable, the binding commitment is the escrow lock, and route composition must not leak
on-chain (`Marketplace.sol`, "NO EVENTS BY DESIGN"). The following candidate family is **NOT
IMPLEMENTED** — none of these events is declared by the contract:

| Candidate event (NOT IMPLEMENTED) | Parameters | Candidate semantics |
|---|---|---|
| `EligibilityAnchorPublished` | merkleRoot, eligibleCount, epoch | periodic anchor of eligible sets for light clients |
| `PolicyParameterUpdated` | param, value | timelocked governance path only |
| `MarketplaceMigrated` | newMarketplace | pointer to a replacement contract (immutable-first) |

### 4.4 EscrowVault — [escrow.md §4.7](../contracts/escrow.md)

| Event | Parameters | Semantics |
|---|---|---|
| `EscrowLocked` | escrowId, client, circuitHash, amountWei, quoteHash | session funding; circuit binding |
| `EscrowActivated` | escrowId | circuit started |
| `EscrowReleased` | escrowId, batchId, amountWei | claim booked to settlement; STV stays in escrow across the dispute window |
| `EscrowPaidOut` | escrowId, distributor, amountWei | booked claim paid out to the rewards distributor at batch finalization |
| `EscrowUnclaimedReturned` | escrowId, batchId, amountWei | claim's unrouted slice returned to the refundable remainder |
| `EscrowRefunded` | escrowId, client, amountWei | permissionless refund of the remainder; client indexed so wallets filter by own address (§4.11) |
| `EscrowDisputed` | escrowId, disputeRef, amountWei | slice frozen pending dispute |
| `EscrowHoldReleased` | escrowId, disputeRef, amountWei | hold released back to the refundable remainder |
| `SettlementWired` / `RewardsDistributorWired` | settlement / distributor | one-time owner wiring of Settlement and the RewardsDistributor (lifecycle events, absent from the candidate catalog) |

### 4.5 Vouchers — [micropayments.md §4.7](../contracts/micropayments.md)

| Event | Parameters | Semantics |
|---|---|---|
| `VoucherAuthorized` | sessionId indexed, provider indexed, nonce, cumulativeAmountWei | final voucher recorded during settlement verification (`Vouchers.recordVoucher`, callable by Settlement only): one emission per settled (session, provider) claim, never per incremental off-chain voucher |
| `SettlementWired` | settlement | one-time owner wiring of Settlement (lifecycle event, absent from the candidate catalog) |

`VoucherEvidenceRegistered(escrowId, provider, disputeId)` — a voucher entered as dispute evidence — is
an **unimplemented** dispute-path candidate; no dispute-path contract consumes vouchers today.

**No per-incremental-voucher events by design** — the happy path still has zero on-chain voucher
transactions; the single `VoucherAuthorized` emission is settlement-scoped (see §4.10).

### 4.6 Settlement — [settlement.md §4.8](../contracts/settlement.md)

| Event | Parameters | Semantics |
|---|---|---|
| `BatchSubmitted` | batchId indexed, provider indexed, sessionCount, splitVersion | arrival; dispute-window anchor; `splitVersion` is the compile-time `StarsConfig.FEE_SPLIT_VERSION` (value 1) — the split-scheme version anchoring every batch event, not a Governor parameter version |
| `SessionSettled` | sessionId indexed, provider indexed, roleBit, claimedWei, providerWei | per-session claim mark; `roleBit` bitmap: 1 = entry, 2 = middle, 4 = exit; `providerWei` is the role sub-split share booked to this provider |
| `BatchSettled` | batchId indexed, provider indexed, providerWei, treasuryWei, validatorWei, securityWei, ecosystemWei, splitVersion | credit-only booking of the split; the five-way rounding residue sits in `treasuryWei` |
| `BatchFinalized` | batchId indexed, provider indexed, movedWei, distributor indexed | window closed; `movedWei` STV moved from escrow to the distributor; payouts claimable |
| `RewardsWired` / `AdapterWired` | rewardsDistributor / adapter | one-time owner wiring of the RewardsDistributor and the ERC-1271 adapter (lifecycle events, absent from the candidate catalog) |
| `EscrowRefunded` | escrowId, client, amountWei | refund execution — cross-listing of the EscrowVault event (§4.4); Settlement emits no refund event of its own |

**No rejection event.** A rejected batch reverts atomically and marks nothing; the `Settlement__*`
custom-error selectors are the reason codes ([errors.md](errors.md)); a corrected batch is a new submission.
The candidate `BatchRejected(batchId, reasonCode)` is not declared by the contract.

### 4.7 RewardsDistributor — [rewards.md §4.6](../contracts/rewards.md)

| Event | Parameters | Semantics |
|---|---|---|
| `RewardsCredited` | batchId indexed, sessionId indexed, provider indexed, roleBit, amountWei | provider credit per session and role (the candidate name `SharesCredited` is not used) |
| `PoolSharesCredited` | batchId indexed, pool indexed, category, amountWei | non-provider credit per batch — no parameter version is recorded; category: 0 treasury, 1 validator rewards, 2 security, 3 ecosystem |
| `RewardsClaimed` | account indexed, amountWei | pull-based payout of the caller's entire booked balance; a repeat claim with nothing booked reverts `Rewards__NothingToClaim` (the candidate name `Claimed` is not used) |
| `SettlementWired` / `PoolWired` | settlement / category indexed, pool | one-time owner wiring of Settlement and of each pool address (lifecycle events, absent from the candidate catalog) |
| `ValidatorPoolForwarded` | amountWei, destination | **NOT IMPLEMENTED** — candidate onward path (upstream native staking manager, ADR-0005) |

### 4.8 Treasury — [treasury.md §4.4](../contracts/treasury.md)

The implemented event family is `TreasuryDeposit(source indexed, amountWei)` ·
`WithdrawalQueued(withdrawalId indexed, to indexed, amountWei, executableAfter)` ·
`WithdrawalCanceled(withdrawalId indexed)` · `TreasuryWithdrawal(withdrawalId indexed, to indexed,
amountWei)` — every balance change is reconstructible from these alone. The candidate release and
pause families (`ReleaseScheduled`, `ReleaseExecuted`, `TreasuryPaused`/`TreasuryUnpaused`) and the
`SpendQueued` purpose field are **NOT IMPLEMENTED** (see [../contracts/treasury.md](../contracts/treasury.md)
§4.4). **Treasury has no pause surface**: it does not inherit `Pausable`, and no Governor pause scope
names it.

### 4.9 StarsGovernor + IZKVerifierRegistry

Governor ([governance.md §4.6](../contracts/governance.md)): `ParameterQueued(key indexed, newValue,
executableAfter)` · `ParameterCanceled(key indexed)` · `ParameterChanged(key indexed, oldValue,
newValue, version)` · `ContractPaused(scope indexed, expiry)` · `ContractUnpaused(scope indexed)` ·
`PauseLapsed(scope indexed)`. Pause scopes: `MARKETPLACE` (0), `ESCROW` (1), `SETTLEMENT` (2) only;
refunds stay permissionless. `MultisigChanged` and `TimelockDelayChanged` are **NOT IMPLEMENTED** —
the Governor declares neither event (its administration is the single `Ownable2Step` owner in the
skeleton). Each contract inheriting the per-contract `Pausable` primitive (`EscrowVault`,
`Settlement`) additionally emits `Paused(account indexed)`/`Unpaused(account indexed)` — an owner-gated
lifecycle control distinct from the Governor's scoped pause. Every `Ownable2Step` contract also
emits the `OwnershipTransferStarted`/`OwnershipTransferred`/`OwnershipTransferRejected` trio.

ZK registry ([zk-verification.md §4.3](../contracts/zk-verification.md)): candidate events
`VerifierRegistered` and `VerifierRotated`, each recording statement type
(`MEMBERSHIP`/`RANGE`/`ACCOUNTING_BATCH`), proof-system identifier, verifier address, and activation
block. **Both are NOT IMPLEMENTED — `IZKVerifierRegistry` ships as an interface only**; no registry
contract exists to emit them.

### 4.10 Naming alignment notes and open questions

- **One voucher event, settlement-scoped.** `VoucherAuthorized` exists and fires only when
  Settlement consumes a final voucher — once per settled (session, provider) claim, inside
  `Vouchers.recordVoucher` — never per incremental off-chain voucher; the happy path still has zero
  on-chain voucher transactions ([../contracts/micropayments.md](../contracts/micropayments.md) §4.7).
  `VoucherEvidenceRegistered` is an unimplemented dispute-path candidate.
- **Parameter changes** use the queued/canceled/changed family — `ParameterQueued`,
  `ParameterCanceled`, `ParameterChanged` (the candidate name `ParameterExecuted` is not used). No
  consumer records a Governor parameter version today: batch events carry the compile-time
  `splitVersion` instead.
- **Pausing** is `ContractPaused`/`ContractUnpaused`/`PauseLapsed` for governor-scoped intent (there
  is no `PauseSet` and no treasury-scoped pair); the base `Pausable` primitive additionally declares
  `Paused(account)`/`Unpaused(account)`, inherited by `EscrowVault` and `Settlement` — owner-gated
  wiring/lifecycle events; the naming deviations are recorded in
  [../../contracts/README.md](../../contracts/README.md).
- **Rewards payouts** are `RewardsClaimed` (the candidate name `Claimed` is not used); credits are
  `RewardsCredited` (not `SharesCredited`) and `PoolSharesCredited`.
- **EscrowRefunded has one emitter and one signature (resolved).** EscrowVault is the single
  emitter (EscrowVault.refund()), signature (escrowId, client, amountWei) with escrowId and client
  indexed; [settlement.md §4.8](../contracts/settlement.md) cross-lists the same execution and
  Settlement emits no refund event. Authoritative ABI: contracts/src/payments/EscrowVault.sol.
- **Disputes and the ERC-1271 adapter have no fixed catalog yet.** Dispute procedure events
  (candidate names: `DisputeFiled`, `DisputeBondPosted`, `DisputeResolved`, `DisputeAppealed`) and
  the adapter's authorization-provenance event (candidate: `SignatureAuthorized(account,
  operationClass, tier, algorithm)`, required by
  [../contracts/quill-integration.md](../contracts/quill-integration.md) §4.1) are candidates
  pending those documents' implementation review; the implemented `ERC1271Adapter` itself emits no
  event (provenance recording is NOT IMPLEMENTED).

### 4.11 Indexing guidance

| Consumer | Watch |
|---|---|
| Wallets | `EscrowLocked`, `EscrowRefunded` (own address in topics), `RewardsClaimed` (payout address) |
| VPN clients / SDKs | escrow lifecycle for own escrow ids; `SessionSettled`/`BatchFinalized` to audit claims against own vouchers; `ProviderSuspended`, `ContractPaused` to re-route |
| Providers | own `ProviderUpdated` (kinds `Prices`, `Capacity`) and `StakeLocked`; `BatchSubmitted`→`BatchFinalized` pipeline; `ParameterChanged` for parameter changes; batch events carry the recorded `splitVersion` |
| Explorers / indexers | the full catalog; demonstrate complete balance reconstruction per [../contracts/security.md](../contracts/security.md) §4.6 |

Because contracts are immutable-first, a `topic0` signature is stable for its deployment's
lifetime; new events arrive only via new contract + governed migration, so indexers must tolerate
unknown `topic0` values as additive.

## 5. Dependencies

The ABIs that fix these signatures ([contracts.md](contracts.md) §4.4); log subscriptions
([rpc.md](rpc.md) §4.3); per-contract state machines in [../contracts/](../contracts/overview.md).

## 6. Security assumptions

Events emit after state updates (checks-effects-interactions); amounts and hashes only — any event
carrying route, destination, or usage data is a design violation; the recorded `splitVersion` on
batch events makes settled history immutable.

## 7. Limitations

Every signature above that is not marked NOT IMPLEMENTED is transcribed from the
implemented `contracts/` ABIs, which remain authoritative (unaudited); signatures marked NOT
IMPLEMENTED are candidate signatures from the design documents. Two catalog gaps (Disputes, adapter
provenance) remain open (§4.10).

## 8. Test requirements

Per-contract suites assert every state transition emits its event;
event-only balance reconstruction; `splitVersion` recording on batches; fuzz the conservation
invariants with events as the observation channel
([../contracts/security.md](../contracts/security.md) §4.3, §4.6).

## 9. Implementation status

**IMPLEMENTED (unaudited)** — every event above is declared in `contracts/src/**` and asserted
by the unit/fuzz/invariant suites with the exceptions marked NOT IMPLEMENTED in §4 (`StakeSlashed`,
`ValidatorPoolForwarded`, the ZK registry events). No contract is audited or deployed, so no event has
been emitted on any network. Authoritative ABI: the contracts themselves (deliberate naming
deviations are recorded in [../../contracts/README.md](../../contracts/README.md)).

## 10. Related documents

- [overview.md](overview.md) · [contracts.md](contracts.md) · [rpc.md](rpc.md) · [client-api.md](client-api.md) · [sdk.md](sdk.md)
- [../contracts/overview.md](../contracts/overview.md) and every per-contract doc cited in §4
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) · [../architecture/evm.md](../architecture/evm.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Subnet-EVM (event/log semantics) — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- EIP-1271 (adapter provenance context) — https://eips.ethereum.org/EIPS/eip-1271
- ZK reference (verifier registry statement types) — https://zkproof.org/
- VPN0 (off-ledger usage context — why no usage events) — https://arxiv.org/abs/1910.00159
