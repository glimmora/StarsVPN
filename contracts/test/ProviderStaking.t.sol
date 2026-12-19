// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ProviderRegistry} from "../src/registry/ProviderRegistry.sol";
import {ProviderStaking} from "../src/staking/ProviderStaking.sol";

/**
 * @title ProviderStaking tests — tiers, role floors, unbond/withdraw, conservation.
 * @notice forge-std unit suite for the staking skeleton (status: PROPOSED —
 *         these tests validate skeleton behavior, nothing is deployed).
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
            abi.encodeWithSelector(ProviderStaking.Staking__WrongAmount.selector, StarsConfig.TIER_STARTER_STAKE, 99 ether)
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
        emit TierIncreased(provider, StarsConfig.TIER_PROFESSIONAL, StarsConfig.TIER_PROFESSIONAL_STAKE - StarsConfig.TIER_STARTER_STAKE);
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_PROFESSIONAL_STAKE - StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_PROFESSIONAL);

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
            abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__RoleFloorNotMet.selector, provider, StarsConfig.ROLE_EXIT)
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

        vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__UnbondPending.selector, provider));
        vm.prank(provider);
        staking.lock{value: StarsConfig.TIER_VERIFIED_STAKE}(StarsConfig.TIER_VERIFIED);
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
}
