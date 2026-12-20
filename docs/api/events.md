# Contract Event Catalog — Names, Parameters, Semantics, Indexing Guidance

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §7, §10

## 1. Purpose

Enumerate the on-chain events of the StarsVPN contract system with parameter tables and semantics,
exactly as the per-contract design documents define them, and tell wallets, clients, and explorers
which events to watch. Events are the only public read-model for settlement history: the security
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
| `ProviderRegistered` | provider, roles | new active provider (roles: entry/middle/exit flags) |
| `RolesUpdated` | provider, roles | role flag change (stake-floor coupled) |
| `EndpointCommitmentUpdated` | provider, role, commitmentHash, version | discovery anchor rotation; stale commitments degrade eligibility |
| `CapacityUpdated` | provider, bandwidth, slots, epoch | self-declared capacity advertisement |
| `PricesPublished` | provider, role, perGbPrice, perMinutePrice, version | wei prices; version strictly increasing |
| `GeoTagsUpdated` | provider, country, city, asNumber | self-attested v1 geo/AS metadata |
| `PayoutAddressChanged` | provider, newPayout | signed, rate-limited, security-delayed |
| `ProviderSuspended` | provider, causeRef | governance suspension (documented cause) |
| `ProviderReinstated` | provider | governance reinstatement |
| `ProviderDeregistered` | provider | exit after unbonding completes |

### 4.2 ProviderStaking — [provider-staking.md §4.7](../contracts/provider-staking.md)

| Event | Parameters | Semantics |
|---|---|---|
| `StakeLocked` | provider, tier, amount | `lock(uint256 tier)` payable, exact tier value |
| `TierIncreased` | provider, newTier, addedAmount | paid difference |
| `UnbondRequested` | provider, eligibleAt | starts the unbonding delay (≥ dispute window) |
| `StakeWithdrawn` | provider, amount | stake out to payout address |
| `ProviderSuspended` / `ProviderReinstated` | provider, causeRef / provider | eligibility action (listed in both catalogs; final emitter is an implementation-review item) |
| `StakeSlashed` | provider, amount, disputeRef | Disputes-gated emitter only — evidence-based penalties |

### 4.3 Marketplace — [marketplace.md §4.6](../contracts/marketplace.md)

| Event | Parameters | Semantics |
|---|---|---|
| `EligibilityAnchorPublished` | merkleRoot, eligibleCount, epoch | candidate periodic anchor of eligible sets for light clients |
| `PolicyParameterUpdated` | param, value | timelocked governance path only |
| `MarketplaceMigrated` | newMarketplace | pointer to a replacement contract (immutable-first) |

**No quote or session events by design** — route composition must not leak on-chain.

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

### 4.5 Vouchers — [micropayments.md §4.7](../contracts/micropayments.md)

| Event | Parameters | Semantics |
|---|---|---|
| `VoucherEvidenceRegistered` | escrowId, provider, disputeId | voucher entered as dispute evidence |

**No per-voucher events by design** — the happy path has zero on-chain voucher transactions; there
is deliberately no per-session "voucher authorized" event (see §4.10).

### 4.6 Settlement — [settlement.md §4.8](../contracts/settlement.md)

| Event | Parameters | Semantics |
|---|---|---|
| `BatchSubmitted` | batchId indexed, provider indexed, sessionCount, splitVersion | arrival; dispute-window anchor; `splitVersion` is `StarsConfig.FEE_SPLIT_VERSION` — the candidate split-scheme version (value 1) anchoring every batch event, not a governor parameter version |
| `BatchRejected` | batchId, reasonCode | **NOT EMITTED IN THE SKELETON** — candidate design event; rejection is atomic by revert (`Settlement__*` errors): a rejected batch moves no funds and marks nothing |
| `BatchSettled` | batchId indexed, provider indexed, providerWei, treasuryWei, validatorWei, securityWei, ecosystemWei, splitVersion | credit-only booking of the split |
| `SessionSettled` | sessionId indexed, provider indexed, roleBit, claimedWei, providerWei | per-session claim mark; `roleBit` bitmap: 1 = entry, 2 = middle, 4 = exit |
| `BatchFinalized` | batchId indexed, provider indexed, movedWei, distributor indexed | window closed; `movedWei` STV moved to the distributor; payouts claimable |
| `EscrowRefunded` | escrowId, client, amountWei | refund execution — cross-listing of the EscrowVault event (§4.4); Settlement emits no refund event of its own |

### 4.7 RewardsDistributor — [rewards.md §4.6](../contracts/rewards.md)

| Event | Parameters | Semantics |
|---|---|---|
| `RewardsCredited` | batchId indexed, sessionId indexed, provider indexed, roleBit, amountWei | provider credit per session and role |
| `PoolSharesCredited` | batchId indexed, pool indexed, category, amountWei | non-provider credit per batch; category: 0 treasury, 1 validator rewards, 2 security, 3 ecosystem |
| `RewardsClaimed` | account indexed, amountWei | pull-based payout of the caller's entire booked balance |
| `ValidatorPoolForwarded` | amountWei, destination | **NOT EMITTED IN THE SKELETON** — candidate onward path (upstream native staking manager, ADR-0005) |

