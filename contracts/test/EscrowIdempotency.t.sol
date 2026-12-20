// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Vm} from "forge-std/Vm.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ReentrancyGuard} from "../src/common/ReentrancyGuard.sol";
import {EscrowVault} from "../src/payments/EscrowVault.sol";
import {Settlement} from "../src/payments/Settlement.sol";
import {Vouchers} from "../src/payments/Vouchers.sol";
import {RewardsDistributor} from "../src/rewards/RewardsDistributor.sol";
import {StarsFixture} from "./StarsFixture.sol";

/**
 * @title EscrowIdempotencyTest — settlement idempotency + accounting conservation.
 * @notice Fuzz-backed suite proving that batch settlement is idempotent per
 *         batchId AND per (session, provider), that a batch of N vouchers books
 *         exactly the sum of the voucher amounts, that stale/expired evidence
 *         and over-remainder claims are rejected, that the withdraw paths
 *         (escrow refund, distributor claim) revert at zero and cannot
 *         over-withdraw, that reentrancy on settle/withdraw is blocked by the
 *         guard, and that STV is conserved globally under every ordering.
 * @dev Reuses the StarsFixture deployment/actor set (same wiring as
 *      script/Deploy.s.sol) and its openEscrow / signedClaim / warp helpers.
 * @dev VIA_IR TRAP (repo-documented, see Treasury.t.sol): a local
 *      `block.timestamp` read can be rematerialized after vm.warp calls, which
 *      would silently shift timestamp expectations. Every timestamp this suite
 *      compares against is therefore anchored in STORAGE (`tsAnchor`) before
 *      any warp and read back from that anchor afterwards.
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */
contract EscrowIdempotencyTest is StarsFixture {
    // ------------------------------------------------------------------
    // Constants
    // ------------------------------------------------------------------

    /// @dev Distinct receipts roots: the batchId is the keccak256 content hash
    ///      of (provider, sessionIds, vouchers, receiptsRoot), so a different
    ///      root yields a different batchId for otherwise identical claims.
    bytes32 internal constant RECEIPTS_ROOT_A = keccak256("idempotency-receipts-A");
    bytes32 internal constant RECEIPTS_ROOT_B = keccak256("idempotency-receipts-B");

    // Event topic0 constants (signature hashes) for vm.recordLogs assertions.
    bytes32 internal constant BATCH_SUBMITTED_TOPIC = keccak256("BatchSubmitted(bytes32,address,uint256,uint256)");
    bytes32 internal constant SESSION_SETTLED_TOPIC =
        keccak256("SessionSettled(bytes32,address,uint8,uint256,uint256)");
    bytes32 internal constant BATCH_SETTLED_TOPIC =
        keccak256("BatchSettled(bytes32,address,uint256,uint256,uint256,uint256,uint256,uint256)");
    bytes32 internal constant BATCH_FINALIZED_TOPIC = keccak256("BatchFinalized(bytes32,address,uint256,address)");

    /// @dev VIA_IR TRAP anchor (see contract NatSpec): timestamp expectations
    ///      are anchored here in storage BEFORE any vm.warp and reused after.
    uint256 private tsAnchor;

    /// @dev Balance the forge runner funds THIS test contract with before
    ///      setUp() runs (not part of setupTotalWei). Captured once at the top
    ///      of setUp so `_assertGlobalConservation` can count the contract's
    ///      balance relative to that baseline.
    uint256 private contractBaselineWei;

    // ------------------------------------------------------------------
    // Setup
    // ------------------------------------------------------------------

    /// @dev Captures the runner-funded baseline before the fixture deals any
    ///      actor balances, then brings up the standard fixture generation.
    function setUp() public virtual override {
        contractBaselineWei = address(this).balance;
        super.setUp();
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    function _circuit(string memory tag) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked("idempotency-circuit-", tag));
    }

    /// @dev Signs against a specific Settlement's EIP-712 domain with an
    ///      explicit expiry (the fixture's signedClaim pins now + 1 day).
    function _signedClaimOn(
        Settlement target,
        bytes32 sessionId,
        address provider,
        uint256 nonce,
        uint256 amount,
        uint256 expiry
    ) internal view returns (Settlement.VoucherClaim memory) {
        bytes32 digest = target.voucherDigest(sessionId, provider, amount, nonce, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);
        return Settlement.VoucherClaim({
            sessionId: sessionId,
            nonce: nonce,
            cumulativeAmountWei: amount,
            expiry: expiry,
            signature: abi.encodePacked(r, s, v)
        });
    }

    /// @dev Builds a single-voucher claim array for `provider` WITHOUT touching
    ///      the chain: `vm.expectRevert` is consumed by the very next call frame
    ///      (including the view `voucherDigest` staticcall `signedClaim` makes),
    ///      so every claim used under `vm.expectRevert` must be built BEFORE the
    ///      cheatcode, and only `_submitSingle` may follow it.
    function _singleClaim(bytes32 sessionId, address provider, uint256 nonce, uint256 amount)
        internal
        view
        returns (Settlement.VoucherClaim[] memory claims)
    {
        claims = new Settlement.VoucherClaim[](1);
        claims[0] = signedClaim(sessionId, provider, nonce, amount);
    }

    /// @dev One-entry sessionIds array for a single-voucher batch.
    function _singleSession(bytes32 sessionId) internal pure returns (bytes32[] memory sessionIds) {
        sessionIds = new bytes32[](1);
        sessionIds[0] = sessionId;
    }

    /// @dev Submits a pre-built single-voucher batch as `provider` and returns
    ///      its id. Chain-touching only (no view prelude), so it is safe to call
    ///      directly after `vm.expectRevert`.
    function _submitSingle(
        address provider,
        bytes32 sessionId,
        Settlement.VoucherClaim[] memory claims,
        bytes32 receiptsRoot
    ) internal returns (bytes32 batchId) {
        vm.prank(provider);
        batchId = settlement.submitBatch(provider, _singleSession(sessionId), claims, receiptsRoot);
    }

    /// @dev Submits a single-voucher batch as `provider` and returns its id.
    function _settleSingle(address provider, bytes32 sessionId, uint256 nonce, uint256 amount, bytes32 receiptsRoot)
        internal
        returns (bytes32 batchId)
    {
        batchId = _submitSingle(provider, sessionId, _singleClaim(sessionId, provider, nonce, amount), receiptsRoot);
    }

    /// @dev Recomputes the batch content hash exactly as Settlement does.
    function _batchIdOf(
        address provider,
        bytes32[] memory sessionIds,
        Settlement.VoucherClaim[] memory claims,
        bytes32 receiptsRoot
    ) internal pure returns (bytes32) {
        return keccak256(abi.encode(provider, sessionIds, claims, receiptsRoot));
    }

    /// @dev Booked split of one claim: the claimant's role slice plus the four
    ///      pool shares (the unrouted slice returns to the refundable remainder).
    function _bookedPayoutOf(uint256 amountWei, uint8 roleBit) internal view returns (uint256) {
        (, uint256 treasuryWei, uint256 validatorWei, uint256 securityWei, uint256 ecosystemWei) =
            settlement.splitAmounts(amountWei);
        return
            settlement.providerRoleShare(amountWei, roleBit) + treasuryWei + validatorWei + securityWei + ecosystemWei;
    }

    /// @dev Warps past the batch's dispute window and finalizes it.
    function _finalizeBatch(bytes32 batchId) internal {
        warpPastDisputeWindow(batchId);
        settlement.finalizeBatch(batchId);
    }

    /// @dev Counts recorded logs of `topic0` emitted by `emitter`.
    function _countLogs(Vm.Log[] memory entries, address emitter, bytes32 topic0)
        internal
        pure
        returns (uint256 count)
    {
        for (uint256 i = 0; i < entries.length; ++i) {
            if (entries[i].emitter == emitter && entries[i].topics.length > 0 && entries[i].topics[0] == topic0) {
                ++count;
            }
        }
    }

    /// @dev Global STV conservation: every wei dealt in setUp is still in the
    ///      world (actors, pools, staking, escrow, rewards, or the contracts).
    ///      `treasuryPool` aliases the deployed Treasury contract (fixture
    ///      wiring), so the treasury balance is counted exactly once via it.
    ///      The test contract's own balance is counted RELATIVE to the baseline
    ///      the forge runner funds it with before setUp (`contractBaselineWei`),
    ///      so value leaking into this contract still fails the check while the
    ///      runner's own funding is not mistaken for created value.
    function _assertGlobalConservation() internal view {
        uint256 accounted = pEntry.balance + pMiddle.balance + pExit.balance + client.balance + owner.balance
            + outsider.balance + treasuryPool.balance + validatorPool.balance + securityPool.balance
            + ecosystemPool.balance + address(staking).balance + address(escrow).balance + address(rewards).balance
            + address(marketplace).balance + address(registry).balance + address(governor).balance
            + address(adapter).balance + address(vouchers).balance + address(settlement).balance
            + (address(this).balance - contractBaselineWei);
        assertEq(accounted, setupTotalWei, "global STV conservation");
    }

    // ------------------------------------------------------------------
    // 1. Batch-id idempotency: the same batch executes at most once
    // ------------------------------------------------------------------

    /// @dev Settling the same batch content twice: the second submission reverts
    ///      Settlement__BatchAlreadyExecuted (the documented idempotency error —
    ///      rejection is by revert, never a silent no-op) and books nothing.
    function test_settleSameBatchTwice_revertsAndDoesNotDoublePay() public {
        bytes32 c = _circuit("same-batch-twice");
        uint256 escrowId = openEscrow(c);

        uint256 claimWei = 0.4 ether;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = signedClaim(c, pExit, 1, claimWei);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;
        bytes32 batchId = _batchIdOf(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        vm.prank(pExit);
        bytes32 submittedId = settlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);
        assertEq(submittedId, batchId, "batchId is the submission content hash");

        uint256 expectedPayout = _bookedPayoutOf(claimWei, StarsConfig.ROLE_EXIT);
        assertEq(escrow.totalClaimedWei(), claimWei);
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT - claimWei);
        (,, uint256 totalWei, uint256 payoutWei,,,,,,,) = settlement.batches(batchId);
        assertEq(totalWei, claimWei);
        assertEq(payoutWei, expectedPayout);

        // Replay of the identical batch content: typed idempotency revert.
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__BatchAlreadyExecuted.selector, batchId));
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        // Nothing double-paid: identical accounting after the rejected replay.
        assertEq(escrow.totalClaimedWei(), claimWei);
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT - claimWei);
        (,, uint256 totalAfter, uint256 payoutAfter,,,,,,,) = settlement.batches(batchId);
        assertEq(totalAfter, claimWei);
        assertEq(payoutAfter, expectedPayout);
        assertTrue(settlement.sessionProviderSettled(c, pExit));

        // Payout side: finalize once, replay finalization, payout booked once.
        _finalizeBatch(batchId);
        assertEq(escrow.totalPaidOutWei(), expectedPayout);
        assertEq(rewards.claimableOf(pExit), settlement.providerRoleShare(claimWei, StarsConfig.ROLE_EXIT));
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__BatchAlreadyFinalized.selector, batchId));
        settlement.finalizeBatch(batchId);
        assertEq(escrow.totalPaidOutWei(), expectedPayout);
        assertEq(address(rewards).balance, expectedPayout);
    }

    /// @dev A rejected replay emits NOTHING: the log buffer stays empty.
    function test_settleSameBatchTwice_rejectedReplayEmitsNoEvents() public {
        bytes32 c = _circuit("replay-no-events");
        openEscrow(c);

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = signedClaim(c, pExit, 1, 0.4 ether);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;
        bytes32 batchId = _batchIdOf(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        vm.recordLogs();
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__BatchAlreadyExecuted.selector, batchId));
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        Vm.Log[] memory entries = vm.getRecordedLogs();
        assertEq(entries.length, 0, "a rejected replay emits no events");
    }

    // ------------------------------------------------------------------
    // 2. Exact-sum accounting for a batch of N vouchers
    // ------------------------------------------------------------------

    /// @dev A batch of three vouchers books EXACTLY the sum of the voucher
    ///      amounts: the claimed bucket grows by the sum, each escrow remainder
    ///      drops by exactly its own voucher amount (execution is credit-only,
    ///      so the vault balance still custodies everything), and at
    ///      finalization the vault balance drops by exactly the booked payout
    ///      while the distributor balance grows by exactly the same amount.
    ///      The provider's claimable balance grows by exactly its role slices
    ///      and the pools by exactly their shares — sum of parts == whole.
    function test_batchOfThreeVouchers_paysExactlyTheSumOfVoucherAmounts() public {
        bytes32 c1 = _circuit("sum-1");
        bytes32 c2 = _circuit("sum-2");
        bytes32 c3 = _circuit("sum-3");
        uint256 id1 = openEscrow(c1);
        uint256 id2 = openEscrow(c2);
        uint256 id3 = openEscrow(c3);

        uint256 a1 = 0.1 ether;
        uint256 a2 = 0.2 ether;
        uint256 a3 = 0.3 ether;
        uint256[3] memory amounts = [a1, a2, a3];
        uint256 sum = a1 + a2 + a3;

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](3);
        claims[0] = signedClaim(c1, pExit, 1, a1);
        claims[1] = signedClaim(c2, pExit, 1, a2);
        claims[2] = signedClaim(c3, pExit, 1, a3);
        bytes32[] memory sessionIds = new bytes32[](3);
        sessionIds[0] = c1;
        sessionIds[1] = c2;
        sessionIds[2] = c3;

        vm.prank(pExit);
        bytes32 batchId = settlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        // The batch books exactly the sum of the voucher amounts.
        (
            ,,
            uint256 totalWei,
            uint256 payoutWei,
            uint256 providerWei,
            uint256 treasuryWei,
            uint256 validatorWei,
            uint256 securityWei,
            uint256 ecosystemWei,,
        ) = settlement.batches(batchId);
        assertEq(totalWei, sum, "batch total == sum of voucher amounts");
        assertEq(escrow.totalClaimedWei(), sum, "claimed bucket grows by exactly the sum");
        // Each escrow remainder drops by exactly its own voucher amount.
        assertEq(escrow.remainingOf(id1), ESCROW_AMOUNT - a1);
        assertEq(escrow.remainingOf(id2), ESCROW_AMOUNT - a2);
        assertEq(escrow.remainingOf(id3), ESCROW_AMOUNT - a3);
        assertEq(address(escrow).balance, 3 * ESCROW_AMOUNT, "credit-only: no STV moved yet");

        // Sum-of-parts per booked claim: claim == payout + unrouted slice.
        // (The auto-getter indexes the claims array one entry at a time.)
        uint256 payoutTotal;
        uint256 unclaimedTotal;
        uint256 expProvider;
        uint256 expTreasury;
        uint256 expValidator;
        uint256 expSecurity;
        uint256 expEcosystem;
        for (uint256 i = 0; i < 3; ++i) {
            (,,, uint256 bookClaimWei, uint256 bookPayoutWei,, uint256 bookUnclaimedWei) =
                settlement.batchClaims(batchId, i);
            uint256 expectedPayout = _bookedPayoutOf(amounts[i], StarsConfig.ROLE_EXIT);
            assertEq(bookClaimWei, amounts[i]);
            assertEq(bookPayoutWei, expectedPayout);
            assertEq(bookUnclaimedWei, amounts[i] - expectedPayout);
            payoutTotal += bookPayoutWei;
            unclaimedTotal += bookUnclaimedWei;
            expProvider += settlement.providerRoleShare(amounts[i], StarsConfig.ROLE_EXIT);
            (, uint256 t, uint256 v, uint256 s, uint256 e) = settlement.splitAmounts(amounts[i]);
            expTreasury += t;
            expValidator += v;
            expSecurity += s;
            expEcosystem += e;
        }
        assertEq(payoutWei, payoutTotal);
        assertEq(providerWei, expProvider);
        assertEq(treasuryWei, expTreasury);
        assertEq(validatorWei, expValidator);
        assertEq(securityWei, expSecurity);
        assertEq(ecosystemWei, expEcosystem);
        assertEq(sum, payoutWei + unclaimedTotal, "claim sum == booked payout + unrouted slice");

        // Finalization moves exactly the booked payout out of the vault.
        _finalizeBatch(batchId);
        assertEq(escrow.totalPaidOutWei(), payoutTotal);
        assertEq(address(rewards).balance, payoutTotal, "distributor grows by exactly the payout");
        assertEq(address(escrow).balance, 3 * ESCROW_AMOUNT - payoutTotal, "vault drops by exactly the payout");
        assertEq(rewards.claimableOf(pExit), expProvider, "provider claimable grows by exactly its role slices");
        assertEq(rewards.claimableOf(treasuryPool), expTreasury);
        assertEq(rewards.claimableOf(validatorPool), expValidator);
        assertEq(rewards.claimableOf(securityPool), expSecurity);
        assertEq(rewards.claimableOf(ecosystemPool), expEcosystem);

        // The client recovers the unrouted slice through the refund path.
        uint256 clientBefore = client.balance;
        warpPastLockTimeout(id1); // all three escrows share lockedAt
        vm.startPrank(client);
        escrow.refund(id1);
        escrow.refund(id2);
        escrow.refund(id3);
        vm.stopPrank();
        assertEq(client.balance, clientBefore + 3 * ESCROW_AMOUNT - payoutTotal);
        assertEq(address(escrow).balance, 0);

        // Everyone pulls; the distributor empties and STV is globally conserved.
        vm.startPrank(pExit);
        rewards.claim();
        vm.stopPrank();
        vm.startPrank(treasuryPool);
        rewards.claim();
        vm.stopPrank();
        vm.startPrank(validatorPool);
        rewards.claim();
        vm.stopPrank();
        vm.startPrank(securityPool);
        rewards.claim();
        vm.stopPrank();
        vm.startPrank(ecosystemPool);
        rewards.claim();
        vm.stopPrank();
        assertEq(address(rewards).balance, 0);
        _assertGlobalConservation();
    }

    // ------------------------------------------------------------------
    // 3. Double-spend across batches (per-(session, provider) settle-once)
    // ------------------------------------------------------------------

    /// @dev Replaying the SAME signed voucher under a different batchId
    ///      (different receipts root => different content hash) is rejected:
    ///      the per-(session, provider) settle-once mark is the cross-batch
    ///      double-spend lock.
    function test_replayedVoucherInDifferentBatchId_rejected() public {
        bytes32 c = _circuit("cross-batch-replay");
        uint256 escrowId = openEscrow(c);

        // One signed voucher, submitted twice under two different receipts
        // roots (=> two different batchIds).
        Settlement.VoucherClaim[] memory claims = _singleClaim(c, pExit, 1, 0.4 ether);
        bytes32 firstBatchId = _submitSingle(pExit, c, claims, RECEIPTS_ROOT_A);
        bytes32 replayBatchId = _batchIdOf(pExit, _singleSession(c), claims, RECEIPTS_ROOT_B);
        assertTrue(replayBatchId != firstBatchId, "the replay really is a different batchId");

        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, c, pExit));
        _submitSingle(pExit, c, claims, RECEIPTS_ROOT_B);

        // Nothing was booked by the rejected replay.
        assertEq(escrow.totalClaimedWei(), 0.4 ether);
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT - 0.4 ether);
        (uint256 nonce, uint256 amount,) = vouchers.getVoucher(c, pExit);
        assertEq(nonce, 1, "voucher high-water mark unchanged");
        assertEq(amount, 0.4 ether);
        assertEq(
            _batchIdOf(pExit, _singleSession(c), claims, RECEIPTS_ROOT_A), firstBatchId, "content hash is deterministic"
        );
        (,,,,,,,,, uint256 replaySettledAt,) = settlement.batches(replayBatchId);
        assertEq(replaySettledAt, 0, "rejected batch was never recorded");
    }

    /// @dev A FRESH, correctly signed higher-nonce voucher in a new batch is
    ///      still a double spend of the same (session, provider) pair.
    function test_freshHigherNonceVoucherInNewBatch_rejected() public {
        bytes32 c = _circuit("higher-nonce-replay");
        uint256 escrowId = openEscrow(c);

        _settleSingle(pExit, c, 1, 0.4 ether, RECEIPTS_ROOT_A);

        Settlement.VoucherClaim[] memory fresh = _singleClaim(c, pExit, 2, 0.5 ether);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, c, pExit));
        _submitSingle(pExit, c, fresh, RECEIPTS_ROOT_B);

        // The rejected batch left no voucher state behind.
        (uint256 nonce, uint256 amount,) = vouchers.getVoucher(c, pExit);
        assertEq(nonce, 1);
        assertEq(amount, 0.4 ether);
        assertEq(escrow.totalClaimedWei(), 0.4 ether);
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT - 0.4 ether);
    }

    // ------------------------------------------------------------------
    // 4. Stale evidence: expired vouchers, stale nonces, open dispute window
    // ------------------------------------------------------------------

    /// @dev Real rule (Vouchers.recordVoucher): `expiry < block.timestamp`
    ///      reverts Vouchers__VoucherExpired — so a voucher expiring exactly
    ///      now is still live. The rejected batch books nothing.
    function test_expiredVoucher_rejected_andExpiryEqualToNowIsLive() public {
        bytes32 c = _circuit("expired-voucher");
        uint256 escrowId = openEscrow(c);

        // VIA_IR TRAP: anchor the timestamp in storage before comparing.
        tsAnchor = block.timestamp;
        uint256 staleExpiry = tsAnchor - 1;

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signedClaimOn(settlement, c, pExit, 1, 0.1 ether, staleExpiry);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;

        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__VoucherExpired.selector, c, staleExpiry, tsAnchor));
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        // The rejected batch booked nothing.
        assertEq(escrow.totalClaimedWei(), 0);
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT);
        assertFalse(settlement.sessionProviderSettled(c, pExit));
        (uint256 nonce, uint256 amount,) = vouchers.getVoucher(c, pExit);
        assertEq(nonce, 0);
        assertEq(amount, 0);

        // Boundary: expiry == block.timestamp is still inside the window.
        Settlement.VoucherClaim[] memory liveClaims = new Settlement.VoucherClaim[](1);
        liveClaims[0] = _signedClaimOn(settlement, c, pExit, 1, 0.1 ether, tsAnchor);
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, liveClaims, RECEIPTS_ROOT_A);
        assertEq(escrow.totalClaimedWei(), 0.1 ether);
    }

    /// @dev Real rule: the settle-once mark runs BEFORE Vouchers.recordVoucher
    ///      in Settlement.submitBatch, so a replayed (session, provider) pair
    ///      surfaces Settlement__SessionAlreadySettled for equal, lower AND
    ///      higher nonces alike. Vouchers' own stale-nonce rule is
    ///      defense-in-depth shadowed by the earlier mark (unreachable through
    ///      submitBatch because the mark and the voucher record are written in
    ///      the same atomic frame) — the high-water mark stays intact.
    function test_replayedStaleNonce_dominatedBySettleOnceMark() public {
        bytes32 c = _circuit("stale-nonce");
        uint256 escrowId = openEscrow(c);

        _settleSingle(pExit, c, 7, 0.4 ether, RECEIPTS_ROOT_A);

        // Pre-build the three replays (equal / lower / higher nonce) so only
        // the submission call frame follows each vm.expectRevert.
        Settlement.VoucherClaim[] memory equalNonce = _singleClaim(c, pExit, 7, 0.4 ether);
        Settlement.VoucherClaim[] memory lowerNonce = _singleClaim(c, pExit, 6, 0.3 ether);
        Settlement.VoucherClaim[] memory higherNonce = _singleClaim(c, pExit, 8, 0.5 ether);

        // Equal nonce, new batch.
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, c, pExit));
        _submitSingle(pExit, c, equalNonce, RECEIPTS_ROOT_B);
        // Lower nonce, new batch.
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, c, pExit));
        _submitSingle(pExit, c, lowerNonce, RECEIPTS_ROOT_B);
        // Higher nonce, new batch.
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, c, pExit));
        _submitSingle(pExit, c, higherNonce, RECEIPTS_ROOT_B);

        (uint256 nonce, uint256 amount,) = vouchers.getVoucher(c, pExit);
        assertEq(nonce, 7, "high-water mark intact");
        assertEq(amount, 0.4 ether);
        assertEq(escrow.totalClaimedWei(), 0.4 ether);
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT - 0.4 ether);
    }

    /// @dev Real rule (Settlement.finalizeBatch): `block.timestamp < closesAt`
    ///      keeps the batch open (Settlement__DisputeWindowOpen); at exactly
    ///      closesAt the window is closed. Warps are anchor-driven (via_ir).
    function test_finalizeBeforeDisputeWindowCloses_rejected() public {
        bytes32 c = _circuit("dispute-window");
        openEscrow(c);
        bytes32 batchId = _settleSingle(pExit, c, 1, 0.4 ether, RECEIPTS_ROOT_A);

        (,,,,,,,,, uint256 settledAt,) = settlement.batches(batchId);
        tsAnchor = settledAt; // storage anchor before any warp
        uint256 closesAt = tsAnchor + settlement.DISPUTE_WINDOW();

        vm.warp(closesAt - 1);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__DisputeWindowOpen.selector, batchId, closesAt));
        settlement.finalizeBatch(batchId);

        vm.warp(closesAt);
        settlement.finalizeBatch(batchId);
        (,,,,,,,,,, bool finalized) = settlement.batches(batchId);
        assertTrue(finalized);
        assertEq(escrow.totalPaidOutWei(), _bookedPayoutOf(0.4 ether, StarsConfig.ROLE_EXIT));
    }

    // ------------------------------------------------------------------
    // 6. Withdraw paths: zero-balance and over-balance reverts
    // ------------------------------------------------------------------

    /// @dev Pull-based distributor claim with nothing booked reverts
    ///      Rewards__NothingToClaim; after a full claim the second claim finds
    ///      a zero balance and reverts again (no double-withdraw).
    function test_claimWithZeroBookedBalance_reverts() public {
        // Nothing booked at all.
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NothingToClaim.selector, pExit));
        vm.prank(pExit);
        rewards.claim();

        // Book, claim fully, then claim again.
        bytes32 c = _circuit("claim-zero");
        openEscrow(c);
        bytes32 batchId = _settleSingle(pExit, c, 1, 0.4 ether, RECEIPTS_ROOT_A);
        _finalizeBatch(batchId);

        uint256 share = settlement.providerRoleShare(0.4 ether, StarsConfig.ROLE_EXIT);
        uint256 payout = _bookedPayoutOf(0.4 ether, StarsConfig.ROLE_EXIT);
        uint256 before = pExit.balance;
        vm.prank(pExit);
        rewards.claim();
        assertEq(pExit.balance, before + share, "claim moves exactly the booked share");
        assertEq(address(rewards).balance, payout - share);
        assertEq(rewards.claimableOf(pExit), 0, "booked balance fully withdrawn");

        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NothingToClaim.selector, pExit));
        vm.prank(pExit);
        rewards.claim();
        assertEq(pExit.balance, before + share, "rejected second claim moved nothing");
        _assertGlobalConservation();
    }

    /// @dev Escrow refund with a zero remainder reverts Escrow__NothingToRefund
    ///      (withdraw-to-zero on the escrow side); the permissionless refund
    ///      still returns the full remainder exactly once before that.
    function test_refundWithZeroRemaining_reverts() public {
        bytes32 c = _circuit("refund-zero");
        uint256 escrowId = openEscrow(c);

        uint256 clientBefore = client.balance;
        warpPastLockTimeout(escrowId);
        vm.prank(client);
        escrow.refund(escrowId);
        assertEq(client.balance, clientBefore + ESCROW_AMOUNT);
        assertEq(address(escrow).balance, 0);
        assertEq(escrow.totalRefundedWei(), ESCROW_AMOUNT);
        assertEq(uint8(escrow.stateOf(escrowId)), uint8(EscrowVault.EscrowState.Refunded));

        vm.expectRevert(abi.encodeWithSelector(EscrowVault.Escrow__NothingToRefund.selector, escrowId));
        vm.prank(client);
        escrow.refund(escrowId);
        assertEq(escrow.totalRefundedWei(), ESCROW_AMOUNT, "rejected second refund moved nothing");
    }

    /// @dev Withdraw-more-than-balance: a voucher above the session remainder
    ///      reverts Settlement__VoucherOverCap (the cap check is the
    ///      settlement-level over-withdraw gate), including cross-provider
    ///      claims against the leftover remainder. The pull-based distributor
    ///      claim has no amount parameter, so it cannot over-withdraw by
    ///      construction — it moves exactly the booked balance.
    function test_voucherOverEscrowRemainder_rejected() public {
        bytes32 c = _circuit("over-remainder");
        uint256 escrowId = openEscrow(c);

        // Direct over-escrow claim: 2 ether against a 1 ether escrow. The
        // claim is built first so only the submission follows expectRevert.
        Settlement.VoucherClaim[] memory overEscrow = _singleClaim(c, pExit, 1, 2 ether);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__VoucherOverCap.selector, c, 2 ether));
        _submitSingle(pExit, c, overEscrow, RECEIPTS_ROOT_A);
        assertEq(escrow.totalClaimedWei(), 0);
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT);
        assertFalse(settlement.sessionProviderSettled(c, pExit), "atomic rejection unmarks the pair");

        // Cap is against the REMAINDER: after pExit books 0.6 ether, pMiddle's
        // cross-provider claim above the leftover 0.4 ether is rejected too.
        _settleSingle(pExit, c, 1, 0.6 ether, RECEIPTS_ROOT_A);
        Settlement.VoucherClaim[] memory overRemainder = _singleClaim(c, pMiddle, 1, 0.5 ether);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__VoucherOverCap.selector, c, 0.5 ether));
        _submitSingle(pMiddle, c, overRemainder, RECEIPTS_ROOT_B);
        assertEq(escrow.totalClaimedWei(), 0.6 ether, "rejected over-remainder claim booked nothing");
        assertEq(escrow.remainingOf(escrowId), 0.4 ether);

        // The in-remainder claim still settles, and exhausts the escrow.
        _settleSingle(pMiddle, c, 1, 0.4 ether, RECEIPTS_ROOT_B);
        assertEq(escrow.totalClaimedWei(), 1 ether);
        assertEq(escrow.remainingOf(escrowId), 0);

        // Any further claim on the exhausted remainder is over cap (1 > 0).
        Settlement.VoucherClaim[] memory oneWei = _singleClaim(c, pEntry, 1, 1);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__VoucherOverCap.selector, c, 1));
        _submitSingle(pEntry, c, oneWei, RECEIPTS_ROOT_A);
        assertEq(escrow.totalClaimedWei(), 1 ether);
        assertFalse(settlement.sessionProviderSettled(c, pEntry));
        _assertGlobalConservation();
    }

    /// @dev Zero-address payout target: neither withdraw path takes a recipient
    ///      (the refund goes to the exact locking wallet, the distributor claim
    ///      to msg.sender), so the only way a payout could reach address(0) is
    ///      an UNWIRED distributor. EscrowVault gates that BEFORE any effect
    ///      (Escrow__RewardsNotWired — a native call to address(0) would
    ///      otherwise succeed silently and burn the payout), so the whole
    ///      finalization reverts atomically and nothing moves or is marked.
    ///      Fresh generation: vault wiring is one-time.
    function test_payoutWithUnwiredZeroDistributor_revertsAndMovesNothing() public {
        EscrowVault bareVault = new EscrowVault(address(this));
        Vouchers bareVouchers = new Vouchers(address(this), address(bareVault));
        Settlement bareSettlement =
            new Settlement(address(this), address(registry), address(bareVault), address(bareVouchers));
        bareVault.setSettlement(address(bareSettlement));
        bareVouchers.setSettlement(address(bareSettlement));
        bareSettlement.setRewards(address(rewards));
        bareSettlement.setAdapter(address(adapter));
        // Deliberately NOT wired: bareVault.setRewardsDistributor(...) — the
        // vault's payout target is still address(0).
        assertEq(bareVault.rewardsDistributor(), address(0));
        vm.expectRevert(EscrowVault.Escrow__WiringZeroAddress.selector);
        bareVault.setRewardsDistributor(address(0));

        bytes32 c = _circuit("zero-distributor");
        address[3] memory providers = [pEntry, pMiddle, pExit];
        vm.prank(client);
        bareVault.lockEscrow{value: ESCROW_AMOUNT}(c, QUOTE_HASH, providers);
        uint256 bareEscrowId = bareVault.escrowIdOf(c);
        vm.prank(client);
        bareVault.activate(bareEscrowId);

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signedClaimOn(bareSettlement, c, pExit, 1, 0.4 ether, block.timestamp + 1 days);
        vm.prank(pExit);
        bytes32 batchId = bareSettlement.submitBatch(pExit, _singleSession(c), claims, RECEIPTS_ROOT_A);

        (,,,,,,,,, uint256 settledAt,) = bareSettlement.batches(batchId);
        vm.warp(settledAt + bareSettlement.DISPUTE_WINDOW() + 1);
        vm.expectRevert(EscrowVault.Escrow__RewardsNotWired.selector);
        bareSettlement.finalizeBatch(batchId);

        // Nothing moved and nothing was marked: the batch is still open for
        // finalization and the vault still custodies every wei.
        assertEq(address(bareVault).balance, ESCROW_AMOUNT, "no payout left the vault");
        assertEq(bareVault.totalPaidOutWei(), 0);
        assertEq(bareVault.totalClaimedWei(), 0.4 ether);
        assertEq(bareVault.remainingOf(bareEscrowId), ESCROW_AMOUNT - 0.4 ether);
        (,,,,,,,,,, bool finalized) = bareSettlement.batches(batchId);
        assertFalse(finalized, "rejected finalization left the batch open");
        assertEq(rewards.claimableOf(pExit), 0, "nothing was credited");
        assertEq(client.balance, CLIENT_FUND - ESCROW_AMOUNT, "only the lock left the client");
    }

    // ------------------------------------------------------------------
    // 7. Refund conservation
    // ------------------------------------------------------------------

    /// @dev After settlement + finalization the client recovers EXACTLY the
    ///      refundable remainder; the escrow record and the global counters
    ///      close (amount == paidOut + refunded, totalLocked == totalPaidOut
    ///      + totalRefunded) and STV is conserved worldwide.
    function test_refundConservesClientsRemainingBalance() public {
        bytes32 c = _circuit("refund-conservation");
        uint256 escrowId = openEscrow(c);
        bytes32 batchId = _settleSingle(pExit, c, 1, 0.4 ether, RECEIPTS_ROOT_A);
        _finalizeBatch(batchId);

        uint256 payout = _bookedPayoutOf(0.4 ether, StarsConfig.ROLE_EXIT);
        uint256 remainder = escrow.remainingOf(escrowId);
        assertEq(remainder, ESCROW_AMOUNT - payout);

        uint256 clientBefore = client.balance;
        uint256 escrowBefore = address(escrow).balance;
        warpPastLockTimeout(escrowId);
        vm.prank(client);
        escrow.refund(escrowId);

        assertEq(client.balance, clientBefore + remainder, "client recovers exactly the remainder");
        assertEq(address(escrow).balance, escrowBefore - remainder);
        assertEq(escrow.remainingOf(escrowId), 0);
        assertEq(escrow.totalRefundedWei(), remainder);
        assertEq(uint8(escrow.stateOf(escrowId)), uint8(EscrowVault.EscrowState.Settled));

        // Record closure: amount == paidOut + refunded (no held slice).
        (,,,,, uint256 amountWei,,,, uint256 refundedWei,,) = escrow.escrows(escrowId);
        assertEq(amountWei, payout + refundedWei);
        // Global closure: totalLocked == totalPaidOut + totalRefunded.
        assertEq(escrow.totalLockedWei(), escrow.totalPaidOutWei() + escrow.totalRefundedWei());
        _assertGlobalConservation();
    }

    /// @dev Full three-provider lifecycle over one escrow: claims accumulate
    ///     across roles, payouts and pool credits sum to the booked total, the
    ///     client refunds the remainder, everyone pulls, nothing is stranded,
    ///     and the global STV conservation invariant holds at the end.
    function test_fullLifecycle_globalConservation() public {
        bytes32 c = _circuit("full-lifecycle");
        uint256 escrowId = openEscrow(c);

        bytes32 bEntry = _settleSingle(pEntry, c, 1, 0.2 ether, RECEIPTS_ROOT_A);
        bytes32 bMiddle = _settleSingle(pMiddle, c, 1, 0.2 ether, RECEIPTS_ROOT_B);
        bytes32 bExit = _settleSingle(pExit, c, 1, 0.2 ether, RECEIPTS_ROOT_A);

        assertEq(escrow.totalClaimedWei(), 0.6 ether);
        assertEq(escrow.remainingOf(escrowId), 0.4 ether);

        _finalizeBatch(bEntry);
        _finalizeBatch(bMiddle);
        _finalizeBatch(bExit);

        uint256 payoutTotal = _bookedPayoutOf(0.2 ether, StarsConfig.ROLE_ENTRY)
            + _bookedPayoutOf(0.2 ether, StarsConfig.ROLE_MIDDLE) + _bookedPayoutOf(0.2 ether, StarsConfig.ROLE_EXIT);
        assertEq(escrow.totalPaidOutWei(), payoutTotal);
        assertEq(address(rewards).balance, payoutTotal);
        // Sum of parts: every claimable share adds up to the moved payout.
        assertEq(
            rewards.claimableOf(pEntry) + rewards.claimableOf(pMiddle) + rewards.claimableOf(pExit)
                + rewards.claimableOf(treasuryPool) + rewards.claimableOf(validatorPool)
                + rewards.claimableOf(securityPool) + rewards.claimableOf(ecosystemPool),
            payoutTotal
        );

        // Client refunds the remainder; everyone pulls; nothing is stranded.
        warpPastLockTimeout(escrowId);
        vm.prank(client);
        escrow.refund(escrowId);
        assertEq(address(escrow).balance, 0);
        assertEq(client.balance, CLIENT_FUND - payoutTotal);

        vm.startPrank(pEntry);
        rewards.claim();
        vm.stopPrank();
        vm.startPrank(pMiddle);
        rewards.claim();
        vm.stopPrank();
        vm.startPrank(pExit);
        rewards.claim();
        vm.stopPrank();
        vm.startPrank(treasuryPool);
        rewards.claim();
        vm.stopPrank();
        vm.startPrank(validatorPool);
        rewards.claim();
        vm.stopPrank();
        vm.startPrank(securityPool);
        rewards.claim();
        vm.stopPrank();
        vm.startPrank(ecosystemPool);
        rewards.claim();
        vm.stopPrank();
        assertEq(address(rewards).balance, 0);

        // Record closure for the single escrow of this test.
        (,,,,, uint256 amountWei,,,, uint256 refundedWei,,) = escrow.escrows(escrowId);
        assertEq(amountWei, payoutTotal + refundedWei);
        assertEq(escrow.totalLockedWei(), escrow.totalPaidOutWei() + escrow.totalRefundedWei());
        _assertGlobalConservation();
    }

    // ------------------------------------------------------------------
    // 8. Reentrancy on settle / withdraw is blocked by the guard
    // ------------------------------------------------------------------

    /// @dev Withdraw reentrancy (escrow.refund): the client contract re-enters
    ///      refund() from its receive() during the payout. The guard reverts
    ///      the re-entered call with ReentrancyGuard__ReentrantCall (the
    ///      modifier runs before the body's NothingToRefund check), the outer
    ///      refund completes, and the remainder is paid exactly once.
    function test_reentrancyOnRefund_blockedByGuard() public {
        ReentrantRefundClient evilClient = new ReentrantRefundClient(escrow);
        // Test-local deal (deliberately outside setupTotalWei accounting).
        vm.deal(address(evilClient), 1 ether);
        address[3] memory providers = [pEntry, pMiddle, pExit];
        evilClient.lockAndActivate(_circuit("reentrant-refund"), QUOTE_HASH, providers, 1 ether);
        uint256 evilEscrowId = evilClient.escrowId();

        warpPastLockTimeout(evilEscrowId);
        evilClient.attackRefund();

        assertTrue(evilClient.guardBlockedReentry(), "re-entered refund hit the guard");
        assertEq(
            evilClient.lastRevertData(),
            abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector),
            "re-entry reverted with the guard error, not a later check"
        );
        assertEq(address(evilClient).balance, 1 ether, "remainder paid exactly once");
        assertEq(address(escrow).balance, 0);
        assertEq(escrow.totalRefundedWei(), 1 ether);
    }

    /// @dev Withdraw reentrancy (RewardsDistributor.claim): the ecosystem pool
    ///      is a contract that re-enters claim() from its receive() during the
    ///      payout. Fresh deployment generation (pool wiring is one-time).
    function test_reentrancyOnClaim_blockedByGuard() public {
        EscrowVault freshVault = new EscrowVault(address(this));
        Vouchers freshVouchers = new Vouchers(address(this), address(freshVault));
        Settlement freshSettlement =
            new Settlement(address(this), address(registry), address(freshVault), address(freshVouchers));
        RewardsDistributor freshRewards = new RewardsDistributor(address(this));
        ReentrantClaimer claimer = new ReentrantClaimer(freshRewards);

        freshVault.setSettlement(address(freshSettlement));
        freshVault.setRewardsDistributor(address(freshRewards));
        freshVouchers.setSettlement(address(freshSettlement));
        freshSettlement.setRewards(address(freshRewards));
        freshSettlement.setAdapter(address(adapter));
        freshRewards.setSettlement(address(freshSettlement));
        freshRewards.setPoolAddress(freshRewards.CATEGORY_TREASURY(), treasuryPool);
        freshRewards.setPoolAddress(freshRewards.CATEGORY_VALIDATOR_REWARDS(), validatorPool);
        freshRewards.setPoolAddress(freshRewards.CATEGORY_SECURITY_RESERVE(), securityPool);
        freshRewards.setPoolAddress(freshRewards.CATEGORY_ECOSYSTEM(), address(claimer));

        bytes32 c = _circuit("reentrant-claim");
        address[3] memory providers = [pEntry, pMiddle, pExit];
        vm.prank(client);
        freshVault.lockEscrow{value: ESCROW_AMOUNT}(c, QUOTE_HASH, providers);
        uint256 freshEscrowId = freshVault.escrowIdOf(c);
        vm.prank(client);
        freshVault.activate(freshEscrowId);

        uint256 voucherExpiry = block.timestamp + 1 days;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signedClaimOn(freshSettlement, c, pExit, 1, 0.4 ether, voucherExpiry);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;
        vm.prank(pExit);
        bytes32 batchId = freshSettlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        (,,,,,,,,, uint256 settledAt,) = freshSettlement.batches(batchId);
        vm.warp(settledAt + freshSettlement.DISPUTE_WINDOW() + 1);
        freshSettlement.finalizeBatch(batchId);

        (,,,, uint256 ecosystemShare) = freshSettlement.splitAmounts(0.4 ether);
        claimer.attackClaim();

        assertTrue(claimer.guardBlockedReentry(), "re-entered claim hit the guard");
        assertEq(
            claimer.lastRevertData(),
            abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector),
            "re-entry reverted with the guard error, not NothingToClaim"
        );
        assertEq(address(claimer).balance, ecosystemShare, "share paid exactly once");
        assertEq(freshRewards.claimableOf(address(claimer)), 0);
    }

    /// @dev Settle reentrancy (Settlement.finalizeBatch): the wired distributor
    ///      is a contract that re-enters finalizeBatch() from its receive()
    ///      during the escrow payout. The guard reverts the re-entered call,
    ///      the outer finalization completes, and the payout moves once.
    ///      Fresh deployment generation (rewards wiring is one-time).
    function test_reentrancyOnFinalize_blockedByGuard() public {
        MaliciousDistributor distributor = new MaliciousDistributor();
        EscrowVault freshVault = new EscrowVault(address(this));
        Vouchers freshVouchers = new Vouchers(address(this), address(freshVault));
        Settlement freshSettlement =
            new Settlement(address(this), address(registry), address(freshVault), address(freshVouchers));
        distributor.setTarget(freshSettlement);

        freshVault.setSettlement(address(freshSettlement));
        freshVault.setRewardsDistributor(address(distributor));
        freshVouchers.setSettlement(address(freshSettlement));
        freshSettlement.setRewards(address(distributor));
        freshSettlement.setAdapter(address(adapter));

        bytes32 c = _circuit("reentrant-finalize");
        address[3] memory providers = [pEntry, pMiddle, pExit];
        vm.prank(client);
        freshVault.lockEscrow{value: ESCROW_AMOUNT}(c, QUOTE_HASH, providers);
        uint256 freshEscrowId = freshVault.escrowIdOf(c);
        vm.prank(client);
        freshVault.activate(freshEscrowId);

        uint256 voucherExpiry = block.timestamp + 1 days;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signedClaimOn(freshSettlement, c, pExit, 1, 0.4 ether, voucherExpiry);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;
        vm.prank(pExit);
        bytes32 batchId = freshSettlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        (,,,,,,,,, uint256 settledAt,) = freshSettlement.batches(batchId);
        vm.warp(settledAt + freshSettlement.DISPUTE_WINDOW() + 1);
        distributor.setBatch(batchId);
        freshSettlement.finalizeBatch(batchId);

        uint256 payout = _bookedPayoutOf(0.4 ether, StarsConfig.ROLE_EXIT);
        assertTrue(distributor.guardBlockedReentry(), "re-entered finalizeBatch hit the guard");
        assertEq(
            distributor.lastRevertData(),
            abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector),
            "re-entry reverted with the guard error"
        );
        assertEq(address(distributor).balance, payout, "payout moved exactly once");
        assertEq(freshVault.totalPaidOutWei(), payout);
        (,,,,,,,,,, bool finalized) = freshSettlement.batches(batchId);
        assertTrue(finalized);
        assertEq(freshVault.remainingOf(freshEscrowId), ESCROW_AMOUNT - payout);
    }

    // ------------------------------------------------------------------
    // 9. Event emission: exactly one Settled-style event per batch
    // ------------------------------------------------------------------

    /// @dev Exactly one BatchSettled per successful batch (not one per
    ///      voucher) with the correct indexed args (batchId, provider) and
    ///      the aggregated share data.
    function test_exactlyOneBatchSettledEvent_withCorrectIndexedArgs() public {
        bytes32 c1 = _circuit("events-1");
        bytes32 c2 = _circuit("events-2");
        openEscrow(c1);
        openEscrow(c2);

        uint256 a1 = 0.1 ether;
        uint256 a2 = 0.2 ether;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](2);
        claims[0] = signedClaim(c1, pExit, 1, a1);
        claims[1] = signedClaim(c2, pExit, 1, a2);
        bytes32[] memory sessionIds = new bytes32[](2);
        sessionIds[0] = c1;
        sessionIds[1] = c2;
        bytes32 batchId = _batchIdOf(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        vm.recordLogs();
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);
        Vm.Log[] memory entries = vm.getRecordedLogs();

        assertEq(_countLogs(entries, address(settlement), BATCH_SUBMITTED_TOPIC), 1);
        assertEq(_countLogs(entries, address(settlement), SESSION_SETTLED_TOPIC), 2);
        assertEq(_countLogs(entries, address(settlement), BATCH_SETTLED_TOPIC), 1, "one BatchSettled per batch");

        uint256 expProvider = settlement.providerRoleShare(a1, StarsConfig.ROLE_EXIT)
            + settlement.providerRoleShare(a2, StarsConfig.ROLE_EXIT);
        (, uint256 t1, uint256 v1, uint256 s1, uint256 e1) = settlement.splitAmounts(a1);
        (, uint256 t2, uint256 v2, uint256 s2, uint256 e2) = settlement.splitAmounts(a2);

        for (uint256 i = 0; i < entries.length; ++i) {
            if (entries[i].emitter == address(settlement) && entries[i].topics[0] == BATCH_SETTLED_TOPIC) {
                assertEq(entries[i].topics.length, 3, "topic0 + two indexed args");
                assertEq(entries[i].topics[1], batchId, "indexed batchId");
                assertEq(address(uint160(uint256(entries[i].topics[2]))), pExit, "indexed provider");
                (
                    uint256 providerWei,
                    uint256 treasuryWei,
                    uint256 validatorWei,
                    uint256 securityWei,
                    uint256 ecosystemWei,
                    uint256 splitVersion
                ) = abi.decode(entries[i].data, (uint256, uint256, uint256, uint256, uint256, uint256));
                assertEq(providerWei, expProvider);
                assertEq(treasuryWei, t1 + t2);
                assertEq(validatorWei, v1 + v2);
                assertEq(securityWei, s1 + s2);
                assertEq(ecosystemWei, e1 + e2);
                assertEq(splitVersion, StarsConfig.FEE_SPLIT_VERSION);
            }
        }
    }

    /// @dev Exactly one BatchFinalized per finalization with the correct
    ///      indexed args (batchId, provider, distributor) and moved amount.
    function test_exactlyOneBatchFinalizedEvent_withCorrectIndexedArgs() public {
        bytes32 c = _circuit("finalize-event");
        openEscrow(c);
        bytes32 batchId = _settleSingle(pExit, c, 1, 0.4 ether, RECEIPTS_ROOT_A);
        uint256 payout = _bookedPayoutOf(0.4 ether, StarsConfig.ROLE_EXIT);

        warpPastDisputeWindow(batchId);
        vm.recordLogs();
        settlement.finalizeBatch(batchId);
        Vm.Log[] memory entries = vm.getRecordedLogs();

        assertEq(_countLogs(entries, address(settlement), BATCH_FINALIZED_TOPIC), 1, "one BatchFinalized");
        for (uint256 i = 0; i < entries.length; ++i) {
            if (entries[i].emitter == address(settlement) && entries[i].topics[0] == BATCH_FINALIZED_TOPIC) {
                assertEq(entries[i].topics.length, 4, "topic0 + three indexed args");
                assertEq(entries[i].topics[1], batchId, "indexed batchId");
                assertEq(address(uint160(uint256(entries[i].topics[2]))), pExit, "indexed provider");
                assertEq(address(uint160(uint256(entries[i].topics[3]))), address(rewards), "indexed distributor");
                assertEq(abi.decode(entries[i].data, (uint256)), payout, "moved wei");
            }
        }

        // The rejected double-finalization emits nothing.
        vm.recordLogs();
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__BatchAlreadyFinalized.selector, batchId));
        settlement.finalizeBatch(batchId);
        Vm.Log[] memory rejectedEntries = vm.getRecordedLogs();
        assertEq(rejectedEntries.length, 0);
    }

    // ------------------------------------------------------------------
    // 11. Authorization: a provider cannot settle a voucher it never received
    // ------------------------------------------------------------------

    /// @dev The EIP-712 voucher digest binds the provider: a voucher signed by
    ///      the client for pExit does not verify for pMiddle (an active
    ///      provider of the same circuit), so the malicious submission reverts
    ///      Settlement__InvalidVoucherSignature and books nothing. The
    ///      rightful provider settles with the same signature afterwards.
    function test_maliciousProviderCannotSettleVoucherSignedForAnotherProvider() public {
        bytes32 c = _circuit("stolen-voucher");
        uint256 escrowId = openEscrow(c);

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = signedClaim(c, pExit, 1, 0.4 ether); // signed for pExit
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;

        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__InvalidVoucherSignature.selector, c, pMiddle));
        vm.prank(pMiddle);
        settlement.submitBatch(pMiddle, sessionIds, claims, RECEIPTS_ROOT_A);

        // Nothing was booked by the rejected batch.
        assertEq(escrow.totalClaimedWei(), 0);
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT);
        assertFalse(settlement.sessionProviderSettled(c, pMiddle));
        assertFalse(settlement.sessionProviderSettled(c, pExit));
        (uint256 nonce, uint256 amount,) = vouchers.getVoucher(c, pMiddle);
        assertEq(nonce, 0);
        assertEq(amount, 0);

        // The rightful provider still settles with the same client signature.
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);
        assertEq(escrow.totalClaimedWei(), 0.4 ether);
        _assertGlobalConservation();
    }

    /// @dev Circuit membership is part of the authorization rule: an Active
    ///      provider that is not a hop of the session cannot settle even a
    ///      correctly client-signed voucher (Settlement__ProviderNotInSession,
    ///      checked before the signature gate).
    function test_activeProviderOutsideTheCircuit_cannotSettle() public {
        bytes32 c = _circuit("outsider-provider");
        uint256 escrowId = openEscrow(c);

        // outsider becomes an Active exit provider but is not part of circuit c.
        registerActive(outsider, StarsConfig.ROLE_EXIT, StarsConfig.TIER_ENTERPRISE);
        assertTrue(registry.isActiveProvider(outsider));

        // Correctly signed for (c, outsider) — the rejection is membership,
        // not the signature. The claim is built before the expected revert.
        Settlement.VoucherClaim[] memory outsiderClaim = _singleClaim(c, outsider, 1, 0.1 ether);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__ProviderNotInSession.selector, c, outsider));
        _submitSingle(outsider, c, outsiderClaim, RECEIPTS_ROOT_A);

        assertEq(escrow.totalClaimedWei(), 0);
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT);
        assertFalse(settlement.sessionProviderSettled(c, outsider));
        (uint256 nonce, uint256 amount,) = vouchers.getVoucher(c, outsider);
        assertEq(nonce, 0);
        assertEq(amount, 0);
        _assertGlobalConservation();
    }

    // ------------------------------------------------------------------
    // 5. Fuzz: random amounts / batch splits conserve the total
    // ------------------------------------------------------------------

    /// @dev FUZZ: for random voucher amounts, a three-voucher batch books
    ///      exactly their sum, the vault remainder drops per-voucher, the
    ///      payout moves exactly the booked split, the client recovers the
    ///      remainder, and STV is globally conserved.
    function testFuzz_batchOfThreeVouchers_conservesTotal(uint256 a1Seed, uint256 a2Seed, uint256 a3Seed) public {
        uint256 a1 = bound(a1Seed, 1, ESCROW_AMOUNT);
        uint256 a2 = bound(a2Seed, 1, ESCROW_AMOUNT);
        uint256 a3 = bound(a3Seed, 1, ESCROW_AMOUNT);
        uint256[3] memory amounts = [a1, a2, a3];
        uint256 sum = a1 + a2 + a3;

        bytes32 c1 = _circuit("fuzz-sum-1");
        bytes32 c2 = _circuit("fuzz-sum-2");
        bytes32 c3 = _circuit("fuzz-sum-3");
        uint256 id1 = openEscrow(c1);
        uint256 id2 = openEscrow(c2);
        uint256 id3 = openEscrow(c3);

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](3);
        claims[0] = signedClaim(c1, pExit, 1, a1);
        claims[1] = signedClaim(c2, pExit, 1, a2);
        claims[2] = signedClaim(c3, pExit, 1, a3);
        bytes32[] memory sessionIds = new bytes32[](3);
        sessionIds[0] = c1;
        sessionIds[1] = c2;
        sessionIds[2] = c3;

        vm.prank(pExit);
        bytes32 batchId = settlement.submitBatch(pExit, sessionIds, claims, RECEIPTS_ROOT_A);

        (,, uint256 totalWei, uint256 payoutWei,,,,,,,) = settlement.batches(batchId);
        assertEq(totalWei, sum, "total == sum of parts");
        assertEq(escrow.totalClaimedWei(), sum);
        assertEq(escrow.remainingOf(id1), ESCROW_AMOUNT - a1);
        assertEq(escrow.remainingOf(id2), ESCROW_AMOUNT - a2);
        assertEq(escrow.remainingOf(id3), ESCROW_AMOUNT - a3);
        assertEq(address(escrow).balance, 3 * ESCROW_AMOUNT);

        uint256 payoutTotal;
        uint256 unclaimedTotal;
        for (uint256 i = 0; i < 3; ++i) {
            (,,, uint256 bookClaimWei, uint256 bookPayoutWei,, uint256 bookUnclaimedWei) =
                settlement.batchClaims(batchId, i);
            uint256 expectedPayout = _bookedPayoutOf(amounts[i], StarsConfig.ROLE_EXIT);
            assertEq(bookClaimWei, amounts[i]);
            assertEq(bookPayoutWei, expectedPayout);
            assertEq(bookUnclaimedWei, amounts[i] - expectedPayout);
            payoutTotal += bookPayoutWei;
            unclaimedTotal += bookUnclaimedWei;
        }
        assertEq(payoutWei, payoutTotal);
        assertEq(sum, payoutTotal + unclaimedTotal, "conserved: total == payout + unrouted");

        _finalizeBatch(batchId);
        assertEq(escrow.totalPaidOutWei(), payoutTotal);
        assertEq(address(rewards).balance, payoutTotal);
        assertEq(address(escrow).balance, 3 * ESCROW_AMOUNT - payoutTotal);

        uint256 clientBefore = client.balance;
        warpPastLockTimeout(id1); // all three escrows share lockedAt
        vm.startPrank(client);
        escrow.refund(id1);
        escrow.refund(id2);
        escrow.refund(id3);
        vm.stopPrank();
        assertEq(client.balance, clientBefore + 3 * ESCROW_AMOUNT - payoutTotal);
        assertEq(address(escrow).balance, 0);
        assertEq(escrow.totalLockedWei(), escrow.totalPaidOutWei() + escrow.totalRefundedWei());
        _assertGlobalConservation();
    }

    /// @dev FUZZ: two providers settle one session in two separate batches
    ///      (random split of the escrow): the claimed total is exactly the sum
    ///      of the parts, the payout is exactly the booked split, the client
    ///      recovers the remainder, and STV is globally conserved.
    function testFuzz_twoProvidersOneSession_totalConserved(uint256 part1Seed, uint256 part2Seed) public {
        uint256 part1 = bound(part1Seed, 1, ESCROW_AMOUNT / 2);
        uint256 part2 = bound(part2Seed, 1, ESCROW_AMOUNT / 2);

        bytes32 c = _circuit("fuzz-two-providers");
        uint256 escrowId = openEscrow(c);

        bytes32 bExit = _settleSingle(pExit, c, 1, part1, RECEIPTS_ROOT_A);
        bytes32 bMiddle = _settleSingle(pMiddle, c, 1, part2, RECEIPTS_ROOT_B);

        assertEq(escrow.totalClaimedWei(), part1 + part2, "total == sum of parts");
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT - part1 - part2);

        _finalizeBatch(bExit);
        _finalizeBatch(bMiddle);

        uint256 payoutTotal =
            _bookedPayoutOf(part1, StarsConfig.ROLE_EXIT) + _bookedPayoutOf(part2, StarsConfig.ROLE_MIDDLE);
        assertEq(escrow.totalPaidOutWei(), payoutTotal);
        assertEq(address(rewards).balance, payoutTotal);
        // After the unrouted slices return, the claimed bucket equals the payout.
        assertEq(escrow.totalClaimedWei(), payoutTotal);

        uint256 clientBefore = client.balance;
        warpPastLockTimeout(escrowId);
        vm.prank(client);
        escrow.refund(escrowId);
        assertEq(client.balance, clientBefore + ESCROW_AMOUNT - payoutTotal);
        assertEq(address(escrow).balance, 0);

        (,,,,, uint256 amountWei,,,, uint256 refundedWei,,) = escrow.escrows(escrowId);
        assertEq(amountWei, payoutTotal + refundedWei, "record closure");
        assertEq(escrow.totalLockedWei(), escrow.totalPaidOutWei() + escrow.totalRefundedWei());
        _assertGlobalConservation();
    }

    /// @dev FUZZ (ordering independence): two mirrored pairs of escrows are
    ///      settled and finalized in OPPOSITE orders with identical amounts;
    ///      the mirrored escrows must reach identical final states (claimed,
    ///      paid out, refunded, remaining) and the provider's booked share is
    ///      order-independent. STV is globally conserved for both orders.
    function testFuzz_orderingIndependence_twoSettlementOrdersYieldSameFinalState(uint256 a1Seed, uint256 a2Seed)
        public
    {
        uint256 a1 = bound(a1Seed, 1, ESCROW_AMOUNT);
        uint256 a2 = bound(a2Seed, 1, ESCROW_AMOUNT);

        // Order 1: settle (cA1, a1) then (cA2, a2).
        bytes32 cA1 = _circuit("order-A1");
        bytes32 cA2 = _circuit("order-A2");
        uint256 idA1 = openEscrow(cA1);
        uint256 idA2 = openEscrow(cA2);
        bytes32 batchA1 = _settleSingle(pExit, cA1, 1, a1, RECEIPTS_ROOT_A);
        bytes32 batchA2 = _settleSingle(pExit, cA2, 1, a2, RECEIPTS_ROOT_A);

        // Order 2 (mirrored escrows): settle (cB2, a2) FIRST, then (cB1, a1).
        bytes32 cB1 = _circuit("order-B1");
        bytes32 cB2 = _circuit("order-B2");
        uint256 idB1 = openEscrow(cB1);
        uint256 idB2 = openEscrow(cB2);
        bytes32 batchB2 = _settleSingle(pExit, cB2, 1, a2, RECEIPTS_ROOT_B);
        bytes32 batchB1 = _settleSingle(pExit, cB1, 1, a1, RECEIPTS_ROOT_B);

        // Finalize in the same mirrored order (B2 before B1).
        _finalizeBatch(batchA1);
        _finalizeBatch(batchA2);
        _finalizeBatch(batchB2);
        _finalizeBatch(batchB1);

        // Mirrored escrows reach identical final states.
        (,,,,,,, uint256 claimedA1, uint256 paidOutA1,,,) = escrow.escrows(idA1);
        (,,,,,,, uint256 claimedB1, uint256 paidOutB1,,,) = escrow.escrows(idB1);
        (,,,,,,, uint256 claimedA2, uint256 paidOutA2,,,) = escrow.escrows(idA2);
        (,,,,,,, uint256 claimedB2, uint256 paidOutB2,,,) = escrow.escrows(idB2);
        assertEq(claimedA1, claimedB1, "claimed is order-independent");
        assertEq(paidOutA1, paidOutB1, "paid out is order-independent");
        assertEq(claimedA2, claimedB2);
        assertEq(paidOutA2, paidOutB2);
        assertEq(escrow.remainingOf(idA1), escrow.remainingOf(idB1));
        assertEq(escrow.remainingOf(idA2), escrow.remainingOf(idB2));
        // pExit booked BOTH mirrored orders (A1+A2 and B1+B2): the share of
        // each order is identical, so the total is exactly twice one order's
        // per-claim booked role slices.
        uint256 oneOrderShare = settlement.providerRoleShare(a1, StarsConfig.ROLE_EXIT)
            + settlement.providerRoleShare(a2, StarsConfig.ROLE_EXIT);
        assertEq(rewards.claimableOf(pExit), 2 * oneOrderShare, "provider share is order-independent");

        // Refund both orders; the mirrored refunds match and STV is conserved.
        warpPastLockTimeout(idA1); // all four escrows share lockedAt
        vm.startPrank(client);
        escrow.refund(idA1);
        escrow.refund(idA2);
        escrow.refund(idB1);
        escrow.refund(idB2);
        vm.stopPrank();
        (,,,,,,,,, uint256 refundedA1,,) = escrow.escrows(idA1);
        (,,,,,,,,, uint256 refundedB1,,) = escrow.escrows(idB1);
        (,,,,,,,,, uint256 refundedA2,,) = escrow.escrows(idA2);
        (,,,,,,,,, uint256 refundedB2,,) = escrow.escrows(idB2);
        assertEq(refundedA1, refundedB1, "refund is order-independent");
        assertEq(refundedA2, refundedB2);
        assertEq(address(escrow).balance, 0);
        _assertGlobalConservation();
    }
}

