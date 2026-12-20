// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {StdUtils} from "forge-std/StdUtils.sol";
import {Vm} from "forge-std/Vm.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ReentrancyGuard} from "../src/common/ReentrancyGuard.sol";
import {RewardsDistributor} from "../src/rewards/RewardsDistributor.sol";
import {Treasury} from "../src/treasury/Treasury.sol";

/**
 * @title ReentrantWithdrawer — treasury payout recipient that re-enters on receipt.
 * @notice Every native transfer it receives triggers three re-entry probes against
 *         the Treasury frame that is paying it: (1) executeWithdrawal on the
 *         withdrawal the handler armed (setTarget), (2) a zero-value transfer back
 *         into Treasury.receive(), and (3) the fee-share bridge claimFeeShare ->
 *         RewardsDistributor.claim (which must land back in the guarded treasury
 *         receive or find nothing booked). Each probe records whether it was
 *         blocked by the reentrancy guard, blocked by another check, or SUCCEEDED.
 * @dev A success in any counter is a conservation finding: the campaign asserts
 *      every success counter stays zero (invariant_reentrancyBlocked).
 */
contract ReentrantWithdrawer {
    Treasury public immutable treasury;
    RewardsDistributor public immutable rewards;

    /// @notice Withdrawal id re-entered on the next receipt (0 disables the probe).
    uint256 public targetId;

    uint256 public executeAttempts;
    uint256 public executeGuardBlocks;
    uint256 public executeOtherBlocks;
    uint256 public executeSuccesses;

    uint256 public receiveAttempts;
    uint256 public receiveBlocks;
    uint256 public receiveSuccesses;

    uint256 public bridgeAttempts;
    uint256 public bridgeGuardBlocks;
    uint256 public bridgeOtherBlocks;
    uint256 public bridgeSuccesses;

    constructor(Treasury treasury_, RewardsDistributor rewards_) {
        treasury = treasury_;
        rewards = rewards_;
    }

    function setTarget(uint256 id) external {
        targetId = id;
    }

    receive() external payable {
        if (targetId != 0) {
            executeAttempts += 1;
            try treasury.executeWithdrawal(targetId) {
                executeSuccesses += 1;
            } catch (bytes memory reason) {
                bytes4 selector = bytes4(reason);
                if (selector == ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector) {
                    executeGuardBlocks += 1;
                } else {
                    executeOtherBlocks += 1;
                }
            }
        }

        // Re-entering the guarded receive() must fail while the payout frame is open.
        receiveAttempts += 1;
        (bool ok,) = address(treasury).call{value: 0}("");
        if (ok) {
            receiveSuccesses += 1;
        } else {
            receiveBlocks += 1;
        }

        // Re-entering the fee-share bridge (claimFeeShare -> distributor.claim)
        // while inside the treasury frame must fail on the distributor guard.
        bridgeAttempts += 1;
        try treasury.claimFeeShare(address(rewards)) {
            bridgeSuccesses += 1;
        } catch (bytes memory reason) {
            bytes4 selector = bytes4(reason);
            if (selector == ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector) {
                bridgeGuardBlocks += 1;
            } else {
                bridgeOtherBlocks += 1;
            }
        }
    }
}

/**
 * @title ReentrantClaimer — rewards claimant that re-enters on receipt.
 * @notice Wired as the ECOSYSTEM fee-share pool by the campaign. Every native
 *         transfer it receives triggers two re-entry probes against the
 *         RewardsDistributor frame that is paying it: (1) claim() again and
 *         (2) the fee-share bridge Treasury.claimFeeShare -> distributor.claim.
 * @dev A success in any counter is a double-claim finding; the campaign asserts
 *      every success counter stays zero (invariant_reentrancyBlocked).
 */