### 4.8 Treasury — [treasury.md §4.4](../contracts/treasury.md)

`TreasuryDeposit(source indexed, amountWei)` · `WithdrawalQueued(withdrawalId indexed, to indexed,
amountWei, executableAfter)` · `WithdrawalCanceled(withdrawalId indexed)` ·
`TreasuryWithdrawal(withdrawalId indexed, to indexed, amountWei)` — every balance change is
reconstructible from these alone. The candidate release and pause families (`ReleaseScheduled`,
`ReleaseExecuted`, `TreasuryPaused`/`TreasuryUnpaused`) and the `SpendQueued` purpose field are
**NOT IMPLEMENTED IN THE SKELETON** (see [../contracts/treasury.md](../contracts/treasury.md) §4.4).

### 4.9 StarsGovernor + IZKVerifierRegistry

Governor ([governance.md §4.6](../contracts/governance.md)): `ParameterQueued(key, newValue,
executableAfter)` · `ParameterCanceled(key)` · `ParameterExecuted(key, oldValue, newValue,
version)` · `MultisigChanged(threshold, signerSet)` · `PauseSet(scope, expiry)` ·
`PauseLapsed(scope)` · `TimelockDelayChanged(newDelay)`. Pause scopes: `MARKETPLACE`, `ESCROW`,
`SETTLEMENT` only; refunds stay permissionless.

ZK registry ([zk-verification.md §4.3](../contracts/zk-verification.md)): `VerifierRegistered`
and `VerifierRotated`, each recording statement type (`MEMBERSHIP`/`RANGE`/`ACCOUNTING_BATCH`),
proof-system identifier, verifier address, and activation block.

### 4.10 Naming alignment notes and open questions

- **No per-voucher event.** A name like "VoucherAuthorized" does not exist and must not be
  invented: voucher activity is off-chain by design
  ([../contracts/micropayments.md](../contracts/micropayments.md) §4.7).
- **Parameter changes** use the queued/canceled/executed family, not a single "ParameterChanged".
- **Pausing** is `PauseSet`/`PauseLapsed` for governor-scoped intent (plus the treasury-scoped
  candidate pair); the base `Pausable` primitive additionally declares `Paused(account)`/
  `Unpaused(account)`, inherited by `EscrowVault` and `Settlement` — owner-gated wiring/lifecycle
  events; the naming deviation is recorded in [../../contracts/README.md](../../contracts/README.md).
- **Rewards payouts** are `RewardsClaimed` (implemented name; the candidate catalog's `Claimed`
  is the pre-reconciliation name, see [../../contracts/README.md](../../contracts/README.md)).
- **EscrowRefunded has one emitter and one signature (resolved).** EscrowVault is the single
  emitter (EscrowVault.refund()), signature (escrowId, client, amountWei) with escrowId and client
  indexed; [settlement.md §4.8](../contracts/settlement.md) cross-lists the same execution and
  Settlement emits no refund event. Authoritative ABI: contracts/src/payments/EscrowVault.sol.
- **Disputes and the ERC-1271 adapter have no fixed catalog yet.** Dispute procedure events
  (candidate names: `DisputeFiled`, `DisputeBondPosted`, `DisputeResolved`, `DisputeAppealed`) and
  the adapter's authorization-provenance event (candidate: `SignatureAuthorized(account,
  operationClass, tier, algorithm)`, required by
  [../contracts/quill-integration.md](../contracts/quill-integration.md) §4.1) are candidates
  pending those documents' implementation review.

### 4.11 Indexing guidance

| Consumer | Watch |
|---|---|
| Wallets | `EscrowLocked`, `EscrowRefunded` (own address in topics), `RewardsClaimed` (payout address) |
| VPN clients / SDKs | escrow lifecycle for own escrow ids; `SessionSettled`/`BatchFinalized` to audit claims against own vouchers; `ProviderSuspended`, `PauseSet` to re-route |
| Providers | own `PricesPublished`/`CapacityUpdated`/`StakeLocked`; `BatchSubmitted`→`BatchFinalized` pipeline; `ParameterExecuted` for parameter changes; batch events carry the recorded `splitVersion` |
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

All signatures above are **candidate signatures from the design documents** — the audited ABI of
the implemented `contracts/` project is authoritative if it differs; that difference is a bug to
reconcile, not a silent fork. Two catalog gaps (Disputes, adapter provenance) remain open (§4.10).

## 8. Test requirements

Per-contract suites assert every state transition emits its event;
event-only balance reconstruction; `splitVersion` recording on batches; fuzz the conservation
invariants with events as the observation channel
([../contracts/security.md](../contracts/security.md) §4.3, §4.6).

## 9. Implementation status

**PROPOSED** — reconciled to the implemented `contracts/` ABIs at skeleton depth (unaudited,
undeployed per [SPEC-CANON.md](../../SPEC-CANON.md) §0; deliberate deviations recorded in
[../../contracts/README.md](../../contracts/README.md)); no event has ever been emitted on any
network.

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
