// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable2Step} from "../src/common/Ownable2Step.sol";
import {RewardsDistributor} from "../src/rewards/RewardsDistributor.sol";
import {Treasury} from "../src/treasury/Treasury.sol";
import {ReentrantClaimer, ReentrantWithdrawer, TreasuryRewardsHandler} from "./TreasuryRewardsHandler.sol";

/**
 * @title TreasuryRewardsInvariant — invariant + fuzz campaign for Treasury and
 *        RewardsDistributor conservation, entitlement, timelock, authorization,
 *        liveness and reentrancy properties.
 * @notice Handler-based (StarsSystemHandler pattern): setUp deploys a Treasury
 *         wired as the CATEGORY_TREASURY pool of a RewardsDistributor (the
 *         Deploy.s.sol / StarsFixture wiring), deploys TreasuryRewardsHandler over
 *         it and restricts the fuzzer to the handler's bounded actions
 *         (`targetContract(address(handler))`). Raw entry points are never fuzzed
 *         here; the stateless properties below drive them directly instead.
 *
 * @dev PROPERTY CATALOG (adapted to the REAL contract surface — the skeleton has
 *      no vesting schedules, no epochs and no pause switch):
 *      T-1 Token conservation (exact, no rounding path — native wei):
 *          treasury.balance == totalDepositedWei - Σ executed payouts, and
 *          totalDepositedWei == direct deposits + fee-share pulls.
 *      T-2 Global conservation: Σ(actor balances) + treasury + distributor == the
 *          fixed funder endowment (nothing is created or burned).
 *      T-3 Entitlement: a recipient holds exactly what executed withdrawals paid
 *          it, never more than what was queued for it minus cancellations; the
 *          distributor pays exactly claimableOf[account], once.
 *      T-4 Release monotonicity over time: per-beneficiary release checkpoints
 *          are non-decreasing in both time and cumulative wei, and every payout
 *          happened at or after its unlock time.
 *      T-5 Schedule monotonicity: unlock times never decrease with the queue id
 *          (time only moves forward) and every record is anchored at queue time
 *          + WITHDRAWAL_DELAY.
 *      R-1 Pool conservation: distributor.balance == funded - distributed, and
 *          balance >= Σ claimable (documented direction; surplus is unbacked
 *          funding, unclaimed bookings stay in the contract).
 *      R-2 Claim accounting: credited - claimed == claimableOf >= 0 per account.
 *      R-3 No double credit/claim: batch and (session, role) locks hold, every
 *          replay probe was blocked, every unauthorized probe was blocked.
 *      A-1 Only the authorized role can queue/cancel withdrawals (owner), credit
 *          (settlement) or rewire (owner); wiring is immutable in the campaign.
 *      S-1 Reentrancy on withdraw / claim / fee-share bridge / receive is blocked.
 *      P-1 No pause surface exists on either custody contract (staticcall to
 *          paused()/pause()/unpause() fails); the permissionless liveness paths
 *          (receive, claimFeeShare, executeWithdrawal, claim) stay open to any
 *          caller (asserted statelessly in test_noPauseSurface_...).
 *
 * @dev fail_on_revert = false (foundry.toml [invariant]): handler actions
 *      pre-check their path and skip when it is closed; two reachability
 *      filters discard unreachable picks with vm.assume (see the handler NatSpec).
 *      Assertion failures inside invariant_* always fail the campaign.
 *
 * @dev via_ir NOTE: no invariant compares block.timestamp against a value
 *      captured in a local; every check reads contract storage or live getters.
 *      The stateless tests keep a storage anchor (t0Anchor) where a pre-warp
 *      timestamp must survive a warp (same discipline as TreasuryTest).
 *
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */
contract TreasuryRewardsInvariant is Test {
    Treasury internal treasury;
    RewardsDistributor internal rewards;
    TreasuryRewardsHandler internal handler;

    address internal owner;
    address internal settlement;
    address internal funder;
    address internal outsider;
    address internal recA;
    address internal recB;
    address internal recC;
    address internal pEntry;
    address internal pMiddle;
    address internal pExit;
    address internal validatorPool;
    address internal securityPool;

    /// @notice The only STV in the test world: the funder's endowment.
    uint256 internal constant ENDOWMENT = 1000 ether;

    /// @notice Exact sum of every vm.deal amount in setUp (conservation anchor).
    uint256 public setupTotalWei;

    /// @notice Storage anchor for pre-warp timestamps (via_ir rematerialization).
    uint256 internal t0Anchor;

    // ------------------------------------------------------------------
    // Setup
    // ------------------------------------------------------------------

    function setUp() public {
        owner = makeAddr("owner");
        settlement = makeAddr("settlement");
        funder = makeAddr("funder");
        outsider = makeAddr("outsider");
        recA = makeAddr("recA");
        recB = makeAddr("recB");
        recC = makeAddr("recC");
        pEntry = makeAddr("pEntry");
        pMiddle = makeAddr("pMiddle");
        pExit = makeAddr("pExit");
        validatorPool = makeAddr("validatorPool");
        securityPool = makeAddr("securityPool");

        treasury = new Treasury(owner);
        rewards = new RewardsDistributor(owner);

        handler = new TreasuryRewardsHandler(
            address(treasury),
            address(rewards),
            owner,
            settlement,
            funder,
            outsider,
            recA,
            recB,
            recC,
            pEntry,
            pMiddle,
            pExit,
            validatorPool,
            securityPool
        );

        // Launch wiring (mirrors Deploy.s.sol / StarsFixture): the treasury IS the
        // CATEGORY_TREASURY pool; the ecosystem pool is the reentrancy attacker.
        vm.startPrank(owner);
        rewards.setSettlement(settlement);
        rewards.setPoolAddress(rewards.CATEGORY_TREASURY(), address(treasury));
        rewards.setPoolAddress(rewards.CATEGORY_VALIDATOR_REWARDS(), validatorPool);
        rewards.setPoolAddress(rewards.CATEGORY_SECURITY_RESERVE(), securityPool);
        rewards.setPoolAddress(rewards.CATEGORY_ECOSYSTEM(), address(handler.reentrantPool()));
        vm.stopPrank();

        vm.deal(funder, ENDOWMENT);
        setupTotalWei = ENDOWMENT;

        // MANDATORY: the fuzzer must never fuzz raw contract entry points —
        // only the handler's bounded actions.
        targetContract(address(handler));
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    /// @dev Σ claimable over every account the handler can book a share for
    ///      (7 claim actors plus the treasury, which claims through claimFeeShare).
    function _sumClaimable() internal view returns (uint256 total) {
        uint256 count = handler.claimActorsLength();
        for (uint256 i = 0; i < count; ++i) {
            total += rewards.claimableOf(handler.claimActors(i));
        }
        total += rewards.claimableOf(address(treasury));
    }

    /// @dev Bounded permissionless caller for direct executeWithdrawal calls.
    function _caller(uint8 callerSeed) internal view returns (address) {
        if (callerSeed % 3 == 0) return owner;
        if (callerSeed % 3 == 1) return outsider;
        return funder;
    }

    /// @dev Single-entry batch arrays for direct creditBatch calls.
    function _singleSession(bytes32 sessionId) internal pure returns (bytes32[] memory s) {
        s = new bytes32[](1);
        s[0] = sessionId;
    }

    function _singleRole(uint8 roleBit) internal pure returns (uint8[] memory r) {
        r = new uint8[](1);
        r[0] = roleBit;
    }

    function _singleAmount(uint256 amount) internal pure returns (uint256[] memory a) {
        a = new uint256[](1);
        a[0] = amount;
    }

    // ==================================================================
    // T-1 / T-2 — Conservation
    // ==================================================================

    /**
     * @notice T-1: treasury.balance == totalDepositedWei - Σ executed payouts
     *         (exact wei — the treasury has no rounding path), the deposit
     *         ledger equals direct deposits plus fee-share pulls, and no payout
     *         ever exceeded what was deposited.
     */
    function invariant_treasuryConservation() public view {
        assertEq(
            address(treasury).balance,
            treasury.totalDepositedWei() - handler.ghostExecutedTotal(),
            "T-1: balance != deposits - executed"
        );
        assertEq(
            treasury.totalDepositedWei(),
            handler.ghostDirectDeposits() + handler.ghostFeeSharePulled(),
            "T-1: deposit ledger drift"
        );
        assertLe(handler.ghostExecutedTotal(), treasury.totalDepositedWei(), "T-1: outflows exceed deposits");
        assertEq(handler.ghostUnexpectedFailures(), 0, "T-1: a value transfer failed unexpectedly");
    }

    /**
     * @notice T-2: no action creates or burns STV. Σ(actor balances) + treasury
     *         + distributor == the funder endowment dealt in setUp.
     */
    function invariant_globalValueConservation() public view {
        uint256 total = address(treasury).balance + address(rewards).balance;
        uint256 count = handler.valueActorsLength();
        for (uint256 i = 0; i < count; ++i) {
            total += handler.valueActors(i).balance;
        }
        assertEq(total, setupTotalWei, "T-2: value created or burned");
    }

    // ==================================================================
    // T-3 — Entitlement
    // ==================================================================

    /**
     * @notice T-3: every recipient holds exactly the wei of its executed
     *         withdrawals, never more than queued-minus-canceled, and the
     *         per-recipient paid amounts sum to the executed total.
     */
    function invariant_recipientNeverOverpaid() public view {
        uint256 paidSum;
        for (uint256 i = 0; i < 4; ++i) {
            address recipient = handler.recipients(i);
            uint256 paid = handler.ghostPaidTo(recipient);
            uint256 queued = handler.ghostQueuedFor(recipient);
            uint256 canceled = handler.ghostCanceledFor(recipient);
            assertEq(recipient.balance, paid, "T-3: recipient balance != executed payouts");
            assertLe(canceled, queued, "T-3: canceled above queued");
            assertLe(paid, queued - canceled, "T-3: paid above entitlement");
            paidSum += paid;
        }
        assertEq(paidSum, handler.ghostExecutedTotal(), "T-3: recipient payouts != executed total");
    }

    /**
     * @notice T-3 (ledger form): the live withdrawal ledger is exactly the set of
     *         owner-queued withdrawals the handler recorded — same ids, amounts,
     *         recipients, delay anchoring, and status in BOTH directions — and no
     *         id was ever consumed by a reverted or unauthorized call.
     */
    function invariant_withdrawalLedgerMirrorsLive() public view {
        uint256 count = handler.ghostWithdrawalIdsLength();
        assertEq(treasury.nextWithdrawalId(), count + 1, "T-3: an id was allocated outside the handler");
        for (uint256 i = 0; i < count; ++i) {
            uint256 id = handler.ghostWithdrawalIds(i);
            assertEq(id, i + 1, "T-3: ids must be allocated in queue order");
            (address to, uint256 amountWei, uint256 executableAfter, Treasury.WithdrawalStatus status) =
                treasury.withdrawals(id);
            (
                address gTo,
                uint256 gAmount,
                uint256 gQueuedAt,
                uint256 gExecutableAfter,
                bool gCanceled,
                bool gExecuted,
                uint256 gExecutedAt
            ) = handler.ghostWithdrawal(id);
            assertEq(to, gTo, "T-3: recipient drift");
            assertEq(amountWei, gAmount, "T-3: amount drift");
            assertGt(amountWei, 0, "T-3: zero-amount withdrawal");
            assertEq(executableAfter, gExecutableAfter, "T-3: unlock time drift");
            assertEq(gExecutableAfter, gQueuedAt + treasury.WITHDRAWAL_DELAY(), "T-3: delay anchoring drift");
            assertEq(uint8(status) == uint8(Treasury.WithdrawalStatus.Executed), gExecuted, "T-3: executed flag drift");
            assertEq(uint8(status) == uint8(Treasury.WithdrawalStatus.Canceled), gCanceled, "T-3: canceled flag drift");
            assertFalse(gCanceled && gExecuted, "T-3: withdrawal both canceled and executed");
            if (gExecuted) {
                assertGe(gExecutedAt, gExecutableAfter, "T-3: payout before the unlock time");
            }
        }
    }

    /**
     * @notice T-4: released wei per beneficiary is non-decreasing over time —
     *         every release checkpoint moves time forward and cumulative wei up,
     *         the last checkpoint equals the live balance, and every executed
     *         payout happened at or after its unlock time.
     */
    function invariant_releaseMonotonicOverTime() public view {
        for (uint256 i = 0; i < 4; ++i) {
            address recipient = handler.recipients(i);
            uint256 length = handler.ghostReleaseHistoryLength(recipient);
            uint256 lastAt;
            uint256 lastCumulative;
            for (uint256 j = 0; j < length; ++j) {
                (uint256 at, uint256 cumulativeWei) = handler.ghostReleaseHistory(recipient, j);
                assertGe(at, lastAt, "T-4: release time moved backward");
                assertGt(cumulativeWei, lastCumulative, "T-4: released amount decreased");
                lastAt = at;
                lastCumulative = cumulativeWei;
            }
            assertEq(recipient.balance, lastCumulative, "T-4: live balance != last release checkpoint");
        }
    }

    /**
     * @notice T-5: the withdrawal schedule is monotonic in queue order — unlock
     *         times never decrease with the id (the handler only moves time
     *         forward) — and the delay constant stays at its candidate value.
     */
    function invariant_withdrawalScheduleMonotonic() public view {
        assertEq(treasury.WITHDRAWAL_DELAY(), 2 days, "T-5: candidate delay changed");
        uint256 count = handler.ghostWithdrawalIdsLength();
        uint256 previousUnlock;
        for (uint256 i = 0; i < count; ++i) {
            (,, uint256 executableAfter,) = treasury.withdrawals(handler.ghostWithdrawalIds(i));
            assertGe(executableAfter, previousUnlock, "T-5: unlock times not monotonic in queue order");
            previousUnlock = executableAfter;
        }
    }

    /**
     * @notice T-3 (cancellation): a canceled withdrawal is never paid and its
     *         funds stay custodied in the treasury — executed plus canceled
     *         amounts never exceed what was queued.
     */
    function invariant_canceledWithdrawalsNeverPaid() public view {
        assertLe(
            handler.ghostExecutedTotal() + handler.ghostCanceledTotal(),
            _sumQueued(),
            "T-3: executed plus canceled exceed queued"
        );
        uint256 count = handler.ghostWithdrawalIdsLength();
        for (uint256 i = 0; i < count; ++i) {
            (,,,, bool gCanceled, bool gExecuted,) = handler.ghostWithdrawal(handler.ghostWithdrawalIds(i));
            assertFalse(gCanceled && gExecuted, "T-3: canceled withdrawal was executed");
        }
    }

    function _sumQueued() internal view returns (uint256 total) {
        for (uint256 i = 0; i < 4; ++i) {
            total += handler.ghostQueuedFor(handler.recipients(i));
        }
    }

    // ==================================================================
    // R-1 / R-2 / R-3 — Rewards distributor
    // ==================================================================

    /**
     * @notice R-1: distributor.balance == funded - distributed (exact), the
     *         pool never pays out more than was funded, balance >= Σ claimable
     *         (documented direction), and the surplus above the bookings equals
     *         the unbacked funding — unclaimed bookings stay in the contract.
     */
    function invariant_rewardsPoolConservation() public view {
        uint256 pool = address(rewards).balance;
        assertEq(pool, handler.ghostPoolFunded() - handler.ghostClaimedTotal(), "R-1: pool != funded - distributed");
        assertLe(handler.ghostClaimedTotal(), handler.ghostPoolFunded(), "R-1: distributed exceeds funded");
        uint256 totalClaimable = _sumClaimable();
        assertGe(pool, totalClaimable, "R-1: pool below sum of claimables");
        assertEq(
            pool - totalClaimable,
            handler.ghostPoolFunded() - handler.ghostCreditedTotal(),
            "R-1: surplus above bookings != unbacked funding"
        );
        assertEq(totalClaimable, handler.ghostCreditedTotal() - handler.ghostClaimedTotal(), "R-1: booking drift");
    }

    /**
     * @notice R-2: credited - claimed == claimableOf >= 0 for every account the
     *         handler can book (7 claim actors plus the treasury through its
     *         fee-share pull); a claim never pays above what was credited.
     */
    function invariant_claimAccounting() public view {
        uint256 count = handler.claimActorsLength();
        for (uint256 i = 0; i < count; ++i) {
            address actor = handler.claimActors(i);
            uint256 credited = handler.ghostCredited(actor);
            uint256 claimed = handler.ghostClaimed(actor);
            assertGe(credited, claimed, "R-2: claimed exceeds credited");
            assertEq(credited - claimed, rewards.claimableOf(actor), "R-2: claimable drift");
        }
        uint256 tCredited = handler.ghostCredited(address(treasury));
        uint256 tClaimed = handler.ghostClaimed(address(treasury));
        assertGe(tCredited, tClaimed, "R-2: treasury claimed above its credit");
        assertEq(tCredited - tClaimed, rewards.claimableOf(address(treasury)), "R-2: treasury claimable drift");
    }

    /**
     * @notice R-3: every batch id and every (session, role) pair was credited at
     *         most once, the live marks agree with the ghost counts in both
     *         directions, and every replay probe was blocked.
     */
    function invariant_noDoubleCredit() public view {
        uint256 batchCount = handler.ghostBatchIdsLength();
        for (uint256 i = 0; i < batchCount; ++i) {
            bytes32 batchId = handler.ghostBatchIds(i);
            assertEq(handler.ghostBatchCount(batchId), 1, "R-3: batch credited more than once");
            assertTrue(rewards.batchCredited(batchId), "R-3: ghost batch unknown to the distributor");
        }
        assertEq(handler.ghostBatchReplaySuccesses(), 0, "R-3: a batch replay succeeded");
        assertEq(handler.ghostBatchReplayAttempts(), handler.ghostBatchReplayBlocks(), "R-3: batch replay not blocked");

        uint256 pairCount = handler.ghostSessionRoleKeysLength();
        for (uint256 i = 0; i < pairCount; ++i) {
            bytes32 key = handler.ghostSessionRoleKeys(i);
            assertEq(handler.ghostSessionRoleCount(key), 1, "R-3: (session, role) credited more than once");
            assertTrue(
                rewards.sessionRoleCredited(handler.ghostSessionIds(i), handler.ghostRoleBits(i)),
                "R-3: ghost pair unknown to the distributor"
            );
        }
        assertEq(handler.ghostSessionReplaySuccesses(), 0, "R-3: a session-role replay succeeded");
        assertEq(
            handler.ghostSessionReplayAttempts(),
            handler.ghostSessionReplayBlocks(),
            "R-3: session-role replay not blocked"
        );
    }

    // ==================================================================
    // A-1 / S-1 / P-1 — Authorization, reentrancy, liveness
    // ==================================================================

    /**
     * @notice A-1: ownership and launch wiring are immutable in the campaign
     *         (owner on both contracts, settlement, four pools) and every
     *         unauthorized probe — queue/cancel as a non-owner, credit as the
     *         owner or an outsider — was blocked.
     */
    function invariant_onlyAuthorizedPaths() public view {
        assertEq(treasury.owner(), owner, "A-1: treasury ownership moved");
        assertEq(rewards.owner(), owner, "A-1: distributor ownership moved");
        assertEq(rewards.settlement(), settlement, "A-1: settlement rewired");
        assertEq(rewards.poolOf(rewards.CATEGORY_TREASURY()), address(treasury), "A-1: treasury pool rewired");
        assertEq(rewards.poolOf(rewards.CATEGORY_VALIDATOR_REWARDS()), validatorPool, "A-1: validator pool rewired");
        assertEq(rewards.poolOf(rewards.CATEGORY_SECURITY_RESERVE()), securityPool, "A-1: security pool rewired");
        assertEq(
            rewards.poolOf(rewards.CATEGORY_ECOSYSTEM()),
            address(handler.reentrantPool()),
            "A-1: ecosystem pool rewired"
        );
        assertEq(handler.ghostUnauthorizedSuccesses(), 0, "A-1: an unauthorized call succeeded");
        assertEq(
            handler.ghostUnauthorizedAttempts(), handler.ghostUnauthorizedBlocks(), "A-1: unauthorized call not blocked"
        );
    }

    /**
     * @notice S-1: every reentrancy probe launched from inside a payout frame —
     *         executeWithdrawal, the guarded receive, claim, and the fee-share
     *         bridge — was blocked; none succeeded.
     */
    function invariant_reentrancyBlocked() public view {
        ReentrantWithdrawer withdrawer = handler.reentrantRecipient();
        assertEq(withdrawer.executeSuccesses(), 0, "S-1: re-entrant executeWithdrawal succeeded");
        assertEq(
            withdrawer.executeAttempts(),
            withdrawer.executeGuardBlocks() + withdrawer.executeOtherBlocks(),
            "S-1: execute probe outcome unrecorded"
        );
        assertEq(withdrawer.receiveSuccesses(), 0, "S-1: re-entrant treasury receive succeeded");
        assertEq(withdrawer.receiveAttempts(), withdrawer.receiveBlocks(), "S-1: receive probe outcome unrecorded");
        assertEq(withdrawer.bridgeSuccesses(), 0, "S-1: re-entrant fee-share bridge succeeded");
        assertEq(
            withdrawer.bridgeAttempts(),
            withdrawer.bridgeGuardBlocks() + withdrawer.bridgeOtherBlocks(),
            "S-1: bridge probe outcome unrecorded"
        );

        ReentrantClaimer claimer = handler.reentrantPool();
        assertEq(claimer.claimSuccesses(), 0, "S-1: re-entrant claim succeeded");
        assertEq(
            claimer.claimAttempts(),
            claimer.claimGuardBlocks() + claimer.claimOtherBlocks(),
            "S-1: claim probe outcome unrecorded"
        );
        assertEq(claimer.bridgeSuccesses(), 0, "S-1: re-entrant fee-share bridge succeeded");
        assertEq(
            claimer.bridgeAttempts(),
            claimer.bridgeGuardBlocks() + claimer.bridgeOtherBlocks(),
            "S-1: bridge probe outcome unrecorded"
        );
    }

    /**
     * @notice T-1 (fee-share bridge): the treasury's booked share is either still
     *         claimable or was pulled into the treasury's deposit accounting —
     *         pulled + booked == credited, and pulled == the bridge ghost.
     */
    function invariant_feeShareBridgeConservation() public view {
        assertEq(
            handler.ghostClaimed(address(treasury)) + rewards.claimableOf(address(treasury)),
            handler.ghostCredited(address(treasury)),
            "T-1: treasury share lost on the bridge"
        );
        assertEq(handler.ghostFeeSharePulled(), handler.ghostClaimed(address(treasury)), "T-1: bridge ghost drift");
    }

    /**
     * @notice P-1: neither custody contract exposes a pause switch — staticcalls
     *         to paused()/pause()/unpause() fail on both (no fallback) — so the
     *         documented always-allowed paths are the only gates and stay open.
     */
    function invariant_noPauseSurfaceOnCustodyContracts() public view {
        (bool okPaused,) = address(treasury).staticcall(abi.encodeWithSignature("paused()"));
        assertFalse(okPaused, "P-1: treasury exposes paused()");
        (bool okPause,) = address(treasury).staticcall(abi.encodeWithSignature("pause()"));
        assertFalse(okPause, "P-1: treasury exposes pause()");
        (bool okUnpause,) = address(rewards).staticcall(abi.encodeWithSignature("unpause()"));
        assertFalse(okUnpause, "P-1: distributor exposes unpause()");
        (bool okPausedRewards,) = address(rewards).staticcall(abi.encodeWithSignature("paused()"));
        assertFalse(okPausedRewards, "P-1: distributor exposes paused()");
    }

    // ==================================================================
    // Stateless fuzz / unit properties (direct entry points)
    // ==================================================================

    /**
     * @notice T-1 fuzz: after a partial and then a full withdrawal, the treasury
     *         balance equals deposits minus outflows to the wei (no rounding),
     *         the deposit ledger is immutable, and the recipient holds the rest.
     */
    function test_treasuryConservation_exactAfterPartialWithdrawal(
        uint256 depositSeed,
        uint256 payoutSeed,
        uint256 remainderSeed
    ) public {
        handler.deposit(depositSeed);
        uint256 deposited = treasury.totalDepositedWei();
        assertGt(deposited, 0, "precondition: funded");

        uint256 payout = bound(payoutSeed, 1, deposited);
        handler.requestWithdrawal(0, payout);
        handler.executeWithdrawalAtBoundary(0, 0);
        assertEq(recA.balance, payout, "partial payout landed");
        assertEq(address(treasury).balance, deposited - payout, "balance == deposits - outflow (exact)");
        assertEq(treasury.totalDepositedWei(), deposited, "deposit ledger immutable");

        uint256 remainder = deposited - payout;
        if (remainder > 0) {
            uint256 second = bound(remainderSeed, 1, remainder);
            handler.requestWithdrawal(0, second);
            handler.executeWithdrawalAtBoundary(1, 1);
            assertEq(recA.balance, payout + second, "second payout landed");
            assertEq(address(treasury).balance, deposited - payout - second, "exact after second payout");
            assertEq(recA.balance + address(treasury).balance, deposited, "conservation to the wei");
        }
        invariant_treasuryConservation();
        invariant_globalValueConservation();
    }

    /**
     * @notice T-3 fuzz (caller x amount x recipient index): a withdrawal pays
     *         exactly its queued amount exactly once; a second execution by any
     *         caller reverts AlreadyResolved and an unknown id reverts
     *         NothingQueued, and neither moves a wei.
     */
    function test_executeWithdrawal_paysExactlyQueuedAmountOnce(
        uint8 callerSeed,
        uint256 amountSeed,
        uint8 recipientSeed
    ) public {
        address caller = _caller(callerSeed);
        handler.deposit(5 ether);
        uint256 amount = bound(amountSeed, 1, 5 ether);
        uint8 recipientIdx = uint8(bound(recipientSeed, 0, 3));
        handler.requestWithdrawal(recipientIdx, amount);
        address recipient = handler.recipients(recipientIdx);
        uint256 id = treasury.nextWithdrawalId() - 1;

        handler.executeWithdrawalAtBoundary(0, callerSeed);
        assertEq(recipient.balance, amount, "paid exactly the queued amount");

        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__AlreadyResolved.selector, id));
        vm.prank(caller);
        treasury.executeWithdrawal(id);

        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__NothingQueued.selector, id + 1));
        vm.prank(caller);
        treasury.executeWithdrawal(id + 1);

        assertEq(recipient.balance, amount, "no wei moved on replay");
        assertEq(address(treasury).balance, 5 ether - amount, "treasury keeps the rest");
        invariant_recipientNeverOverpaid();
        invariant_withdrawalLedgerMirrorsLive();
    }

    /**
     * @notice T-4/T-5 boundary fuzz: the documented rule is
     *         `block.timestamp < executableAfter` reverts — so at
     *         t = executableAfter - 1 the payout is TooEarly, at exactly
     *         t = executableAfter it executes (inclusive boundary), and at
     *         t = executableAfter + 1 it executes as well.
     */
    function test_timelockBoundary_inclusiveAtExecutableAfter(uint256 queueOffsetSeed) public {
        handler.deposit(3 ether);
        vm.warp(block.timestamp + bound(queueOffsetSeed, 0, 7 days));
        handler.requestWithdrawal(0, 1 ether); // id 1
        handler.requestWithdrawal(0, 1 ether); // id 2
        (,, uint256 executableAfter,) = treasury.withdrawals(1);
        (,, uint256 executableAfterTwo,) = treasury.withdrawals(2);
        assertEq(executableAfterTwo, executableAfter, "ids queued in one block share the unlock time");

        // t = executableAfter - 1: too early, nothing moves.
        vm.warp(executableAfter - 1);
        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__TooEarly.selector, 1, executableAfter));
        vm.prank(outsider);
        treasury.executeWithdrawal(1);
        (,,, Treasury.WithdrawalStatus statusBefore) = treasury.withdrawals(1);
        assertEq(uint8(statusBefore), uint8(Treasury.WithdrawalStatus.Queued), "still queued before the boundary");

        // t = executableAfter exactly: the boundary second IS executable.
        handler.executeWithdrawalAtBoundary(0, 1);
        assertEq(recA.balance, 1 ether, "boundary payout landed");
        assertEq(block.timestamp, executableAfter, "landed exactly on the boundary");
        assertEq(handler.ghostBoundaryExecutes(), 1, "boundary execution recorded");
        (,,,,, bool executed, uint256 executedAt) = handler.ghostWithdrawal(1);
        assertTrue(executed, "ghost marks the boundary payout");
        assertEq(executedAt, executableAfter, "executedAt == unlock time");

        // t = executableAfter + 1: also executable.
        vm.warp(executableAfter + 1);
        handler.executeWithdrawal(1, 0);
        assertEq(recA.balance, 2 ether, "post-boundary payout landed");
        invariant_releaseMonotonicOverTime();
        invariant_withdrawalScheduleMonotonic();
    }

    /**
     * @notice T-4 fuzz: a multi-release sequence to one beneficiary at strictly
     *         increasing times is non-decreasing at every step and ends at the
     *         sum of the executed amounts.
     */
    function test_releaseMonotonicOverTime_multiReleaseSequence(uint256[3] calldata amountSeeds) public {
        handler.deposit(10 ether);
        uint256[3] memory amounts;
        uint256 expectedTotal;
        for (uint256 i = 0; i < 3; ++i) {
            amounts[i] = bound(amountSeeds[i], 1, 2 ether);
            expectedTotal += amounts[i];
        }

        uint256 previousBalance;
        for (uint256 i = 0; i < 3; ++i) {
            vm.warp(block.timestamp + (i + 1) * 1 hours); // forward only
            handler.requestWithdrawal(0, amounts[i]);
            handler.executeWithdrawalAtBoundary(i, uint8(i % 3));
            assertGt(recA.balance, previousBalance, "released amount must strictly increase");
            previousBalance = recA.balance;
            assertEq(recA.balance, handler.ghostPaidTo(recA), "live balance tracks the ghost");
        }
        assertEq(recA.balance, expectedTotal, "beneficiary holds every executed release");
        assertEq(handler.ghostReleaseHistoryLength(recA), 3, "one checkpoint per release");
        invariant_releaseMonotonicOverTime();
    }

    /**
     * @notice R-1 fuzz: after booking a backed batch plus unbacked surplus and
     *         claiming a fuzzed subset of the recipients, distributed + pool ==
     *         initial pool and the pool still backs every unclaimed booking.
     */
    function test_rewardsPoolConservation_afterPartialClaims(uint256 payoutSeed, uint8 claimMask, uint256 surplusSeed)
        public
    {
        handler.settleAndCredit(0, payoutSeed, 2);
        handler.fundRewardsPool(surplusSeed);
        uint256 initialPool = handler.ghostPoolFunded();
        uint256 surplus = initialPool - handler.ghostCreditedTotal();
        assertGe(surplus, 1, "precondition: unbacked surplus exists");

        if (claimMask & 1 != 0 && rewards.claimableOf(pEntry) > 0) handler.claimRewards(0);
        if (claimMask & 2 != 0 && rewards.claimableOf(validatorPool) > 0) handler.claimRewards(4);
        if (claimMask & 4 != 0 && rewards.claimableOf(securityPool) > 0) handler.claimRewards(5);
        if (claimMask & 8 != 0 && rewards.claimableOf(address(handler.reentrantPool())) > 0) handler.claimRewards(6);
        if (claimMask & 16 != 0 && rewards.claimableOf(address(treasury)) > 0) handler.pullFeeShare(0);

        assertEq(
            handler.ghostClaimedTotal() + address(rewards).balance, initialPool, "distributed + pool == initial pool"
        );
        assertEq(address(rewards).balance, _sumClaimable() + surplus, "unclaimed bookings stay in the pool");
        assertEq(
            handler.ghostClaimedTotal() + _sumClaimable(),
            handler.ghostCreditedTotal(),
            "credited = claimed + claimable"
        );
        invariant_rewardsPoolConservation();
        invariant_claimAccounting();
    }

    /**
     * @notice R-3 (kind 0: batch replay probe, 1: (session, role) replay probe,
     *         2: direct batch replay, 3: double claim): every replay path reverts
     *         and books nothing; a second claim finds nothing left.
     */
    function test_noDoubleClaim_batchSessionRoleAndClaim(uint8 kindSeed) public {
        uint8 kind = uint8(bound(kindSeed, 0, 3));
        handler.settleAndCredit(1, 1 ether, 2);
        assertEq(handler.ghostCreditedTotal(), 1 ether, "precondition: batch booked");

        if (kind == 0) {
            handler.replayBatchProbe(0);
            assertEq(handler.ghostBatchReplayBlocks(), 1, "batch replay blocked");
            assertEq(handler.ghostBatchReplaySuccesses(), 0, "batch replay must never succeed");
        } else if (kind == 1) {
            handler.replaySessionRoleProbe(0);
            assertEq(handler.ghostSessionReplayBlocks(), 1, "session-role replay blocked");
            assertEq(handler.ghostSessionReplaySuccesses(), 0, "session-role replay must never succeed");
        } else if (kind == 2) {
            bytes32 batchId = handler.ghostBatchIds(0);
            vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__BatchAlreadyCredited.selector, batchId));
            vm.prank(settlement);
            rewards.creditBatch(
                batchId,
                pMiddle,
                _singleSession(keccak256("direct-replay-session")),
                _singleRole(1),
                _singleAmount(1 ether),
                0,
                0,
                0,
                0
            );
            assertEq(handler.ghostCreditedTotal(), 1 ether, "replay booked nothing");
        } else {
            uint256 validatorShare = rewards.claimableOf(validatorPool);
            assertGt(validatorShare, 0, "precondition: validator share booked");
            handler.claimRewards(4);
            assertEq(validatorPool.balance, validatorShare, "first claim pays the booking");
            vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NothingToClaim.selector, validatorPool));
            vm.prank(validatorPool);
            rewards.claim();
            assertEq(validatorPool.balance, validatorShare, "second claim pays nothing");
            assertEq(handler.ghostClaimedTotal(), validatorShare, "claimed exactly once");
        }
        assertEq(handler.ghostCreditedTotal(), 1 ether, "total booking unchanged");
        invariant_noDoubleCredit();
        invariant_claimAccounting();
    }

    /**
     * @notice A-1 fuzz over the caller: every owner-gated entry point reverts for
     *         a non-owner, crediting reverts for every non-settlement caller
     *         (including the owner), and no state changes on any of them.
     */
    function test_unauthorizedCallsRevert_andLeaveStateUntouched(address caller, uint256 amount) public {
        vm.assume(caller != owner && caller != settlement && caller != address(0));
        amount = bound(amount, 1, 1 ether);
        bytes32 batchId = keccak256("unauthorized-batch");

        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        vm.prank(caller);
        treasury.requestWithdrawal(recA, amount);

        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        vm.prank(caller);
        treasury.cancelWithdrawal(1);

        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        vm.prank(caller);
        treasury.transferOwnership(caller);

        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NotSettlement.selector, caller));
        vm.prank(caller);
        rewards.creditBatch(
            batchId, recA, _singleSession(bytes32("s")), _singleRole(1), _singleAmount(amount), 0, 0, 0, 0
        );

        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        vm.prank(caller);
        rewards.setSettlement(caller);

        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        vm.prank(caller);
        rewards.setPoolAddress(0, caller);

        // Even the owner is not the settlement; even the settlement is not the owner.
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NotSettlement.selector, owner));
        vm.prank(owner);
        rewards.creditBatch(
            batchId, recA, _singleSession(bytes32("s")), _singleRole(1), _singleAmount(amount), 0, 0, 0, 0
        );

        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        vm.prank(settlement);
        treasury.requestWithdrawal(recA, amount);

        assertEq(treasury.nextWithdrawalId(), 1, "no id consumed");
        assertEq(treasury.pendingOwner(), address(0), "no ownership proposal");
        assertEq(rewards.settlement(), settlement, "settlement unchanged");
        assertEq(rewards.poolOf(0), address(treasury), "pools unchanged");
        assertFalse(rewards.batchCredited(batchId), "no batch mark leaked");
        assertEq(handler.ghostCreditedTotal(), 0, "nothing booked");
        assertEq(_sumClaimable(), 0, "nothing claimable");
    }

    /**
     * @notice P-1 fuzz over the caller: no pause surface exists (staticcalls to
     *         paused()/pause()/unpause() fail), and the documented always-allowed
     *         paths — receive, claimFeeShare, executeWithdrawal, claim — stay
     *         open to an arbitrary caller.
     */
    function test_noPauseSurface_alwaysAllowedPathsStayOpen(address caller) public {
        vm.assume(caller != address(0) && caller != address(treasury));
        // claim() pays the caller's OWN booking only, so a caller that holds a
        // distributor booking (any claim actor) legitimately does not revert.
        for (uint256 i = 0; i < handler.claimActorsLength(); ++i) {
            vm.assume(caller != handler.claimActors(i));
        }

        (bool okPaused,) = address(treasury).staticcall(abi.encodeWithSignature("paused()"));
        assertFalse(okPaused, "treasury exposes no paused()");
        (bool okPause,) = address(treasury).staticcall(abi.encodeWithSignature("pause()"));
        assertFalse(okPause, "treasury exposes no pause()");
        (bool okUnpause,) = address(rewards).staticcall(abi.encodeWithSignature("unpause()"));
        assertFalse(okUnpause, "distributor exposes no unpause()");

        // receive + booking: the always-open custody path.
        handler.deposit(1 ether);
        handler.settleAndCredit(0, 1 ether, 1);
        uint256 treasuryShare = rewards.claimableOf(address(treasury));

        // claimFeeShare is permissionless: any caller can trigger the pull.
        vm.prank(caller);
        treasury.claimFeeShare(address(rewards));
        assertEq(address(treasury).balance, 1 ether + treasuryShare, "fee share landed for an arbitrary caller");

        // executeWithdrawal is permissionless once the delay has passed.
        handler.requestWithdrawal(1, 0.25 ether);
        (,, uint256 executableAfter,) = treasury.withdrawals(1);
        vm.warp(executableAfter);
        vm.prank(caller);
        treasury.executeWithdrawal(1);
        assertEq(recB.balance, 0.25 ether, "payout executed by an arbitrary caller");

        // claim is permissionless and pays the caller's own booking only.
        vm.prank(caller);
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NothingToClaim.selector, caller));
        rewards.claim();
        vm.prank(pEntry);
        rewards.claim();
        assertGt(pEntry.balance, 0, "provider claimed its own booking");
    }

    /**
     * @notice S-1: re-entrancy from a payout recipient (executeWithdrawal,
     *         guarded receive, fee-share bridge) and from a claimant (claim,
     *         bridge) is blocked; each attacker is paid exactly once.
     */
    function test_reentrancyBlocked_onWithdrawClaimAndBridge() public {
        handler.deposit(2 ether);
        handler.requestWithdrawal(2, 1 ether); // recipient index 2 == ReentrantWithdrawer
        handler.executeWithdrawalAtBoundary(0, 0);

        ReentrantWithdrawer withdrawer = handler.reentrantRecipient();
        assertEq(withdrawer.executeAttempts(), 1, "withdraw probe ran");
        assertEq(withdrawer.executeGuardBlocks(), 1, "re-entrant executeWithdrawal hit the guard");
        assertEq(withdrawer.executeSuccesses(), 0, "re-entrant executeWithdrawal never succeeded");
        assertEq(withdrawer.receiveAttempts(), 1, "receive probe ran");
        assertEq(withdrawer.receiveSuccesses(), 0, "re-entrant treasury receive never succeeded");
        assertEq(withdrawer.bridgeAttempts(), 1, "bridge probe ran");
        assertEq(withdrawer.bridgeSuccesses(), 0, "re-entrant fee-share bridge never succeeded");
        assertEq(address(withdrawer).balance, 1 ether, "attacker paid exactly once");
        assertEq(handler.ghostExecutedTotal(), 1 ether, "exactly one payout recorded");

        handler.settleAndCredit(0, 1 ether, 1);
        uint256 ecosystemShare = rewards.claimableOf(address(handler.reentrantPool()));
        assertGt(ecosystemShare, 0, "precondition: ecosystem share booked");
        handler.claimRewards(6);

        ReentrantClaimer claimer = handler.reentrantPool();
        assertEq(claimer.claimAttempts(), 1, "claim probe ran");
        assertEq(claimer.claimGuardBlocks(), 1, "re-entrant claim hit the guard");
        assertEq(claimer.claimSuccesses(), 0, "re-entrant claim never succeeded");
        assertEq(claimer.bridgeAttempts(), 1, "bridge probe ran");
        assertEq(claimer.bridgeSuccesses(), 0, "re-entrant fee-share bridge never succeeded");
        assertEq(address(claimer).balance, ecosystemShare, "claimant paid exactly its booking");
        assertEq(rewards.claimableOf(address(claimer)), 0, "booking drained exactly once");

        invariant_reentrancyBlocked();
        invariant_rewardsPoolConservation();
    }

    /**
     * @notice T-1 (bridge) fuzz: the treasury's booked fee share pulled through
     *         claimFeeShare lands in the treasury's deposit accounting to the wei.
     */
    function test_claimFeeShare_bridgeConservation(uint256 payoutSeed) public {
        handler.deposit(2 ether);
        handler.settleAndCredit(2, payoutSeed, 3);
        uint256 share = rewards.claimableOf(address(treasury));
        assertGt(share, 0, "treasury absorbs the residue, so its share is never zero");
        uint256 directDeposits = treasury.totalDepositedWei();

        handler.pullFeeShare(1); // outsider triggers the permissionless pull

        assertEq(treasury.totalDepositedWei(), directDeposits + share, "pull recorded as a deposit");
        assertEq(address(treasury).balance, directDeposits + share, "pull landed in the treasury");
        assertEq(rewards.claimableOf(address(treasury)), 0, "treasury booking drained");
        assertEq(handler.ghostFeeSharePulled(), share, "bridge ghost mirrors the pull");
        invariant_feeShareBridgeConservation();
        invariant_treasuryConservation();
    }

    /**
     * @notice T-3 fuzz: an over-drawn queue (requestWithdrawal has no balance
     *         pre-check) can never overpay — execution reverts TransferFailed,
     *         the withdrawal stays Queued, and the funds stay custodied.
     */
    function test_overdrawnQueue_cannotOverpay_revertsAndConserves(uint256 overSeed) public {
        handler.deposit(1 ether);
        uint256 overdraw = bound(overSeed, 1 ether + 1, 10 ether);
        handler.requestWithdrawal(0, overdraw);
        (,, uint256 executableAfter,) = treasury.withdrawals(1);
        vm.warp(executableAfter);

        vm.expectRevert(Treasury.Treasury__TransferFailed.selector);
        vm.prank(outsider);
        treasury.executeWithdrawal(1);

        (,,, Treasury.WithdrawalStatus status) = treasury.withdrawals(1);
        assertEq(uint8(status), uint8(Treasury.WithdrawalStatus.Queued), "failed payout stays queued");
        assertEq(recA.balance, 0, "recipient received nothing");
        assertEq(address(treasury).balance, 1 ether, "funds stay custodied");
        assertEq(handler.ghostExecutedTotal(), 0, "nothing recorded as paid");
        invariant_treasuryConservation();
        invariant_recipientNeverOverpaid();
    }

    /**
     * @notice Handler bounds: extreme seeds land inside the documented bounds, so
     *         the fuzzer's state space stays reachable (no unbounded deposits,
     *         queues, payouts, batch entries or warps).
     */
    function test_handlerBounds_inputsStayWithinReachableStateSpace() public {
        handler.deposit(type(uint256).max); // -> the 10 STV cap
        handler.deposit(0); // -> the 1 wei floor
        assertEq(handler.ghostDirectDeposits(), 10 ether + 1, "deposits bounded to [1 wei, 10 STV]");
        assertEq(address(treasury).balance, 10 ether + 1, "treasury holds exactly the bounded deposits");

        t0Anchor = block.timestamp;
        handler.warp(type(uint256).max);
        handler.warp(0);
        assertEq(block.timestamp, t0Anchor + 2 days + 1, "warps bounded to (0, 2 days] and forward only");

        handler.requestWithdrawal(255, type(uint256).max); // 255 -> recipient index 3
        (address to, uint256 amountWei,,) = treasury.withdrawals(1);
        assertEq(to, recC, "recipient index bounded into the actor set");
        assertEq(amountWei, 10 ether, "queue amount bounded");

        handler.settleAndCredit(200, type(uint256).max, type(uint256).max);
        assertEq(handler.ghostPoolFunded(), 10 ether, "payout bounded");
        assertEq(handler.ghostSessionRoleKeysLength(), 3, "batch entries bounded to 3");
        assertEq(handler.ghostCreditedTotal(), 10 ether, "credit bounded");

        handler.unauthorizedProbe(255);
        assertEq(handler.ghostUnauthorizedAttempts(), 1, "probe kind bounded and ran");
        assertEq(handler.ghostUnauthorizedBlocks(), 1, "bounded probe still blocked");
    }

    /**
     * @notice Handler smoke: a deterministic happy-path sequence reaches every
     *         core state (deposit, queue, cancel, boundary execute, backed
     *         credit, surplus funding, claims, fee-share pull, every probe), the
     *         ghosts advance exactly, and ALL invariants hold on the reached
     *         state — proving the campaign is not vacuous.
     */
    function test_handlerHappyPath_reachesCoreStates_andGhostsAdvance() public {
        handler.deposit(10 ether);
        handler.requestWithdrawal(0, 1 ether); // id 1 -> recA
        handler.requestWithdrawal(1, 2 ether); // id 2 -> recB
        handler.cancelWithdrawal(1); // cancels id 2
        handler.warp(1);
        handler.executeWithdrawalAtBoundary(0, 1); // id 1 at the boundary, outsider triggers
        handler.settleAndCredit(0, 10 ether, 3); // provider pEntry, 3 entries
        handler.fundRewardsPool(1 ether); // unbacked surplus
        handler.claimRewards(0); // pEntry
        handler.claimRewards(4); // validatorPool
        handler.claimRewards(5); // securityPool
        handler.claimRewards(6); // ReentrantClaimer (ecosystem)
        handler.pullFeeShare(2); // funder triggers the treasury pull
        handler.replayBatchProbe(0);
        handler.replaySessionRoleProbe(0);
        handler.unauthorizedProbe(0);
        handler.unauthorizedProbe(1);
        handler.unauthorizedProbe(2);
        handler.unauthorizedProbe(3);

        assertEq(handler.ghostWithdrawalIdsLength(), 2, "two withdrawals queued");
        assertEq(handler.ghostExecutedTotal(), 1 ether, "one payout executed");
        assertEq(handler.ghostCanceledTotal(), 2 ether, "one withdrawal canceled");
        assertEq(handler.ghostBoundaryExecutes(), 1, "boundary execution exercised");
        assertEq(handler.ghostPermissionlessExecutes(), 1, "permissionless execution exercised");
        assertEq(recA.balance, 1 ether, "recA paid");
        assertEq(recB.balance, 0, "canceled withdrawal never paid");
        assertEq(handler.ghostPoolFunded(), 11 ether, "backed payout plus surplus");
        assertEq(handler.ghostCreditedTotal(), 10 ether, "split books exactly the payout");
        assertEq(handler.ghostClaimedTotal(), 10 ether, "every booked share claimed or pulled");
        assertEq(_sumClaimable(), 0, "no booking left");
        assertEq(address(rewards).balance, 1 ether, "surplus stays in the pool");
        assertEq(handler.ghostBatchReplayBlocks(), 1, "batch replay probe blocked");
        assertEq(handler.ghostSessionReplayBlocks(), 1, "session-role replay probe blocked");
        assertEq(handler.ghostUnauthorizedBlocks(), 4, "all four unauthorized probes blocked");
        assertEq(
            handler.reentrantRecipient().executeGuardBlocks(), 0, "no payout reached the reentrancy recipient here"
        );
        assertEq(handler.reentrantPool().claimGuardBlocks(), 1, "re-entrant claim hit the guard");

        invariant_treasuryConservation();
        invariant_globalValueConservation();
        invariant_recipientNeverOverpaid();
        invariant_withdrawalLedgerMirrorsLive();
        invariant_releaseMonotonicOverTime();
        invariant_withdrawalScheduleMonotonic();
        invariant_canceledWithdrawalsNeverPaid();
        invariant_rewardsPoolConservation();
        invariant_claimAccounting();
        invariant_noDoubleCredit();
        invariant_onlyAuthorizedPaths();
        invariant_reentrancyBlocked();
        invariant_feeShareBridgeConservation();
        invariant_noPauseSurfaceOnCustodyContracts();
    }
}