contract ReentrantClaimer {
    RewardsDistributor public immutable rewards;
    Treasury public immutable treasury;

    uint256 public claimAttempts;
    uint256 public claimGuardBlocks;
    uint256 public claimOtherBlocks;
    uint256 public claimSuccesses;

    uint256 public bridgeAttempts;
    uint256 public bridgeGuardBlocks;
    uint256 public bridgeOtherBlocks;
    uint256 public bridgeSuccesses;

    constructor(RewardsDistributor rewards_, Treasury treasury_) {
        rewards = rewards_;
        treasury = treasury_;
    }

    receive() external payable {
        claimAttempts += 1;
        try rewards.claim() {
            claimSuccesses += 1;
        } catch (bytes memory reason) {
            bytes4 selector = bytes4(reason);
            if (selector == ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector) {
                claimGuardBlocks += 1;
            } else {
                claimOtherBlocks += 1;
            }
        }

        bridgeAttempts += 1;
        try treasury.claimFeeShare(address(rewards)) {
            bridgeSuccesses += 1;
        } catch (bytes memory reason) {
            bytes4 selector = bytes4(reason);
            if (selector == ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector) {
                bridgeGuardBlocks += 1;
            } else {
                bridgeOtherBlocks += 1;
            }
        }
    }
}

/**
 * @title TreasuryRewardsHandler — ghost-variable handler for the Treasury /
 *        RewardsDistributor invariant campaign.
 * @notice Wraps a Treasury wired as the CATEGORY_TREASURY pool of a
 *         RewardsDistributor (the Deploy.s.sol / StarsFixture wiring) and exposes
 *         bounded, pre-checked actions for forge's invariant fuzzer
 *         (`targetContract(address(handler))` in TreasuryRewardsInvariant.setUp).
 *
 * @dev PLAIN CONTRACT BY DESIGN (StarsSystemHandler pattern): inherits only
 *      StdUtils (bounding) and declares its own Vm constant, so forge never
 *      collects it as a test suite.
 *
 * @dev GHOST DISCIPLINE: ghosts are written ONLY after the corresponding external
 *      call succeeds, inside the same handler frame, so an unexpected revert
 *      rolls the ghosts back with the live state. The only try/catch blocks are
 *      the three DELIBERATE probes whose purpose is to attempt a forbidden
 *      transition (batch replay, (session, role) replay, unauthorized call); each
 *      probe records success/block counters and the campaign asserts the success
 *      counters stay zero — nothing is swallowed silently.
 *
 * @dev INPUT BOUNDING (campaign rule): every fuzzed scalar is bounded through
 *      StdUtils._bound (the vendored forge-std Vm interface declares no `bound`
 *      cheatcode — same adaptation as StarsFixture.boundAmount). Two actions use
 *      `vm.assume` for reachability filters that would otherwise be silent no-ops:
 *      executeWithdrawal discards picks that are not yet mature, and claimRewards
 *      discards picks with nothing booked (foundry.toml [invariant]
 *      fail_on_revert = false discards the reverted handler call). Every other
 *      closed path is skipped with an explicit pre-check.
 *
 * @dev ACTOR MODEL:
 *         - recipients  = [recA, recB, ReentrantWithdrawer, recC] — every
 *           address a queued treasury withdrawal can pay.
 *         - providers   = [pEntry, pMiddle, pExit, outsider] — every account a
 *           credited batch can book a provider share for.
 *         - pools       = [treasury, validatorPool, securityPool,
 *           ReentrantClaimer] — the four wired fee-share pools.
 *         - claimActors = providers + [validatorPool, securityPool,
 *           ReentrantClaimer]. The treasury never calls claim() directly: it pulls
 *           its share through Treasury.claimFeeShare (the real Deploy wiring path).
 *         - permissionlessCallers = [owner, outsider, funder] — callers for the
 *           permissionless executeWithdrawal / claimFeeShare triggers.
 *         - valueActors  = every non-contract-deployed address that can hold STV
 *           in this campaign (the two custody contracts are summed separately by
 *           the invariant).
 *
 * @dev TIMESTAMP NOTE (via_ir): every timestamp the handler records is read
 *      AFTER the external call it annotates, from storage-backed values, so
 *      rematerialization around vm.warp cannot skew a recorded checkpoint.
 *
 * @dev Status: PROPOSED test scaffolding (SPEC-CAN.md §0). Not audited.
 */
