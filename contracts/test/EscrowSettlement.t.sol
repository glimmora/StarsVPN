// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ProviderRegistry} from "../src/registry/ProviderRegistry.sol";
import {ProviderStaking} from "../src/staking/ProviderStaking.sol";
import {EscrowVault} from "../src/payments/EscrowVault.sol";
import {Vouchers} from "../src/payments/Vouchers.sol";
import {Settlement} from "../src/payments/Settlement.sol";
import {RewardsDistributor} from "../src/rewards/RewardsDistributor.sol";
import {ERC1271Adapter} from "../src/quill/ERC1271Adapter.sol";

/**
 * @title Escrow + Settlement tests — lock/refund lifecycle, voucher settlement,
 *        idempotency, split math, finalization, claims, conservation.
 * @notice forge-std unit suite for the payments skeletons (status: PROPOSED —
 *         these tests validate skeleton behavior, nothing is deployed).
 * @dev Run with `forge test` (see contracts/README.md). Voucher signatures use
 *      vm.sign (EOA path through ERC1271Adapter -> ecrecover).
 */
contract EscrowSettlementTest is Test {
    // Redeclared events (exact signatures) for vm.expectEmit assertions.
    event EscrowLocked(uint256 indexed escrowId, address indexed client, bytes32 circuitHash, uint256 amountWei, bytes32 quoteHash);
    event EscrowReleased(uint256 indexed escrowId, bytes32 indexed batchId, uint256 amountWei);
    event EscrowPaidOut(uint256 indexed escrowId, address indexed distributor, uint256 amountWei);
    event EscrowUnclaimedReturned(uint256 indexed escrowId, bytes32 indexed batchId, uint256 amountWei);
    event EscrowRefunded(uint256 indexed escrowId, address indexed client, uint256 amountWei);
    event EscrowDisputed(uint256 indexed escrowId, bytes32 indexed disputeRef, uint256 amountWei);
    event EscrowHoldReleased(uint256 indexed escrowId, bytes32 indexed disputeRef, uint256 amountWei);
    event VoucherAuthorized(bytes32 indexed sessionId, address indexed provider, uint256 nonce, uint256 cumulativeAmountWei);
    event BatchSubmitted(bytes32 indexed batchId, address indexed provider, uint256 sessionCount, uint256 splitVersion);
    event SessionSettled(bytes32 indexed sessionId, address indexed provider, uint8 roleBit, uint256 claimedWei, uint256 providerWei);
    event BatchSettled(
        bytes32 indexed batchId,
        address indexed provider,
        uint256 providerWei,
        uint256 treasuryWei,
        uint256 validatorWei,
        uint256 securityWei,
        uint256 ecosystemWei,
        uint256 splitVersion
    );
    event BatchFinalized(bytes32 indexed batchId, address indexed provider, uint256 movedWei, address indexed distributor);
    event RewardsCredited(bytes32 indexed batchId, bytes32 indexed sessionId, address indexed provider, uint8 roleBit, uint256 amountWei);
    event RewardsClaimed(address indexed account, uint256 amountWei);

    ProviderRegistry internal registry;
    ProviderStaking internal staking;
    EscrowVault internal escrow;
    Vouchers internal vouchers;
    Settlement internal settlement;
    RewardsDistributor internal rewards;
    ERC1271Adapter internal adapter;

    address internal pEntry;
    address internal pMiddle;
    address internal pExit;
    address internal client;
    uint256 internal clientKey;
    address internal treasuryPool;
    address internal validatorPool;
    address internal securityPool;
    address internal ecosystemPool;

    uint256 internal constant ESCROW_AMOUNT = 1 ether;
    bytes32 internal constant QUOTE_HASH = keccak256("test-quote-hash");
    bytes32 internal constant DISPUTE_REF = keccak256("dispute-reference");

    function setUp() public {
        clientKey = 0xA11CE;
        client = vm.addr(clientKey);
        pEntry = makeAddr("pEntry");
        pMiddle = makeAddr("pMiddle");
        pExit = makeAddr("pExit");
        treasuryPool = makeAddr("treasuryPool");
        validatorPool = makeAddr("validatorPool");
        securityPool = makeAddr("securityPool");
        ecosystemPool = makeAddr("ecosystemPool");

        // Deployment order and launch wiring mirror script/Deploy.s.sol.
        registry = new ProviderRegistry(address(this));
        staking = new ProviderStaking(address(this));
        registry.setStaking(address(staking));
        escrow = new EscrowVault(address(this));
        vouchers = new Vouchers(address(this), address(escrow));
        settlement = new Settlement(address(this), address(registry), address(escrow), address(vouchers));
        rewards = new RewardsDistributor(address(this));
        adapter = new ERC1271Adapter();

        escrow.setSettlement(address(settlement));
        escrow.setRewardsDistributor(address(rewards));
        vouchers.setSettlement(address(settlement));
        settlement.setRewards(address(rewards));
        settlement.setAdapter(address(adapter));
        rewards.setSettlement(address(settlement));
        rewards.setPoolAddress(rewards.CATEGORY_TREASURY(), treasuryPool);
        rewards.setPoolAddress(rewards.CATEGORY_VALIDATOR_REWARDS(), validatorPool);
        rewards.setPoolAddress(rewards.CATEGORY_SECURITY_RESERVE(), securityPool);
        rewards.setPoolAddress(rewards.CATEGORY_ECOSYSTEM(), ecosystemPool);

        deal(pEntry, StarsConfig.TIER_STARTER_STAKE + 1 ether);
        deal(pMiddle, StarsConfig.TIER_VERIFIED_STAKE + 1 ether);
        deal(pExit, StarsConfig.TIER_PROFESSIONAL_STAKE + 1 ether);
        deal(client, 10 ether);

        _registerActive(pEntry, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);
        _registerActive(pMiddle, StarsConfig.ROLE_MIDDLE, StarsConfig.TIER_VERIFIED);
        _registerActive(pExit, StarsConfig.ROLE_EXIT, StarsConfig.TIER_PROFESSIONAL);
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    function circuit(string memory tag) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked("circuit-", tag));
    }

    function _registerActive(address provider, uint8 roleBit, uint8 tier) internal {
        vm.startPrank(provider);
        staking.lock{value: StarsConfig.tierStake(tier)}(tier);
        registry.register(roleBit, keccak256(abi.encodePacked("endpoint-", provider)));
        registry.activate();
        vm.stopPrank();
    }

    /// @dev Locks + activates a fresh escrow; returns its escrowId.
    function _openEscrow(bytes32 c) internal returns (uint256 escrowId, address[3] memory providers) {
        providers = [pEntry, pMiddle, pExit];
        vm.prank(client);
        escrow.lockEscrow{value: ESCROW_AMOUNT}(c, QUOTE_HASH, providers);
        escrowId = escrow.escrowIdOf(c);
        vm.prank(client);
        escrow.activate(escrowId);
    }

    /// @dev Signs the client's final voucher for (session, provider) with vm.sign.
    function _signedClaim(bytes32 c, address provider, uint256 amountWei, uint256 nonce)
        internal
        view
        returns (Settlement.VoucherClaim memory)
    {
        return _signedClaimOn(settlement, c, provider, amountWei, nonce);
    }

    /// @dev Signs against a specific Settlement's EIP-712 domain (the domain
    ///      separator binds the verifying contract, so a fresh deployment
    ///      generation needs its own digests).
    function _signedClaimOn(
        Settlement target,
        bytes32 c,
        address provider,
        uint256 amountWei,
        uint256 nonce
    )
        internal
        view
        returns (Settlement.VoucherClaim memory)
    {
        uint256 expiry = block.timestamp + 1 days;
        bytes32 digest = target.voucherDigest(c, provider, amountWei, nonce, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);
        return Settlement.VoucherClaim({
            sessionId: c,
            nonce: nonce,
            cumulativeAmountWei: amountWei,
            expiry: expiry,
            signature: abi.encodePacked(r, s, v)
        });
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

    // ------------------------------------------------------------------
    // Split math (candidate 85/7/3/3/2 with 20/25/55 role sub-split)
    // ------------------------------------------------------------------

    function test_split_math_candidate_constants() public {
        (uint256 p, uint256 t, uint256 v, uint256 s, uint256 e) = settlement.splitAmounts(1 ether);
        assertEq(p, 0.85 ether); // 85% provider share
        assertEq(t, 0.07 ether); // 7% treasury
        assertEq(v, 0.03 ether); // 3% validator rewards
        assertEq(s, 0.03 ether); // 3% security reserve
        assertEq(e, 0.02 ether); // 2% ecosystem
        assertEq(p + t + v + s + e, 1 ether); // split closure: shares sum to the claim

        // Rounding residue is credited to the treasury share (deterministic).
        (uint256 p1, uint256 t1, uint256 v1, uint256 s1, uint256 e1) = settlement.splitAmounts(1);
        assertEq(p1, 0);
        assertEq(t1, 1);
        assertEq(v1, 0);
        assertEq(s1, 0);
        assertEq(e1, 0);

        // Role sub-split of the provider share (20/25/55).
        assertEq(settlement.providerRoleShare(1 ether, StarsConfig.ROLE_ENTRY), 0.17 ether);
        assertEq(settlement.providerRoleShare(1 ether, StarsConfig.ROLE_MIDDLE), 0.2125 ether);
        assertEq(settlement.providerRoleShare(1 ether, StarsConfig.ROLE_EXIT), 0.4675 ether);
        assertEq(
            settlement.providerRoleShare(1 ether, StarsConfig.ROLE_ENTRY)
                + settlement.providerRoleShare(1 ether, StarsConfig.ROLE_MIDDLE)
                + settlement.providerRoleShare(1 ether, StarsConfig.ROLE_EXIT),
            0.85 ether
        );
    }

    // ------------------------------------------------------------------
    // Escrow lock + permissionless refund after LOCK_TIMEOUT
    // ------------------------------------------------------------------

    function test_lock_and_refund_after_timeout() public {
        bytes32 c = circuit("refund-session");
        address[3] memory providers = [pEntry, pMiddle, pExit];

        vm.expectEmit(true, true, true, true, address(escrow));
        emit EscrowLocked(1, client, c, ESCROW_AMOUNT, QUOTE_HASH);
        vm.prank(client);
        escrow.lockEscrow{value: ESCROW_AMOUNT}(c, QUOTE_HASH, providers);

        assertEq(escrow.escrowIdOf(c), 1);
        assertEq(address(escrow).balance, ESCROW_AMOUNT);
        assertEq(uint8(escrow.stateOf(1)), uint8(EscrowVault.EscrowState.Locked));

        // Duplicate funding for the same circuit reverts (error registry 3001).
        vm.expectRevert(abi.encodeWithSelector(EscrowVault.Escrow__SessionAlreadyFunded.selector, c));
        vm.prank(client);
        escrow.lockEscrow{value: ESCROW_AMOUNT}(c, QUOTE_HASH, providers);

        // Refund before the timeout reverts.
        uint256 eligibleAt = block.timestamp + escrow.LOCK_TIMEOUT();
        vm.expectRevert(abi.encodeWithSelector(EscrowVault.Escrow__RefundLocked.selector, 1, eligibleAt));
        escrow.refund(1);

        // After the timeout the refund is permissionless: anyone can trigger it,
        // funds go to the exact wallet that locked.
        vm.warp(eligibleAt + 1);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit EscrowRefunded(1, client, ESCROW_AMOUNT);
        vm.prank(makeAddr("anyone"));
        escrow.refund(1);

        assertEq(client.balance, 10 ether); // 10 - 1 (lock) + 1 (refund)
        assertEq(address(escrow).balance, 0);
        assertEq(uint8(escrow.stateOf(1)), uint8(EscrowVault.EscrowState.Refunded));
    }

    // ------------------------------------------------------------------
    // Settlement happy path, idempotency, finalization, claims
    // ------------------------------------------------------------------

    function test_settle_happy_path_and_finalize() public {
        bytes32 c = circuit("settle-session");
        (uint256 escrowId,) = _openEscrow(c);
        assertEq(uint8(escrow.stateOf(escrowId)), uint8(EscrowVault.EscrowState.Active));

        uint256 claimWei = 0.4 ether;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signedClaim(c, pExit, claimWei, 1);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;
        bytes32 batchId = _batchIdOf(pExit, sessionIds, claims, bytes32(0));

        // Expectations in emission order (VoucherAuthorized + EscrowReleased
        // interleave between the settlement events).
        vm.expectEmit(true, true, true, true, address(settlement));
        emit BatchSubmitted(batchId, pExit, 1, StarsConfig.FEE_SPLIT_VERSION);
        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(c, pExit, 1, claimWei);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit EscrowReleased(escrowId, batchId, claimWei);
        vm.expectEmit(true, true, true, true, address(settlement));
        emit SessionSettled(c, pExit, StarsConfig.ROLE_EXIT, claimWei, 0.187 ether);
        vm.expectEmit(true, true, true, true, address(settlement));
        emit BatchSettled(
            batchId, pExit, 0.187 ether, 0.028 ether, 0.012 ether, 0.012 ether, 0.008 ether, StarsConfig.FEE_SPLIT_VERSION
        );
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));

        // Booking: claim released, nothing paid out yet (credit-only execution).
        assertEq(escrow.remainingOf(escrowId), 0.6 ether);
        (
            ,
            ,
            uint256 bTotalWei,
            uint256 bPayoutWei,
            uint256 bProviderWei,
            uint256 bTreasuryWei,
            ,
            ,
            ,
            ,
            bool bFinalized
        ) = settlement.batches(batchId);
        assertEq(bTotalWei, claimWei);
        assertEq(bPayoutWei, 0.247 ether);
        assertEq(bProviderWei, 0.187 ether);
        assertEq(bTreasuryWei, 0.028 ether);
        assertTrue(!bFinalized);

        // Idempotency: re-submitting the same batch content reverts.
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__BatchAlreadyExecuted.selector, batchId));
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));

        // Per-session idempotency: a NEW batch for the same (session, provider)
        // reverts even with a fresh, correctly-signed higher-nonce voucher.
        Settlement.VoucherClaim[] memory replay = new Settlement.VoucherClaim[](1);
        replay[0] = _signedClaim(c, pExit, 0.5 ether, 2);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, c, pExit));
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, replay, bytes32(0));

        // Finalization waits out the dispute window.
        (,,,,,,,,, uint256 bSettledAtOpen,) = settlement.batches(batchId);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__DisputeWindowOpen.selector, batchId, bSettledAtOpen + settlement.DISPUTE_WINDOW()));
        settlement.finalizeBatch(batchId);

        vm.warp(bSettledAtOpen + settlement.DISPUTE_WINDOW() + 1);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit EscrowPaidOut(escrowId, address(rewards), 0.247 ether);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit EscrowUnclaimedReturned(escrowId, batchId, 0.153 ether);
        vm.expectEmit(true, true, true, true, address(rewards));
        emit RewardsCredited(batchId, c, pExit, StarsConfig.ROLE_EXIT, 0.187 ether);
        vm.expectEmit(true, true, true, true, address(settlement));
        emit BatchFinalized(batchId, pExit, 0.247 ether, address(rewards));
        settlement.finalizeBatch(batchId);

        // Conservation after finalization: paid-out + refundable == locked.
        assertEq(address(rewards).balance, 0.247 ether);
        assertEq(address(escrow).balance, 0.753 ether);
        assertEq(escrow.remainingOf(escrowId), 0.753 ether);
        assertEq(uint8(escrow.stateOf(escrowId)), uint8(EscrowVault.EscrowState.Settled));

        // Double finalization reverts.
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__BatchAlreadyFinalized.selector, batchId));
        settlement.finalizeBatch(batchId);

        // Booked balances match the candidate split exactly.
        assertEq(rewards.claimableOf(pExit), 0.187 ether);
        assertEq(rewards.claimableOf(treasuryPool), 0.028 ether);
        assertEq(rewards.claimableOf(validatorPool), 0.012 ether);
        assertEq(rewards.claimableOf(securityPool), 0.012 ether);
        assertEq(rewards.claimableOf(ecosystemPool), 0.008 ether);

        // Pull-based claims move the booked STV.
        vm.expectEmit(true, true, true, true, address(rewards));
        emit RewardsClaimed(pExit, 0.187 ether);
        vm.prank(pExit);
        rewards.claim();
        assertEq(pExit.balance, 1 ether + 0.187 ether); // dealt stake+1 ether, staked 2500, claimed share

        vm.prank(treasuryPool);
        rewards.claim();
        assertEq(treasuryPool.balance, 0.028 ether);

        vm.prank(validatorPool);
        rewards.claim();
        vm.prank(securityPool);
        rewards.claim();
        vm.prank(ecosystemPool);
        rewards.claim();
        assertEq(address(rewards).balance, 0);

        // Nothing left to claim.
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NothingToClaim.selector, pExit));
        vm.prank(pExit);
        rewards.claim();
    }

    function test_refund_remaining_after_settlement_and_global_conservation() public {
        bytes32 c = circuit("conservation-session");
        (uint256 escrowId,) = _openEscrow(c);

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signedClaim(c, pExit, 0.4 ether, 1);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;
        bytes32 batchId = _batchIdOf(pExit, sessionIds, claims, bytes32(0));

        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));
        (,,,,,,,,, uint256 bSettledAt,) = settlement.batches(batchId);
        vm.warp(bSettledAt + settlement.DISPUTE_WINDOW() + 1);
        settlement.finalizeBatch(batchId);

        // Client recovers the unclaimed remainder after LOCK_TIMEOUT.
        vm.warp(block.timestamp + escrow.LOCK_TIMEOUT() + 1);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit EscrowRefunded(escrowId, client, 0.753 ether);
        vm.prank(client);
        escrow.refund(escrowId);

        assertEq(client.balance, 10 ether - 1 ether + 0.753 ether);
        assertEq(address(escrow).balance, 0);

        // Everyone pulls their share.
        vm.prank(pExit);
        rewards.claim();
        vm.prank(treasuryPool);
        rewards.claim();
        vm.prank(validatorPool);
        rewards.claim();
        vm.prank(securityPool);
        rewards.claim();
        vm.prank(ecosystemPool);
        rewards.claim();

        // Global conservation: every wei dealt in setUp is accounted for.
        uint256 accounted = pEntry.balance + pMiddle.balance + pExit.balance + client.balance + treasuryPool.balance
            + validatorPool.balance + securityPool.balance + ecosystemPool.balance + address(staking).balance
            + address(escrow).balance + address(rewards).balance;
        assertEq(accounted, (StarsConfig.TIER_STARTER_STAKE + 1 ether) + (StarsConfig.TIER_VERIFIED_STAKE + 1 ether)
            + (StarsConfig.TIER_PROFESSIONAL_STAKE + 1 ether) + 10 ether);
        assertEq(pExit.balance, 1 ether + 0.187 ether);
    }

    // ------------------------------------------------------------------
    // Verification-gate negatives
    // ------------------------------------------------------------------

    function test_submit_batch_reverts_for_non_submitter() public {
        bytes32 c = circuit("non-submitter");
        _openEscrow(c);

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signedClaim(c, pExit, 0.1 ether, 1);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;

        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__NotSubmitter.selector, pMiddle, pExit));
        vm.prank(pMiddle);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));
    }

    function test_submit_batch_reverts_on_bad_signature() public {
        bytes32 c = circuit("bad-signature");
        (uint256 escrowId,) = _openEscrow(c);

        // Voucher signed by a wallet that is NOT the escrow client.
        uint256 expiry = block.timestamp + 1 days;
        bytes32 digest = settlement.voucherDigest(c, pExit, 0.1 ether, 1, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(0xBAD, digest);

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = Settlement.VoucherClaim({
            sessionId: c,
            nonce: 1,
            cumulativeAmountWei: 0.1 ether,
            expiry: expiry,
            signature: abi.encodePacked(r, s, v)
        });
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;

        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__InvalidVoucherSignature.selector, c, pExit));
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));

        // Nothing was booked by the rejected batch.
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT);
    }

    function test_submit_batch_reverts_on_voucher_over_cap() public {
        bytes32 c = circuit("over-cap");
        (uint256 escrowId,) = _openEscrow(c);

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signedClaim(c, pExit, 2 ether, 1); // escrow is 1 ether
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;

        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__VoucherOverCap.selector, c, 2 ether));
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));

        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT);
        (uint256 nonce, uint256 amount,) = vouchers.getVoucher(c, pExit);
        assertEq(nonce, 0); // the reverted call left no voucher state behind
        assertEq(amount, 0);
    }

    function test_submit_batch_reverts_before_activation() public {
        bytes32 c = circuit("inactive-escrow");
        address[3] memory providers = [pEntry, pMiddle, pExit];
        vm.prank(client);
        escrow.lockEscrow{value: ESCROW_AMOUNT}(c, QUOTE_HASH, providers);
        uint256 escrowId = escrow.escrowIdOf(c);
        // No activate(): claims against a LOCKED escrow are rejected.

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signedClaim(c, pExit, 0.1 ether, 1);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;

        vm.expectRevert(
            abi.encodeWithSelector(
                EscrowVault.Escrow__InvalidState.selector, escrowId, EscrowVault.EscrowState.Locked
            )
        );
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));
    }

    // ------------------------------------------------------------------
    // Dispute holds (launch-multisig path through Settlement)
    // ------------------------------------------------------------------

    function test_dispute_hold_and_release() public {
        bytes32 c = circuit("dispute-hold");
        (uint256 escrowId,) = _openEscrow(c);

        vm.expectEmit(true, true, true, true, address(escrow));
        emit EscrowDisputed(escrowId, DISPUTE_REF, 0.5 ether);
        settlement.placeDisputeHold(escrowId, 0.5 ether, DISPUTE_REF);
        assertEq(uint8(escrow.stateOf(escrowId)), uint8(EscrowVault.EscrowState.DisputeHold));

        // Held slices are never refundable; the rest still is (after timeout).
        vm.warp(block.timestamp + escrow.LOCK_TIMEOUT() + 1);
        vm.prank(client);
        escrow.refund(escrowId);
        assertEq(client.balance, 10 ether - 0.5 ether); // 10 - 1 (lock) + 0.5 (partial refund)

        vm.expectEmit(true, true, true, true, address(escrow));
        emit EscrowHoldReleased(escrowId, DISPUTE_REF, 0.5 ether);
        settlement.releaseDisputeHold(escrowId, DISPUTE_REF);
        assertEq(escrow.remainingOf(escrowId), 0.5 ether); // back to refundable

        // The released slice refunds to the client; everything is accounted.
        vm.prank(client);
        escrow.refund(escrowId);
        assertEq(client.balance, 10 ether);
        assertEq(address(escrow).balance, 0);
        assertEq(uint8(escrow.stateOf(escrowId)), uint8(EscrowVault.EscrowState.Refunded));
    }

    // ------------------------------------------------------------------
    // Batch shape gates (typed size error vs. malformed batch)
    // ------------------------------------------------------------------

    /// @dev C-1: an over-MAX_BATCH batch must surface Settlement__BatchTooLarge
    ///      (error registry code 3043) with its exact arguments instead of
    ///      being swallowed by the generic Settlement__MalformedBatch branch,
    ///      and the rejection books nothing.
    function test_submit_batch_reverts_batch_too_large() public {
        bytes32 c = circuit("too-large-batch");
        (uint256 escrowId,) = _openEscrow(c);

        uint256 max = settlement.MAX_BATCH();
        uint256 count = max + 1;
        // Claim content is irrelevant: the size gate runs before any per-claim
        // verification, so zero-initialized entries are the cheapest probe.
        bytes32[] memory sessionIds = new bytes32[](count);
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](count);
        for (uint256 i = 0; i < count; ++i) {
            sessionIds[i] = c;
        }

        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__BatchTooLarge.selector, count, max));
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));

        // Nothing was booked by the rejected batch.
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT);
        assertEq(escrow.totalClaimedWei(), 0);
        assertFalse(settlement.sessionProviderSettled(c, pExit));
        (uint256 nonce, uint256 amount,) = vouchers.getVoucher(c, pExit);
        assertEq(nonce, 0);
        assertEq(amount, 0);
    }

    /// @dev C-1: splitting the size gate out must not change the malformed-batch
    ///      semantics — empty batches, parallel-array length mismatches, and
    ///      claim/sessionId disagreements still revert Settlement__MalformedBatch.
    function test_submit_batch_empty_and_length_mismatch_still_malformed() public {
        bytes32 c = circuit("malformed-batch");
        (uint256 escrowId,) = _openEscrow(c);

        // Empty batch.
        bytes32[] memory noSessions = new bytes32[](0);
        Settlement.VoucherClaim[] memory noClaims = new Settlement.VoucherClaim[](0);
        vm.expectRevert(Settlement.Settlement__MalformedBatch.selector);
        vm.prank(pExit);
        settlement.submitBatch(pExit, noSessions, noClaims, bytes32(0));

        // sessionIds/vouchers length mismatch (within the size cap).
        bytes32[] memory twoSessions = new bytes32[](2);
        twoSessions[0] = c;
        twoSessions[1] = circuit("malformed-batch-second");
        Settlement.VoucherClaim[] memory oneClaim = new Settlement.VoucherClaim[](1);
        oneClaim[0] = _signedClaim(c, pExit, 0.1 ether, 1);
        vm.expectRevert(Settlement.Settlement__MalformedBatch.selector);
        vm.prank(pExit);
        settlement.submitBatch(pExit, twoSessions, oneClaim, bytes32(0));

        // Parallel-entry disagreement: a claim's sessionId must match its own
        // sessionIds slot (per-claim check, same typed error).
        bytes32[] memory oneSession = new bytes32[](1);
        oneSession[0] = c;
        Settlement.VoucherClaim[] memory foreignClaim = new Settlement.VoucherClaim[](1);
        foreignClaim[0] = _signedClaim(circuit("some-other-session"), pExit, 0.1 ether, 1);
        vm.expectRevert(Settlement.Settlement__MalformedBatch.selector);
        vm.prank(pExit);
        settlement.submitBatch(pExit, oneSession, foreignClaim, bytes32(0));

        // Nothing was booked by any of the rejected batches.
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT);
        assertEq(escrow.totalClaimedWei(), 0);
        assertFalse(settlement.sessionProviderSettled(c, pExit));
    }

    // ------------------------------------------------------------------
    // Payout wiring gate (vault whose distributor was never wired)
    // ------------------------------------------------------------------

    /// @dev C-2: EscrowVault.payoutToDistributor must revert
    ///      Escrow__RewardsNotWired (error registry code 3085) instead of paying
    ///      address(0) — a native call to the zero address succeeds, which would
    ///      burn the payout while paidOutWei and the terminal state commit. The
    ///      revert must keep every bucket and the vault balance intact, and the
    ///      same batch must finalize once the distributor wiring is completed.
    function test_payout_to_unwired_distributor_reverts_and_keeps_state() public {
        // Fresh deployment generation mirroring setUp, minus ONE launch-wiring
        // call: freshVault.setRewardsDistributor(...) is never made. The
        // Settlement side IS wired, so finalizeBatch reaches the vault payout.
        EscrowVault freshVault = new EscrowVault(address(this));
        Vouchers freshVouchers = new Vouchers(address(this), address(freshVault));
        Settlement freshSettlement =
            new Settlement(address(this), address(registry), address(freshVault), address(freshVouchers));
        RewardsDistributor freshRewards = new RewardsDistributor(address(this));
        freshVault.setSettlement(address(freshSettlement));
        freshVouchers.setSettlement(address(freshSettlement));
        freshSettlement.setRewards(address(freshRewards));
        freshSettlement.setAdapter(address(adapter));
        freshRewards.setSettlement(address(freshSettlement));
        freshRewards.setPoolAddress(freshRewards.CATEGORY_TREASURY(), treasuryPool);
        freshRewards.setPoolAddress(freshRewards.CATEGORY_VALIDATOR_REWARDS(), validatorPool);
        freshRewards.setPoolAddress(freshRewards.CATEGORY_SECURITY_RESERVE(), securityPool);
        freshRewards.setPoolAddress(freshRewards.CATEGORY_ECOSYSTEM(), ecosystemPool);
        assertEq(freshVault.rewardsDistributor(), address(0)); // the unwired precondition

        bytes32 c = circuit("unwired-distributor");
        address[3] memory providers = [pEntry, pMiddle, pExit];
        vm.prank(client);
        freshVault.lockEscrow{value: ESCROW_AMOUNT}(c, QUOTE_HASH, providers);
        uint256 escrowId = freshVault.escrowIdOf(c);
        vm.prank(client);
        freshVault.activate(escrowId);

        uint256 claimWei = 0.4 ether;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signedClaimOn(freshSettlement, c, pExit, claimWei, 1);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = c;
        vm.prank(pExit);
        bytes32 batchId = freshSettlement.submitBatch(pExit, sessionIds, claims, bytes32(0));
        assertEq(freshVault.remainingOf(escrowId), ESCROW_AMOUNT - claimWei); // booked, credit-only

        (,,,,,,,,, uint256 settledAt,) = freshSettlement.batches(batchId);
        vm.warp(settledAt + freshSettlement.DISPUTE_WINDOW() + 1);

        // The vault payout reverts on the unwired distributor and the whole
        // finalization unwinds (no partial payout, no distributor crediting).
        vm.expectRevert(EscrowVault.Escrow__RewardsNotWired.selector);
        freshSettlement.finalizeBatch(batchId);

        // Nothing moved or committed: the vault still custodies every wei and
        // the escrow is exactly as the credit-only booking left it.
        assertEq(address(freshVault).balance, ESCROW_AMOUNT);
        assertEq(freshVault.totalPaidOutWei(), 0);
        assertEq(freshVault.totalClaimedWei(), claimWei);
        assertEq(address(freshRewards).balance, 0);
        assertEq(freshRewards.claimableOf(pExit), 0);
        // The external getter omits the static provider array from the tuple:
        // state, exists, client, circuitHash, quoteHash, amountWei, lockedAt,
        // claimedTotalWei, paidOutWei, refundedWei, heldWei, activeDisputeRef.
        (
            EscrowVault.EscrowState recState,
            ,
            ,
            ,
            ,
            ,
            ,
            uint256 recClaimedWei,
            uint256 recPaidOutWei,
            uint256 recRefundedWei,
            ,
        ) = freshVault.escrows(escrowId);
        assertEq(uint8(recState), uint8(EscrowVault.EscrowState.Active));
        assertEq(recClaimedWei, claimWei);
        assertEq(recPaidOutWei, 0);
        assertEq(recRefundedWei, 0);
        assertEq(freshVault.remainingOf(escrowId), ESCROW_AMOUNT - claimWei);
        (,,,,,,,,,, bool finalized) = freshSettlement.batches(batchId);
        assertFalse(finalized);

        // Completing the launch wiring unblocks the SAME batch: the revert left
        // no half-finalized state behind (happy path preserved).
        freshVault.setRewardsDistributor(address(freshRewards));
        freshSettlement.finalizeBatch(batchId);
        assertEq(address(freshRewards).balance, 0.247 ether);
        assertEq(freshVault.totalPaidOutWei(), 0.247 ether);
        assertEq(address(freshVault).balance, ESCROW_AMOUNT - 0.247 ether);
        assertEq(freshVault.remainingOf(escrowId), ESCROW_AMOUNT - 0.247 ether);
        assertEq(uint8(freshVault.stateOf(escrowId)), uint8(EscrowVault.EscrowState.Settled));
        assertEq(freshRewards.claimableOf(pExit), 0.187 ether);
    }
}
