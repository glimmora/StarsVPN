// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ProviderRegistry} from "../src/registry/ProviderRegistry.sol";
import {ProviderStaking} from "../src/staking/ProviderStaking.sol";

/**
 * @title ProviderStaking tests — tiers, role floors, unbond/withdraw, conservation.
 * @notice forge-std unit suite for the staking skeleton (status: PROPOSED —
 *         these tests validate skeleton behavior, nothing is deployed). Covers
 *         the full stake lifecycle including re-lock after withdrawal (the next
 *         lock() clears the completed-unbond marker and starts a fresh stake
 *         generation under the same identity).
 * @dev Run with `forge test` (see contracts/README.md).
 */
contract ProviderStakingTest is Test {
    // Redeclared events (exact signatures) for vm.expectEmit assertions.
    event StakeLocked(address indexed provider, uint8 tier, uint256 amountWei);
    event TierIncreased(address indexed provider, uint8 newTier, uint256 addedAmountWei);
    event UnbondInitiated(address indexed provider, uint256 eligibleAt);
    event StakeWithdrawn(address indexed provider, uint256 amountWei);
    event ProviderDeregistered(address indexed provider);

    ProviderStaking internal staking;
    ProviderRegistry internal registry;
    address internal owner;

    function setUp() public {
        owner = makeAddr("owner");
        staking = new ProviderStaking(owner);
        registry = new ProviderRegistry(owner);
        // Wire the registry->staking floor coupling the way the launch script does.
        vm.prank(owner);
        registry.setStaking(address(staking));
    }

    /// @dev Funds and registers an Active provider holding `roleBit` at `tier`.
    function _stakedProvider(uint256 privateKey, uint8 roleBit, uint8 tier) internal returns (address) {
        address provider = vm.addr(privateKey);
        deal(provider, StarsConfig.tierStake(tier) + 1 ether);
        vm.startPrank(provider);
        staking.lock{value: StarsConfig.tierStake(tier)}(tier);
        registry.register(roleBit, keccak256(abi.encodePacked("endpoint-", provider)));
        registry.activate();
        vm.stopPrank();
        return provider;
    }

    /// @dev Runs the full two-step exit for `provider`: initiate unbonding, wait
    ///      out UNBOND_DELAY, withdraw the whole stake. Leaves the withdrawn
    ///      marker behind (stake == 0 && unbondEligibleAt != 0).
    function _unbondAndWithdraw(address provider) internal {
        vm.startPrank(provider);
        staking.initiateUnbonding();
        vm.warp(block.timestamp + staking.UNBOND_DELAY() + 1);
        staking.withdraw();
        vm.stopPrank();
    }

    // ------------------------------------------------------------------
    // Tier locking (100 / 500 / 2500 / 10000 STV)
    // ------------------------------------------------------------------

    function test_tier_locking_all_candidate_tiers() public {
        uint256 expectedTotal;
        for (uint8 tier = StarsConfig.TIER_STARTER; tier <= StarsConfig.TIER_ENTERPRISE; ++tier) {
            address provider = vm.addr(1000 + tier);
            uint256 stake = StarsConfig.tierStake(tier);
            deal(provider, stake);

            vm.expectEmit(true, true, true, true, address(staking));
            emit StakeLocked(provider, tier, stake);
            vm.prank(provider);
            staking.lock{value: stake}(tier);

            assertEq(staking.stakeOf(provider), stake);
            expectedTotal += stake;
            assertEq(staking.totalStaked(), expectedTotal);
        }

        assertEq(expectedTotal, 100 ether + 500 ether + 2500 ether + 10000 ether);
    }

    function test_insufficient_or_wrong_stake_reverts() public {
        address provider = makeAddr("underfunded");
        deal(provider, 101 ether);

        // Unknown tier index.
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__InvalidTier.selector, 4));
        vm.prank(provider);
        staking.lock{value: 100 ether}(4);

        // Wrong amount for the Starter tier (99 instead of 100 STV).
        deal(provider, 100 ether);
        vm.expectRevert(
            abi.encodeWithSelector(
                ProviderStaking.Staking__WrongAmount.selector, StarsConfig.TIER_STARTER_STAKE, 99 ether
            )
        );
        vm.prank(provider);
        staking.lock{value: 99 ether}(StarsConfig.TIER_STARTER);

        // Zero value is also a wrong amount.
        vm.expectRevert(
            abi.encodeWithSelector(ProviderStaking.Staking__WrongAmount.selector, StarsConfig.TIER_STARTER_STAKE, 0)
        );
        vm.prank(provider);
        staking.lock{value: 0}(StarsConfig.TIER_STARTER);
    }

    function test_tier_increase_by_paying_difference() public {
        address provider = makeAddr("upgrader");
        deal(provider, 2500 ether);

        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_STARTER);

        vm.expectEmit(true, true, true, true, address(staking));
        emit TierIncreased(
            provider,
            StarsConfig.TIER_PROFESSIONAL,
            StarsConfig.TIER_PROFESSIONAL_STAKE - StarsConfig.TIER_STARTER_STAKE
        );
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_PROFESSIONAL_STAKE - StarsConfig.TIER_STARTER_STAKE}(
            StarsConfig.TIER_PROFESSIONAL
        );

        assertEq(staking.stakeOf(provider), StarsConfig.TIER_PROFESSIONAL_STAKE);
        assertEq(staking.totalStaked(), StarsConfig.TIER_PROFESSIONAL_STAKE);
    }

    // ------------------------------------------------------------------
    // Role floors (exit requires the Professional tier)
    // ------------------------------------------------------------------

    function test_role_floors_exit_requires_professional() public {
        address starter = _stakedProvider(1, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);
        assertTrue(staking.meetsRoleFloor(starter, StarsConfig.ROLE_ENTRY));
        assertFalse(staking.meetsRoleFloor(starter, StarsConfig.ROLE_MIDDLE));
        assertFalse(staking.meetsRoleFloor(starter, StarsConfig.ROLE_EXIT));

        address verified = _stakedProvider(2, StarsConfig.ROLE_MIDDLE, StarsConfig.TIER_VERIFIED);
        assertTrue(staking.meetsRoleFloor(verified, StarsConfig.ROLE_ENTRY));
        assertTrue(staking.meetsRoleFloor(verified, StarsConfig.ROLE_MIDDLE));
        assertFalse(staking.meetsRoleFloor(verified, StarsConfig.ROLE_EXIT));

        address professional = _stakedProvider(3, StarsConfig.ROLE_EXIT, StarsConfig.TIER_PROFESSIONAL);
        assertTrue(staking.meetsRoleFloor(professional, StarsConfig.ROLE_EXIT));

        (uint8 tier, bool hasTier) = staking.tierOf(professional);
        assertTrue(hasTier);
        assertEq(tier, StarsConfig.TIER_PROFESSIONAL);
    }

    function test_registry_reverts_exit_role_below_professional_floor() public {
        address provider = vm.addr(7);
        deal(provider, StarsConfig.TIER_VERIFIED_STAKE + 1 ether);

        vm.startPrank(provider);
        staking.lock{value: StarsConfig.TIER_VERIFIED_STAKE}(StarsConfig.TIER_VERIFIED);

        // EXIT flags require the Professional floor (candidate, ADR-0006).
        vm.expectRevert(
            abi.encodeWithSelector(
                ProviderRegistry.ProviderRegistry__RoleFloorNotMet.selector, provider, StarsConfig.ROLE_EXIT
            )
        );
        registry.register(StarsConfig.ROLE_EXIT, keccak256("endpoint"));
        vm.stopPrank();
    }

    // ------------------------------------------------------------------
    // Unbond / withdraw flow (two-step, delay, conservation)
    // ------------------------------------------------------------------

    function test_unbond_and_withdraw_flow() public {
        address provider = _stakedProvider(11, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);
        uint256 balanceBefore = provider.balance;

        uint256 expectedEligibleAt = block.timestamp + staking.UNBOND_DELAY();
        vm.expectEmit(true, true, true, true, address(staking));
        emit UnbondInitiated(provider, expectedEligibleAt);
        vm.prank(provider);
        staking.initiateUnbonding();

        // Withdrawal before the delay elapses reverts.
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondTooEarly.selector, expectedEligibleAt));
        vm.prank(provider);
        staking.withdraw();

        // Withdrawal is impossible without an initiated unbond for others.
        address stranger = makeAddr("stranger");
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondNotInitiated.selector, stranger));
        vm.prank(stranger);
        staking.withdraw();

        vm.warp(expectedEligibleAt + 1);
        vm.expectEmit(true, true, true, true, address(staking));
        emit StakeWithdrawn(provider, StarsConfig.TIER_STARTER_STAKE);
        vm.prank(provider);
        staking.withdraw();

        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.totalStaked(), 0);
        assertTrue(staking.unbondingCompleted(provider));
        assertEq(provider.balance, balanceBefore + StarsConfig.TIER_STARTER_STAKE);
        assertEq(address(staking).balance, 0);
    }

    function test_lock_reverts_while_unbond_pending() public {
        address provider = _stakedProvider(12, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);
        deal(provider, StarsConfig.TIER_VERIFIED_STAKE + 1 ether);

        vm.prank(provider);
        staking.initiateUnbonding();

        uint256 marker = staking.unbondEligibleAt(provider);
        assertTrue(marker != 0);

        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondPending.selector, provider));
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_VERIFIED_STAKE}(StarsConfig.TIER_VERIFIED);

        // The revert is side-effect free: the unbond is still open and the
        // stake is unchanged (still bonded, so deregistration stays closed).
        assertEq(staking.unbondEligibleAt(provider), marker);
        assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.totalStaked(), StarsConfig.TIER_STARTER_STAKE);
        assertFalse(staking.unbondingCompleted(provider));
    }

    function test_deregistration_requires_completed_unbonding() public {
        address provider = _stakedProvider(13, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);

        // Stake still bonded: deregistration reverts (docs/contracts/provider-registry.md §4.8).
        vm.expectRevert(abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__StakeStillBonded.selector, provider));
        vm.prank(provider);
        registry.deregister();

        vm.prank(provider);
        staking.initiateUnbonding();
        vm.warp(block.timestamp + staking.UNBOND_DELAY() + 1);
        vm.prank(provider);
        staking.withdraw();

        vm.expectEmit(true, true, true, true, address(registry));
        emit ProviderDeregistered(provider);
        vm.prank(provider);
        registry.deregister();

        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Deregistered));
    }

    // ------------------------------------------------------------------
    // Re-lock after withdrawal (fresh stake generation under the same identity)
    // ------------------------------------------------------------------

    /// @dev Regression for the unbond lifecycle defect: withdraw() used to leave
    ///      unbondEligibleAt set forever, so lock() reverted
    ///      Staking__UnbondPending for a provider that had NO unbond pending.
    function test_relock_after_withdraw_clears_unbond_marker_and_restores_stake() public {
        address provider = _stakedProvider(21, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);

        _unbondAndWithdraw(provider);

        // Withdrawn state: zero stake, completed-unbond marker still set.
        assertEq(staking.stakeOf(provider), 0);
        assertTrue(staking.unbondEligibleAt(provider) != 0);
        assertTrue(staking.unbondingCompleted(provider));

        // Re-lock under the same identity clears the marker and restarts stake
        // accounting (this call used to revert Staking__UnbondPending forever).
        vm.expectEmit(true, true, true, true, address(staking));
        emit StakeLocked(provider, StarsConfig.TIER_STARTER, StarsConfig.TIER_STARTER_STAKE);
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_STARTER);

        assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.totalStaked(), StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.unbondEligibleAt(provider), 0);
        assertFalse(staking.unbondingCompleted(provider));
        assertEq(address(staking).balance, StarsConfig.TIER_STARTER_STAKE);

        // The registry identity is untouched by the whole exit-and-reenter cycle.
        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Active));
        assertEq(registry.rolesOf(provider), StarsConfig.ROLE_ENTRY);
        assertTrue(staking.meetsRoleFloor(provider, StarsConfig.ROLE_ENTRY));
    }

    /// @dev The documented tier-downgrade path (unbond + withdraw + re-lock at
    ///      the lower tier) is reachable; lock() alone never moves a stake down.
    function test_tier_downgrade_requires_unbond_withdraw_then_relock() public {
        address provider = _stakedProvider(22, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_PROFESSIONAL);

        // While bonded, a lower tier is not a downgrade path — it reverts. (The
        // provider is funded for the attempt so the revert is the tier check,
        // not an EVM balance failure.)
        deal(provider, StarsConfig.TIER_STARTER_STAKE + 1 ether);
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__InvalidTier.selector, StarsConfig.TIER_STARTER));
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_STARTER);

        // Documented path: unbond -> withdraw -> re-lock at the lower tier.
        _unbondAndWithdraw(provider);
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_STARTER);

        assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
        (uint8 tier, bool hasTier) = staking.tierOf(provider);
        assertTrue(hasTier);
        assertEq(tier, StarsConfig.TIER_STARTER);
        assertEq(staking.totalStaked(), StarsConfig.TIER_STARTER_STAKE);
        assertEq(staking.unbondEligibleAt(provider), 0);
    }

    /// @dev A re-lock starts a FRESH stake generation: the withdrawn marker is
    ///      gone, so deregistration is closed again until this generation
    ///      completes its own unbonding.
    function test_relock_starts_a_fresh_stake_generation_for_deregistration() public {
        address provider = _stakedProvider(23, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);

        _unbondAndWithdraw(provider);
        assertTrue(staking.unbondingCompleted(provider)); // deregistration is open here

        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_STARTER);
        assertFalse(staking.unbondingCompleted(provider)); // ...and closed again

        vm.expectRevert(abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__StakeStillBonded.selector, provider));
        vm.prank(provider);
        registry.deregister();

        // The fresh generation must unbond again before deregistration succeeds.
        _unbondAndWithdraw(provider);
        assertTrue(staking.unbondingCompleted(provider));

        vm.prank(provider);
        registry.deregister();
        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Deregistered));
    }

    /// @dev A REVERTING re-lock must not clear the withdrawn marker: the
    ///      clearing is part of the committed fresh lock only.
    function test_failed_relock_keeps_withdrawn_marker_and_deregistration_open() public {
        address provider = _stakedProvider(24, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);

        _unbondAndWithdraw(provider);
        uint256 marker = staking.unbondEligibleAt(provider);
        assertTrue(marker != 0);

        // Wrong value for the tier: the whole call reverts, marker untouched.
        vm.expectRevert(
            abi.encodeWithSelector(
                ProviderStaking.Staking__WrongAmount.selector, StarsConfig.TIER_STARTER_STAKE, 1 ether
            )
        );
        vm.prank(provider);
        staking.lock{value: 1 ether}(StarsConfig.TIER_STARTER);

        assertEq(staking.unbondEligibleAt(provider), marker);
        assertEq(staking.stakeOf(provider), 0);
        assertEq(staking.totalStaked(), 0);
        assertTrue(staking.unbondingCompleted(provider));

        // So deregistration is still open for the withdrawn generation.
        vm.prank(provider);
        registry.deregister();
        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Deregistered));
    }

    /// @dev The withdrawn state is idempotent: no second withdrawal and no
    ///      second unbond request on a zero stake.
    function test_withdrawn_provider_cannot_withdraw_or_unbond_again() public {
        address provider = _stakedProvider(25, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);

        _unbondAndWithdraw(provider);

        // withdraw() again: nothing is staked any more.
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__NotStaked.selector, provider));
        vm.prank(provider);
        staking.withdraw();

        // initiateUnbonding() again: nothing is staked to unbond.
        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__NotStaked.selector, provider));
        vm.prank(provider);
        staking.initiateUnbonding();

        // Both reverts leave the completed-unbond marker in place.
        assertTrue(staking.unbondingCompleted(provider));
        assertEq(staking.stakeOf(provider), 0);
    }

    /// @dev A fresh stake generation is a normal stake for top-ups: after a
    ///      re-lock, moving up a tier pays exactly the difference again.
    function test_relock_then_tier_upgrade_pays_difference_on_fresh_generation() public {
        address provider = _stakedProvider(27, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);

        _unbondAndWithdraw(provider);
        deal(provider, StarsConfig.TIER_VERIFIED_STAKE + 1 ether);
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_STARTER);

        uint256 added = StarsConfig.TIER_VERIFIED_STAKE - StarsConfig.TIER_STARTER_STAKE;
        vm.expectEmit(true, true, true, true, address(staking));
        emit TierIncreased(provider, StarsConfig.TIER_VERIFIED, added);
        vm.prank(provider);
        staking.lock{value: added}(StarsConfig.TIER_VERIFIED);

        assertEq(staking.stakeOf(provider), StarsConfig.TIER_VERIFIED_STAKE);
        assertEq(staking.totalStaked(), StarsConfig.TIER_VERIFIED_STAKE);
        assertEq(staking.unbondEligibleAt(provider), 0);
        assertFalse(staking.unbondingCompleted(provider));
    }

    /// @dev Documents the role-agnostic gap: lock() reads no registry state, so
    ///      a direct re-lock below a held role's floor succeeds and leaves the
    ///      provider registered-but-ineligible (Marketplace floor gate) until it
    ///      tops up or drops the flag. The registry owns the floor coupling.
    function test_relock_below_held_role_floor_leaves_provider_ineligible() public {
        address provider = _stakedProvider(26, StarsConfig.ROLE_EXIT, StarsConfig.TIER_PROFESSIONAL);

        _unbondAndWithdraw(provider);

        // Re-lock at Starter while still holding ROLE_EXIT: lock() is
        // role-agnostic, so this succeeds (no floor check inside staking).
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_STARTER);

        assertEq(staking.stakeOf(provider), StarsConfig.TIER_STARTER_STAKE);
        assertTrue(staking.meetsRoleFloor(provider, StarsConfig.ROLE_ENTRY));
        assertFalse(staking.meetsRoleFloor(provider, StarsConfig.ROLE_EXIT));

        // Registered-but-ineligible: the record stays Active with its EXIT flag;
        // the Marketplace floor gate (which reads meetsRoleFloor) keeps it out
        // of EXIT routing until the provider tops up or drops the flag.
        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Active));
        assertEq(registry.rolesOf(provider), StarsConfig.ROLE_EXIT);

        // Dropping the flag is the in-registry exit (removing flags is free).
        vm.prank(provider);
        registry.updateRoles(StarsConfig.ROLE_ENTRY);
        assertEq(registry.rolesOf(provider), StarsConfig.ROLE_ENTRY);
        assertTrue(staking.meetsRoleFloor(provider, StarsConfig.ROLE_ENTRY));
    }
}
