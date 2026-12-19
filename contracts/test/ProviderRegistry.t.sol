// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable2Step} from "../src/common/Ownable2Step.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ProviderRegistry} from "../src/registry/ProviderRegistry.sol";
import {ProviderStaking} from "../src/staking/ProviderStaking.sol";

/**
 * @title ProviderRegistry tests — registration, updates, suspension, pagination.
 * @notice forge-std unit suite for the registry skeleton (status: PROPOSED —
 *         these tests validate skeleton behavior, nothing is deployed).
 * @dev Run with `forge test` (see contracts/README.md).
 */
contract ProviderRegistryTest is Test {
    // Redeclared events (exact signatures) for vm.expectEmit assertions.
    event ProviderRegistered(address indexed provider, uint8 roles);
    event ProviderUpdated(address indexed provider, ProviderRegistry.UpdateKind kind);
    event ProviderSuspended(address indexed provider, bytes32 indexed causeRef);
    event ProviderReinstated(address indexed provider);
    event ProviderDeregistered(address indexed provider);

    ProviderRegistry internal registry;
    ProviderStaking internal staking;
    address internal owner;
    address internal provider;
    bytes32 internal constant COMMITMENT = keccak256("endpoint-descriptor-commitment");
    bytes32 internal constant CAUSE_REF = keccak256("governance-cause-reference");

    function setUp() public {
        owner = makeAddr("owner");
        provider = makeAddr("provider");
        registry = new ProviderRegistry(owner);
        // Staking is deployed but intentionally NOT wired here: the standalone
        // registry path must work pre-wiring (see ProviderRegistry NatSpec).
        staking = new ProviderStaking(owner);
    }

    // ------------------------------------------------------------------
    // Registration
    // ------------------------------------------------------------------

    function test_register_emits_and_records() public {
        vm.expectEmit(true, true, true, true, address(registry));
        emit ProviderRegistered(provider, StarsConfig.ROLE_ENTRY);
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_ENTRY, COMMITMENT);

        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Registered));
        assertEq(registry.rolesOf(provider), StarsConfig.ROLE_ENTRY);
        assertEq(registry.payoutOf(provider), provider);
        assertEq(registry.providerCount(), 1);

        ProviderRegistry.ProviderRecord memory r = registry.getProvider(provider);
        assertEq(r.endpointCommitment, COMMITMENT);
        assertEq(r.endpointVersion, 1);
    }

    function test_register_reverts_on_duplicate() public {
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_ENTRY, COMMITMENT);

        vm.expectRevert(
            abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__AlreadyRegistered.selector, provider)
        );
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_EXIT, COMMITMENT);
    }

    function test_register_reverts_on_empty_roles() public {
        vm.expectRevert(abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__InvalidRoles.selector, 0));
        vm.prank(provider);
        registry.register(0, COMMITMENT);
    }

    function test_activate_requires_registration() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                ProviderRegistry.ProviderRegistry__InvalidState.selector,
                provider,
                ProviderRegistry.ProviderState.None
            )
        );
        vm.prank(provider);
        registry.activate();
    }

    // ------------------------------------------------------------------
    // Updates
    // ------------------------------------------------------------------

    function test_update_capacity() public {
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_ENTRY, COMMITMENT);

        vm.expectEmit(true, true, true, true, address(registry));
        emit ProviderUpdated(provider, ProviderRegistry.UpdateKind.Capacity);
        vm.prank(provider);
        registry.updateCapacity(1_000_000, 64, 42);

        ProviderRegistry.ProviderRecord memory r = registry.getProvider(provider);
        assertEq(r.advertisedBandwidth, 1_000_000);
        assertEq(r.sessionSlots, 64);
        assertEq(r.capacityEpoch, 42);
        assertGt(r.capacityUpdatedAt, 0);
    }

    function test_publish_prices_happy_path() public {
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_ENTRY, COMMITMENT);

        vm.expectEmit(true, true, true, true, address(registry));
        emit ProviderUpdated(provider, ProviderRegistry.UpdateKind.Prices);
        vm.prank(provider);
        registry.publishPrices(StarsConfig.ROLE_ENTRY, 0.5 ether, 0.001 ether);

        ProviderRegistry.RolePrice memory p = registry.rolePriceOf(provider, StarsConfig.ROLE_ENTRY);
        assertEq(p.perGbWei, 0.5 ether);
        assertEq(p.perMinuteWei, 0.001 ether);
        assertEq(p.version, 1);
        assertGt(p.updatedAt, 0);
    }

    function test_publish_prices_reverts() public {
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_ENTRY, COMMITMENT);

        // Role not held.
        vm.expectRevert(
            abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__RoleNotHeld.selector, provider, StarsConfig.ROLE_EXIT)
        );
        vm.prank(provider);
        registry.publishPrices(StarsConfig.ROLE_EXIT, 0.1 ether, 0.001 ether);

        // Free-service combination forbidden.
        vm.expectRevert(ProviderRegistry.Pricing__FreeServiceForbidden.selector);
        vm.prank(provider);
        registry.publishPrices(StarsConfig.ROLE_ENTRY, 0, 0);

        // Sanity cap breach (per-GB above the candidate 1 STV/GB cap).
        vm.expectRevert(
            abi.encodeWithSelector(
                ProviderRegistry.Pricing__AboveSanityCap.selector,
                2 ether,
                StarsConfig.PRICE_SANITY_CAP_PER_GB_WEI
            )
        );
        vm.prank(provider);
        registry.publishPrices(StarsConfig.ROLE_ENTRY, 2 ether, 0.001 ether);

        // Rate limit: a second immediate update reverts inside the cooldown.
        vm.prank(provider);
        registry.publishPrices(StarsConfig.ROLE_ENTRY, 0.5 ether, 0.001 ether);
        vm.expectRevert(
            abi.encodeWithSelector(
                ProviderRegistry.Pricing__RateLimited.selector,
                provider,
                StarsConfig.ROLE_ENTRY,
                block.timestamp + registry.PRICE_UPDATE_COOLDOWN()
            )
        );
        vm.prank(provider);
        registry.publishPrices(StarsConfig.ROLE_ENTRY, 0.4 ether, 0.001 ether);
    }

    function test_update_geo_tags_and_payout() public {
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_ENTRY, COMMITMENT);

        vm.prank(provider);
        registry.updateGeoTags("IS", "Reykjavik", 16509);

        vm.expectRevert(ProviderRegistry.ProviderRegistry__WiringZeroAddress.selector);
        vm.prank(provider);
        registry.setPayoutAddress(address(0));

        address payout = makeAddr("payout");
        vm.expectEmit(true, true, true, true, address(registry));
        emit ProviderUpdated(provider, ProviderRegistry.UpdateKind.PayoutAddress);
        vm.prank(provider);
        registry.setPayoutAddress(payout);
        assertEq(registry.payoutOf(provider), payout);
    }

    // ------------------------------------------------------------------
    // Suspension / reinstatement (owner only)
    // ------------------------------------------------------------------

    function test_suspend_by_owner_emits_and_blocks_eligibility() public {
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_ENTRY, COMMITMENT);
        vm.prank(provider);
        registry.activate();
        assertTrue(registry.isActiveProvider(provider));

        vm.expectEmit(true, true, true, true, address(registry));
        emit ProviderSuspended(provider, CAUSE_REF);
        vm.prank(owner);
        registry.suspend(provider, CAUSE_REF);

        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Suspended));
        assertFalse(registry.isActiveProvider(provider));

        vm.expectEmit(true, true, true, true, address(registry));
        emit ProviderReinstated(provider);
        vm.prank(owner);
        registry.reinstate(provider);
        assertTrue(registry.isActiveProvider(provider));
    }

    function test_suspend_by_non_owner_reverts() public {
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_ENTRY, COMMITMENT);

        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        vm.prank(makeAddr("attacker"));
        registry.suspend(provider, CAUSE_REF);
    }

    // ------------------------------------------------------------------
    // Deregistration + pagination
    // ------------------------------------------------------------------

    function test_deregister_works_while_staking_unwired() public {
        vm.prank(provider);
        registry.register(StarsConfig.ROLE_ENTRY, COMMITMENT);

        vm.expectEmit(true, true, true, true, address(registry));
        emit ProviderDeregistered(provider);
        vm.prank(provider);
        registry.deregister();

        assertEq(uint8(registry.stateOf(provider)), uint8(ProviderRegistry.ProviderState.Deregistered));
    }

    function test_get_providers_pagination_is_bounded() public {
        for (uint256 i = 0; i < 5; ++i) {
            address p = makeAddr(string(abi.encodePacked("provider-", i)));
            vm.prank(p);
            registry.register(StarsConfig.ROLE_ENTRY, COMMITMENT);
        }

        address[] memory page = registry.getProviders(0, 3);
        assertEq(page.length, 3);

        page = registry.getProviders(3, 100); // clamped to remaining count
        assertEq(page.length, 2);

        page = registry.getProviders(5, 10); // offset past the end: empty
        assertEq(page.length, 0);
    }
}
