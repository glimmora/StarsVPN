// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ReentrancyGuard} from "../src/common/ReentrancyGuard.sol";
import {ProviderRegistry} from "../src/registry/ProviderRegistry.sol";
import {ProviderStaking} from "../src/staking/ProviderStaking.sol";
import {EscrowVault} from "../src/payments/EscrowVault.sol";
import {Settlement} from "../src/payments/Settlement.sol";
import {StarsFixture} from "./StarsFixture.sol";

/**
 * @title ProviderStakingLifecycleTest — full collateral lifecycle + regression
 *        coverage for commit 1601502 (unbond re-lock lifecycle, BatchTooLarge
 *        gate).
 * @notice Builds on StarsFixture (full wired system, `owner` is the real
 *         owner of every owned contract). Covers: stake -> tier increase ->
 *         decrease (only via unbond + withdraw + re-lock; never below the
 *         Starter minimum) -> full unbond -> withdraw with balance deltas at
 *         every step; the unbond-delay boundary from both sides; the re-lock
 *         lifecycle fix (no stuck funds, no double unlock, marker cleared only
 *         on a committed lock); the Settlement size gate (BatchTooLarge above
 *         MAX_BATCH, acceptance at exactly MAX_BATCH); the documented
 *         NO-SLASHING policy (there is no slash entry point — the collateral
 *         only ever leaves through the provider's own withdraw); event topics;
 *         reentrancy on withdraw; zero-stake callers; and model-based fuzz
 *         sequences that never let total collateral or a provider's balance
 *         drift from the accounting.
 * @dev HONEST SCOPE NOTES, asserted as real behaviour (nothing is deferred):
 *      - ProviderStaking implements NO slashing function on purpose
 *        (ProviderStaking.sol NatSpec "PENALTIES POLICY"); the slash tests
 *        pin that absence and the conservation it implies.
 *      - initiateUnbonding()/withdraw() have no dispute hook; the unbond delay
 *        is the only dispute coverage (temporal invariant asserted).
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */
contract ProviderStakingLifecycleTest is StarsFixture {
    // Redeclared events (exact signatures) for vm.expectEmit assertions.
    event StakeLocked(address indexed provider, uint8 tier, uint256 amountWei);
    event TierIncreased(address indexed provider, uint8 newTier, uint256 addedAmountWei);
    event UnbondInitiated(address indexed provider, uint256 eligibleAt);
    event StakeWithdrawn(address indexed provider, uint256 amountWei);
    event PayoutAddressUpdated(address indexed provider, address indexed newPayout);
    event ProviderDeregistered(address indexed provider);
    event BatchSubmitted(bytes32 indexed batchId, address indexed provider, uint256 sessionCount, uint256 splitVersion);

    /// @dev Funding for a fresh provider: enough for the Enterprise tier plus
    ///      a gas-free buffer (gas price is 0 in the forge VM).
    uint256 internal constant PROVIDER_FUND = StarsConfig.TIER_ENTERPRISE_STAKE + 10 ether;

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    /// @dev Fresh funded identity (never registered, never staked).
    function _freshProvider(uint256 privateKey) internal returns (address provider) {
        provider = vm.addr(privateKey);
        vm.deal(provider, PROVIDER_FUND);
    }

    function _lock(address provider, uint8 tier) internal {
        vm.prank(provider);
        staking.lock{value: StarsConfig.tierStake(tier)}(tier);
    }

    /// @dev Runs the full two-step exit at the exact delay boundary: initiate,
    ///      warp to eligibleAt (not past it), withdraw the whole stake.
    function _exitFully(address provider) internal {
        vm.startPrank(provider);
        staking.initiateUnbonding();
        vm.warp(staking.unbondEligibleAt(provider));
        staking.withdraw();
        vm.stopPrank();
    }

    function _wrongAmount(uint256 expected, uint256 received) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(ProviderStaking.Staking__WrongAmount.selector, expected, received);
    }

    function _circuit(string memory tag) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked("lifecycle-circuit-", tag));
    }

    /// @dev Locks + activates a fresh 1 STV escrow over the fixture circuit.
    function _openEscrow(bytes32 circuitHash) internal returns (uint256 escrowId) {
        address[3] memory providers = [pEntry, pMiddle, pExit];
        vm.prank(client);
        escrow.lockEscrow{value: 1 ether}(circuitHash, QUOTE_HASH, providers);
        escrowId = escrow.escrowIdOf(circuitHash);
        vm.prank(client);
        escrow.activate(escrowId);
    }

    /// @dev Calldata for a conventional slash signature (three-argument variant
    ///      carries a dispute reference). Used to probe that no such entry
    ///      point exists on ProviderStaking.
    function _slashPayload(bytes4 selector, address provider, uint256 amount) internal pure returns (bytes memory) {
        if (selector == bytes4(keccak256("slash(address,uint256,bytes32)"))) {
            return abi.encodeWithSelector(selector, provider, amount, bytes32(0));
        }
        return abi.encodeWithSelector(selector, provider, amount);
    }

    /// @dev Submits a one-claim batch for `provider` against `circuitHash`
    ///      and returns its batchId (the dispute window opens at settledAt).
    function _settleClaim(bytes32 circuitHash, address provider, uint256 amountWei) internal returns (bytes32 batchId) {
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = signedClaim(circuitHash, provider, 1, amountWei);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = circuitHash;
        vm.prank(provider);
        batchId = settlement.submitBatch(provider, sessionIds, claims, bytes32(0));
    }

    // ------------------------------------------------------------------
    // 1. Full collateral lifecycle with balance deltas at every step
    // ------------------------------------------------------------------

    /// @dev Stake -> increase (pay the exact difference) -> decrease (only via
    ///      unbond + withdraw + re-lock at the minimum tier; a bonded decrease
    ///      and anything below the Starter minimum revert) -> full unbond ->
    ///      withdraw. Provider, contract, and totalStaked deltas asserted at
    ///      every step.
    function test_fullCollateralLifecycle_balanceDeltasAtEveryStep() public {
        address provider = _freshProvider(0xC51);
        uint256 baseTotal = staking.totalStaked();
        uint256 baseContract = address(staking).balance;

        // Stake at Starter.
        vm.expectEmit(true, true, true, true, address(staking));
        emit StakeLocked(provider, StarsConfig.TIER_STARTER, StarsConfig.TIER_STARTER_STAKE);
        _lock(provider, StarsConfig.TIER_STARTER);
        assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_STARTER_STAKE);
        assertEq(address(staking).balance, baseContract + StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.totalStaked(), baseTotal + StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);

        // Increase: moving up pays exactly the difference.
        uint256 added = StarsConfig.TIER_PROFESSIONAL_STAKE - StarsConfig.TIER_STARTER_STAKE;
        vm.expectEmit(true, true, true, true, address(staking));
        emit TierIncreased(provider, StarsConfig.TIER_PROFESSIONAL, added);
        vm.prank(provider);
        staking.lock{value: added}(StarsConfig.TIER_PROFESSIONAL);
        assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_PROFESSIONAL_STAKE);
        assertEq(address(staking).balance, baseContract + StarsConfig.TIER_PROFESSIONAL_STAKE);
        assertEq(staking.totalStaked(), baseTotal + StarsConfig.TIER_PROFESSIONAL_STAKE);
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_PROFESSIONAL_STAKE);

        // Decrease while bonded is impossible (no partial decrease path): the
        // tier check rejects a lower or equal tier before any value is read.
        vm.expectRevert(
            abi.encodeWithSelector(ProviderStaking.Staking__InvalidTier.selector, StarsConfig.TIER_VERIFIED)
        );
        vm.prank(provider);
        staking.lock{value: 0}(StarsConfig.TIER_VERIFIED);
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__InvalidTier.selector, StarsConfig.TIER_STARTER));
        vm.prank(provider);
        staking.lock{value: 0}(StarsConfig.TIER_STARTER);
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_PROFESSIONAL_STAKE);
        assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_PROFESSIONAL_STAKE);

        // Full unbond: the stake stays custody-accounted while pending.
        uint256 eligibleAt = block.timestamp + staking.UNBOND_DELAY();
        vm.expectEmit(true, true, true, true, address(staking));
        emit UnbondInitiated(provider, eligibleAt);
        vm.prank(provider);
        staking.initiateUnbonding();
        assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_PROFESSIONAL_STAKE);
        assertEq(address(staking).balance, baseContract + StarsConfig.TIER_PROFESSIONAL_STAKE);
        assertEq(staking.totalStaked(), baseTotal + StarsConfig.TIER_PROFESSIONAL_STAKE);

        // Withdraw at the boundary: the whole collateral returns.
        vm.warp(eligibleAt);
        vm.expectEmit(true, true, true, true, address(staking));
        emit StakeWithdrawn(provider, StarsConfig.TIER_PROFESSIONAL_STAKE);
        vm.prank(provider);
        staking.withdraw();
        assertEq(provider.balance, PROVIDER_FUND);
        assertEq(address(staking).balance, baseContract);
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(staking.stakeOf(provider), 0);
        assertTrue(staking.unbondingCompleted(provider));

        // Decrease: re-lock at the minimum tier under the same identity.
        vm.expectEmit(true, true, true, true, address(staking));
        emit StakeLocked(provider, StarsConfig.TIER_STARTER, StarsConfig.TIER_STARTER_STAKE);
        _lock(provider, StarsConfig.TIER_STARTER);
        assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_STARTER_STAKE);
        assertEq(address(staking).balance, baseContract + StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.totalStaked(), baseTotal + StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.unbondEligibleAt(provider), 0);
        assertFalse(staking.unbondingCompleted(provider));

        // Final full unbond + withdraw closes the cycle at the starting state.
        _exitFully(provider);
        assertEq(provider.balance, PROVIDER_FUND);
        assertEq(address(staking).balance, baseContract);
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(staking.stakeOf(provider), 0);

        // Below the minimum is unreachable: a fresh lock under the Starter
        // constant reverts WrongAmount and books nothing.
        vm.expectRevert(_wrongAmount(StarsConfig.TIER_STARTER_STAKE, StarsConfig.TIER_STARTER_STAKE - 1));
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE - 1}(StarsConfig.TIER_STARTER);
        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(provider.balance, PROVIDER_FUND);
    }

    /// @dev The only decrease path lands on a tier constant: the minimum is
    ///      the Starter tier, and no sequence reaches a stake below it.
    function test_decreaseStake_onlyViaFullUnbondAndRelock_neverBelowMinimumTier() public {
        address provider = _freshProvider(0xC52);
        uint256 baseTotal = staking.totalStaked();

        // Fresh identity below the minimum: wrong amount, nothing booked.
        vm.expectRevert(_wrongAmount(StarsConfig.TIER_STARTER_STAKE, 0));
        vm.prank(provider);
        staking.lock{value: 0}(StarsConfig.TIER_STARTER);
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__InvalidTier.selector, 4));
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(4);
        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(provider.balance, PROVIDER_FUND);

        // Walk down one tier at a time through the documented path.
        uint8[4] memory tiers = [
            StarsConfig.TIER_ENTERPRISE,
            StarsConfig.TIER_PROFESSIONAL,
            StarsConfig.TIER_VERIFIED,
            StarsConfig.TIER_STARTER
        ];
        for (uint256 i = 0; i < tiers.length; ++i) {
            _lock(provider, uint8(tiers[i]));
            assertEq(staking.stakeOf(provider), StarsConfig.tierStake(uint8(tiers[i])));
            assertEq(staking.totalStaked(), baseTotal + StarsConfig.tierStake(uint8(tiers[i])));
            assertEq(provider.balance, PROVIDER_FUND - StarsConfig.tierStake(uint8(tiers[i])));
            assertGe(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
            _exitFully(provider);
            assertEq(provider.balance, PROVIDER_FUND);
        }
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(staking.stakeOf(provider), 0);
    }

    /// @dev Candidate policy (provider-staking.md §4.3): a pending unbond
    ///      still satisfies role floors and still blocks deregistration until
    ///      the withdrawal actually happened.
    function test_pendingUnbondStillSatisfiesRoleFloors_andBlocksDeregistration() public {
        address provider = _freshProvider(0xC53);
        registerActive(provider, StarsConfig.ROLE_EXIT, StarsConfig.TIER_PROFESSIONAL);

        vm.prank(provider);
        staking.initiateUnbonding();
        assertTrue(staking.unbondEligibleAt(provider) != 0);
        assertTrue(staking.meetsRoleFloor(provider, StarsConfig.ROLE_EXIT));
        assertTrue(registry.isActiveProvider(provider));
        assertFalse(staking.unbondingCompleted(provider));

        vm.expectRevert(abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__StakeStillBonded.selector, provider));
        vm.prank(provider);
        registry.deregister();
        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Active));

        vm.warp(staking.unbondEligibleAt(provider));
        vm.prank(provider);
        staking.withdraw();
        vm.expectEmit(true, true, true, true, address(registry));
        emit ProviderDeregistered(provider);
        vm.prank(provider);
        registry.deregister();
        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Deregistered));
        // The registry record is terminal, but the collateral left through the
        // provider's own withdraw before deregistration — nothing is held back.
        assertEq(provider.balance, PROVIDER_FUND);
        assertEq(staking.stakeOf(provider), 0);
    }

    // ------------------------------------------------------------------
    // 2. Unbond delay boundary (both sides)
    // ------------------------------------------------------------------

    /// @dev Withdrawal one second before the boundary reverts with the exact
    ///      eligibleAt; at exactly the boundary it succeeds.
    function test_unbondDelay_withdrawBeforeBoundaryReverts_atExactBoundarySucceeds() public {
        address provider = _freshProvider(0xC54);
        uint256 baseTotal = staking.totalStaked();
        _lock(provider, StarsConfig.TIER_STARTER);

        // Without an initiated unbond there is no withdrawal at all.
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondNotInitiated.selector, provider));
        vm.prank(provider);
        staking.withdraw();

        uint256 initiatedAt = block.timestamp;
        assertEq(staking.UNBOND_DELAY(), 14 days);
        vm.prank(provider);
        staking.initiateUnbonding();
        uint256 eligibleAt = staking.unbondEligibleAt(provider);
        assertEq(eligibleAt, initiatedAt + staking.UNBOND_DELAY());

        // Immediately after initiation.
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondTooEarly.selector, eligibleAt));
        vm.prank(provider);
        staking.withdraw();

        // One second before the boundary.
        vm.warp(eligibleAt - 1);
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondTooEarly.selector, eligibleAt));
        vm.prank(provider);
        staking.withdraw();
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.totalStaked(), baseTotal + StarsConfig.TIER_STARTER_STAKE);
        assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_STARTER_STAKE);

        // Exactly at the boundary.
        vm.warp(eligibleAt);
        vm.prank(provider);
        staking.withdraw();
        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(provider.balance, PROVIDER_FUND);
        assertEq(address(staking).balance, baseTotal);
    }

    // ------------------------------------------------------------------
    // 3. REGRESSION (commit 1601502): unbond -> immediate re-lock lifecycle
    // ------------------------------------------------------------------

    /**
     * @dev REGRESSION 1601502 (unbond re-lock lifecycle). withdraw() keeps
     *      unbondEligibleAt as the withdrawn marker; lock() used to treat that
     *      stale timestamp as an open unbond and revert Staking__UnbondPending
     *      forever. The fixed invariant, asserted exactly here:
     *        - an open unbond on a STILL-BONDED stake keeps blocking lock();
     *        - after withdraw(): stake == 0 && unbondEligibleAt != 0
     *          (unbondingCompleted() == true);
     *        - the next lock() commits a fresh generation: unbondEligibleAt
     *          == 0, unbondingCompleted() == false, stake/totalStaked restart,
     *          and the provider's collateral is never stuck or paid twice.
     */
    function testRegression_unbondThenImmediateRestake_followsFixedLifecycle_noStuckFunds_noDoubleUnlock() public {
        address provider = _freshProvider(0xC55);
        uint256 baseTotal = staking.totalStaked();
        uint256 baseContract = address(staking).balance;
        _lock(provider, StarsConfig.TIER_PROFESSIONAL);

        // Generation 1: unbond opened while the stake is still bonded.
        vm.prank(provider);
        staking.initiateUnbonding();
        uint256 oldEligibleAt = staking.unbondEligibleAt(provider);

        // Immediate re-stake while bonded: still blocked (guard preserved).
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondPending.selector, provider));
        vm.prank(provider);
        staking.lock{value: 0}(StarsConfig.TIER_VERIFIED);
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_PROFESSIONAL_STAKE);
        assertEq(staking.unbondEligibleAt(provider), oldEligibleAt);

        // Withdraw at the boundary: the withdrawn marker is set.
        vm.warp(oldEligibleAt);
        vm.prank(provider);
        staking.withdraw();
        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.unbondEligibleAt(provider), oldEligibleAt);
        assertTrue(staking.unbondingCompleted(provider));
        assertEq(provider.balance, PROVIDER_FUND);
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(address(staking).balance, baseContract);

        // IMMEDIATE re-stake in the same block under the same identity, moving
        // DOWN a tier — this call used to revert Staking__UnbondPending forever.
        vm.expectEmit(true, true, true, true, address(staking));
        emit StakeLocked(provider, StarsConfig.TIER_VERIFIED, StarsConfig.TIER_VERIFIED_STAKE);
        _lock(provider, StarsConfig.TIER_VERIFIED);

        // The exact invariant the fix introduced.
        assertEq(staking.unbondEligibleAt(provider), 0, "fresh lock must clear the stale marker");
        assertFalse(staking.unbondingCompleted(provider), "fresh generation is bonded, not withdrawn");
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_VERIFIED_STAKE);
        assertEq(staking.totalStaked(), baseTotal + StarsConfig.TIER_VERIFIED_STAKE);
        assertEq(address(staking).balance, baseTotal + StarsConfig.TIER_VERIFIED_STAKE);
        assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_VERIFIED_STAKE);

        // No double unlock: the stale timestamp is gone, so nothing is
        // withdrawable until this generation opens its own unbond.
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondNotInitiated.selector, provider));
        vm.prank(provider);
        staking.withdraw();
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_VERIFIED_STAKE);
        assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_VERIFIED_STAKE);

        vm.prank(provider);
        staking.initiateUnbonding();
        uint256 newEligibleAt = staking.unbondEligibleAt(provider);
        assertEq(newEligibleAt, oldEligibleAt + staking.UNBOND_DELAY());
        vm.warp(newEligibleAt - 1);
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondTooEarly.selector, newEligibleAt));
        vm.prank(provider);
        staking.withdraw();
        vm.warp(newEligibleAt);
        vm.prank(provider);
        staking.withdraw();

        // No stuck funds: the full collateral of both generations came back
        // exactly once each.
        assertEq(provider.balance, PROVIDER_FUND);
        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(address(staking).balance, baseContract);
        assertTrue(staking.unbondingCompleted(provider));
    }

    /// @dev REGRESSION 1601502 (supporting): the withdrawn marker is cleared
    ///      only by a COMMITTED fresh lock; a reverting re-lock keeps
    ///      deregistration open, and a committed one closes it again until the
    ///      new generation completes its own unbonding.
    function testRegression_relockClearsWithdrawnMarkerOnlyOnCommit_freshGenerationMustUnbondAgain() public {
        address provider = _freshProvider(0xC56);
        registerActive(provider, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);

        _exitFully(provider);
        uint256 marker = staking.unbondEligibleAt(provider);
        assertTrue(marker != 0);
        assertTrue(staking.unbondingCompleted(provider));

        // A reverting re-lock leaves the withdrawn marker untouched.
        vm.expectRevert(_wrongAmount(StarsConfig.TIER_STARTER_STAKE, 1 ether));
        vm.prank(provider);
        staking.lock{value: 1 ether}(StarsConfig.TIER_STARTER);
        assertEq(staking.unbondEligibleAt(provider), marker);
        assertEq(staking.stakeOf(provider), 0);
        assertTrue(staking.unbondingCompleted(provider));

        // The committed re-lock clears it and closes deregistration again.
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_STARTER);
        assertEq(staking.unbondEligibleAt(provider), 0);
        assertFalse(staking.unbondingCompleted(provider));
        vm.expectRevert(abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__StakeStillBonded.selector, provider));
        vm.prank(provider);
        registry.deregister();
        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Active));

        // The fresh generation must complete its own unbonding first.
        vm.prank(provider);
        staking.initiateUnbonding();
        assertFalse(staking.unbondingCompleted(provider));
        vm.warp(staking.unbondEligibleAt(provider));
        vm.prank(provider);
        staking.withdraw();
        assertTrue(staking.unbondingCompleted(provider));
        vm.prank(provider);
        registry.deregister();
        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Deregistered));
        assertEq(provider.balance, PROVIDER_FUND);

        // Three generations in a row keep the same identity-level invariant:
        // unbondEligibleAt != 0 with stake == 0 means "withdrawn", never
        // "stuck", and a new lock always restarts from a clean marker.
        for (uint256 generation = 0; generation < 3; ++generation) {
            vm.prank(provider);
            staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_STARTER);
            assertEq(staking.unbondEligibleAt(provider), 0);
            assertFalse(staking.unbondingCompleted(provider));
            _exitFully(provider);
            assertTrue(staking.unbondingCompleted(provider));
            assertEq(provider.balance, PROVIDER_FUND);
        }
        assertEq(staking.stakeOf(provider), 0);
        assertEq(address(staking).balance, staking.totalStaked());
    }

    // ------------------------------------------------------------------
    // 4. REGRESSION (commit 1601502): Settlement BatchTooLarge size gate
    // ------------------------------------------------------------------

    /// @dev REGRESSION 1601502 (BatchTooLarge gate): a batch of MAX_BATCH + 1
    ///      sessions reverts Settlement__BatchTooLarge(count, MAX_BATCH) with
    ///      the exact arguments — not the generic MalformedBatch — and books
    ///      nothing. ProviderStaking collateral is untouched by the rejection.
    function testRegression_batchTooLarge_rejectsAboveMaximum_booksNothing() public {
        bytes32 circuitHash = _circuit("too-large");
        uint256 escrowId = _openEscrow(circuitHash);

        uint256 max = settlement.MAX_BATCH();
        assertEq(max, 64);
        uint256 count = max + 1;
        bytes32[] memory sessionIds = new bytes32[](count);
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](count);
        for (uint256 i = 0; i < count; ++i) {
            sessionIds[i] = circuitHash;
            claims[i] = signedClaim(circuitHash, pExit, 1, 0.1 ether);
        }

        uint256 pExitStake = staking.stakeOf(pExit);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__BatchTooLarge.selector, count, max));
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));

        assertEq(escrow.remainingOf(escrowId), 1 ether);
        assertEq(escrow.totalClaimedWei(), 0);
        assertFalse(settlement.sessionProviderSettled(circuitHash, pExit));
        (uint256 nonce, uint256 amount,) = vouchers.getVoucher(circuitHash, pExit);
        assertEq(nonce, 0);
        assertEq(amount, 0);
        assertEq(staking.stakeOf(pExit), pExitStake);
    }

    /// @dev REGRESSION 1601502 (BatchTooLarge boundary): the gate is strictly
    ///      greater-than, so a batch of EXACTLY MAX_BATCH real sessions is
    ///      accepted and fully booked (64 escrows, 64 signed claims).
    function testRegression_batchOfExactlyMaximum_isAcceptedAndFullyBooked() public {
        uint256 max = settlement.MAX_BATCH();
        bytes32[] memory sessionIds = new bytes32[](max);
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](max);
        address[3] memory providers = [pEntry, pMiddle, pExit];
        uint256 clientBefore = client.balance;
        for (uint256 i = 0; i < max; ++i) {
            bytes32 circuitHash = keccak256(abi.encodePacked("boundary-session-", i));
            vm.prank(client);
            escrow.lockEscrow{value: 1 ether}(circuitHash, QUOTE_HASH, providers);
            uint256 escrowId = escrow.escrowIdOf(circuitHash);
            vm.prank(client);
            escrow.activate(escrowId);
            sessionIds[i] = circuitHash;
            claims[i] = signedClaim(circuitHash, pExit, 1, 0.5 ether);
        }
        assertEq(client.balance, clientBefore - max * 1 ether);

        bytes32 expectedBatchId = keccak256(abi.encode(pExit, sessionIds, claims, bytes32(0)));
        vm.expectEmit(true, true, true, true, address(settlement));
        emit BatchSubmitted(expectedBatchId, pExit, max, StarsConfig.FEE_SPLIT_VERSION);
        vm.prank(pExit);
        bytes32 batchId = settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));

        assertEq(batchId, expectedBatchId);
        (address batchProvider,, uint256 totalWei,,,,,,, uint256 settledAt, bool finalized) =
            settlement.batches(batchId);
        assertEq(batchProvider, pExit);
        assertEq(totalWei, max * 0.5 ether);
        assertEq(settledAt, block.timestamp);
        assertFalse(finalized);
        // Exactly `max` claims booked: the last slot exists and the next one is out of bounds.
        (bytes32 lastSessionId,,,,, uint256 lastProviderWei,) = settlement.batchClaims(batchId, max - 1);
        assertEq(lastSessionId, sessionIds[max - 1]);
        assertEq(lastProviderWei, settlement.providerRoleShare(0.5 ether, StarsConfig.ROLE_EXIT));
        (bool pastEnd,) =
            address(settlement).staticcall(abi.encodeWithSignature("batchClaims(bytes32,uint256)", batchId, max));
        assertFalse(pastEnd);
        for (uint256 i = 0; i < max; ++i) {
            assertTrue(settlement.sessionProviderSettled(sessionIds[i], pExit));
            assertEq(escrow.remainingOf(escrow.escrowIdOf(sessionIds[i])), 0.5 ether);
        }
        assertEq(escrow.totalClaimedWei(), max * 0.5 ether);
    }

    // ------------------------------------------------------------------
    // 5. Slashing policy: NO slash entry point exists (documented gap)
    // ------------------------------------------------------------------

    /**
     * @dev ProviderStaking deliberately implements no slashing (NatSpec
     *      "PENALTIES POLICY"); the Disputes contract owns that path. The
     *      tests pin the real behaviour: neither the owner, the governance
     *      contract, the provider itself, nor a stranger can reduce a stake —
     *      conventional slash selectors do not exist, so the call fails, no
     *      event is emitted, nothing is routed to the treasury/escrow/burn,
     *      and the provider still withdraws its FULL collateral.
     */
    function test_slashGap_noSlashEntryPoint_collateralUntouchedByOwnerProviderStranger() public {
        address provider = _freshProvider(0xC57);
        address stranger = makeAddr("slash-stranger");
        _lock(provider, StarsConfig.TIER_STARTER);

        uint256 totalBefore = staking.totalStaked();
        uint256 stakingBalanceBefore = address(staking).balance;
        uint256 treasuryBefore = address(treasury).balance;
        uint256 escrowBefore = address(escrow).balance;

        bytes4[3] memory selectors = [
            bytes4(keccak256("slash(address,uint256)")),
            bytes4(keccak256("slashProvider(address,uint256)")),
            bytes4(keccak256("slash(address,uint256,bytes32)"))
        ];
        address[4] memory actors = [owner, address(governor), provider, stranger];
        uint256[3] memory amounts = [uint256(1), StarsConfig.TIER_STARTER_STAKE + 1, type(uint256).max];

        vm.recordLogs();
        for (uint256 a = 0; a < actors.length; ++a) {
            for (uint256 s = 0; s < selectors.length; ++s) {
                for (uint256 m = 0; m < amounts.length; ++m) {
                    vm.prank(actors[a]);
                    (bool ok,) = address(staking).call(_slashPayload(selectors[s], provider, amounts[m]));
                    assertFalse(ok, "no slash entry point may exist in this skeleton");
                }
            }
        }
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 0, "a failed slash probe must emit nothing (no slash event exists)");

        // Exactly X reduced by nothing: every balance and counter is intact.
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.totalStaked(), totalBefore);
        assertEq(address(staking).balance, stakingBalanceBefore);
        assertEq(address(treasury).balance, treasuryBefore);
        assertEq(address(escrow).balance, escrowBefore);
        assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.unbondEligibleAt(provider), 0);

        // The provider withdraws the full collateral (no slashed part exists).
        _exitFully(provider);
        assertEq(provider.balance, PROVIDER_FUND);
        assertEq(address(treasury).balance, treasuryBefore);
    }

    /// @dev Conservation implied by the no-slashing policy: across several
    ///      providers with mixed tiers and partial exits, totalStaked equals
    ///      the sum of stake balances equals the contract balance, and every
    ///      provider's wallet is exactly fund minus its live stake.
    function test_slashGap_collateralConservation_acrossPartialExits() public {
        address[3] memory providers = [_freshProvider(0xC581), _freshProvider(0xC582), _freshProvider(0xC583)];
        uint8[3] memory tiers = [StarsConfig.TIER_STARTER, StarsConfig.TIER_VERIFIED, StarsConfig.TIER_ENTERPRISE];
        uint256 baseTotal = staking.totalStaked();
        uint256 live;

        for (uint256 i = 0; i < providers.length; ++i) {
            _lock(providers[i], uint8(tiers[i]));
            live += StarsConfig.tierStake(uint8(tiers[i]));
            assertEq(staking.totalStaked(), baseTotal + live);
            assertEq(address(staking).balance, baseTotal + live);
        }

        // Provider 0 exits fully.
        _exitFully(providers[0]);
        live -= StarsConfig.TIER_STARTER_STAKE;
        assertEq(staking.totalStaked(), baseTotal + live);
        assertEq(address(staking).balance, baseTotal + live);
        assertEq(providers[0].balance, PROVIDER_FUND);

        // Provider 1 upgrades mid-life.
        vm.prank(providers[1]);
        staking.lock{value: StarsConfig.TIER_PROFESSIONAL_STAKE - StarsConfig.TIER_VERIFIED_STAKE}(
            StarsConfig.TIER_PROFESSIONAL
        );
        live += StarsConfig.TIER_PROFESSIONAL_STAKE - StarsConfig.TIER_VERIFIED_STAKE;
        assertEq(staking.totalStaked(), baseTotal + live);
        assertEq(address(staking).balance, baseTotal + live);
        assertEq(providers[1].balance, PROVIDER_FUND - StarsConfig.TIER_PROFESSIONAL_STAKE);

        // Provider 2 opens an unbond but does not withdraw yet.
        vm.prank(providers[2]);
        staking.initiateUnbonding();
        assertEq(staking.totalStaked(), baseTotal + live);
        assertEq(staking.unbondEligibleAt(providers[2]), block.timestamp + staking.UNBOND_DELAY());

        uint256 sum;
        for (uint256 i = 0; i < providers.length; ++i) {
            sum += staking.stakeOf(providers[i]);
            assertEq(providers[i].balance, PROVIDER_FUND - staking.stakeOf(providers[i]));
        }
        assertEq(sum, live);
        assertEq(staking.totalStaked(), baseTotal + sum);
        assertEq(address(staking).balance, staking.totalStaked());
        assertEq(address(treasury).balance, 0);
    }

    // ------------------------------------------------------------------
    // 6. Unbonding while a dispute is open (no hook exists — documented gap)
    // ------------------------------------------------------------------

    /**
     * @dev GAP (asserted as real behaviour): neither initiateUnbonding() nor
     *      withdraw() reads dispute state (ProviderStaking.sol:158-185). The
     *      only dispute coverage is temporal: UNBOND_DELAY >= DISPUTE_WINDOW,
     *      so a window already open at initiation always closes before the
     *      stake becomes withdrawable. A dispute hold opened by governance
     *      during the unbond period does NOT block the withdrawal.
     */
    function test_unbondWhileDisputeOpen_noHook_delayCoversWindowOpenAtInitiation() public {
        assertGe(staking.UNBOND_DELAY(), settlement.DISPUTE_WINDOW());

        bytes32 circuitHash = _circuit("dispute-open");
        uint256 escrowId = _openEscrow(circuitHash);
        bytes32 batchId = _settleClaim(circuitHash, pExit, 0.4 ether);
        (,,,,,,,,, uint256 settledAt,) = settlement.batches(batchId);
        uint256 windowClosesAt = settledAt + settlement.DISPUTE_WINDOW();

        // Owner (launch multisig) opens a dispute hold on the escrow remainder.
        vm.prank(owner);
        settlement.placeDisputeHold(escrowId, 0.1 ether, keccak256("dispute-ref"));
        assertEq(uint8(escrow.stateOf(escrowId)), uint8(EscrowVault.EscrowState.DisputeHold));
        assertEq(escrow.totalHeldWei(), 0.1 ether);

        // Real behaviour: unbonding is NOT blocked by the open dispute.
        vm.prank(pExit);
        staking.initiateUnbonding();
        uint256 eligibleAt = staking.unbondEligibleAt(pExit);
        assertTrue(eligibleAt != 0);
        // Temporal coverage of the window that was open at initiation.
        assertLt(windowClosesAt, eligibleAt);

        // Real behaviour: the withdrawal at the boundary is NOT blocked either,
        // even though the hold is still open (holds have no expiry).
        vm.warp(eligibleAt);
        vm.prank(pExit);
        staking.withdraw();
        assertEq(staking.stakeOf(pExit), 0);
        assertEq(uint8(escrow.stateOf(escrowId)), uint8(EscrowVault.EscrowState.DisputeHold));
        assertEq(escrow.totalHeldWei(), 0.1 ether);
        assertEq(uint8(registry.stateOf(pExit)), uint8(ProviderRegistry.ProviderState.Active));

        // The provider's exit never touches escrow custody.
        assertEq(address(escrow).balance, 1 ether);
    }

    // ------------------------------------------------------------------
    // 7. Zero-stake callers
    // ------------------------------------------------------------------

    /// @dev An identity with zero stake cannot use any provider-only path:
    ///      unbond, withdraw, lock with zero/unknown tier, registry register,
    ///      activate, deregister. setPayoutAddress is deliberately NOT
    ///      staker-gated (it only touches the caller's own slot).
    function test_zeroStakeProvider_cannotCallProviderOnlyFunctions() public {
        address provider = _freshProvider(0xC59);
        uint256 baseTotal = staking.totalStaked();

        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__NotStaked.selector, provider));
        vm.prank(provider);
        staking.initiateUnbonding();
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondNotInitiated.selector, provider));
        vm.prank(provider);
        staking.withdraw();
        vm.expectRevert(_wrongAmount(StarsConfig.TIER_STARTER_STAKE, 0));
        vm.prank(provider);
        staking.lock{value: 0}(StarsConfig.TIER_STARTER);
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__InvalidTier.selector, 4));
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(4);

        vm.expectRevert(
            abi.encodeWithSelector(
                ProviderRegistry.ProviderRegistry__RoleFloorNotMet.selector, provider, StarsConfig.ROLE_ENTRY
            )
        );
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_ENTRY, keccak256("endpoint"));
        vm.expectRevert(
            abi.encodeWithSelector(
                ProviderRegistry.ProviderRegistry__InvalidState.selector, provider, ProviderRegistry.ProviderState.None
            )
        );
        vm.prank(provider);
        registry.activate();
        vm.expectRevert(abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__NotRegistered.selector, provider));
        vm.prank(provider);
        registry.deregister();

        // Payout slot: open to the caller, scoped to the caller, books nothing.
        address beneficiary = makeAddr("beneficiary");
        vm.expectEmit(true, true, true, true, address(staking));
        emit PayoutAddressUpdated(provider, beneficiary);
        vm.prank(provider);
        staking.setPayoutAddress(beneficiary);
        assertEq(staking.payoutOf(provider), beneficiary);

        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(provider.balance, PROVIDER_FUND);
    }

    // ------------------------------------------------------------------
    // 8. Events (indexed topics + data)
    // ------------------------------------------------------------------

    /// @dev StakeLocked / UnbondInitiated / StakeWithdrawn / PayoutAddressUpdated
    ///      carry the provider as the first indexed topic and exact data words.
    ///      No slash event exists (see the slash-gap test).
    function test_events_stakeUnbondWithdrawPayout_haveCorrectIndexedTopics() public {
        address provider = _freshProvider(0xC5A);
        address payout = makeAddr("payout");
        vm.recordLogs();

        _lock(provider, StarsConfig.TIER_STARTER);
        vm.prank(provider);
        staking.initiateUnbonding();
        uint256 eligibleAt = staking.unbondEligibleAt(provider);
        vm.warp(eligibleAt);
        vm.prank(provider);
        staking.withdraw();
        vm.prank(provider);
        staking.setPayoutAddress(payout);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 4);
        for (uint256 i = 0; i < logs.length; ++i) {
            assertEq(logs[i].emitter, address(staking));
            assertEq(logs[i].topics.length, i == 3 ? 3 : 2);
            assertEq(address(uint160(uint256(logs[i].topics[1]))), provider, "provider must be the first indexed topic");
        }
        assertEq(logs[0].topics[0], keccak256("StakeLocked(address,uint8,uint256)"));
        assertEq(logs[0].data, abi.encode(StarsConfig.TIER_STARTER, StarsConfig.TIER_STARTER_STAKE));
        assertEq(logs[1].topics[0], keccak256("UnbondInitiated(address,uint256)"));
        assertEq(logs[1].data, abi.encode(eligibleAt));
        assertEq(logs[2].topics[0], keccak256("StakeWithdrawn(address,uint256)"));
        assertEq(logs[2].data, abi.encode(StarsConfig.TIER_STARTER_STAKE));
        assertEq(logs[3].topics[0], keccak256("PayoutAddressUpdated(address,address)"));
        assertEq(address(uint160(uint256(logs[3].topics[2]))), payout);
        assertEq(logs[3].data, bytes(""));
    }

    /// @dev TierIncrease event + payout routing: the payout change is
    ///      rate-limited (boundary tested), and withdraw pays the payout
    ///      address, not the provider identity.
    function test_payoutAddress_cooldownBoundary_and_withdrawRoutesToPayoutAddress() public {
        address provider = _freshProvider(0xC5B);
        address payout = makeAddr("payout");
        _lock(provider, StarsConfig.TIER_STARTER);

        uint256 changedAt = block.timestamp;
        vm.prank(provider);
        staking.setPayoutAddress(payout);
        assertEq(staking.payoutOf(provider), payout);
        uint256 tryAgainAt = changedAt + staking.PAYOUT_CHANGE_COOLDOWN();

        vm.prank(provider);
        staking.initiateUnbonding();

        // Inside the cooldown (one second before the boundary).
        vm.warp(tryAgainAt - 1);
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__PayoutCooldown.selector, tryAgainAt));
        vm.prank(provider);
        staking.setPayoutAddress(provider);
        assertEq(staking.payoutOf(provider), payout);

        // Exactly at the boundary.
        vm.warp(tryAgainAt);
        vm.prank(provider);
        staking.setPayoutAddress(provider);
        assertEq(staking.payoutOf(provider), provider);

        // Zero address is never a payout destination.
        vm.expectRevert(ProviderStaking.Staking__ZeroAddress.selector);
        vm.prank(provider);
        staking.setPayoutAddress(address(0));

        // Route the withdrawal to the payout address.
        vm.warp(tryAgainAt + staking.PAYOUT_CHANGE_COOLDOWN());
        vm.prank(provider);
        staking.setPayoutAddress(payout);
        assertEq(staking.payoutOf(provider), payout);

        uint256 providerBefore = provider.balance;
        uint256 payoutBefore = payout.balance;
        vm.warp(staking.unbondEligibleAt(provider));
        vm.prank(provider);
        staking.withdraw();
        assertEq(payout.balance, payoutBefore + StarsConfig.TIER_STARTER_STAKE);
        assertEq(provider.balance, providerBefore);
        assertEq(staking.stakeOf(provider), 0);
    }

    // ------------------------------------------------------------------
    // 9. Reentrancy on withdraw
    // ------------------------------------------------------------------

    /// @dev A re-entrant payout address re-enters withdraw() and lock() from
    ///      its receive(): the guard blocks both, exactly one transfer
    ///      happens, and the accounting is the same as a plain withdrawal.
    function test_reentrancy_onWithdraw_blocked_exactlyOnceTransfer() public {
        ReentrantStaker attacker = new ReentrantStaker(staking);
        vm.deal(address(attacker), 100 ether);
        uint256 baseTotal = staking.totalStaked();
        uint256 baseContract = address(staking).balance;

        attacker.lock(StarsConfig.TIER_STARTER); // stakes its OWN 100 STV
        attacker.initiateUnbonding();
        assertEq(address(attacker).balance, 0);
        assertEq(staking.stakeOf(address(attacker)), 100 ether);

        vm.warp(staking.unbondEligibleAt(address(attacker)));
        attacker.withdraw();

        assertEq(attacker.receiveCalls(), 1);
        assertEq(attacker.blockedReentrantWithdraw(), 1, "re-entrant withdraw must hit the guard");
        assertEq(attacker.blockedReentrantLock(), 1, "re-entrant lock must hit the guard");
        assertEq(attacker.innerUnbondOk(), 0, "no unbond can be opened on an already-zeroed stake");
        assertEq(address(attacker).balance, 100 ether, "exactly one transfer");
        assertEq(staking.stakeOf(address(attacker)), 0);
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(address(staking).balance, baseContract);

        // The attacker's re-lock starts a clean generation afterwards.
        attacker.lock(StarsConfig.TIER_STARTER);
        assertEq(staking.unbondEligibleAt(address(attacker)), 0);
        assertEq(staking.stakeOf(address(attacker)), 100 ether);
        assertEq(address(attacker).balance, 0);
        assertEq(address(staking).balance, baseContract + 100 ether);
    }

    /// @dev A payout receiver that reverts makes withdraw() revert
    ///      Staking__TransferFailed with NO state change; after the payout
    ///      cooldown the provider re-points the payout and recovers everything.
    function test_revertingPayoutReceiver_transferFailed_stakeNotStuck() public {
        PayoutRejector rejector = new PayoutRejector();
        address provider = _freshProvider(0xC5C);
        uint256 baseTotal = staking.totalStaked();
        _lock(provider, StarsConfig.TIER_STARTER);
        vm.prank(provider);
        staking.setPayoutAddress(address(rejector));
        vm.prank(provider);
        staking.initiateUnbonding();
        uint256 eligibleAt = staking.unbondEligibleAt(provider);

        vm.warp(eligibleAt);
        vm.expectRevert(ProviderStaking.Staking__TransferFailed.selector);
        vm.prank(provider);
        staking.withdraw();

        // Side-effect free: the stake, the marker, and the counters are intact.
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.unbondEligibleAt(provider), eligibleAt);
        assertEq(staking.totalStaked(), baseTotal + StarsConfig.TIER_STARTER_STAKE);
        assertEq(address(staking).balance, baseTotal + StarsConfig.TIER_STARTER_STAKE);
        assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_STARTER_STAKE);
        assertFalse(staking.unbondingCompleted(provider));

        // Recovery after the payout cooldown.
        vm.warp(eligibleAt + staking.PAYOUT_CHANGE_COOLDOWN());
        vm.prank(provider);
        staking.setPayoutAddress(provider);
        vm.prank(provider);
        staking.withdraw();
        assertEq(provider.balance, PROVIDER_FUND);
        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.totalStaked(), baseTotal);
    }

    // ------------------------------------------------------------------
    // 10. Fuzz: model-based sequences and boundaries
    // ------------------------------------------------------------------

    /**
     * @dev PROPERTY: for random sequences of lock / initiateUnbonding / warp +
     *      withdraw / attempted slash over three providers, every modelled
     *      transition lands on the typed outcome, and after EVERY step:
     *      stakeOf and unbondEligibleAt match the model, each wallet is
     *      exactly fund - liveStake, totalStaked == base + sum(stakes) ==
     *      address(staking).balance (never negative, never inflated), and
     *      unbondingCompleted == (stake == 0 && marker != 0).
     */
    function testFuzz_randomStakeUnbondSlashSequence_conservesCollateral(uint256 seed) public {
        address[3] memory providers = [_freshProvider(0xC5F1), _freshProvider(0xC5F2), _freshProvider(0xC5F3)];
        uint256[3] memory stake;
        uint256[3] memory eligibleAt;
        uint256 baseTotal = staking.totalStaked();
        address[3] memory slashers = [owner, providers[0], makeAddr("fuzz-stranger")];

        for (uint256 step = 0; step < 12; ++step) {
            uint256 r = uint256(keccak256(abi.encode(seed, step)));
            uint256 op = boundAmount(r, 0, 3);
            uint256 pi = boundAmount(r >> 32, 0, providers.length - 1);
            address provider = providers[pi];
            uint8 tier = uint8(boundAmount(r >> 64, 0, StarsConfig.TIER_ENTERPRISE));

            if (op == 0) {
                uint256 required = StarsConfig.tierStake(tier);
                if (stake[pi] == 0) {
                    // Fresh generation (first lock, or re-lock after withdraw).
                    vm.prank(provider);
                    staking.lock{value: required}(tier);
                    stake[pi] = required;
                    eligibleAt[pi] = 0;
                } else if (eligibleAt[pi] != 0) {
                    vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondPending.selector, provider));
                    vm.prank(provider);
                    staking.lock{value: 0}(tier);
                } else if (required <= stake[pi]) {
                    vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__InvalidTier.selector, tier));
                    vm.prank(provider);
                    staking.lock{value: 0}(tier);
                } else {
                    vm.prank(provider);
                    staking.lock{value: required - stake[pi]}(tier);
                    stake[pi] = required;
                }
            } else if (op == 1) {
                if (stake[pi] == 0) {
                    vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__NotStaked.selector, provider));
                    vm.prank(provider);
                    staking.initiateUnbonding();
                } else if (eligibleAt[pi] != 0) {
                    vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondPending.selector, provider));
                    vm.prank(provider);
                    staking.initiateUnbonding();
                } else {
                    vm.prank(provider);
                    staking.initiateUnbonding();
                    eligibleAt[pi] = block.timestamp + staking.UNBOND_DELAY();
                }
            } else if (op == 2) {
                vm.warp(block.timestamp + boundAmount(r >> 32, 0, staking.UNBOND_DELAY()));
                if (eligibleAt[pi] == 0) {
                    vm.expectRevert(
                        abi.encodeWithSelector(ProviderStaking.Staking__UnbondNotInitiated.selector, provider)
                    );
                    vm.prank(provider);
                    staking.withdraw();
                } else if (block.timestamp < eligibleAt[pi]) {
                    vm.expectRevert(
                        abi.encodeWithSelector(ProviderStaking.Staking__UnbondTooEarly.selector, eligibleAt[pi])
                    );
                    vm.prank(provider);
                    staking.withdraw();
                } else if (stake[pi] == 0) {
                    vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__NotStaked.selector, provider));
                    vm.prank(provider);
                    staking.withdraw();
                } else {
                    vm.prank(provider);
                    staking.withdraw();
                    stake[pi] = 0;
                }
            } else {
                // Attempted slash by a random actor for a random amount, an
                // over-collateral amount, and the uint256 maximum: all fail.
                address slasher = slashers[boundAmount(r >> 32, 0, slashers.length - 1)];
                uint256 amount = boundAmount(r >> 96, 1, type(uint128).max);
                uint256[3] memory attempts = [amount, stake[pi] + 1, type(uint256).max];
                for (uint256 i = 0; i < attempts.length; ++i) {
                    vm.prank(slasher);
                    (bool ok,) = address(staking)
                        .call(
                            abi.encodeWithSelector(bytes4(keccak256("slash(address,uint256)")), provider, attempts[i])
                        );
                    assertFalse(ok);
                    vm.prank(slasher);
                    (bool okProvider,) = address(staking)
                        .call(
                            abi.encodeWithSelector(
                                bytes4(keccak256("slashProvider(address,uint256)")), provider, attempts[i]
                            )
                        );
                    assertFalse(okProvider);
                }
            }

            // Invariants after every step.
            uint256 sum;
            for (uint256 i = 0; i < providers.length; ++i) {
                assertEq(staking.stakeOf(providers[i]), stake[i], "stake model");
                assertEq(staking.unbondEligibleAt(providers[i]), eligibleAt[i], "marker model");
                assertEq(providers[i].balance, PROVIDER_FUND - stake[i], "wallet == fund - live stake");
                assertEq(
                    staking.unbondingCompleted(providers[i]),
                    stake[i] == 0 && eligibleAt[i] != 0,
                    "unbondingCompleted derivation"
                );
                sum += stake[i];
            }
            assertEq(staking.totalStaked(), baseTotal + sum, "totalStaked == base + sum(stakes)");
            assertEq(address(staking).balance, baseTotal + sum, "custody == totalStaked");
        }
    }

    /// @dev PROPERTY: with an unbond opened at T, withdrawal reverts TooEarly
    ///      for every offset below UNBOND_DELAY and succeeds for every offset
    ///      at or above it (both sides of the boundary).
    function testFuzz_withdrawSucceedsOnlyAtOrAfterEligibleAt(uint256 timeOffset) public {
        timeOffset = boundAmount(timeOffset, 0, 2 * staking.UNBOND_DELAY());
        address provider = _freshProvider(0xC5F4);
        uint256 baseTotal = staking.totalStaked();
        _lock(provider, StarsConfig.TIER_STARTER);
        uint256 initiatedAt = block.timestamp;
        vm.prank(provider);
        staking.initiateUnbonding();
        uint256 eligibleAt = staking.unbondEligibleAt(provider);

        vm.warp(initiatedAt + timeOffset);
        if (timeOffset < staking.UNBOND_DELAY()) {
            vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondTooEarly.selector, eligibleAt));
            vm.prank(provider);
            staking.withdraw();
            assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
            assertEq(staking.totalStaked(), baseTotal + StarsConfig.TIER_STARTER_STAKE);
            assertEq(provider.balance, PROVIDER_FUND - StarsConfig.TIER_STARTER_STAKE);
        } else {
            vm.prank(provider);
            staking.withdraw();
            assertEq(staking.stakeOf(provider), 0);
            assertEq(staking.totalStaked(), baseTotal);
            assertEq(provider.balance, PROVIDER_FUND);
            assertEq(address(staking).balance, baseTotal);
        }
    }

    /// @dev PROPERTY: a first lock books exactly the tier constant; any other
    ///      value reverts Staking__WrongAmount(expected, received) and books
    ///      nothing (no partial stake, no wallet loss).
    function testFuzz_firstLockWrongValueRevertsSideEffectFree(uint256 value) public {
        value = boundAmount(value, 0, StarsConfig.TIER_ENTERPRISE_STAKE * 2);
        address provider = _freshProvider(0xC5F5);
        vm.deal(provider, StarsConfig.TIER_ENTERPRISE_STAKE * 2 + 1 ether);
        uint256 fund = provider.balance;
        uint256 baseTotal = staking.totalStaked();

        if (value == StarsConfig.TIER_STARTER_STAKE) {
            vm.prank(provider);
            staking.lock{value: value}(StarsConfig.TIER_STARTER);
            assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
            assertEq(staking.totalStaked(), baseTotal + StarsConfig.TIER_STARTER_STAKE);
            assertEq(provider.balance, fund - StarsConfig.TIER_STARTER_STAKE);
        } else {
            vm.expectRevert(_wrongAmount(StarsConfig.TIER_STARTER_STAKE, value));
            vm.prank(provider);
            staking.lock{value: value}(StarsConfig.TIER_STARTER);
            assertEq(staking.stakeOf(provider), 0);
            assertEq(staking.totalStaked(), baseTotal);
            assertEq(provider.balance, fund);
            assertEq(staking.payoutOf(provider), address(0));
        }
    }

    /// @dev PROPERTY: the decrease path (unbond + withdraw + re-lock) can never
    ///      land below the Starter minimum — any shortfall reverts
    ///      WrongAmount and leaves the withdrawn marker intact.
    function testFuzz_relockBelowMinimumTierRevertsWrongAmount(uint256 shortfall) public {
        shortfall = boundAmount(shortfall, 1, StarsConfig.TIER_STARTER_STAKE);
        address provider = _freshProvider(0xC5F6);
        uint256 baseTotal = staking.totalStaked();
        uint256 underpaid = StarsConfig.TIER_STARTER_STAKE - shortfall;

        // Fresh identity.
        vm.expectRevert(_wrongAmount(StarsConfig.TIER_STARTER_STAKE, underpaid));
        vm.prank(provider);
        staking.lock{value: underpaid}(StarsConfig.TIER_STARTER);
        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(provider.balance, PROVIDER_FUND);

        // Decrease path after a full exit.
        _lock(provider, StarsConfig.TIER_PROFESSIONAL);
        _exitFully(provider);
        uint256 marker = staking.unbondEligibleAt(provider);
        vm.expectRevert(_wrongAmount(StarsConfig.TIER_STARTER_STAKE, underpaid));
        vm.prank(provider);
        staking.lock{value: underpaid}(StarsConfig.TIER_STARTER);
        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.unbondEligibleAt(provider), marker);
        assertTrue(staking.unbondingCompleted(provider));
        assertEq(staking.totalStaked(), baseTotal);
        assertEq(provider.balance, PROVIDER_FUND);
    }

    /// @dev PROPERTY: a tier upgrade succeeds only when msg.value is exactly
    ///      the difference between the tier constants; one wei under or over
    ///      reverts WrongAmount(difference, value) with no state change.
    function testFuzz_tierUpgradeRequiresExactDifference(uint8 fromTier, uint8 toTier, uint256 drift) public {
        fromTier = uint8(boundAmount(fromTier, 0, StarsConfig.TIER_PROFESSIONAL));
        toTier = uint8(boundAmount(toTier, fromTier + 1, StarsConfig.TIER_ENTERPRISE));
        drift = boundAmount(drift, 0, 2);

        address provider = _freshProvider(0xC5F7);
        uint256 baseTotal = staking.totalStaked();
        _lock(provider, fromTier);

        uint256 difference = StarsConfig.tierStake(toTier) - StarsConfig.tierStake(fromTier);
        uint256 value = drift == 0 ? difference : drift == 1 ? difference - 1 : difference + 1;
        if (drift == 0) {
            vm.prank(provider);
            staking.lock{value: value}(toTier);
            assertEq(staking.stakeOf(provider), StarsConfig.tierStake(toTier));
            assertEq(staking.totalStaked(), baseTotal + StarsConfig.tierStake(toTier));
            assertEq(provider.balance, PROVIDER_FUND - StarsConfig.tierStake(toTier));
            assertEq(staking.unbondEligibleAt(provider), 0);
        } else {
            vm.expectRevert(_wrongAmount(difference, value));
            vm.prank(provider);
            staking.lock{value: value}(toTier);
            assertEq(staking.stakeOf(provider), StarsConfig.tierStake(fromTier));
            assertEq(staking.totalStaked(), baseTotal + StarsConfig.tierStake(fromTier));
            assertEq(provider.balance, PROVIDER_FUND - StarsConfig.tierStake(fromTier));
        }
    }
}

