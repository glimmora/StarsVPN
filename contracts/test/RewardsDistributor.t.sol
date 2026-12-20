// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {RewardsDistributor} from "../src/rewards/RewardsDistributor.sol";
import {Ownable2Step} from "../src/common/Ownable2Step.sol";

/**
 * @title RewardsDistributor tests — launch wiring, settlement-only crediting,
 *        double-claim locks, pull-based claims, conservation.
 * @notice forge-std unit suite over a fresh distributor instance owned by the
 *         test contract (status: PROPOSED — these tests validate skeleton
 *         behavior, nothing is deployed). The settlement caller is a plain
 *         makeAddr address pranked for creditBatch; the four fee-share pools
 *         are plain makeAddr addresses, which is all the pull-based claim
 *         surface requires of them.
 * @dev Events are redeclared locally with the exact source signatures (same
 *      indexed flags) for vm.expectEmit assertions, mirroring
 *      ProviderStaking.t.sol.
 * @dev Failure atomicity is asserted explicitly where it matters: a reverted
 *      creditBatch leaves no batch mark and no booked balance, and a reverted
 *      claim preserves the claimable balance (checks-effects-interactions).
 */

contract RewardsDistributorTest is Test {
    // Redeclared events (exact signatures and indexed flags) for vm.expectEmit.
    event RewardsCredited(
        bytes32 indexed batchId, bytes32 indexed sessionId, address indexed provider, uint8 roleBit, uint256 amountWei
    );
    event PoolSharesCredited(bytes32 indexed batchId, address indexed pool, uint8 category, uint256 amountWei);
    event RewardsClaimed(address indexed account, uint256 amountWei);
    event SettlementWired(address indexed settlement);
    event PoolWired(uint8 indexed category, address indexed pool);

    RewardsDistributor internal rewards;
    address internal settlementMock;
    address internal poolTreasury;
    address internal poolValidator;
    address internal poolSecurity;
    address internal poolEcosystem;

    function setUp() public {
        // Fresh instance owned by the test contract: the wiring setters are
        // callable unpranked; non-owner cases are covered with pranked outsiders.
        rewards = new RewardsDistributor(address(this));
        settlementMock = makeAddr("settlement");
        poolTreasury = makeAddr("pool-treasury");
        poolValidator = makeAddr("pool-validator-rewards");
        poolSecurity = makeAddr("pool-security-reserve");
        poolEcosystem = makeAddr("pool-ecosystem");

        // Launch wiring exactly as the deploy script would perform it.
        rewards.setSettlement(settlementMock);
        rewards.setPoolAddress(rewards.CATEGORY_TREASURY(), poolTreasury);
        rewards.setPoolAddress(rewards.CATEGORY_VALIDATOR_REWARDS(), poolValidator);
        rewards.setPoolAddress(rewards.CATEGORY_SECURITY_RESERVE(), poolSecurity);
        rewards.setPoolAddress(rewards.CATEGORY_ECOSYSTEM(), poolEcosystem);
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    /// @dev Credits one batch while pranking the wired settlement mock.
    function _credit(
        bytes32 batchId,
        address provider,
        bytes32[] memory sessionIds,
        uint8[] memory roleBits,
        uint256[] memory providerAmounts,
        uint256 treasuryWei,
        uint256 validatorWei,
        uint256 securityWei,
        uint256 ecosystemWei
    ) internal {
        vm.prank(settlementMock);
        rewards.creditBatch(
            batchId,
            provider,
            sessionIds,
            roleBits,
            providerAmounts,
            treasuryWei,
            validatorWei,
            securityWei,
            ecosystemWei
        );
    }

    /// @dev Credits a single session entry with all four pool shares zero.
    function _creditOne(bytes32 batchId, address provider, bytes32 sessionId, uint8 roleBit, uint256 amountWei)
        internal
    {
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = sessionId;
        uint8[] memory roleBits = new uint8[](1);
        roleBits[0] = roleBit;
        uint256[] memory providerAmounts = new uint256[](1);
        providerAmounts[0] = amountWei;
        _credit(batchId, provider, sessionIds, roleBits, providerAmounts, 0, 0, 0, 0);
    }

    // ------------------------------------------------------------------
    // Native receipts (EscrowVault finalization payouts)
    // ------------------------------------------------------------------

    function test_receive_accepts_native_stv() public {
        address payer = makeAddr("escrow-payer");
        deal(payer, 10 ether);

        vm.prank(payer);
        (bool ok,) = address(rewards).call{value: 10 ether}("");
        assertTrue(ok);
        assertEq(address(rewards).balance, 10 ether);
    }

    // ------------------------------------------------------------------
    // Launch wiring — settlement
    // ------------------------------------------------------------------

    function test_wiring_set_settlement_happy_emits() public {
        RewardsDistributor fresh = new RewardsDistributor(address(this));
        assertEq(fresh.settlement(), address(0));

        vm.expectEmit(true, true, true, true, address(fresh));
        emit SettlementWired(settlementMock);
        fresh.setSettlement(settlementMock);

        assertEq(fresh.settlement(), settlementMock);
    }

    function test_wiring_set_settlement_reverts() public {
        // Non-owner cannot wire (the test contract owns the instance).
        address outsider = makeAddr("outsider");
        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        vm.prank(outsider);
        rewards.setSettlement(settlementMock);

        // Re-wiring an already-wired settlement reverts.
        vm.expectRevert(RewardsDistributor.Rewards__SettlementAlreadyWired.selector);
        rewards.setSettlement(makeAddr("other-settlement"));

        // The zero-address check on a fresh instance (the already-wired check
        // precedes it, so this needs an unwired distributor).
        RewardsDistributor fresh = new RewardsDistributor(address(this));
        vm.expectRevert(RewardsDistributor.Rewards__WiringZeroAddress.selector);
        fresh.setSettlement(address(0));

        // Nothing changed on the main instance.
        assertEq(rewards.settlement(), settlementMock);
    }

    // ------------------------------------------------------------------
    // Launch wiring — pool addresses
    // ------------------------------------------------------------------

    function test_wiring_set_pool_address_happy_emits() public {
        RewardsDistributor fresh = new RewardsDistributor(address(this));

        // Candidate category constants (7/3/3/2 split destinations).
        assertEq(uint256(fresh.CATEGORY_TREASURY()), 0);
        assertEq(uint256(fresh.CATEGORY_VALIDATOR_REWARDS()), 1);
        assertEq(uint256(fresh.CATEGORY_SECURITY_RESERVE()), 2);
        assertEq(uint256(fresh.CATEGORY_ECOSYSTEM()), 3);

        address[4] memory pools = [poolTreasury, poolValidator, poolSecurity, poolEcosystem];
        uint8 maxCategory = fresh.CATEGORY_ECOSYSTEM();
        for (uint256 c = 0; c <= maxCategory; ++c) {
            vm.expectEmit(true, true, true, true, address(fresh));
            emit PoolWired(uint8(c), pools[c]);
            fresh.setPoolAddress(uint8(c), pools[c]);
            assertEq(fresh.poolOf(uint8(c)), pools[c]);
        }
    }

    function test_wiring_set_pool_address_reverts() public {
        // Category out of range (first past CATEGORY_ECOSYSTEM, and uint8 max).
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__InvalidCategory.selector, uint8(4)));
        rewards.setPoolAddress(4, makeAddr("invalid-pool"));
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__InvalidCategory.selector, type(uint8).max));
        rewards.setPoolAddress(type(uint8).max, makeAddr("invalid-pool"));

        // Re-wiring an already-wired category reverts. The constant getter is
        // read BEFORE arming vm.expectRevert (the expectation binds to the
        // next call, which must be the reverting one).
        uint8 wiredCategory = rewards.CATEGORY_TREASURY();
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__PoolAlreadyWired.selector, wiredCategory));
        rewards.setPoolAddress(wiredCategory, makeAddr("other-pool"));

        // Zero address on an unwired category of a fresh instance (the
        // already-wired check precedes the zero-address check).
        RewardsDistributor fresh = new RewardsDistributor(address(this));
        uint8 unwiredCategory = fresh.CATEGORY_ECOSYSTEM();
        vm.expectRevert(RewardsDistributor.Rewards__WiringZeroAddress.selector);
        fresh.setPoolAddress(unwiredCategory, address(0));

        // Non-owner cannot wire pools either.
        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        vm.prank(makeAddr("outsider"));
        fresh.setPoolAddress(unwiredCategory, poolEcosystem);

        // Nothing changed on the main instance.
        assertEq(rewards.poolOf(wiredCategory), poolTreasury);
    }

    // ------------------------------------------------------------------
    // Crediting (settlement only)
    // ------------------------------------------------------------------

    function test_credit_batch_happy_books_and_emits_in_order() public {
        bytes32 batchId = keccak256("batch-1");
        address provider = makeAddr("provider");
        bytes32 session1 = keccak256("session-1");
        bytes32 session2 = keccak256("session-2");
        uint8 roleEntry = StarsConfig.ROLE_ENTRY;
        uint8 roleExit = StarsConfig.ROLE_EXIT;
        uint256 entryAmt = 17 ether;
        uint256 exitAmt = 46.75 ether;
        uint256 treasuryWei = 7 ether;
        uint256 validatorWei = 3 ether;
        uint256 securityWei = 3 ether;
        uint256 ecosystemWei = 2 ether;

        bytes32[] memory sessionIds = new bytes32[](2);
        sessionIds[0] = session1;
        sessionIds[1] = session2;
        uint8[] memory roleBits = new uint8[](2);
        roleBits[0] = roleEntry;
        roleBits[1] = roleExit;
        uint256[] memory providerAmounts = new uint256[](2);
        providerAmounts[0] = entryAmt;
        providerAmounts[1] = exitAmt;

        // Exact emission order: provider entries first, then pool shares in
        // category order 0 -> 3.
        vm.expectEmit(true, true, true, true, address(rewards));
        emit RewardsCredited(batchId, session1, provider, roleEntry, entryAmt);
        vm.expectEmit(true, true, true, true, address(rewards));
        emit RewardsCredited(batchId, session2, provider, roleExit, exitAmt);
        vm.expectEmit(true, true, true, true, address(rewards));
        emit PoolSharesCredited(batchId, poolTreasury, rewards.CATEGORY_TREASURY(), treasuryWei);
        vm.expectEmit(true, true, true, true, address(rewards));
        emit PoolSharesCredited(batchId, poolValidator, rewards.CATEGORY_VALIDATOR_REWARDS(), validatorWei);
        vm.expectEmit(true, true, true, true, address(rewards));
        emit PoolSharesCredited(batchId, poolSecurity, rewards.CATEGORY_SECURITY_RESERVE(), securityWei);
        vm.expectEmit(true, true, true, true, address(rewards));
        emit PoolSharesCredited(batchId, poolEcosystem, rewards.CATEGORY_ECOSYSTEM(), ecosystemWei);
        _credit(
            batchId,
            provider,
            sessionIds,
            roleBits,
            providerAmounts,
            treasuryWei,
            validatorWei,
            securityWei,
            ecosystemWei
        );

        // Every account books exactly its slice.
        assertEq(rewards.claimableOf(provider), entryAmt + exitAmt);
        assertEq(rewards.claimableOf(poolTreasury), treasuryWei);
        assertEq(rewards.claimableOf(poolValidator), validatorWei);
        assertEq(rewards.claimableOf(poolSecurity), securityWei);
        assertEq(rewards.claimableOf(poolEcosystem), ecosystemWei);

        // Batch and per-session marks are set.
        assertTrue(rewards.batchCredited(batchId));
        assertTrue(rewards.sessionRoleCredited(session1, roleEntry));
        assertTrue(rewards.sessionRoleCredited(session2, roleExit));
        assertFalse(rewards.sessionRoleCredited(session1, roleExit));
    }

    function test_credit_batch_accumulates_across_batches() public {
        address provider = makeAddr("provider");
        bytes32 batch1 = keccak256("batch-a");
        bytes32 batch2 = keccak256("batch-b");
        uint256 amount1 = 3 ether;
        uint256 amount2 = 5 ether;

        _creditOne(batch1, provider, keccak256("session-a"), StarsConfig.ROLE_ENTRY, amount1);
        _creditOne(batch2, provider, keccak256("session-b"), StarsConfig.ROLE_ENTRY, amount2);

        assertEq(rewards.claimableOf(provider), amount1 + amount2);
        assertTrue(rewards.batchCredited(batch1));
        assertTrue(rewards.batchCredited(batch2));
    }

    function test_credit_batch_same_session_different_roles_ok() public {
        address provider = makeAddr("provider");
        bytes32 batchId = keccak256("batch-roles");
        bytes32 sessionId = keccak256("session-shared");
        uint256 entryAmt = 2 ether;
        uint256 middleAmt = 3 ether;

        bytes32[] memory sessionIds = new bytes32[](2);
        sessionIds[0] = sessionId;
        sessionIds[1] = sessionId;
        uint8[] memory roleBits = new uint8[](2);
        roleBits[0] = StarsConfig.ROLE_ENTRY;
        roleBits[1] = StarsConfig.ROLE_MIDDLE;
        uint256[] memory providerAmounts = new uint256[](2);
        providerAmounts[0] = entryAmt;
        providerAmounts[1] = middleAmt;
        _credit(batchId, provider, sessionIds, roleBits, providerAmounts, 0, 0, 0, 0);

        assertEq(rewards.claimableOf(provider), entryAmt + middleAmt);
        assertTrue(rewards.sessionRoleCredited(sessionId, StarsConfig.ROLE_ENTRY));
        assertTrue(rewards.sessionRoleCredited(sessionId, StarsConfig.ROLE_MIDDLE));
        assertFalse(rewards.sessionRoleCredited(sessionId, StarsConfig.ROLE_EXIT));
    }

    function test_credit_batch_allows_max_64_entries() public {
        uint256 maxEntries = rewards.MAX_CREDIT_BATCH();
        assertEq(maxEntries, 64);

        address provider = makeAddr("provider");
        bytes32 batchId = keccak256("batch-max");
        bytes32[] memory sessionIds = new bytes32[](maxEntries);
        uint8[] memory roleBits = new uint8[](maxEntries);
        uint256[] memory providerAmounts = new uint256[](maxEntries);
        uint256 total;
        for (uint256 i = 0; i < maxEntries; ++i) {
            sessionIds[i] = keccak256(abi.encode("max-batch-session", i));
            roleBits[i] = StarsConfig.ROLE_ENTRY;
            providerAmounts[i] = 1 ether + i;
            total += providerAmounts[i];
        }

        _credit(batchId, provider, sessionIds, roleBits, providerAmounts, 0, 0, 0, 0);

        assertEq(rewards.claimableOf(provider), total);
        assertTrue(rewards.batchCredited(batchId));
        assertTrue(rewards.sessionRoleCredited(sessionIds[0], StarsConfig.ROLE_ENTRY));
        assertTrue(rewards.sessionRoleCredited(sessionIds[maxEntries - 1], StarsConfig.ROLE_ENTRY));
        assertEq(rewards.claimableOf(poolTreasury), 0);
    }

    function test_credit_batch_reverts_not_settlement() public {
        address provider = makeAddr("provider");
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = keccak256("session-x");
        uint8[] memory roleBits = new uint8[](1);
        roleBits[0] = StarsConfig.ROLE_ENTRY;
        uint256[] memory providerAmounts = new uint256[](1);
        providerAmounts[0] = 1 ether;

        // An outsider is not the wired settlement.
        address outsider = makeAddr("outsider");
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NotSettlement.selector, outsider));
        vm.prank(outsider);
        rewards.creditBatch(keccak256("batch-x"), provider, sessionIds, roleBits, providerAmounts, 0, 0, 0, 0);

        // Even the owner (this test contract) cannot credit: only the wired
        // settlement caller may create claimable balances.
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NotSettlement.selector, address(this)));
        rewards.creditBatch(keccak256("batch-y"), provider, sessionIds, roleBits, providerAmounts, 0, 0, 0, 0);

        assertEq(rewards.claimableOf(provider), 0);
        assertFalse(rewards.batchCredited(keccak256("batch-x")));
    }

    function test_credit_batch_reverts_empty_or_oversized() public {
        address provider = makeAddr("provider");
        bytes32 batchId = keccak256("batch-size");
        bytes32[] memory emptySessions = new bytes32[](0);
        uint8[] memory emptyRoles = new uint8[](0);
        uint256[] memory emptyAmounts = new uint256[](0);

        // Zero entries.
        vm.expectRevert(
            abi.encodeWithSelector(
                RewardsDistributor.Rewards__BatchTooLarge.selector, uint256(0), rewards.MAX_CREDIT_BATCH()
            )
        );
        vm.prank(settlementMock);
        rewards.creditBatch(batchId, provider, emptySessions, emptyRoles, emptyAmounts, 0, 0, 0, 0);

        // One entry past the cap.
        uint256 n = rewards.MAX_CREDIT_BATCH() + 1;
        bytes32[] memory bigSessions = new bytes32[](n);
        uint8[] memory bigRoles = new uint8[](n);
        uint256[] memory bigAmounts = new uint256[](n);
        for (uint256 i = 0; i < n; ++i) {
            bigSessions[i] = keccak256(abi.encode("oversized-session", i));
            bigRoles[i] = StarsConfig.ROLE_ENTRY;
            bigAmounts[i] = 1 wei;
        }
        vm.expectRevert(
            abi.encodeWithSelector(RewardsDistributor.Rewards__BatchTooLarge.selector, n, rewards.MAX_CREDIT_BATCH())
        );
        vm.prank(settlementMock);
        rewards.creditBatch(batchId, provider, bigSessions, bigRoles, bigAmounts, 0, 0, 0, 0);

        // The size checks precede the batch mark: nothing leaked.
        assertFalse(rewards.batchCredited(batchId));
        assertEq(rewards.claimableOf(provider), 0);
    }

    function test_credit_batch_reverts_length_mismatch() public {
        address provider = makeAddr("provider");
        bytes32 batchId = keccak256("batch-length");
        bytes32[] memory sessionIds = new bytes32[](2);
        sessionIds[0] = keccak256("session-l1");
        sessionIds[1] = keccak256("session-l2");
        uint256[] memory providerAmounts = new uint256[](2);
        providerAmounts[0] = 1 ether;
        providerAmounts[1] = 2 ether;

        // roleBits shorter than sessionIds.
        uint8[] memory shortRoles = new uint8[](1);
        shortRoles[0] = StarsConfig.ROLE_ENTRY;
        vm.expectRevert(RewardsDistributor.Rewards__LengthMismatch.selector);
        vm.prank(settlementMock);
        rewards.creditBatch(batchId, provider, sessionIds, shortRoles, providerAmounts, 0, 0, 0, 0);

        // providerAmounts shorter than sessionIds.
        uint8[] memory roleBits = new uint8[](2);
        roleBits[0] = StarsConfig.ROLE_ENTRY;
        roleBits[1] = StarsConfig.ROLE_MIDDLE;
        uint256[] memory shortAmounts = new uint256[](1);
        shortAmounts[0] = 1 ether;
        vm.expectRevert(RewardsDistributor.Rewards__LengthMismatch.selector);
        vm.prank(settlementMock);
        rewards.creditBatch(batchId, provider, sessionIds, roleBits, shortAmounts, 0, 0, 0, 0);

        // The length checks precede the batch mark: nothing leaked.
        assertFalse(rewards.batchCredited(batchId));
        assertEq(rewards.claimableOf(provider), 0);
    }

    function test_credit_batch_reverts_batch_already_credited() public {
        address provider = makeAddr("provider");
        bytes32 batchId = keccak256("batch-replay");
        bytes32 session1 = keccak256("session-r1");
        uint256 amount = 1 ether;
        _creditOne(batchId, provider, session1, StarsConfig.ROLE_ENTRY, amount);

        // Same batchId with a different session still reverts: the batch lock
        // binds before any session handling.
        bytes32 session2 = keccak256("session-r2");
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = session2;
        uint8[] memory roleBits = new uint8[](1);
        roleBits[0] = StarsConfig.ROLE_ENTRY;
        uint256[] memory providerAmounts = new uint256[](1);
        providerAmounts[0] = amount;
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__BatchAlreadyCredited.selector, batchId));
        vm.prank(settlementMock);
        rewards.creditBatch(batchId, provider, sessionIds, roleBits, providerAmounts, 0, 0, 0, 0);

        // The replay booked nothing.
        assertEq(rewards.claimableOf(provider), amount);
        assertFalse(rewards.sessionRoleCredited(session2, StarsConfig.ROLE_ENTRY));
    }

    function test_credit_batch_reverts_session_role_already_credited() public {
        bytes32 sessionId = keccak256("session-double");
        uint8 roleBit = StarsConfig.ROLE_ENTRY;
        bytes32 batch1 = keccak256("batch-d1");
        bytes32 batch2 = keccak256("batch-d2");
        address provider1 = makeAddr("provider-1");
        address provider2 = makeAddr("provider-2");

        _creditOne(batch1, provider1, sessionId, roleBit, 1 ether);

        // The same (sessionId, roleBit) under a DIFFERENT batchId reverts.
        vm.expectRevert(
            abi.encodeWithSelector(RewardsDistributor.Rewards__SessionRoleAlreadyCredited.selector, sessionId, roleBit)
        );
        vm.prank(settlementMock);
        rewards.creditBatch(
            batch2, provider2, _singleSession(sessionId), _singleRole(roleBit), _singleAmount(1 ether), 0, 0, 0, 0
        );

        // Atomic rollback: the second batch is not marked and provider2 has
        // no booked balance.
        assertFalse(rewards.batchCredited(batch2));
        assertEq(rewards.claimableOf(provider2), 0);
    }

    function test_credit_batch_reverts_pool_not_wired_even_for_zero_share() public {
        // Fresh distributor: settlement and three pools wired, ecosystem left
        // unwired on purpose.
        RewardsDistributor fresh = new RewardsDistributor(address(this));
        fresh.setSettlement(settlementMock);
        fresh.setPoolAddress(fresh.CATEGORY_TREASURY(), poolTreasury);
        fresh.setPoolAddress(fresh.CATEGORY_VALIDATOR_REWARDS(), poolValidator);
        fresh.setPoolAddress(fresh.CATEGORY_SECURITY_RESERVE(), poolSecurity);

        bytes32 batchId = keccak256("batch-unwired");
        address provider = makeAddr("provider");
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = keccak256("session-unwired");
        uint8[] memory roleBits = new uint8[](1);
        roleBits[0] = StarsConfig.ROLE_ENTRY;
        uint256[] memory providerAmounts = new uint256[](1);
        providerAmounts[0] = 5 ether;

        // The wiring check precedes the zero-skip: even a zero ecosystem
        // share fails closed on the unwired category.
        vm.expectRevert(
            abi.encodeWithSelector(RewardsDistributor.Rewards__PoolNotWired.selector, fresh.CATEGORY_ECOSYSTEM())
        );
        vm.prank(settlementMock);
        fresh.creditBatch(batchId, provider, sessionIds, roleBits, providerAmounts, 0, 0, 0, 0);

        // Nothing was booked and no mark leaked.
        assertEq(fresh.claimableOf(provider), 0);
        assertFalse(fresh.batchCredited(batchId));
    }

    // ------------------------------------------------------------------
    // Claims (pull-based)
    // ------------------------------------------------------------------

    function test_claim_happy_emits_and_drains_balance() public {
        address provider = makeAddr("provider");
        bytes32 batchId = keccak256("batch-claim");
        uint256 amount1 = 3 ether;
        uint256 amount2 = 5 ether;
        bytes32[] memory sessionIds = new bytes32[](2);
        sessionIds[0] = keccak256("session-c1");
        sessionIds[1] = keccak256("session-c2");
        uint8[] memory roleBits = new uint8[](2);
        roleBits[0] = StarsConfig.ROLE_ENTRY;
        roleBits[1] = StarsConfig.ROLE_EXIT;
        uint256[] memory providerAmounts = new uint256[](2);
        providerAmounts[0] = amount1;
        providerAmounts[1] = amount2;
        _credit(batchId, provider, sessionIds, roleBits, providerAmounts, 0, 0, 0, 0);

        uint256 total = amount1 + amount2;
        deal(address(rewards), total);
        uint256 providerBefore = provider.balance;

        vm.expectEmit(true, true, true, true, address(rewards));
        emit RewardsClaimed(provider, total);
        vm.prank(provider);
        rewards.claim();

        // The pull-based payout drains the whole booked balance.
        assertEq(provider.balance, providerBefore + total);
        assertEq(rewards.claimableOf(provider), 0);
        assertEq(address(rewards).balance, 0);
    }

    function test_claim_reverts_nothing_to_claim() public {
        // Never-credited account.
        address nobody = makeAddr("never-credited");
        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NothingToClaim.selector, nobody));
        vm.prank(nobody);
        rewards.claim();

        // Drained account: credited, claimed once, then nothing left.
        address provider = makeAddr("drained");
        bytes32 batchId = keccak256("batch-drained");
        uint256 amount = 2 ether;
        _creditOne(batchId, provider, keccak256("session-drained"), StarsConfig.ROLE_MIDDLE, amount);
        deal(address(rewards), amount);
        vm.prank(provider);
        rewards.claim();
        assertEq(rewards.claimableOf(provider), 0);

        vm.expectRevert(abi.encodeWithSelector(RewardsDistributor.Rewards__NothingToClaim.selector, provider));
        vm.prank(provider);
        rewards.claim();
    }

    function test_claim_reverts_transfer_failed_and_rolls_back() public {
        Rejector rejector = new Rejector();
        bytes32 batchId = keccak256("batch-reject");
        uint256 amount = 4 ether;
        _creditOne(batchId, address(rejector), keccak256("session-reject"), StarsConfig.ROLE_EXIT, amount);
        deal(address(rewards), amount);

        uint256 distributorBefore = address(rewards).balance;
        vm.expectRevert(RewardsDistributor.Rewards__TransferFailed.selector);
        rejector.pullClaim(rewards);

        // Atomic rollback (checks-effects-interactions): the booked balance
        // survives the failed payout and the contract keeps the funds.
        assertEq(rewards.claimableOf(address(rejector)), amount);
        assertEq(address(rewards).balance, distributorBefore);
    }

    function test_claim_conservation_all_pools_drain_exact() public {
        // Candidate split of one settled fee (ADR-0017): providers 85%
        // sub-split entry 20 / middle 25 / exit 55 of the provider share,
        // pools 7/3/3/2 — 100 STV conserves exactly with no rounding residue.
        uint256 fee = 100 * StarsConfig.STV_WEI;
        uint256 providerShare = (fee * StarsConfig.BPS_PROVIDERS) / StarsConfig.BPS_SCALE;
        uint256 entryAmt = (providerShare * StarsConfig.ROLE_SUB_BPS_ENTRY) / StarsConfig.BPS_SCALE;
        uint256 middleAmt = (providerShare * StarsConfig.ROLE_SUB_BPS_MIDDLE) / StarsConfig.BPS_SCALE;
        uint256 exitAmt = providerShare - entryAmt - middleAmt; // residue keeps the sum exact
        uint256 treasuryAmt = (fee * StarsConfig.BPS_TREASURY) / StarsConfig.BPS_SCALE;
        uint256 validatorAmt = (fee * StarsConfig.BPS_VALIDATOR_REWARDS) / StarsConfig.BPS_SCALE;
        uint256 securityAmt = (fee * StarsConfig.BPS_SECURITY_RESERVE) / StarsConfig.BPS_SCALE;
        uint256 ecosystemAmt = (fee * StarsConfig.BPS_ECOSYSTEM) / StarsConfig.BPS_SCALE;
        uint256 totalCredited = providerShare + treasuryAmt + validatorAmt + securityAmt + ecosystemAmt;
        assertEq(totalCredited, fee);

        address provider = makeAddr("provider");
        bytes32 batchId = keccak256("batch-conserve");
        bytes32[] memory sessionIds = new bytes32[](3);
        sessionIds[0] = keccak256("session-entry");
        sessionIds[1] = keccak256("session-middle");
        sessionIds[2] = keccak256("session-exit");
        uint8[] memory roleBits = new uint8[](3);
        roleBits[0] = StarsConfig.ROLE_ENTRY;
        roleBits[1] = StarsConfig.ROLE_MIDDLE;
        roleBits[2] = StarsConfig.ROLE_EXIT;
        uint256[] memory providerAmounts = new uint256[](3);
        providerAmounts[0] = entryAmt;
        providerAmounts[1] = middleAmt;
        providerAmounts[2] = exitAmt;

        _credit(
            batchId,
            provider,
            sessionIds,
            roleBits,
            providerAmounts,
            treasuryAmt,
            validatorAmt,
            securityAmt,
            ecosystemAmt
        );

        // Fund the distributor with EXACTLY the credited sum.
        deal(address(rewards), totalCredited);

        uint256 providerBefore = provider.balance;
        uint256 treasuryBefore = poolTreasury.balance;
        uint256 validatorBefore = poolValidator.balance;
        uint256 securityBefore = poolSecurity.balance;
        uint256 ecosystemBefore = poolEcosystem.balance;

        // All five recipients claim their whole booked balance.
        vm.prank(provider);
        rewards.claim();
        vm.prank(poolTreasury);
        rewards.claim();
        vm.prank(poolValidator);
        rewards.claim();
        vm.prank(poolSecurity);
        rewards.claim();
        vm.prank(poolEcosystem);
        rewards.claim();

        // The distributor is drained to zero; every account holds exactly its
        // credited slice; no claimable residue remains anywhere.
        assertEq(address(rewards).balance, 0);
        assertEq(provider.balance, providerBefore + providerShare);
        assertEq(poolTreasury.balance, treasuryBefore + treasuryAmt);
        assertEq(poolValidator.balance, validatorBefore + validatorAmt);
        assertEq(poolSecurity.balance, securityBefore + securityAmt);
        assertEq(poolEcosystem.balance, ecosystemBefore + ecosystemAmt);
        assertEq(rewards.claimableOf(provider), 0);
        assertEq(rewards.claimableOf(poolTreasury), 0);
        assertEq(rewards.claimableOf(poolValidator), 0);
        assertEq(rewards.claimableOf(poolSecurity), 0);
        assertEq(rewards.claimableOf(poolEcosystem), 0);
    }

    // ------------------------------------------------------------------
    // Single-entry array builders for the SessionRoleAlreadyCredited case
    // ------------------------------------------------------------------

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

/// @dev Recipient mock with no receive() and no fallback(): every plain value
///      transfer to it fails, which drives the Rewards__TransferFailed
///      rollback path in claim().
contract Rejector {
    function pullClaim(RewardsDistributor distributor) external {
        distributor.claim();
    }
}