contract TreasuryRewardsHandler is StdUtils {
    // ------------------------------------------------------------------
    // Cheatcode interface (plain contract: no Test inheritance)
    // ------------------------------------------------------------------

    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    // ------------------------------------------------------------------
    // Deployed system (construction-fixed)
    // ------------------------------------------------------------------

    Treasury public immutable treasury;
    RewardsDistributor public immutable rewards;
    ReentrantWithdrawer public immutable reentrantRecipient;
    ReentrantClaimer public immutable reentrantPool;

    address public immutable owner;
    address public immutable settlement;
    address public immutable funder;
    address public immutable outsider;

    /// @notice Withdrawal recipients: [recA, recB, ReentrantWithdrawer, recC].
    address[4] public recipients;
    /// @notice Creditable providers: [pEntry, pMiddle, pExit, outsider].
    address[4] public providers;
    /// @notice Wired fee-share pools: [treasury, validatorPool, securityPool, ReentrantClaimer].
    address[4] public pools;
    /// @notice Every account that can call RewardsDistributor.claim() directly.
    address[7] public claimActors;
    /// @notice Permissionless trigger callers: [owner, outsider, funder].
    address[3] public permissionlessCallers;
    /// @notice Every address that can hold STV besides the two custody contracts.
    address[14] public valueActors;

    // ------------------------------------------------------------------
    // Action bounds (keep every action realistic and the campaign reachable)
    // ------------------------------------------------------------------

    uint256 internal constant MIN_WEI = 1;
    uint256 internal constant MAX_DEPOSIT_WEI = 10 ether;
    uint256 internal constant MAX_QUEUE_WEI = 10 ether;
    uint256 internal constant MAX_PAYOUT_WEI = 10 ether;
    uint256 internal constant MAX_WARP_DELTA = 2 days;
    uint256 internal constant MAX_BATCH_ENTRIES = 3;

    // ------------------------------------------------------------------
    // Ghost structs
    // ------------------------------------------------------------------

    /// @notice Handler mirror of Treasury.QueuedWithdrawal plus lifecycle marks.
    struct GhostWithdrawal {
        address to;
        uint256 amountWei;
        uint256 queuedAt;
        uint256 executableAfter;
        bool canceled;
        bool executed;
        uint256 executedAt;
    }

    /// @notice One release checkpoint per beneficiary (time, cumulative wei paid).
    struct ReleasePoint {
        uint256 at;
        uint256 cumulativeWei;
    }

    /// @notice Candidate fee split of one payout (mirrors Settlement.splitAmounts).
    struct Split {
        uint256 providerWei;
        uint256 treasuryWei;
        uint256 validatorWei;
        uint256 securityWei;
        uint256 ecosystemWei;
    }

    // ------------------------------------------------------------------
    // Ghost state — treasury
    // ------------------------------------------------------------------

    /// @notice withdrawalId -> ghost record (seeded from the live record).
    mapping(uint256 => GhostWithdrawal) public ghostWithdrawal;
    /// @notice Every withdrawal id ever queued through the handler (owner path).
    uint256[] public ghostWithdrawalIds;
    /// @notice Sum of funder deposits that landed through Treasury.receive().
    uint256 public ghostDirectDeposits;
    /// @notice Sum of fee-share pulls that landed through Treasury.receive().
    uint256 public ghostFeeSharePulled;
    /// @notice Sum of executed withdrawal amounts.
    uint256 public ghostExecutedTotal;
    /// @notice Sum of canceled withdrawal amounts.
    uint256 public ghostCanceledTotal;
    /// @notice recipient -> wei actually paid out by executed withdrawals.
    mapping(address => uint256) public ghostPaidTo;
    /// @notice recipient -> wei ever queued for it.
    mapping(address => uint256) public ghostQueuedFor;
    /// @notice recipient -> wei of its queued withdrawals that were canceled.
    mapping(address => uint256) public ghostCanceledFor;
    /// @notice recipient -> release checkpoints (one per executed payout).
    mapping(address => ReleasePoint[]) public ghostReleaseHistory;
    /// @notice Executions that landed exactly on the unlock boundary.
    uint256 public ghostBoundaryExecutes;
    /// @notice Executions triggered by a non-owner (permissionless path).
    uint256 public ghostPermissionlessExecutes;

    // ------------------------------------------------------------------
    // Ghost state — rewards distributor
    // ------------------------------------------------------------------

    /// @notice Sum of funder transfers that funded the distributor pool.
    uint256 public ghostPoolFunded;
    /// @notice Sum of booked shares at creditBatch (== sum of funded payouts).
    uint256 public ghostCreditedTotal;
    /// @notice Sum of claim() payouts plus fee-share pulls.
    uint256 public ghostClaimedTotal;
    /// @notice account -> wei booked for it at creditBatch.
    mapping(address => uint256) public ghostCredited;
    /// @notice account -> wei pulled out through claim() / claimFeeShare().
    mapping(address => uint256) public ghostClaimed;
    /// @notice Every batch id the handler credited (fresh per call).
    bytes32[] public ghostBatchIds;
    /// @notice batchId -> successful handler credits (always exactly one).
    mapping(bytes32 => uint256) public ghostBatchCount;
    /// @notice keccak(sessionId, roleBit) of every (session, role) pair credited.
    bytes32[] public ghostSessionRoleKeys;
    /// @notice Session ids parallel to ghostSessionRoleKeys.
    bytes32[] public ghostSessionIds;
    /// @notice Role bits parallel to ghostSessionRoleKeys.
    uint8[] public ghostRoleBits;
    /// @notice keccak(sessionId, roleBit) -> successful handler credits.
    mapping(bytes32 => uint256) public ghostSessionRoleCount;

    // ------------------------------------------------------------------
    // Ghost state — probes (every success counter must stay zero)
    // ------------------------------------------------------------------

    uint256 public ghostBatchReplayAttempts;
    uint256 public ghostBatchReplayBlocks;
    uint256 public ghostBatchReplaySuccesses;

    uint256 public ghostSessionReplayAttempts;
    uint256 public ghostSessionReplayBlocks;
    uint256 public ghostSessionReplaySuccesses;

    uint256 public ghostUnauthorizedAttempts;
    uint256 public ghostUnauthorizedBlocks;
    uint256 public ghostUnauthorizedSuccesses;

    /// @notice Value transfers that unexpectedly failed (must stay zero).
    uint256 public ghostUnexpectedFailures;

    /// @notice Freshness counter for batch ids and session ids (never repeated).
    uint256 public ghostSalt;

    // ------------------------------------------------------------------
    // Ghost array lengths (public array getters are element-indexed only)
    // ------------------------------------------------------------------

    function ghostWithdrawalIdsLength() external view returns (uint256) {
        return ghostWithdrawalIds.length;
    }

    function ghostBatchIdsLength() external view returns (uint256) {
        return ghostBatchIds.length;
    }

    function ghostSessionRoleKeysLength() external view returns (uint256) {
        return ghostSessionRoleKeys.length;
    }

    function ghostReleaseHistoryLength(address recipient) external view returns (uint256) {
        return ghostReleaseHistory[recipient].length;
    }

    function valueActorsLength() external view returns (uint256) {
        return valueActors.length;
    }

    function claimActorsLength() external view returns (uint256) {
        return claimActors.length;
    }

    // ------------------------------------------------------------------
    // Construction
    // ------------------------------------------------------------------

    constructor(
        address treasury_,
        address rewards_,
        address owner_,
        address settlement_,
        address funder_,
        address outsider_,
        address recA_,
        address recB_,
        address recC_,
        address pEntry_,
        address pMiddle_,
        address pExit_,
        address validatorPool_,
        address securityPool_
    ) {
        treasury = Treasury(payable(treasury_));
        rewards = RewardsDistributor(payable(rewards_));
        owner = owner_;
        settlement = settlement_;
        funder = funder_;
        outsider = outsider_;

        reentrantRecipient = new ReentrantWithdrawer(treasury, rewards);
        reentrantPool = new ReentrantClaimer(rewards, treasury);

        recipients = [recA_, recB_, address(reentrantRecipient), recC_];
        providers = [pEntry_, pMiddle_, pExit_, outsider_];
        pools = [treasury_, validatorPool_, securityPool_, address(reentrantPool)];
        claimActors = [pEntry_, pMiddle_, pExit_, outsider_, validatorPool_, securityPool_, address(reentrantPool)];
        permissionlessCallers = [owner_, outsider_, funder_];
        valueActors = [
            funder_,
            owner_,
            settlement_,
            outsider_,
            recA_,
            recB_,
            recC_,
            address(reentrantRecipient),
            pEntry_,
            pMiddle_,
            pExit_,
            validatorPool_,
            securityPool_,
            address(reentrantPool)
        ];
    }

    // ------------------------------------------------------------------
    // Actions: treasury deposits
    // ------------------------------------------------------------------

    /**
     * @notice Funds the treasury through receive() from the fixed funder so
     *         totalDepositedWei and the native balance stay in sync.
     * @dev Skips when the funder cannot cover the bounded amount.
     */
    function deposit(uint256 amountSeed) external {
        uint256 amount = _bound(amountSeed, MIN_WEI, MAX_DEPOSIT_WEI);
        if (funder.balance < amount) return;
        vm.prank(funder);
        (bool ok,) = address(treasury).call{value: amount}("");
        if (!ok) {
            ghostUnexpectedFailures += 1;
            return;
        }
        ghostDirectDeposits += amount;
    }

    // ------------------------------------------------------------------
    // Actions: timelock-lite withdrawals
    // ------------------------------------------------------------------

    /**
     * @notice Queues a withdrawal as the owner for a bounded recipient/amount.
     * @dev Mirrors the live record into the ghost AFTER the queue succeeds.
     */
    function requestWithdrawal(uint8 recipientIdx, uint256 amountSeed) external {
        address to = recipients[_bound(recipientIdx, 0, recipients.length - 1)];
        uint256 amount = _bound(amountSeed, MIN_WEI, MAX_QUEUE_WEI);
        uint256 id = treasury.nextWithdrawalId();
        uint256 queuedAt = block.timestamp;
        vm.prank(owner);
        treasury.requestWithdrawal(to, amount);
        (, uint256 liveAmount, uint256 executableAfter,) = treasury.withdrawals(id);
        ghostWithdrawal[id] = GhostWithdrawal({
            to: to,
            amountWei: liveAmount,
            queuedAt: queuedAt,
            executableAfter: executableAfter,
            canceled: false,
            executed: false,
            executedAt: 0
        });
        ghostWithdrawalIds.push(id);
        ghostQueuedFor[to] += liveAmount;
    }

    /**
     * @notice Cancels a still-Queued withdrawal as the owner.
     * @dev Skips already-resolved ids (cancelWithdrawal would revert).
     */
    function cancelWithdrawal(uint256 idIdx) external {
        uint256 id = _pickWithdrawal(idIdx);
        if (id == 0) return;
        GhostWithdrawal storage g = ghostWithdrawal[id];
        if (g.canceled || g.executed) return;
        vm.prank(owner);
        treasury.cancelWithdrawal(id);
        g.canceled = true;
        ghostCanceledTotal += g.amountWei;
        ghostCanceledFor[g.to] += g.amountWei;
    }

    /**
     * @notice Executes a matured withdrawal permissionlessly.
     * @dev REACHABILITY FILTER: pre-maturity picks are discarded with vm.assume
     *      (the fuzzer then spends its budget on executable withdrawals). Skips
     *      when the treasury cannot cover the payout — that state is a real
     *      Treasury__TransferFailed path covered by the stateless fuzz tests.
     */
    function executeWithdrawal(uint256 idIdx, uint8 callerIdx) external {
        uint256 id = _pickWithdrawal(idIdx);
        if (id == 0) return;
        GhostWithdrawal storage g = ghostWithdrawal[id];
        if (g.canceled || g.executed) return;
        vm.assume(block.timestamp >= g.executableAfter);
        if (address(treasury).balance < g.amountWei) return;
        _execute(id, callerIdx);
    }

    /**
     * @notice Executes a withdrawal exactly on its unlock boundary: warps FORWARD
     *         to `executableAfter` when the clock is still behind it, then executes.
     * @dev Exercises the documented inclusive boundary rule
     *      (`block.timestamp < executableAfter` is the only too-early guard).
     */
    function executeWithdrawalAtBoundary(uint256 idIdx, uint8 callerIdx) external {
        uint256 id = _pickWithdrawal(idIdx);
        if (id == 0) return;
        GhostWithdrawal storage g = ghostWithdrawal[id];
        if (g.canceled || g.executed) return;
        if (address(treasury).balance < g.amountWei) return;
        if (block.timestamp < g.executableAfter) {
            vm.warp(g.executableAfter); // never warps backward
        }
        _execute(id, callerIdx);
    }

    /**
     * @notice Moves the clock FORWARD only, by a bounded delta of at most
     *         MAX_WARP_DELTA (2 days). Backward warps are forbidden so the
     *         withdrawal schedule can only ever move forward in time.
     */
    function warp(uint256 deltaSeed) external {
        vm.warp(block.timestamp + _bound(deltaSeed, 1, MAX_WARP_DELTA));
    }

    // ------------------------------------------------------------------
    // Actions: rewards distributor
    // ------------------------------------------------------------------

    /**
     * @notice Funds the distributor pool with a bounded surplus transfer (the
     *         distributor keeps no deposit accounting, only claimable balances).
     */
    function fundRewardsPool(uint256 amountSeed) external {
        uint256 amount = _bound(amountSeed, MIN_WEI, MAX_PAYOUT_WEI);
        if (funder.balance < amount) return;
        vm.prank(funder);
        (bool ok,) = address(rewards).call{value: amount}("");
        if (!ok) {
            ghostUnexpectedFailures += 1;
            return;
        }
        ghostPoolFunded += amount;
    }

    /**
     * @notice Mirrors Settlement.finalizeBatch: funds the distributor with the
     *         bounded payout, then books the candidate split (providers 85%,
     *         pools 7/3/3/2, treasury absorbing the rounding residue) as
     *         claimable balances through the wired settlement caller.
     * @dev Batch and session ids derive from ghostSalt, so every credit is a
     *      fresh batch over fresh (session, role) pairs — the replay locks are
     *      probed separately by replayBatchProbe / replaySessionRoleProbe.
     */
    function settleAndCredit(uint8 providerIdx, uint256 payoutSeed, uint256 entryCountSeed) external {
        address provider = providers[_bound(providerIdx, 0, providers.length - 1)];
        uint256 payout = _bound(payoutSeed, MIN_WEI, MAX_PAYOUT_WEI);
        uint256 count = _bound(entryCountSeed, 1, MAX_BATCH_ENTRIES);
        if (funder.balance < payout) return;

        Split memory s = _split(payout);

        // Escrow pays the distributor before Settlement credits the shares.
        vm.prank(funder);
        (bool ok,) = address(rewards).call{value: payout}("");
        if (!ok) {
            ghostUnexpectedFailures += 1;
            return;
        }
        ghostPoolFunded += payout;

        bytes32 batchId = keccak256(abi.encode("stars-tr-batch", ghostSalt));
        bytes32[] memory sessionIds = new bytes32[](count);
        uint8[] memory roleBits = new uint8[](count);
        uint256[] memory providerAmounts = new uint256[](count);
        uint256 perEntry = s.providerWei / count;
        for (uint256 i = 0; i < count; ++i) {
            sessionIds[i] = keccak256(abi.encode("stars-tr-session", ghostSalt, i));
            roleBits[i] = _roleAt(i);
            providerAmounts[i] = (i == count - 1) ? s.providerWei - perEntry * (count - 1) : perEntry;
        }
        ghostSalt += 1;

        vm.prank(settlement);
        rewards.creditBatch(
            batchId,
            provider,
            sessionIds,
            roleBits,
            providerAmounts,
            s.treasuryWei,
            s.validatorWei,
            s.securityWei,
            s.ecosystemWei
        );

        // Ghost updates only after the successful credit above.
        ghostBatchIds.push(batchId);
        ghostBatchCount[batchId] += 1;
        for (uint256 i = 0; i < count; ++i) {
            bytes32 key = sessionRoleKey(sessionIds[i], roleBits[i]);
            ghostSessionRoleKeys.push(key);
            ghostSessionIds.push(sessionIds[i]);
            ghostRoleBits.push(roleBits[i]);
            ghostSessionRoleCount[key] += 1;
        }
        ghostCreditedTotal += payout;
        ghostCredited[provider] += s.providerWei;
        ghostCredited[pools[0]] += s.treasuryWei;
        ghostCredited[pools[1]] += s.validatorWei;
        ghostCredited[pools[2]] += s.securityWei;
        ghostCredited[pools[3]] += s.ecosystemWei;
    }

    /**
     * @notice Pulls the treasury's booked fee share through
     *         Treasury.claimFeeShare (permissionless trigger; the STV can only
     *         land in the treasury).
     * @dev Skips when the treasury has nothing booked (claim would revert
     *      Rewards__NothingToClaim).
     */
    function pullFeeShare(uint8 callerIdx) external {
        uint256 amount = rewards.claimableOf(address(treasury));
        if (amount == 0) return;
        address caller = permissionlessCallers[_bound(callerIdx, 0, permissionlessCallers.length - 1)];
        vm.prank(caller);
        treasury.claimFeeShare(address(rewards));
        ghostFeeSharePulled += amount;
        ghostClaimedTotal += amount;
        ghostClaimed[address(treasury)] += amount;
    }

    /**
     * @notice Pulls an actor's entire booked balance through claim().
     * @dev REACHABILITY FILTER: picks with nothing booked are discarded with
     *      vm.assume. Skips if the pool is under-backed (claim would revert
     *      Rewards__TransferFailed; unreachable while every credit is funded
     *      first — the check is defensive).
     */
    function claimRewards(uint8 actorIdx) external {
        address actor = claimActors[_bound(actorIdx, 0, claimActors.length - 1)];
        uint256 amount = rewards.claimableOf(actor);
        vm.assume(amount > 0);
        if (address(rewards).balance < amount) return;
        vm.prank(actor);
        rewards.claim();
        ghostClaimedTotal += amount;
        ghostClaimed[actor] += amount;
    }

    // ------------------------------------------------------------------
    // Probes (deliberate forbidden transitions; successes must stay zero)
    // ------------------------------------------------------------------

    /**
     * @notice Re-credits an already-credited batch id over a FRESH session as
     *         the settlement: must always revert Rewards__BatchAlreadyCredited.
     */
    function replayBatchProbe(uint256 batchIdx) external {
        uint256 count = ghostBatchIds.length;
        if (count == 0) return;
        bytes32 batchId = ghostBatchIds[batchIdx % count];
        ghostBatchReplayAttempts += 1;
        vm.prank(settlement);
        try rewards.creditBatch(
            batchId,
            providers[0],
            _singleSession(keccak256(abi.encode("stars-tr-replay-session", ghostSalt))),
            _singleRole(uint8(StarsConfig.ROLE_ENTRY)),
            _singleAmount(1),
            0,
            0,
            0,
            0
        ) {
            ghostBatchReplaySuccesses += 1;
        } catch {
            ghostBatchReplayBlocks += 1;
        }
        ghostSalt += 1;
    }

    /**
     * @notice Re-credits an already-credited (session, role) pair under a FRESH
     *         batch id as the settlement: must always revert
     *         Rewards__SessionRoleAlreadyCredited.
     */
    function replaySessionRoleProbe(uint256 keyIdx) external {
        uint256 count = ghostSessionRoleKeys.length;
        if (count == 0) return;
        uint256 idx = keyIdx % count;
        ghostSessionReplayAttempts += 1;
        vm.prank(settlement);
        try rewards.creditBatch(
            keccak256(abi.encode("stars-tr-replay-batch", ghostSalt)),
            providers[0],
            _singleSession(ghostSessionIds[idx]),
            _singleRole(ghostRoleBits[idx]),
            _singleAmount(1),
            0,
            0,
            0,
            0
        ) {
            ghostSessionReplaySuccesses += 1;
        } catch {
            ghostSessionReplayBlocks += 1;
        }
        ghostSalt += 1;
    }

    /**
     * @notice Attempts an unauthorized transition that must revert:
     *         0 = requestWithdrawal as the outsider (onlyOwner),
     *         1 = cancelWithdrawal as the funder (onlyOwner),
     *         2 = creditBatch as the OWNER (onlySettlement — even the owner is
     *             not the settlement),
     *         3 = creditBatch as the outsider (onlySettlement).
     */
    function unauthorizedProbe(uint8 kindSeed) external {
        uint8 kind = uint8(_bound(kindSeed, 0, 3));
        ghostUnauthorizedAttempts += 1;
        if (kind == 0) {
            vm.prank(outsider);
            try treasury.requestWithdrawal(recipients[0], 1) {
                ghostUnauthorizedSuccesses += 1;
            } catch {
                ghostUnauthorizedBlocks += 1;
            }
        } else if (kind == 1) {
            vm.prank(funder);
            try treasury.cancelWithdrawal(1) {
                ghostUnauthorizedSuccesses += 1;
            } catch {
                ghostUnauthorizedBlocks += 1;
            }
        } else if (kind == 2) {
            vm.prank(owner);
            try rewards.creditBatch(
                keccak256(abi.encode("stars-tr-unauthorized", ghostSalt)),
                providers[0],
                _singleSession(keccak256(abi.encode("stars-tr-unauthorized-session", ghostSalt))),
                _singleRole(uint8(StarsConfig.ROLE_ENTRY)),
                _singleAmount(1),
                0,
                0,
                0,
                0
            ) {
                ghostUnauthorizedSuccesses += 1;
            } catch {
                ghostUnauthorizedBlocks += 1;
            }
        } else {
            vm.prank(outsider);
            try rewards.creditBatch(
                keccak256(abi.encode("stars-tr-unauthorized", ghostSalt)),
                providers[0],
                _singleSession(keccak256(abi.encode("stars-tr-unauthorized-session", ghostSalt))),
                _singleRole(uint8(StarsConfig.ROLE_EXIT)),
                _singleAmount(1),
                0,
                0,
                0,
                0
            ) {
                ghostUnauthorizedSuccesses += 1;
            } catch {
                ghostUnauthorizedBlocks += 1;
            }
        }
        ghostSalt += 1;
    }

    // ------------------------------------------------------------------
    // Key derivation helpers (public so tests can recompute the same keys)
    // ------------------------------------------------------------------

    function sessionRoleKey(bytes32 sessionId, uint8 roleBit) public pure returns (bytes32) {
        return keccak256(abi.encode(sessionId, roleBit));
    }

    // ------------------------------------------------------------------
    // Internal helpers
    // ------------------------------------------------------------------

    /// @dev Picks a queued withdrawal id by index; 0 when none exists.
    function _pickWithdrawal(uint256 idIdx) internal view returns (uint256) {
        uint256 count = ghostWithdrawalIds.length;
        if (count == 0) return 0;
        return ghostWithdrawalIds[idIdx % count];
    }

    /// @dev Executes `id` as a permissionless caller and advances the ghosts.
    function _execute(uint256 id, uint8 callerIdx) internal {
        GhostWithdrawal storage g = ghostWithdrawal[id];
        address to = g.to;
        uint256 amount = g.amountWei;
        if (to == address(reentrantRecipient)) {
            reentrantRecipient.setTarget(id); // arm the reentrancy probe
        }
        address caller = permissionlessCallers[_bound(callerIdx, 0, permissionlessCallers.length - 1)];
        vm.prank(caller);
        treasury.executeWithdrawal(id);
        g.executed = true;
        g.executedAt = block.timestamp;
        ghostExecutedTotal += amount;
        ghostPaidTo[to] += amount;
        ghostReleaseHistory[to].push(ReleasePoint({at: block.timestamp, cumulativeWei: ghostPaidTo[to]}));
        if (g.executedAt == g.executableAfter) {
            ghostBoundaryExecutes += 1;
        }
        if (caller != owner) {
            ghostPermissionlessExecutes += 1;
        }
    }

    /// @dev Candidate fee split of a payout (exact mirror of Settlement.splitAmounts:
    ///      the treasury share absorbs the five-way flooring residue).
    function _split(uint256 payout) internal pure returns (Split memory s) {
        s.providerWei = (payout * StarsConfig.BPS_PROVIDERS) / StarsConfig.BPS_SCALE;
        uint256 treasuryBase = (payout * StarsConfig.BPS_TREASURY) / StarsConfig.BPS_SCALE;
        s.validatorWei = (payout * StarsConfig.BPS_VALIDATOR_REWARDS) / StarsConfig.BPS_SCALE;
        s.securityWei = (payout * StarsConfig.BPS_SECURITY_RESERVE) / StarsConfig.BPS_SCALE;
        s.ecosystemWei = (payout * StarsConfig.BPS_ECOSYSTEM) / StarsConfig.BPS_SCALE;
        s.treasuryWei =
            treasuryBase + (payout - s.providerWei - treasuryBase - s.validatorWei - s.securityWei - s.ecosystemWei);
    }

    /// @dev Role bitmap for batch entry i (entry / middle / exit cycling).
    function _roleAt(uint256 i) internal pure returns (uint8) {
        if (i % 3 == 0) return uint8(StarsConfig.ROLE_ENTRY);
        if (i % 3 == 1) return uint8(StarsConfig.ROLE_MIDDLE);
        return uint8(StarsConfig.ROLE_EXIT);
    }

    function _singleSession(bytes32 sessionId) internal pure returns (bytes32[] memory) {
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = sessionId;
        return sessionIds;
    }

    function _singleRole(uint8 roleBit) internal pure returns (uint8[] memory) {
        uint8[] memory roleBits = new uint8[](1);
        roleBits[0] = roleBit;
        return roleBits;
    }

    function _singleAmount(uint256 amountWei) internal pure returns (uint256[] memory) {
        uint256[] memory providerAmounts = new uint256[](1);
        providerAmounts[0] = amountWei;
        return providerAmounts;
    }
}