// ----------------------------------------------------------------------
// Attack scaffolding
// ----------------------------------------------------------------------

/// @dev Payout address that re-enters ProviderStaking from receive() and
///      records which re-entrant calls the guard blocked.
contract ReentrantStaker {
    ProviderStaking public immutable staking;
    uint256 public receiveCalls;
    uint256 public blockedReentrantWithdraw;
    uint256 public blockedReentrantLock;
    uint256 public innerUnbondOk;

    constructor(ProviderStaking staking_) {
        staking = staking_;
    }

    /// @dev Stakes exactly the tier constant out of this contract's own funds.
    function lock(uint8 tier) external {
        staking.lock{value: StarsConfig.tierStake(tier)}(tier);
    }

    function initiateUnbonding() external {
        staking.initiateUnbonding();
    }

    function withdraw() external {
        staking.withdraw();
    }

    receive() external payable {
        receiveCalls += 1;
        try staking.withdraw() {
        // A second payout would be a double unlock.
        }
        catch (bytes memory reason) {
            if (bytes4(reason) == ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector) {
                blockedReentrantWithdraw += 1;
            }
        }
        try staking.lock{value: 0}(0) {
        // Reaching the body would be a guard bypass.
        }
        catch (bytes memory reason) {
            if (bytes4(reason) == ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector) {
                blockedReentrantLock += 1;
            }
        }
        try staking.initiateUnbonding() {
            innerUnbondOk += 1;
        } catch {
            // Expected: the stake is already zeroed (checks-effects-interactions).
        }
    }
}

/// @dev Payout receiver whose receive() always reverts.
contract PayoutRejector {
    receive() external payable {
        revert("PayoutRejector: rejecting transfer");
    }
}