// ----------------------------------------------------------------------
// Reentrancy attackers (test-local contracts)
// ----------------------------------------------------------------------

/// @dev Malicious escrow client: re-enters EscrowVault.refund from its
///      receive() while the refund payout is in flight.
contract ReentrantRefundClient {
    EscrowVault public immutable escrow;
    uint256 public escrowId;
    bool public guardBlockedReentry;
    bytes public lastRevertData;

    constructor(EscrowVault escrow_) {
        escrow = escrow_;
    }

    function lockAndActivate(bytes32 circuitHash, bytes32 quoteHash, address[3] calldata providers, uint256 amountWei)
        external
    {
        escrow.lockEscrow{value: amountWei}(circuitHash, quoteHash, providers);
        escrowId = escrow.escrowIdOf(circuitHash);
        escrow.activate(escrowId);
    }

    function attackRefund() external {
        escrow.refund(escrowId);
    }

    receive() external payable {
        if (!guardBlockedReentry) {
            try escrow.refund(escrowId) {
            // Re-entry unexpectedly succeeded — the test's flag assertion fails.
            }
            catch (bytes memory reason) {
                lastRevertData = reason;
                guardBlockedReentry = keccak256(reason)
                    == keccak256(abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector));
            }
        }
    }
}

/// @dev Malicious fee-share pool: re-enters RewardsDistributor.claim from its
///      receive() while the claim payout is in flight.
contract ReentrantClaimer {
    RewardsDistributor public immutable rewards;
    bool public guardBlockedReentry;
    bytes public lastRevertData;

    constructor(RewardsDistributor rewards_) {
        rewards = rewards_;
    }

    function attackClaim() external {
        rewards.claim();
    }

    receive() external payable {
        if (!guardBlockedReentry) {
            try rewards.claim() {
            // Re-entry unexpectedly succeeded — the test's flag assertion fails.
            }
            catch (bytes memory reason) {
                lastRevertData = reason;
                guardBlockedReentry = keccak256(reason)
                    == keccak256(abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector));
            }
        }
    }
}

/// @dev Malicious rewards distributor: re-enters Settlement.finalizeBatch
///      from its receive() while the escrow payout is in flight. creditBatch
///      is a no-op so the outer finalization can complete once the re-entry
///      has been blocked.
contract MaliciousDistributor {
    Settlement public target;
    bytes32 public targetBatchId;
    bool public guardBlockedReentry;
    bytes public lastRevertData;

    function setTarget(Settlement target_) external {
        target = target_;
    }

    function setBatch(bytes32 batchId_) external {
        targetBatchId = batchId_;
    }

    // solhint-disable-next-line no-empty-blocks
    function creditBatch(
        bytes32,
        address,
        bytes32[] calldata,
        uint8[] calldata,
        uint256[] calldata,
        uint256,
        uint256,
        uint256,
        uint256
    ) external pure {}

    receive() external payable {
        if (address(target) != address(0) && targetBatchId != bytes32(0) && !guardBlockedReentry) {
            try target.finalizeBatch(targetBatchId) {
            // Re-entry unexpectedly succeeded — the test's flag assertion fails.
            }
            catch (bytes memory reason) {
                lastRevertData = reason;
                guardBlockedReentry = keccak256(reason)
                    == keccak256(abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector));
            }
        }
    }
}
