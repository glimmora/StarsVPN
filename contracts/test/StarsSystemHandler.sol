// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {StdUtils} from "forge-std/StdUtils.sol";
import {Vm} from "forge-std/Vm.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ProviderRegistry} from "../src/registry/ProviderRegistry.sol";
import {ProviderStaking} from "../src/staking/ProviderStaking.sol";
import {Marketplace} from "../src/marketplace/Marketplace.sol";
import {EscrowVault} from "../src/payments/EscrowVault.sol";
import {Vouchers} from "../src/payments/Vouchers.sol";
import {Settlement} from "../src/payments/Settlement.sol";
import {RewardsDistributor} from "../src/rewards/RewardsDistributor.sol";
import {Treasury} from "../src/treasury/Treasury.sol";
import {StarsGovernor} from "../src/governance/StarsGovernor.sol";
import {ERC1271Adapter} from "../src/quill/ERC1271Adapter.sol";

/**
 * @title StarsSystemHandler — ghost-variable handler for the invariant campaign.
 * @notice Wraps the fully wired StarsVPN system deployed by StarsFixture and
 *         exposes bounded, never-intentionally-reverting actions for forge's
 *         invariant fuzzer (`targetContract(address(handler))`). Every action
 *         pre-checks live state and skips gracefully when its target path is
 *         closed, so the campaign exercises valid state transitions only.
 *
 * @dev PLAIN CONTRACT BY DESIGN: this handler does NOT inherit forge-std Test.
 *         It inherits only StdUtils (for the `bound` helper — see the ADAPTATION
 *         note on bounding below) and declares its own `Vm` cheatcode constant.
 *         Without Test inheritance, forge never collects this contract as a
 *         test suite, and none of its functions match test/invariant patterns.
 *
 * @dev GHOST DISCIPLINE: ghost variables mirror live contract state and are
 *         updated ONLY after the corresponding external call succeeds. Every
 *         action follows the pattern "pre-check (view calls) -> external call
 *         -> ghost update": an unexpected revert propagates out of the whole
 *         handler frame and rolls back the ghost writes with it, so ghosts can
 *         never drift ahead of live state. No try/catch swallowing is used.
 *
 * @dev ACTOR MODEL (small fixed arrays, fuzzed indexes are bounded):
 *         - clients   = [client, outsider]. Only `client` has a signing key
 *           (clientKey); escrows locked by `outsider` can be activated and
 *           refunded but never settled (no voucher signature exists for them),
 *           which also keeps the refund-only path under fuzz coverage.
 *         - providers = [pEntry, pMiddle, pExit, outsider]. The three circuit
 *           providers are staked and Active from the fixture; `outsider` is the
 *           spare would-be provider (funded by the fixture for staking).
 *         - claimActors = providers + [treasuryPool, validatorPool,
 *           securityPool, ecosystemPool] — every account that can ever hold a
 *           RewardsDistributor balance.
 *         - Every escrow locks the fixed hop set [pEntry, pMiddle, pExit], so
 *           settlement role coverage is entry/middle/exit.
 *
 * @dev ADAPTATIONS (documented contract-ABI facts this handler respects):
 *         - The `escrows()` automatic getter omits the static `address[3]
 *           providers` struct member, so records are read through a 12-value
 *           tuple (see _escrowSnapshot).
 *         - StarsGovernor keeps `_pending` private (no getter), so the handler
 *           tracks queued-parameter maturity in ghostParamExecutableAt.
 *         - The vendored forge-std Vm interface declares no `bound` cheatcode;
 *           `bound` is the StdUtils Solidity helper, used here via inheritance.
 *         - Dispute holds go through Settlement.placeDisputeHold /
 *           releaseDisputeHold, both onlyOwner (owner prank). The dispute
 *           reference is deterministic per escrow (disputeRefFor), so holds can
 *           always be resolved without extra ghost bookkeeping.
 *         - Registry suspend/reinstate are onlyOwner (owner prank); deregister
 *           requires staking.unbondingCompleted(provider).
 *         - ProviderStaking.lock() reverts Staking__UnbondPending only while an
 *           unbond is open on a still-bonded stake; after a completed
 *           withdrawal the leftover unbondEligibleAt is the marker
 *           unbondingCompleted() reads, and the next lock() clears it — so a
 *           re-lock (including a tier move down) under the same identity is a
 *           valid campaign action, not a dead end.
 *         - RewardsDistributor and Treasury have payable receive()s; the
 *           treasuryPool actor IS the deployed Treasury contract (Deploy.s.sol
 *           wiring), so claiming for it exercises Treasury.receive().
 *         - Refunds (EscrowVault.refund) and parameter execution
 *           (StarsGovernor.executeParameter) are permissionless by design and
 *           are triggered from the `outsider` / the handler respectively.
 *
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */
contract StarsSystemHandler is StdUtils {
    // ------------------------------------------------------------------
    // Cheatcode interface (plain contract: no Test inheritance)
    // ------------------------------------------------------------------

    /// @dev Calculated as `address(uint160(uint256(keccak256("hevm cheat code"))))`.
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    // ------------------------------------------------------------------
    // Deployed system (construction-fixed, from StarsFixture)
    // ------------------------------------------------------------------

    ProviderRegistry public immutable registry;
    ProviderStaking public immutable staking;
    Marketplace public immutable marketplace;
    EscrowVault public immutable escrow;
    Vouchers public immutable vouchers;
    Settlement public immutable settlement;
    RewardsDistributor public immutable rewards;
    Treasury public immutable treasury;
    StarsGovernor public immutable governor;
    ERC1271Adapter public immutable adapter;

    // ------------------------------------------------------------------
    // Actors (construction-fixed, from StarsFixture)
    // ------------------------------------------------------------------

    /// @notice The only client whose vouchers can be signed (clientKey is the
    ///         matching EOA key).
    address public immutable client;
    uint256 public immutable clientKey;
    /// @notice Owner of every owned contract (onlyOwner actor).
    address public immutable owner;
    /// @notice Permissionless-caller actor and spare provider/client.
    address public immutable outsider;

    /// @notice Escrow lockers: [client (keyed), outsider (unkeyed)].
    address[2] public clients;
    /// @notice Provider actors: [pEntry, pMiddle, pExit, outsider (spare)].
    address[4] public providers;
    /// @notice Fee-share pools: [treasuryPool, validatorPool, securityPool, ecosystemPool].
    address[4] public pools;
    /// @notice Every account that can hold a RewardsDistributor balance.
    address[8] public claimActors;

    // ------------------------------------------------------------------
    // Action bounds (candidate values; keep actions realistic)
    // ------------------------------------------------------------------

    /// @notice Escrow lock amounts are bounded to [0.1 STV, 2 STV].
    uint256 internal constant MIN_ESCROW_WEI = 0.1 ether;
    uint256 internal constant MAX_ESCROW_WEI = 2 ether;
    /// @notice Minimum claim amount (1 wei exercises the split rounding paths).
    uint256 internal constant MIN_CLAIM_WEI = 1;
    /// @notice Voucher validity window used by submitBatch.
    uint256 internal constant VOUCHER_TTL = 1 days;
    /// @notice Parameters are inert in this generation; values stay bounded.
    uint256 internal constant MAX_PARAM_VALUE = 1_000_000;
    /// @notice The warp() action moves time forward by at most 2 days.
    uint256 internal constant MAX_WARP_DELTA = 2 days;
    /// @notice Quote hash bound at escrow lock time (any value is valid).
    bytes32 internal constant QUOTE_HASH = keccak256("stars-handler-quote-hash");

    // ------------------------------------------------------------------
    // Snapshot structs (the automatic getters return flat tuples)
    // ------------------------------------------------------------------

    /// @notice EscrowVault.EscrowRecord as visible through escrows(): the
    ///         static address[3] `providers` member is omitted by the
    ///         automatic getter, everything else is mirrored here.
    struct EscrowSnapshot {
        EscrowVault.EscrowState state;
        address client;
        bytes32 circuitHash;
        uint256 amountWei;
        uint256 lockedAt;
        uint256 claimedTotalWei;
        uint256 paidOutWei;
        uint256 refundedWei;
        uint256 heldWei;
        bytes32 activeDisputeRef;
    }

    /// @notice Settlement.BatchRecord (all fields are getter-visible).
    struct BatchSnapshot {
        address provider;
        uint256 payoutWei;
        uint256 providerWei;
        uint256 treasuryWei;
        uint256 validatorWei;
        uint256 securityWei;
        uint256 ecosystemWei;
        uint256 settledAt;
        bool finalized;
    }

    // ------------------------------------------------------------------
    // Ghost state (updated only after a successful external call)
    // ------------------------------------------------------------------

    /// @notice Sum of escrow.lockEscrow amounts.
    uint256 public ghostTotalLocked;
    /// @notice Sum of batch payoutWei booked at finalizeBatch.
    uint256 public ghostTotalCredited;
    /// @notice Sum of rewards.claim() amounts.
    uint256 public ghostTotalClaimed;
    /// @notice ADDED beyond the requested ghost set: sum of escrow.refund()
    ///         amounts (live cross-check: escrow.totalRefundedWei()).
    uint256 public ghostTotalRefunded;
    /// @notice escrowId -> locked amount.
    mapping(uint256 => uint256) public ghostEscrowAmount;
    /// @notice Every escrow ever locked (index source for escrow-addressed actions).
    uint256[] public ghostEscrowIds;
    /// @notice keccak256(sessionId, provider) -> successful settlements.
    mapping(bytes32 => uint256) public ghostSettleCount;
    /// @notice batchId -> successful submissions (1 once submitted).
    mapping(bytes32 => uint256) public ghostBatchCount;
    /// @notice ADDED beyond the requested ghost set: submitted batch ids
    ///         (index source for finalizeBatch).
    bytes32[] public ghostBatchIds;
    /// @notice provider -> live stake (mirrors staking.stakeOf).
    mapping(address => uint256) public ghostStaked;
    /// @notice Every provider that ever held stake (seeded with the circuit hops).
    address[] public ghostProviders;
    /// @notice parameter key -> version (mirrors governor.getParameterVersion).
    mapping(bytes32 => uint256) public ghostParamVersion;
    /// @notice ADDED beyond the requested ghost set: parameter key -> maturity
    ///         timestamp of the handler-queued change (StarsGovernor._pending
    ///         is private, so the queue state is ghost-tracked).
    mapping(bytes32 => uint256) public ghostParamExecutableAt;
    /// @notice Every parameter key ever queued by this handler.
    bytes32[] public ghostParamKeys;
    /// @notice account -> rewards booked at finalizeBatch (mirrors claimableOf
    ///         inflows; closure: sum(ghostCredited) == ghostTotalCredited).
    mapping(address => uint256) public ghostCredited;
    /// @notice account -> rewards pulled via claim().
    mapping(address => uint256) public ghostClaimed;
    /// @notice provider -> deregistered (terminal registry state).
    mapping(address => bool) public ghostDeregistered;
    /// @notice Circuit-hash uniqueness counter (never repeated).
    uint256 public ghostSalt;

    // ------------------------------------------------------------------
    // Ghost array lengths (public array getters are element-indexed only, so
    // iterating a ghost array from a test needs an explicit length view)
    // ------------------------------------------------------------------

    /// @notice Number of escrows ever locked.
    function ghostEscrowIdsLength() external view returns (uint256) {
        return ghostEscrowIds.length;
    }

    /// @notice Number of batches ever submitted.
    function ghostBatchIdsLength() external view returns (uint256) {
        return ghostBatchIds.length;
    }

    /// @notice Number of providers that ever held stake.
    function ghostProvidersLength() external view returns (uint256) {
        return ghostProviders.length;
    }

    /// @notice Number of parameter keys ever queued.
    function ghostParamKeysLength() external view returns (uint256) {
        return ghostParamKeys.length;
    }

    // ------------------------------------------------------------------
    // Construction: seed ghosts from live state
    // ------------------------------------------------------------------

    /**
     * @notice Fixes the system addresses and actor set, then seeds every ghost
     *         variable from the live state the fixture produced (three staked,
     *         Active circuit providers; everything else starts at zero).
     */
    constructor(
        address registry_,
        address staking_,
        address marketplace_,
        address escrow_,
        address vouchers_,
        address settlement_,
        address rewards_,
        address treasury_,
        address governor_,
        address adapter_,
        address client_,
        uint256 clientKey_,
        address pEntry_,
        address pMiddle_,
        address pExit_,
        address treasuryPool_,
        address validatorPool_,
        address securityPool_,
        address ecosystemPool_,
        address owner_,
        address outsider_
    ) {
        registry = ProviderRegistry(registry_);
        staking = ProviderStaking(staking_);
        marketplace = Marketplace(marketplace_);
        escrow = EscrowVault(escrow_);
        vouchers = Vouchers(vouchers_);
        settlement = Settlement(settlement_);
        rewards = RewardsDistributor(payable(rewards_));
        treasury = Treasury(payable(treasury_));
        governor = StarsGovernor(governor_);
        adapter = ERC1271Adapter(adapter_);

        client = client_;
        clientKey = clientKey_;
        owner = owner_;
        outsider = outsider_;

        clients = [client_, outsider_];
        providers = [pEntry_, pMiddle_, pExit_, outsider_];
        pools = [treasuryPool_, validatorPool_, securityPool_, ecosystemPool_];
        claimActors = [
            pEntry_,
            pMiddle_,
            pExit_,
            outsider_,
            treasuryPool_,
            validatorPool_,
            securityPool_,
            ecosystemPool_
        ];

        // Ghost seeding from live state: the fixture stakes and activates the
        // three circuit providers; no escrow, batch, reward, or parameter
        // activity exists yet, so the remaining ghosts start at their zero
        // defaults, which match the live counters of a fresh system.
        ghostTotalLocked = escrow.totalLockedWei();
        ghostTotalRefunded = escrow.totalRefundedWei();
        _seedStake(pEntry_);
        _seedStake(pMiddle_);
        _seedStake(pExit_);
    }

    // ------------------------------------------------------------------
    // Actions: escrow lifecycle
    // ------------------------------------------------------------------

    /**
     * @notice Locks a fresh escrow as one of the two locker actors over the
     *         fixed hop set [pEntry, pMiddle, pExit].
     * @dev Skips when the vault is paused (new locks are pausable) or the
     *      locker cannot cover the bounded amount. The circuit hash is derived
     *      from ghostSalt + circuitSeed, so it is unique per handler call.
     */
    function lockEscrow(uint8 clientIdx, uint256 amountSeed, bytes32 circuitSeed) external {
        address locker = clients[_bound(clientIdx, 0, clients.length - 1)];
        uint256 amount = _bound(amountSeed, MIN_ESCROW_WEI, MAX_ESCROW_WEI);
        if (escrow.paused()) return;
        if (locker.balance < amount) return;
        bytes32 circuitHash = keccak256(abi.encode(ghostSalt, circuitSeed));
        if (escrow.escrowIdOf(circuitHash) != 0) return; // defensive: never double-fund
        address[3] memory hops = [providers[0], providers[1], providers[2]];
        vm.prank(locker);
        escrow.lockEscrow{value: amount}(circuitHash, QUOTE_HASH, hops);
        // Ghost updates only after the successful lock above.
        ghostSalt += 1;
        uint256 escrowId = escrow.escrowIdOf(circuitHash);
        ghostTotalLocked += amount;
        ghostEscrowAmount[escrowId] = amount;
        ghostEscrowIds.push(escrowId);
    }

    /**
     * @notice Activates a locked escrow (LOCKED -> ACTIVE) as its client.
     * @dev Skips when the vault is paused or the escrow is not in the Locked
     *      state; no ghost variable tracks activation (live state is the truth).
     */
    function activateEscrow(uint256 escrowIdx) external {
        uint256 count = ghostEscrowIds.length;
        if (count == 0) return;
        uint256 escrowId = ghostEscrowIds[escrowIdx % count];
        if (escrow.paused()) return;
        EscrowSnapshot memory rec = _escrowSnapshot(escrowId);
        if (rec.state != EscrowVault.EscrowState.Locked) return;
        vm.prank(rec.client); // only the locking client can activate
        escrow.activate(escrowId);
    }

    /**
     * @notice Submits a one-claim settlement batch for a provider against an
     *         escrow's session: builds a fresh-nonce voucher signed by the
     *         client key and submits it as the provider.
     * @dev Skips unless every Settlement verification gate is pre-satisfied:
     *      settlement not paused, provider Active and in the circuit, escrow
     *      Active (or Settled, which late claims reopen), (session, provider)
     *      not yet settled, the escrow belongs to the keyed client, and a
     *      refundable remainder exists. On success the settle and batch ghosts
     *      advance.
     */
    function submitBatch(uint8 providerIdx, uint256 escrowIdx, uint256 amountSeed) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        uint256 count = ghostEscrowIds.length;
        if (count == 0) return;
        uint256 escrowId = ghostEscrowIds[escrowIdx % count];
        if (settlement.paused()) return;
        if (!registry.isActiveProvider(provider)) return;
        if (escrow.roleOfProvider(escrowId, provider) == 0) return; // not in this circuit
        EscrowSnapshot memory rec = _escrowSnapshot(escrowId);
        if (rec.state != EscrowVault.EscrowState.Active && rec.state != EscrowVault.EscrowState.Settled)
        {
            return;
        }
        if (settlement.sessionProviderSettled(rec.circuitHash, provider)) return; // settle-once
        if (rec.client != client) return; // only the keyed client's vouchers can be signed
        uint256 remaining = escrow.remainingOf(escrowId);
        if (remaining == 0) return;
        uint256 amount = _bound(amountSeed, MIN_CLAIM_WEI, remaining);
        (uint256 nonce,,) = vouchers.getVoucher(rec.circuitHash, provider);
        nonce += 1; // fresh nonce for the (session, provider) chain
        uint256 expiry = block.timestamp + VOUCHER_TTL;
        bytes32 digest = settlement.voucherDigest(rec.circuitHash, provider, amount, nonce, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = Settlement.VoucherClaim({
            sessionId: rec.circuitHash,
            nonce: nonce,
            cumulativeAmountWei: amount,
            expiry: expiry,
            signature: abi.encodePacked(r, s, v)
        });
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = rec.circuitHash;
        // Content hash exactly as Settlement derives it (replay id).
        bytes32 batchId = keccak256(abi.encode(provider, sessionIds, claims, bytes32(0)));
        vm.prank(provider);
        settlement.submitBatch(provider, sessionIds, claims, bytes32(0));
        ghostSettleCount[settleKey(rec.circuitHash, provider)] += 1;
        ghostBatchCount[batchId] += 1;
        ghostBatchIds.push(batchId);
    }

    /**
     * @notice Finalizes a submitted batch once its dispute window has closed:
     *         warps past the window when needed, finalizes permissionlessly,
     *         and books the payout split into the credit ghosts.
     * @dev The booked split is read before finalizing (BatchRecord is stable
     *      across finalization except the `finalized` flag). Skips already
     *      finalized or unknown batches and while settlement is paused.
     */
    function finalizeBatch(uint256 batchIdx) external {
        uint256 count = ghostBatchIds.length;
        if (count == 0) return;
        bytes32 batchId = ghostBatchIds[batchIdx % count];
        if (settlement.paused()) return;
        BatchSnapshot memory b = _batchSnapshot(batchId);
        if (b.settledAt == 0 || b.finalized) return;
        uint256 closesAt = b.settledAt + settlement.DISPUTE_WINDOW();
        if (block.timestamp < closesAt) {
            vm.warp(closesAt + 1); // wait out the dispute window
        }
        settlement.finalizeBatch(batchId); // permissionless liveness call
        ghostTotalCredited += b.payoutWei;
        ghostCredited[b.provider] += b.providerWei;
        ghostCredited[pools[0]] += b.treasuryWei;
        ghostCredited[pools[1]] += b.validatorWei;
        ghostCredited[pools[2]] += b.securityWei;
        ghostCredited[pools[3]] += b.ecosystemWei;
    }

    /**
     * @notice Permissionless refund of an escrow's unclaimed remainder: warps
     *         past LOCK_TIMEOUT when needed, then triggers the refund from the
     *         `outsider` (funds always return to the exact locking wallet).
     * @dev Refunds are deliberately never pausable; held slices are excluded
     *      by the vault. Skips escrows with nothing refundable.
     */
    function refundEscrow(uint256 escrowIdx) external {
        uint256 count = ghostEscrowIds.length;
        if (count == 0) return;
        uint256 escrowId = ghostEscrowIds[escrowIdx % count];
        uint256 remaining = escrow.remainingOf(escrowId);
        if (remaining == 0) return;
        EscrowSnapshot memory rec = _escrowSnapshot(escrowId);
        uint256 eligibleAt = rec.lockedAt + escrow.LOCK_TIMEOUT();
        if (block.timestamp < eligibleAt) {
            vm.warp(eligibleAt + 1); // refund unlocks after LOCK_TIMEOUT
        }
        vm.prank(outsider); // permissionless by design
        escrow.refund(escrowId);
        ghostTotalRefunded += remaining;
    }

    /**
     * @notice Places an owner dispute hold on an escrow's unclaimed remainder
     *         through Settlement.placeDisputeHold (onlyOwner).
     * @dev Skips escrows with an active hold (v1 skeleton policy: one hold per
     *      escrow), escrows outside the Active/Settled states, and empty
     *      remainders. Held wei stays inside the vault, so conservation
     *      assertions read the live escrow counters; no hold ghost is needed.
     */
    function placeHold(uint256 escrowIdx, uint256 amountSeed) external {
        uint256 count = ghostEscrowIds.length;
        if (count == 0) return;
        uint256 escrowId = ghostEscrowIds[escrowIdx % count];
        EscrowSnapshot memory rec = _escrowSnapshot(escrowId);
        if (rec.activeDisputeRef != bytes32(0)) return;
        if (rec.state != EscrowVault.EscrowState.Active && rec.state != EscrowVault.EscrowState.Settled)
        {
            return;
        }
        uint256 remaining = rec.amountWei - rec.claimedTotalWei - rec.refundedWei - rec.heldWei;
        if (remaining == 0) return;
        uint256 amount = _bound(amountSeed, 1, remaining);
        vm.prank(owner); // Settlement.placeDisputeHold is onlyOwner
        settlement.placeDisputeHold(escrowId, amount, disputeRefFor(escrowId));
    }

    /**
     * @notice Releases the handler-placed dispute hold back to the refundable
     *         remainder through Settlement.releaseDisputeHold (onlyOwner).
     * @dev The dispute reference is deterministic per escrow (disputeRefFor);
     *      holds not placed by this handler (impossible in this campaign) are
     *      skipped defensively.
     */
    function releaseHold(uint256 escrowIdx) external {
        uint256 count = ghostEscrowIds.length;
        if (count == 0) return;
        uint256 escrowId = ghostEscrowIds[escrowIdx % count];
        EscrowSnapshot memory rec = _escrowSnapshot(escrowId);
        bytes32 ref = disputeRefFor(escrowId);
        if (rec.activeDisputeRef != ref) return; // no hold, or not placed here
        vm.prank(owner); // Settlement.releaseDisputeHold is onlyOwner
        settlement.releaseDisputeHold(escrowId, ref);
    }

    // ------------------------------------------------------------------
    // Actions: staking
    // ------------------------------------------------------------------

    /**
     * @notice Locks or upgrades a provider's stake to the bounded tier, paying
     *         exactly the tier difference (ProviderStaking.lock semantics).
     * @dev Skips only while an unbond is open on a STILL-BONDED stake (that is
     *      the one state where lock() reverts Staking__UnbondPending). After a
     *      completed withdrawal the stake is zero and the stale timestamp is
     *      only the withdrawn marker, which the next lock() clears — so a
     *      re-lock under the same identity is a valid campaign action.
     * @dev For live records (Registered/Active/Suspended) the tier is lifted to
     *      the strictest floor the provider's currently held roles need,
     *      mirroring the lift in registerProvider, so a handler-driven stake
     *      never leaves a live provider below one of its own role floors.
     *      ProviderStaking.lock itself is role-agnostic; the registry owns the
     *      role-floor coupling.
     */
    function stake(uint8 providerIdx, uint8 tierSeed) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        if (staking.stakeOf(provider) != 0 && staking.unbondEligibleAt(provider) != 0) return;
        uint8 tier = uint8(_bound(tierSeed, 0, 3));
        ProviderRegistry.ProviderState state = registry.stateOf(provider);
        if (state != ProviderRegistry.ProviderState.None && state != ProviderRegistry.ProviderState.Deregistered) {
            uint8 neededTier = _neededTierForRoles(registry.rolesOf(provider));
            if (tier < neededTier) tier = neededTier; // lift to the strictest held-role floor
        }
        uint256 required = StarsConfig.tierStake(tier);
        uint256 current = staking.stakeOf(provider);
        if (required <= current) return; // lock() only moves stakes up
        uint256 cost = required - current;
        if (provider.balance < cost) return;
        vm.prank(provider);
        staking.lock{value: cost}(tier);
        ghostStaked[provider] += cost;
        _trackProvider(provider);
    }

    /**
     * @notice Starts the two-step unbonding for a staked provider.
     * @dev Skips unstaked providers and providers with an already pending unbond.
     */
    function initiateUnbonding(uint8 providerIdx) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        if (staking.stakeOf(provider) == 0) return;
        if (staking.unbondEligibleAt(provider) != 0) return;
        vm.prank(provider);
        staking.initiateUnbonding();
    }

    /**
     * @notice Withdraws a provider's full stake after the unbonding delay:
     *         warps past unbondEligibleAt when needed, then withdraws.
     * @dev Skips providers without a pending unbond or with nothing staked.
     */
    function withdraw(uint8 providerIdx) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        uint256 eligibleAt = staking.unbondEligibleAt(provider);
        if (eligibleAt == 0) return;
        uint256 amount = staking.stakeOf(provider);
        if (amount == 0) return;
        if (block.timestamp < eligibleAt) {
            vm.warp(eligibleAt + 1); // withdrawal unlocks after UNBOND_DELAY
        }
        vm.prank(provider);
        staking.withdraw();
        ghostStaked[provider] -= amount; // full stake leaves; -> 0
    }

    // ------------------------------------------------------------------
    // Actions: registry lifecycle
    // ------------------------------------------------------------------

    /**
     * @notice Registers a fresh provider end-to-end: stakes inline when the
     *         current stake is below the chosen tier's requirement (the tier is
     *         lifted to the role floor the chosen roles need), then registers.
     * @dev Skips already-registered providers. A staked-then-withdrawn
     *      unregistered actor CAN register here: after withdraw() the stake is
     *      zero and the leftover unbond timestamp is only the withdrawn marker,
     *      which the inline lock() clears. The skip therefore fires only while
     *      an unbond is open on a still-bonded stake. Registration leaves the
     *      provider in the Registered state; activateProvider() is a separate
     *      action.
     */
    function registerProvider(uint8 providerIdx, uint8 rolesSeed, uint8 tierSeed) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        if (registry.stateOf(provider) != ProviderRegistry.ProviderState.None) return;
        uint8 roles = uint8(_bound(rolesSeed, 1, 7));
        uint8 tier = uint8(_bound(tierSeed, 0, 3));
        uint8 neededTier = _neededTierForRoles(roles);
        if (tier < neededTier) tier = neededTier; // lift to the strictest role floor
        uint256 target = StarsConfig.tierStake(tier);
        uint256 current = staking.stakeOf(provider);
        if (current < target) {
            if (staking.stakeOf(provider) != 0 && staking.unbondEligibleAt(provider) != 0) return; // lock() would revert
            uint256 cost = target - current;
            if (provider.balance < cost) return;
            vm.prank(provider);
            staking.lock{value: cost}(tier);
            ghostStaked[provider] += cost;
        }
        vm.prank(provider);
        registry.register(roles, keccak256(abi.encodePacked("stars-handler-endpoint-", provider)));
        _trackProvider(provider);
    }

    /**
     * @notice Activates a Registered provider (Registered -> Active).
     * @dev Skips non-Registered providers and providers whose current stake no
     *      longer covers the role floors (activation re-checks them).
     */
    function activateProvider(uint8 providerIdx) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        if (registry.stateOf(provider) != ProviderRegistry.ProviderState.Registered) return;
        uint8 neededTier = _neededTierForRoles(registry.rolesOf(provider));
        if (staking.stakeOf(provider) < StarsConfig.tierStake(neededTier)) return;
        vm.prank(provider);
        registry.activate();
    }

    /**
     * @notice Replaces a live provider's role bitmap with one whose floors are
     *         covered by the current stake (removing flags is always free).
     * @dev Skips unregistered/deregistered providers and providers with no
     *      stake at all (no role flag could be kept).
     */
    function updateRoles(uint8 providerIdx, uint8 rolesSeed) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        ProviderRegistry.ProviderState state = registry.stateOf(provider);
        if (state == ProviderRegistry.ProviderState.None || state == ProviderRegistry.ProviderState.Deregistered)
        {
            return;
        }
        uint256 currentStake = staking.stakeOf(provider);
        uint8 maxRoles = 0;
        if (currentStake >= StarsConfig.TIER_PROFESSIONAL_STAKE) {
            maxRoles = 7; // entry | middle | exit
        } else if (currentStake >= StarsConfig.TIER_VERIFIED_STAKE) {
            maxRoles = 3; // entry | middle
        } else if (currentStake >= StarsConfig.TIER_STARTER_STAKE) {
            maxRoles = 1; // entry only
        }
        if (maxRoles == 0) return; // no stake: no flag can be kept
        uint8 roles = uint8(_bound(rolesSeed, 1, maxRoles));
        vm.prank(provider);
        registry.updateRoles(roles);
    }

    /**
     * @notice Suspends an Active or Registered provider (owner action).
     * @dev ProviderRegistry.suspend is onlyOwner; skips providers in other states.
     */
    function suspendProvider(uint8 providerIdx) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        ProviderRegistry.ProviderState state = registry.stateOf(provider);
        if (state != ProviderRegistry.ProviderState.Active && state != ProviderRegistry.ProviderState.Registered)
        {
            return;
        }
        vm.prank(owner); // registry.suspend is onlyOwner
        registry.suspend(provider, keccak256("stars-handler-suspension-cause"));
    }

    /**
     * @notice Reinstates a Suspended provider (owner action).
     * @dev ProviderRegistry.reinstate is onlyOwner; skips non-Suspended providers.
     */
    function reinstateProvider(uint8 providerIdx) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        if (registry.stateOf(provider) != ProviderRegistry.ProviderState.Suspended) return;
        vm.prank(owner); // registry.reinstate is onlyOwner
        registry.reinstate(provider);
    }

    /**
     * @notice Deregisters a provider (terminal) once its stake unbonding has
     *         completed (ProviderRegistry.deregister requires
     *         staking.unbondingCompleted when staking is wired).
     * @dev Skips unregistered/deregistered providers and providers whose stake
     *      is still bonded. Marks ghostDeregistered on success.
     */
    function deregisterProvider(uint8 providerIdx) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        ProviderRegistry.ProviderState state = registry.stateOf(provider);
        if (state == ProviderRegistry.ProviderState.None || state == ProviderRegistry.ProviderState.Deregistered)
        {
            return;
        }
        if (!staking.unbondingCompleted(provider)) return;
        vm.prank(provider);
        registry.deregister();
        ghostDeregistered[provider] = true;
    }

    // ------------------------------------------------------------------
    // Actions: rewards
    // ------------------------------------------------------------------

    /**
     * @notice Pulls an actor's entire booked RewardsDistributor balance
     *         (providers and pools alike; pull-based claim()).
     * @dev Skips actors with nothing claimable. Books ghostTotalClaimed and
     *      the per-actor ghostClaimed on success.
     */
    function claimRewards(uint8 actorIdx) external {
        address actor = claimActors[_bound(actorIdx, 0, claimActors.length - 1)];
        uint256 amount = rewards.claimableOf(actor);
        if (amount == 0) return;
        vm.prank(actor);
        rewards.claim();
        ghostTotalClaimed += amount;
        ghostClaimed[actor] += amount;
    }

    // ------------------------------------------------------------------
    // Actions: governance parameters
    // ------------------------------------------------------------------

    /**
     * @notice Queues a bounded parameter change as the owner
     *         (StarsGovernor.setParameter is onlyOwner).
     * @dev Keys are derived deterministically from keySeed (paramKey), so
     *      executeParam can address the same key. Re-queueing a key replaces
     *      the pending change and refreshes its ghost maturity. Parameters are
     *      inert in this contract generation (consumers read StarsConfig
     *      constants), so any bounded value is safe.
     */
    function queueParam(bytes32 keySeed, uint256 valueSeed) external {
        bytes32 key = paramKey(keySeed);
        uint256 value = _bound(valueSeed, 0, MAX_PARAM_VALUE);
        vm.prank(owner); // governor.setParameter is onlyOwner
        governor.setParameter(key, value);
        uint256 executableAt = block.timestamp + governor.PARAM_CHANGE_DELAY();
        uint256 len = ghostParamKeys.length;
        for (uint256 i = 0; i < len; ++i) {
            if (ghostParamKeys[i] == key) {
                ghostParamExecutableAt[key] = executableAt;
                return;
            }
        }
        ghostParamKeys.push(key);
        ghostParamExecutableAt[key] = executableAt;
    }

    /**
     * @notice Executes a matured parameter change: warps past the governor
     *         delay when needed, then executes permissionlessly.
     * @dev Skips keys never queued by this handler (StarsGovernor._pending is
     *      private, so queue maturity is ghost-tracked). Mirrors the live
     *      parameter version into ghostParamVersion on success.
     */
    function executeParam(bytes32 keySeed) external {
        bytes32 key = paramKey(keySeed);
        uint256 executableAt = ghostParamExecutableAt[key];
        if (executableAt == 0) return; // nothing queued by this handler
        if (block.timestamp < executableAt) {
            vm.warp(executableAt + 1); // mature the pending change
        }
        governor.executeParameter(key); // permissionless once matured
        ghostParamExecutableAt[key] = 0;
        ghostParamVersion[key] = governor.getParameterVersion(key);
    }

    // ------------------------------------------------------------------
    // Actions: time
    // ------------------------------------------------------------------

    /**
     * @notice Moves the clock FORWARD only, by a bounded delta of at most
     *         MAX_WARP_DELTA (2 days). Backward warps are forbidden so time
     *         only ever advances across the campaign.
     */
    function warp(uint256 deltaSeed) external {
        vm.warp(block.timestamp + _bound(deltaSeed, 1, MAX_WARP_DELTA));
    }

    // ------------------------------------------------------------------
    // Key derivation helpers (public so tests can recompute the same keys)
    // ------------------------------------------------------------------

    /// @notice Ghost key for the (session, provider) settle-once pair.
    function settleKey(bytes32 sessionId, address provider) public pure returns (bytes32) {
        return keccak256(abi.encode(sessionId, provider));
    }

    /// @notice Deterministic dispute reference per escrow (holds are always
    ///         resolvable without extra ghost bookkeeping).
    function disputeRefFor(uint256 escrowId) public pure returns (bytes32) {
        return keccak256(abi.encode("stars-handler-dispute", escrowId));
    }

    /// @notice Deterministic parameter key derivation shared by queueParam and
    ///         executeParam.
    function paramKey(bytes32 keySeed) public pure returns (bytes32) {
        return keccak256(abi.encode("stars-handler-param", keySeed));
    }

    // ------------------------------------------------------------------
    // Internal helpers
    // ------------------------------------------------------------------

    /**
     * @return rec The escrow record as visible through the automatic getter.
     * @dev ADAPTATION: escrows() omits the static address[3] `providers`
     *      member, so the getter returns a 12-value tuple (state, exists,
     *      client, circuitHash, quoteHash, amountWei, lockedAt,
     *      claimedTotalWei, paidOutWei, refundedWei, heldWei,
     *      activeDisputeRef); `exists` and `quoteHash` are unused here.
     */
    function _escrowSnapshot(uint256 escrowId) internal view returns (EscrowSnapshot memory rec) {
        (
            rec.state,
            ,
            rec.client,
            rec.circuitHash,
            ,
            rec.amountWei,
            rec.lockedAt,
            rec.claimedTotalWei,
            rec.paidOutWei,
            rec.refundedWei,
            rec.heldWei,
            rec.activeDisputeRef
        ) = escrow.escrows(escrowId);
    }

    /**
     * @return b The batch record (all fields are getter-visible; receiptsRoot
     *         and totalWei are unused here).
     */
    function _batchSnapshot(bytes32 batchId) internal view returns (BatchSnapshot memory b) {
        (
            b.provider,
            ,
            ,
            b.payoutWei,
            b.providerWei,
            b.treasuryWei,
            b.validatorWei,
            b.securityWei,
            b.ecosystemWei,
            b.settledAt,
            b.finalized
        ) = settlement.batches(batchId);
    }

    /// @dev Seeds the per-provider stake ghost from the live staking contract.
    function _seedStake(address provider) internal {
        uint256 currentStake = staking.stakeOf(provider);
        ghostStaked[provider] = currentStake;
        if (currentStake != 0) {
            _trackProvider(provider);
        }
    }

    /// @dev Adds a provider to ghostProviders exactly once (bounded scan).
    function _trackProvider(address provider) internal {
        uint256 len = ghostProviders.length;
        for (uint256 i = 0; i < len; ++i) {
            if (ghostProviders[i] == provider) return;
        }
        ghostProviders.push(provider);
    }

    /// @return The highest tier index whose stake floor the role bitmap needs
    ///         (ENTRY <= Starter, MIDDLE <= Verified, EXIT <= Professional).
    function _neededTierForRoles(uint8 roles) internal pure returns (uint8) {
        if ((roles & StarsConfig.ROLE_EXIT) != 0) return StarsConfig.TIER_PROFESSIONAL;
        if ((roles & StarsConfig.ROLE_MIDDLE) != 0) return StarsConfig.TIER_VERIFIED;
        return StarsConfig.TIER_STARTER;
    }
}
