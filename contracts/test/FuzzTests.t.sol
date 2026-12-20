// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {stdError} from "forge-std/StdError.sol";
import {StarsFixture} from "./StarsFixture.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {Pausable} from "../src/common/Pausable.sol";
import {ProviderRegistry} from "../src/registry/ProviderRegistry.sol";
import {ProviderStaking} from "../src/staking/ProviderStaking.sol";
import {EscrowVault} from "../src/payments/EscrowVault.sol";
import {Vouchers} from "../src/payments/Vouchers.sol";
import {Settlement} from "../src/payments/Settlement.sol";

/**
 * @title FuzzTests — stateless property tests for the StarsVPN contract system.
 * @notice Each test below encodes exactly one documented property as a bounded
 *         fuzz harness over the fresh StarsFixture deployment: setUp() runs
 *         before EVERY fuzz run, so every run starts from the identical fully
 *         wired system (docs/testing/fuzzing.md §4.1 target table). Foundry
 *         executes 5,000 cases per property in the default profile
 *         (foundry.toml [fuzz] runs = 5000 — the deterministic PR gate of
 *         docs/testing/fuzzing.md §4.3); the nightly profile raises the depth.
 * @dev BOUND ADAPTATION: the vendored forge-std Vm interface (lib/forge-std
 *      v1.9.7) declares no `bound` cheatcode, so every harness bounds its
 *      inputs through the fixture's `boundAmount` helper (a wrapper around
 *      StdUtils._bound with identical semantics and no console log). No test
 *      uses vm.assume, so no fuzz runs are discarded on rejection.
 * @dev SCOPE: stateless (single-action) properties only — split arithmetic,
 *      voucher chain rules, escrow cap atomicity and conservation, registry
 *      role floors and identity, tier constants, price caps, bounded reads,
 *      batch content addressing, and the emergency-pause scope. Stateful
 *      action sequences (handler-driven) are the invariant suite's job.
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */
contract FuzzTests is StarsFixture {
    // ------------------------------------------------------------------
    // Split arithmetic (candidate 85/7/3/3/2 with 20/25/55 role sub-split)
    // ------------------------------------------------------------------

    /**
     * @notice PROPERTY (split closure): for every claim amount that keeps the
     *         widest basis-point multiplier in range, the five split shares
     *         sum to EXACTLY the claim, no single share exceeds the claim, and
     *         the treasury share is at least the raw 7% floor — the five-way
     *         rounding residue is absorbed by the treasury, never stranded
     *         (docs/contracts/settlement.md §4.4 payout split,
     *         docs/contracts/pricing.md §4.5; fuzz target "Split arithmetic",
     *         docs/testing/fuzzing.md §4.1).
     */
    function test_splitAmounts_closure(uint256 amount) public view {
        // BPS_PROVIDERS (8500) is the widest multiplier: every amount up to
        // max / 8500 keeps all five products in range (the gray zone up to
        // max / BPS_SCALE already overflows the provider product).
        amount = boundAmount(amount, 0, type(uint256).max / StarsConfig.BPS_PROVIDERS);

        (
            uint256 providerWei,
            uint256 treasuryWei,
            uint256 validatorWei,
            uint256 securityWei,
            uint256 ecosystemWei
        ) = settlement.splitAmounts(amount);

        assertEq(
            providerWei + treasuryWei + validatorWei + securityWei + ecosystemWei, amount, "split closure"
        );
        assertLe(providerWei, amount, "provider share within the claim");
        assertLe(treasuryWei, amount, "treasury share within the claim");
        assertLe(validatorWei, amount, "validator share within the claim");
        assertLe(securityWei, amount, "security share within the claim");
        assertLe(ecosystemWei, amount, "ecosystem share within the claim");
        assertGe(
            treasuryWei,
            (amount * StarsConfig.BPS_TREASURY) / StarsConfig.BPS_SCALE,
            "treasury absorbs the rounding residue"
        );
    }

    /**
     * @notice PROPERTY (overflow honesty): splitAmounts is checked arithmetic —
     *         every amount above max / BPS_PROVIDERS reverts with Panic(0x11)
     *         instead of silently wrapping a share. This documents the valid
     *         input domain of the candidate split (docs/contracts/settlement.md
     *         §4.4 "splits are computed in wei"; extreme-value coverage per
     *         docs/testing/fuzzing.md §4.1).
     */
    function test_splitAmounts_revertsOnOverflow(uint256 amount) public {
        uint256 ceiling = type(uint256).max / StarsConfig.BPS_PROVIDERS;
        amount = boundAmount(amount, ceiling + 1, type(uint256).max);

        vm.expectRevert(stdError.arithmeticError); // Panic(uint256) 0x11
        settlement.splitAmounts(amount);
    }

    /**
     * @notice PROPERTY (role sub-split closure): the entry/middle/exit slices
     *         of the provider share never exceed that share, and their combined
     *         flooring gap stays below 3 wei (at most one lost wei per floored
     *         role) (docs/contracts/settlement.md §4.4,
     *         docs/contracts/pricing.md §4.5 "the provider role sub-split sums
     *         to 100% of the provider share").
     */
    function test_providerRoleShare_closure(uint256 amount) public view {
        amount = boundAmount(amount, 0, type(uint256).max / StarsConfig.BPS_PROVIDERS);

        (uint256 providerWei,,,,) = settlement.splitAmounts(amount);
        uint256 entryWei = settlement.providerRoleShare(amount, StarsConfig.ROLE_ENTRY);
        uint256 middleWei = settlement.providerRoleShare(amount, StarsConfig.ROLE_MIDDLE);
        uint256 exitWei = settlement.providerRoleShare(amount, StarsConfig.ROLE_EXIT);

        assertLe(entryWei + middleWei + exitWei, providerWei, "role slices fit the provider share");
        assertLt(providerWei - (entryWei + middleWei + exitWei), 3, "flooring gap below 3 wei");
    }

    // ------------------------------------------------------------------
    // Voucher chain rules (last-valid-wins, expiry)
    // ------------------------------------------------------------------

    /**
     * @notice PROPERTY (last-valid-wins nonce monotonicity): once the voucher
     *         (N, A) is recorded for a (session, provider) chain, no nonce <= N
     *         can ever replace it (Vouchers__StaleNonce), a lower cumulative
     *         amount cannot replace it (Vouchers__AmountNotMonotonic), and
     *         every rejected attempt leaves the recorded voucher untouched
     *         (docs/contracts/micropayments.md §4.4 replay protection; fuzz
     *         target "Voucher nonce monotonicity", docs/testing/fuzzing.md §4.1).
     * @dev recordVoucher is onlySettlement, so the harness pranks the wired
     *      Settlement contract — the only caller that can ever write vouchers.
     */
    function test_voucher_nonceMonotonicity(bytes32 sessionId, address provider, uint256 nonce, uint256 amount)
        public
    {
        nonce = boundAmount(nonce, 1, 2 ** 64);
        amount = boundAmount(amount, 0, 1 ether);
        uint256 expiry = block.timestamp + 1 days;

        vm.prank(address(settlement));
        vouchers.recordVoucher(sessionId, provider, nonce, amount, expiry);

        (uint256 recordedNonce, uint256 recordedAmount, uint256 recordedExpiry) =
            vouchers.getVoucher(sessionId, provider);
        assertEq(recordedNonce, nonce, "nonce recorded");
        assertEq(recordedAmount, amount, "amount recorded");
        assertEq(recordedExpiry, expiry, "expiry recorded");

        // Every nonce <= N is stale — the boundary N itself first.
        vm.expectRevert(
            abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, sessionId, provider, nonce, nonce)
        );
        vm.prank(address(settlement));
        vouchers.recordVoucher(sessionId, provider, nonce, amount, expiry);
        _assertVoucherUnchanged(sessionId, provider, nonce, amount, expiry);

        // ...and so is any strictly lower nonce (N / 2 < N for every N >= 1).
        uint256 staleNonce = nonce / 2;
        vm.expectRevert(
            abi.encodeWithSelector(
                Vouchers.Vouchers__StaleNonce.selector, sessionId, provider, staleNonce, nonce
            )
        );
        vm.prank(address(settlement));
        vouchers.recordVoucher(sessionId, provider, staleNonce, amount, expiry);
        _assertVoucherUnchanged(sessionId, provider, nonce, amount, expiry);

        // A higher nonce carrying a lower cumulative amount is rejected too.
        // (amount == 0 has no lower value, so that case is vacuously covered.)
        if (amount > 0) {
            vm.expectRevert(
                abi.encodeWithSelector(
                    Vouchers.Vouchers__AmountNotMonotonic.selector, sessionId, provider, amount - 1, amount
                )
            );
            vm.prank(address(settlement));
            vouchers.recordVoucher(sessionId, provider, nonce + 1, amount - 1, expiry);
            _assertVoucherUnchanged(sessionId, provider, nonce, amount, expiry);
        }
    }

    /**
     * @notice PROPERTY (voucher expiry): a voucher whose expiry is below the
     *         current block timestamp is dead — even by one second — and
     *         reverts Vouchers__VoucherExpired without touching the chain,
     *         while expiry == block.timestamp is still accepted at any point
     *         in time (docs/contracts/micropayments.md §4.2 voucher format
     *         "expiry bounds the evidence window" and §4.4 replay protection).
     */
    function test_voucher_expiry(uint256 expiryOffset, uint256 warpDelta) public {
        warpDelta = boundAmount(warpDelta, 1, 365 days);
        vm.warp(block.timestamp + warpDelta); // time passes before anything is recorded

        // Bounded by the current timestamp so the dead expiry never underflows.
        expiryOffset = boundAmount(expiryOffset, 1, block.timestamp);

        bytes32 sessionId = keccak256("fuzz-voucher-expiry-session");

        // Boundary: expiry == block.timestamp is accepted.
        uint256 boundaryExpiry = block.timestamp;
        vm.prank(address(settlement));
        vouchers.recordVoucher(sessionId, pEntry, 1, 0, boundaryExpiry);
        (uint256 recordedNonce,, uint256 recordedExpiry) = vouchers.getVoucher(sessionId, pEntry);
        assertEq(recordedNonce, 1, "boundary voucher recorded");
        assertEq(recordedExpiry, boundaryExpiry, "boundary expiry accepted");

        // A voucher dead by expiryOffset seconds is rejected...
        uint256 deadExpiry = block.timestamp - expiryOffset;
        vm.expectRevert(
            abi.encodeWithSelector(
                Vouchers.Vouchers__VoucherExpired.selector, sessionId, deadExpiry, block.timestamp
            )
        );
        vm.prank(address(settlement));
        vouchers.recordVoucher(sessionId, pEntry, 2, 0, deadExpiry);

        // ...and leaves the recorded voucher untouched.
        (uint256 nonce, uint256 amount, uint256 expiry) = vouchers.getVoucher(sessionId, pEntry);
        assertEq(nonce, 1, "nonce unchanged by the dead voucher");
        assertEq(amount, 0, "amount unchanged by the dead voucher");
        assertEq(expiry, boundaryExpiry, "expiry unchanged by the dead voucher");

        // The boundary holds at the warped time as well.
        vm.prank(address(settlement));
        vouchers.recordVoucher(sessionId, pEntry, 2, 0, block.timestamp);
        (nonce, amount, expiry) = vouchers.getVoucher(sessionId, pEntry);
        assertEq(nonce, 2, "boundary voucher recorded after the warp");
        assertEq(expiry, block.timestamp, "boundary expiry accepted after the warp");
    }

    // ------------------------------------------------------------------
    // Escrow cap atomicity + conservation
    // ------------------------------------------------------------------

    /**
     * @notice PROPERTY (atomic cap rejection): a claim above the session's
     *         refundable remainder reverts Settlement__VoucherOverCap and moves
     *         nothing — no escrow bucket, no global counter, no voucher record,
     *         no settle mark — so a corrected batch can still settle afterwards
     *         (docs/contracts/settlement.md §4.2 "a rejected batch moves no
     *         funds and marks nothing"; docs/contracts/micropayments.md §4.6
     *         escrow cap rule).
     */
    function test_escrow_capRejectionLeavesNoState(uint256 lockAmount, uint256 claimAmount) public {
        lockAmount = boundAmount(lockAmount, 1, 100 ether);
        claimAmount = boundAmount(claimAmount, lockAmount + 1, lockAmount * 2); // strictly over the remainder

        bytes32 sessionId = keccak256("fuzz-cap-session");
        address[3] memory providers = [pEntry, pMiddle, pExit];
        vm.prank(client);
        escrow.lockEscrow{value: lockAmount}(sessionId, QUOTE_HASH, providers);
        uint256 escrowId = escrow.escrowIdOf(sessionId);
        vm.prank(client);
        escrow.activate(escrowId);

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = signedClaim(sessionId, pEntry, 1, claimAmount);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = sessionId;

        _assertUntouchedEscrow(escrowId, lockAmount);
        vm.expectRevert(
            abi.encodeWithSelector(Settlement.Settlement__VoucherOverCap.selector, sessionId, claimAmount)
        );
        vm.prank(pEntry);
        settlement.submitBatch(pEntry, sessionIds, claims, bytes32(0));
        _assertUntouchedEscrow(escrowId, lockAmount);

        (uint256 nonce, uint256 amount, uint256 expiry) = vouchers.getVoucher(sessionId, pEntry);
        assertEq(nonce, 0, "no voucher recorded by the rejected batch");
        assertEq(amount, 0, "no amount recorded by the rejected batch");
        assertEq(expiry, 0, "no expiry recorded by the rejected batch");
        assertFalse(settlement.sessionProviderSettled(sessionId, pEntry), "no settle mark left behind");

        // A corrected batch (claim within the remainder) still settles.
        Settlement.VoucherClaim[] memory fixedClaims = new Settlement.VoucherClaim[](1);
        fixedClaims[0] = signedClaim(sessionId, pEntry, 1, lockAmount);
        vm.prank(pEntry);
        settlement.submitBatch(pEntry, sessionIds, fixedClaims, bytes32(0));

        assertEq(escrow.remainingOf(escrowId), 0, "corrected claim booked against the escrow");
        (nonce, amount, expiry) = vouchers.getVoucher(sessionId, pEntry);
        assertEq(nonce, 1, "corrected voucher recorded");
        assertEq(amount, lockAmount, "corrected amount recorded");
        assertEq(expiry, fixedClaims[0].expiry, "corrected expiry recorded");
    }

    /**
     * @notice PROPERTY (conservation through partial settlement): after
     *         settle -> finalize -> refund -> claim, the client recovers EXACTLY
     *         lockAmount − bookedWei — the claim's unrouted slice returns to the
     *         refundable remainder at finalization, never stranded and never
     *         paid twice — the naive lockAmount − claimAmount bound holds, and
     *         the sum of all actor and contract balances still equals
     *         setupTotalWei (docs/contracts/settlement.md §4.9 conservation
     *         invariants, docs/contracts/escrow.md; fuzz target "Escrow
     *         conservation", docs/testing/fuzzing.md §4.1).
     */
    function test_conservation_partialClaimAndRefund(uint256 lockAmount, uint256 claimAmount) public {
        lockAmount = boundAmount(lockAmount, 1, 100 ether);
        claimAmount = boundAmount(claimAmount, 0, lockAmount);

        bytes32 sessionId = keccak256("fuzz-conservation-session");
        address[3] memory providers = [pEntry, pMiddle, pExit];
        uint256 clientStart = client.balance;

        vm.prank(client);
        escrow.lockEscrow{value: lockAmount}(sessionId, QUOTE_HASH, providers);
        uint256 escrowId = escrow.escrowIdOf(sessionId);
        vm.prank(client);
        escrow.activate(escrowId);

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = signedClaim(sessionId, pEntry, 1, claimAmount);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = sessionId;
        vm.prank(pEntry);
        bytes32 batchId = settlement.submitBatch(pEntry, sessionIds, claims, bytes32(0));

        // The booked split of the entry-role claim: role slice + four pools.
        uint256 roleWei = settlement.providerRoleShare(claimAmount, StarsConfig.ROLE_ENTRY);
        (, uint256 treasuryWei, uint256 validatorWei, uint256 securityWei, uint256 ecosystemWei) =
            settlement.splitAmounts(claimAmount);
        uint256 bookedWei = roleWei + treasuryWei + validatorWei + securityWei + ecosystemWei;

        warpPastDisputeWindow(batchId);
        settlement.finalizeBatch(batchId);
        assertEq(
            escrow.remainingOf(escrowId), lockAmount - bookedWei, "unrouted slice back in the refundable remainder"
        );

        warpPastLockTimeout(escrowId);
        if (lockAmount - bookedWei > 0) {
            vm.prank(outsider); // permissionless trigger — anyone can refund
            escrow.refund(escrowId);
        }

        uint256 clientRecovery = client.balance - (clientStart - lockAmount);
        assertEq(clientRecovery, lockAmount - bookedWei, "client recovers exactly the unbooked slice");
        assertGe(clientRecovery, lockAmount - claimAmount, "naive lockAmount - claimAmount bound");

        // Everyone pulls the share booked for them.
        _claimIfAny(pEntry);
        _claimIfAny(treasuryPool);
        _claimIfAny(validatorPool);
        _claimIfAny(securityPool);
        _claimIfAny(ecosystemPool);

        assertEq(address(escrow).balance, 0, "escrow fully drained");
        assertEq(address(rewards).balance, 0, "distributor fully drained");

        // Global conservation: every wei dealt in setUp() is accounted for.
        uint256 accounted = client.balance + pEntry.balance + pMiddle.balance + pExit.balance + outsider.balance
            + treasuryPool.balance + validatorPool.balance + securityPool.balance + ecosystemPool.balance
            + address(staking).balance + address(escrow).balance + address(rewards).balance;
        assertEq(accounted, setupTotalWei, "STV is neither created nor burned");
    }

    // ------------------------------------------------------------------
    // Registry: role floors, identity uniqueness, bounded reads
    // ------------------------------------------------------------------

    /**
     * @notice PROPERTY (role-floor coupling): with a tier stake locked,
     *         register + activate succeed if and only if every role bit set in
     *         the bitmap has a floor tier <= the locked tier; otherwise the
     *         first failing role (ENTRY, then MIDDLE, then EXIT) reverts
     *         ProviderRegistry__RoleFloorNotMet, and an empty bitmap reverts
     *         ProviderRegistry__InvalidRoles (docs/contracts/provider-staking.md
     *         §4.2 role minimums, docs/contracts/provider-registry.md §4.2 role
     *         registration and §4.8 lifecycle; ADR-0006).
     */
    function test_registry_roleFloors(uint8 roles, uint8 tier) public {
        roles = uint8(boundAmount(roles, 0, 7)); // every set bit is a defined role bit
        tier = uint8(boundAmount(tier, 0, StarsConfig.TIER_ENTERPRISE));

        vm.prank(outsider);
        staking.lock{value: StarsConfig.tierStake(tier)}(tier);

        bool entryOk = (roles & StarsConfig.ROLE_ENTRY) == 0 || StarsConfig.ROLE_FLOOR_TIER_ENTRY <= tier;
        bool middleOk = (roles & StarsConfig.ROLE_MIDDLE) == 0 || StarsConfig.ROLE_FLOOR_TIER_MIDDLE <= tier;
        bool exitOk = (roles & StarsConfig.ROLE_EXIT) == 0 || StarsConfig.ROLE_FLOOR_TIER_EXIT <= tier;
        uint256 countBefore = registry.providerCount();

        if (roles == 0) {
            // An empty bitmap is invalid regardless of the stake tier.
            vm.expectRevert(abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__InvalidRoles.selector, roles));
            vm.prank(outsider);
            registry.register(roles, keccak256("fuzz-role-floors-endpoint"));
            assertEq(registry.providerCount(), countBefore, "rejected registration is not counted");
        } else if (entryOk && middleOk && exitOk) {
            // Every held role's floor is met: register + activate both succeed.
            vm.prank(outsider);
            registry.register(roles, keccak256("fuzz-role-floors-endpoint"));
            vm.prank(outsider);
            registry.activate();
            assertTrue(registry.isActiveProvider(outsider), "activation succeeded");
            assertEq(registry.rolesOf(outsider), roles, "role bitmap stored");
            assertEq(registry.providerCount(), countBefore + 1, "one registration");
        } else {
            // At least one floor is unmet: the first failing role reverts.
            uint8 failingBit = _firstFailingRole(roles, tier);
            vm.expectRevert(
                abi.encodeWithSelector(
                    ProviderRegistry.ProviderRegistry__RoleFloorNotMet.selector, outsider, failingBit
                )
            );
            vm.prank(outsider);
            registry.register(roles, keccak256("fuzz-role-floors-endpoint"));
            assertEq(
                uint8(registry.stateOf(outsider)),
                uint8(ProviderRegistry.ProviderState.None),
                "no record created"
            );
            assertEq(registry.providerCount(), countBefore, "rejected registration is not counted");
        }
    }

    /**
     * @notice PROPERTY (identity uniqueness): an identity address registers at
     *         most once — a second register reverts
     *         ProviderRegistry__AlreadyRegistered regardless of the arguments —
     *         and providerCount() grows by exactly one per successful
     *         registration (docs/contracts/provider-registry.md §4.1 provider
     *         identity and §4.8 lifecycle).
     */
    function test_registry_noDuplicateIdentity(uint8 roles, bytes32 commitment) public {
        roles = uint8(boundAmount(roles, 1, 7)); // non-empty bitmap; enterprise stake backs every floor
        uint256 countBefore = registry.providerCount();

        vm.startPrank(outsider);
        staking.lock{value: StarsConfig.TIER_ENTERPRISE_STAKE}(StarsConfig.TIER_ENTERPRISE);
        registry.register(roles, commitment);
        vm.stopPrank();
        assertEq(registry.providerCount(), countBefore + 1, "one registration");

        // The same identity cannot register again — even with different arguments.
        vm.expectRevert(
            abi.encodeWithSelector(ProviderRegistry.ProviderRegistry__AlreadyRegistered.selector, outsider)
        );
        vm.prank(outsider);
        registry.register(roles % 7 + 1, commitment ^ bytes32(uint256(1)));
        assertEq(registry.providerCount(), countBefore + 1, "duplicate rejected, count unchanged");
        assertEq(registry.rolesOf(outsider), roles, "record untouched by the duplicate attempt");

        // A distinct identity still registers — again exactly one new entry.
        address second = makeAddr(string(abi.encodePacked("fuzz-provider-", commitment)));
        vm.deal(second, StarsConfig.TIER_ENTERPRISE_STAKE);
        vm.startPrank(second);
        staking.lock{value: StarsConfig.TIER_ENTERPRISE_STAKE}(StarsConfig.TIER_ENTERPRISE);
        registry.register(roles, commitment);
        vm.stopPrank();
        assertEq(registry.providerCount(), countBefore + 2, "one entry per successful registration");
    }

    /**
     * @notice PROPERTY (bounded pagination): getProviders(offset, limit)
     *         returns exactly min(limit clamped to MAX_PAGE, max(0, count −
     *         offset)) entries in registration order, and never reverts for an
     *         out-of-range offset or an oversized limit
     *         (docs/contracts/provider-registry.md §6 "reads are unbounded-safe
     *         (pagination, no unbounded loops)").
     */
    function test_getProviders_bounds(uint256 offset, uint256 limit, uint8 count) public {
        count = uint8(boundAmount(count, 0, 10));

        // Grow the registry to 3 (fixture) + count providers, in order.
        for (uint256 i = 0; i < count; ++i) {
            address extra = makeAddr(string(abi.encodePacked("fuzz-page-provider-", i)));
            vm.deal(extra, StarsConfig.TIER_STARTER_STAKE);
            vm.startPrank(extra);
            staking.lock{value: StarsConfig.TIER_STARTER_STAKE}(StarsConfig.TIER_STARTER);
            registry.register(StarsConfig.ROLE_ENTRY, keccak256(abi.encodePacked("fuzz-endpoint-", i)));
            vm.stopPrank();
        }

        uint256 total = registry.providerCount();
        assertEq(total, 3 + count, "registry grew by exactly the new providers");

        offset = boundAmount(offset, 0, total + 10); // past the end is legal
        limit = boundAmount(limit, 0, registry.MAX_PAGE() + 50); // exercises the MAX_PAGE clamp

        address[] memory page = registry.getProviders(offset, limit); // must not revert

        uint256 size = limit;
        if (size > registry.MAX_PAGE()) size = registry.MAX_PAGE();
        uint256 expected = 0;
        if (offset < total) {
            expected = size;
            if (offset + size > total) expected = total - offset;
        }
        assertEq(page.length, expected, "page length formula");

        // The page is the registration-ordered slice of the full list.
        address[] memory all = registry.getProviders(0, total);
        for (uint256 i = 0; i < page.length; ++i) {
            assertEq(page[i], all[offset + i], "registration order preserved");
        }
    }

    // ------------------------------------------------------------------
    // Staking tier constants
    // ------------------------------------------------------------------

    /**
     * @notice PROPERTY (tier monotonicity): tier stake constants strictly
     *         increase with the tier index over the valid range 0..3, so a
     *         higher tier always costs strictly more stake; any tier index
     *         >= 4 has no stake constant (tierStake == 0) and
     *         ProviderStaking.lock rejects it with Staking__InvalidTier
     *         (docs/contracts/provider-staking.md §4.1 tier constants and
     *         §4.3 stake locking).
     */
    function test_tierStake_monotonic(uint8 tierA, uint8 tierB) public {
        uint256 stakeA = StarsConfig.tierStake(tierA);
        uint256 stakeB = StarsConfig.tierStake(tierB);

        if (tierA < 4 && tierB < 4) {
            if (tierA < tierB) {
                assertLt(stakeA, stakeB, "higher tier costs strictly more stake");
            } else if (tierA > tierB) {
                assertGt(stakeA, stakeB, "lower tier costs strictly less stake");
            } else {
                assertEq(stakeA, stakeB, "equal tiers cost the same stake");
            }
        } else if (tierA < 4) {
            assertGt(stakeA, stakeB, "a valid tier outweighs an invalid one");
        } else if (tierB < 4) {
            assertLt(stakeA, stakeB, "an invalid tier is worth no stake");
        }

        if (tierA >= 4) {
            assertEq(stakeA, 0, "no stake constant beyond the valid range");
            vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__InvalidTier.selector, tierA));
            vm.prank(outsider);
            staking.lock{value: 0}(tierA);
        }
        if (tierB >= 4) {
            assertEq(stakeB, 0, "no stake constant beyond the valid range");
            vm.expectRevert(abi.encodeWithSelector(ProviderStaking.Staking__InvalidTier.selector, tierB));
            vm.prank(outsider);
            staking.lock{value: 0}(tierB);
        }
    }

    // ------------------------------------------------------------------
    // Price publication bounds
    // ------------------------------------------------------------------

    /**
     * @notice PROPERTY (price publication bounds): publishPrices succeeds if
     *         and only if the (perGb, perMinute) pair is not (0, 0) and each
     *         price is at most its sanity cap; a successful publication stores
     *         the input exactly (version 1, updatedAt = block.timestamp); the
     *         zero pair reverts Pricing__FreeServiceForbidden and an over-cap
     *         price reverts Pricing__AboveSanityCap
     *         (docs/contracts/pricing.md §4.2 publication format and sanity
     *         caps, §4.6 anti-gaming).
     */
    function test_publishPrices_caps(uint256 perGb, uint256 perMinute) public {
        uint256 capGb = StarsConfig.PRICE_SANITY_CAP_PER_GB_WEI;
        uint256 capMinute = StarsConfig.PRICE_SANITY_CAP_PER_MINUTE_WEI;
        perGb = boundAmount(perGb, 0, capGb * 2);
        perMinute = boundAmount(perMinute, 0, capMinute * 2);

        if (perGb == 0 && perMinute == 0) {
            // No free-service combination (0, 0).
            vm.expectRevert(ProviderRegistry.Pricing__FreeServiceForbidden.selector);
            vm.prank(pEntry);
            registry.publishPrices(StarsConfig.ROLE_ENTRY, perGb, perMinute);
        } else if (perGb > capGb) {
            vm.expectRevert(
                abi.encodeWithSelector(ProviderRegistry.Pricing__AboveSanityCap.selector, perGb, capGb)
            );
            vm.prank(pEntry);
            registry.publishPrices(StarsConfig.ROLE_ENTRY, perGb, perMinute);
        } else if (perMinute > capMinute) {
            vm.expectRevert(
                abi.encodeWithSelector(ProviderRegistry.Pricing__AboveSanityCap.selector, perMinute, capMinute)
            );
            vm.prank(pEntry);
            registry.publishPrices(StarsConfig.ROLE_ENTRY, perGb, perMinute);
        } else {
            // In-bounds publication succeeds and stores the input exactly.
            vm.prank(pEntry);
            registry.publishPrices(StarsConfig.ROLE_ENTRY, perGb, perMinute);
            ProviderRegistry.RolePrice memory published = registry.rolePriceOf(pEntry, StarsConfig.ROLE_ENTRY);
            assertEq(published.perGbWei, perGb, "per-GB price stored exactly");
            assertEq(published.perMinuteWei, perMinute, "per-minute price stored exactly");
            assertEq(published.version, 1, "first publication for the role");
            assertEq(published.updatedAt, block.timestamp, "update timestamp");
        }
    }

    // ------------------------------------------------------------------
    // Settlement idempotency (content-addressed batchId)
    // ------------------------------------------------------------------

    /**
     * @notice PROPERTY (content-addressed idempotency): the batchId is the
     *         keccak256 content hash of the exact submission — identical inputs
     *         map to the identical id (so a replay reverts
     *         Settlement__BatchAlreadyExecuted), while flipping any content
     *         field (provider, sessionId, claim, receiptsRoot) yields a
     *         different id that is NOT treated as a replay
     *         (docs/contracts/settlement.md §4.3 idempotency: "the batchId, a
     *         hash of the batch contents").
     */
    function test_batchId_isContentHash(bytes32 receiptSeed, uint8 flipField) public {
        bytes32 receiptsRoot = receiptSeed;
        uint256 amount = boundAmount(uint256(receiptSeed), 0, ESCROW_AMOUNT);

        bytes32 sessionId = keccak256("fuzz-batch-id-session");
        openEscrow(sessionId); // funded, Active escrow for the session

        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = signedClaim(sessionId, pEntry, 1, amount);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = sessionId;

        // The returned id equals the locally recomputed content hash.
        bytes32 expectedId = keccak256(abi.encode(pEntry, sessionIds, claims, receiptsRoot));
        vm.prank(pEntry);
        bytes32 batchId = settlement.submitBatch(pEntry, sessionIds, claims, receiptsRoot);
        assertEq(batchId, expectedId, "batchId is the content hash of the submission");

        // Identical inputs -> identical id -> the replay is rejected as executed.
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__BatchAlreadyExecuted.selector, batchId));
        vm.prank(pEntry);
        settlement.submitBatch(pEntry, sessionIds, claims, receiptsRoot);

        // Flipping any content field changes the id (and escapes the replay gate).
        flipField = uint8(boundAmount(flipField, 0, 3));
        if (flipField == 0) {
            // Provider: pMiddle is in the circuit, but the voucher signature
            // is bound to pEntry, so the flipped batch dies at the signature gate.
            bytes32 flippedId = keccak256(abi.encode(pMiddle, sessionIds, claims, receiptsRoot));
            assertNotEq(flippedId, batchId, "provider is hashed into the batchId");
            vm.expectRevert(
                abi.encodeWithSelector(
                    Settlement.Settlement__InvalidVoucherSignature.selector, sessionId, pMiddle
                )
            );
            vm.prank(pMiddle);
            settlement.submitBatch(pMiddle, sessionIds, claims, receiptsRoot);
        } else if (flipField == 1) {
            // Session id, flipped consistently in the ids array and the claim:
            // the flipped session has no escrow.
            bytes32 flippedSession = sessionId ^ bytes32(uint256(1));
            bytes32[] memory flippedIds = new bytes32[](1);
            flippedIds[0] = flippedSession;
            Settlement.VoucherClaim[] memory flippedClaims = new Settlement.VoucherClaim[](1);
            flippedClaims[0] = claims[0];
            flippedClaims[0].sessionId = flippedSession;
            bytes32 flippedId = keccak256(abi.encode(pEntry, flippedIds, flippedClaims, receiptsRoot));
            assertNotEq(flippedId, batchId, "sessionId is hashed into the batchId");
            vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__UnknownSession.selector, flippedSession));
            vm.prank(pEntry);
            settlement.submitBatch(pEntry, flippedIds, flippedClaims, receiptsRoot);
        } else if (flipField == 2) {
            // Claim content (amount): the (session, provider) pair is already
            // settled, so the flipped batch passes the replay gate and stops at
            // the per-session settle-once mark.
            Settlement.VoucherClaim[] memory flippedClaims = new Settlement.VoucherClaim[](1);
            flippedClaims[0] = claims[0];
            flippedClaims[0].cumulativeAmountWei = amount + 1;
            bytes32 flippedId = keccak256(abi.encode(pEntry, sessionIds, flippedClaims, receiptsRoot));
            assertNotEq(flippedId, batchId, "claim content is hashed into the batchId");
            vm.expectRevert(
                abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, sessionId, pEntry)
            );
            vm.prank(pEntry);
            settlement.submitBatch(pEntry, sessionIds, flippedClaims, receiptsRoot);
        } else {
            // Receipts root: same session, same provider — again stopped by the
            // per-session settle-once mark, proving the id changed.
            bytes32 flippedRoot = receiptsRoot ^ bytes32(uint256(1));
            bytes32 flippedId = keccak256(abi.encode(pEntry, sessionIds, claims, flippedRoot));
            assertNotEq(flippedId, batchId, "receiptsRoot is hashed into the batchId");
            vm.expectRevert(
                abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, sessionId, pEntry)
            );
            vm.prank(pEntry);
            settlement.submitBatch(pEntry, sessionIds, claims, flippedRoot);
        }
    }

    // ------------------------------------------------------------------
    // Emergency pause scope
    // ------------------------------------------------------------------

    /**
     * @notice PROPERTY (pause never blocks exits): with the emergency pause
     *         active on EscrowVault and Settlement — a state that really gates
     *         new escrow locks — a timed-out permissionless refund() still pays
     *         the client and pull-based rewards.claim() still pays every booked
     *         balance, because neither exit path carries the pause gate
     *         (docs/contracts/security.md §4.5 emergency pause scope;
     *         docs/contracts/escrow.md §4.7 refund;
     *         RewardsDistributor has no pause at all).
     */
    function test_refundNeverPausable(uint256 lockAmount) public {
        lockAmount = boundAmount(lockAmount, 1, 100 ether);

        bytes32 sessionId = keccak256("fuzz-pause-session");
        address[3] memory providers = [pEntry, pMiddle, pExit];
        vm.prank(client);
        escrow.lockEscrow{value: lockAmount}(sessionId, QUOTE_HASH, providers);
        uint256 escrowId = escrow.escrowIdOf(sessionId);
        vm.prank(client);
        escrow.activate(escrowId);

        // Settle half the escrow and finalize BEFORE the pause (submission and
        // finalization are session-facing entry points that the pause gates).
        uint256 claimAmount = lockAmount / 2;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = signedClaim(sessionId, pEntry, 1, claimAmount);
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = sessionId;
        vm.prank(pEntry);
        bytes32 batchId = settlement.submitBatch(pEntry, sessionIds, claims, bytes32(0));
        warpPastDisputeWindow(batchId);
        settlement.finalizeBatch(batchId);

        uint256 roleWei = settlement.providerRoleShare(claimAmount, StarsConfig.ROLE_ENTRY);
        (, uint256 treasuryWei, uint256 validatorWei, uint256 securityWei, uint256 ecosystemWei) =
            settlement.splitAmounts(claimAmount);
        uint256 bookedWei = roleWei + treasuryWei + validatorWei + securityWei + ecosystemWei;
        uint256 expectedRefund = lockAmount - bookedWei; // >= ceil(lockAmount / 2) > 0

        // Emergency pause active on both pausable contracts...
        vm.prank(owner);
        escrow.pause();
        vm.prank(owner);
        settlement.pause();
        assertTrue(escrow.paused(), "escrow paused");
        assertTrue(settlement.paused(), "settlement paused");

        // ...and it really gates new session-facing activity (a fresh lock)...
        vm.expectRevert(Pausable.Pausable__EnforcedPause.selector);
        vm.prank(client);
        escrow.lockEscrow{value: 1}(sessionId ^ bytes32(uint256(1)), QUOTE_HASH, providers);

        // ...but never the timed-out permissionless refund.
        warpPastLockTimeout(escrowId);
        uint256 clientBefore = client.balance;
        vm.prank(outsider); // anyone can trigger the refund
        escrow.refund(escrowId);
        assertEq(client.balance - clientBefore, expectedRefund, "refund paid despite the active pause");

        // ...and never the pull-based claims (RewardsDistributor has no pause).
        _claimIfAny(pEntry);
        _claimIfAny(treasuryPool);
        _claimIfAny(validatorPool);
        _claimIfAny(securityPool);
        _claimIfAny(ecosystemPool);
        assertEq(address(rewards).balance, 0, "all booked shares claimed while paused");
        assertEq(address(escrow).balance, 0, "escrow fully drained while paused");
        assertTrue(escrow.paused() && settlement.paused(), "pause still active");

        // Conservation holds across the paused system.
        uint256 accounted = client.balance + pEntry.balance + pMiddle.balance + pExit.balance + outsider.balance
            + treasuryPool.balance + validatorPool.balance + securityPool.balance + ecosystemPool.balance
            + address(staking).balance + address(escrow).balance + address(rewards).balance;
        assertEq(accounted, setupTotalWei, "STV is neither created nor burned");
    }

    // ------------------------------------------------------------------
    // Internal helpers
    // ------------------------------------------------------------------

    /// @dev Asserts the recorded voucher for (sessionId, provider) is exactly
    ///      (nonce, amount, expiry) — used after every rejected recording.
    function _assertVoucherUnchanged(bytes32 sessionId, address provider, uint256 nonce, uint256 amount, uint256 expiry)
        internal
        view
    {
        (uint256 n, uint256 a, uint256 e) = vouchers.getVoucher(sessionId, provider);
        assertEq(n, nonce, "voucher nonce unchanged");
        assertEq(a, amount, "voucher amount unchanged");
        assertEq(e, expiry, "voucher expiry unchanged");
    }

    /// @dev Asserts the escrow is still a freshly activated, untouched record
    ///      holding exactly `lockedWei` (no bucket, counter, or state moved).
    function _assertUntouchedEscrow(uint256 escrowId, uint256 lockedWei) internal view {
        assertEq(uint8(escrow.stateOf(escrowId)), uint8(EscrowVault.EscrowState.Active), "state unchanged");
        assertEq(escrow.remainingOf(escrowId), lockedWei, "refundable remainder unchanged");
        (,,,,,,, uint256 claimedTotalWei, uint256 paidOutWei, uint256 refundedWei, uint256 heldWei,) =
            escrow.escrows(escrowId);
        assertEq(claimedTotalWei, 0, "claimed bucket unchanged");
        assertEq(paidOutWei, 0, "paid-out bucket unchanged");
        assertEq(refundedWei, 0, "refunded bucket unchanged");
        assertEq(heldWei, 0, "held bucket unchanged");
        assertEq(escrow.totalLockedWei(), lockedWei, "global locked counter unchanged");
        assertEq(escrow.totalClaimedWei(), 0, "global claimed counter unchanged");
        assertEq(escrow.totalPaidOutWei(), 0, "global paid-out counter unchanged");
        assertEq(escrow.totalRefundedWei(), 0, "global refunded counter unchanged");
        assertEq(escrow.totalHeldWei(), 0, "global held counter unchanged");
    }

    /// @dev Pulls `account`'s booked rewards when it has any (a zero balance
    ///      legitimately reverts Rewards__NothingToClaim — that is not a pause
    ///      effect, so the harness only claims non-zero balances).
    function _claimIfAny(address account) internal {
        if (rewards.claimableOf(account) > 0) {
            vm.prank(account);
            rewards.claim();
        }
    }

    /// @dev Mirrors ProviderRegistry._checkRoleFloors evaluation order
    ///      (ENTRY, then MIDDLE, then EXIT): the caller guarantees at least one
    ///      held role's floor is unmet.
    function _firstFailingRole(uint8 roles, uint8 tier) internal pure returns (uint8) {
        if ((roles & StarsConfig.ROLE_ENTRY) != 0 && StarsConfig.ROLE_FLOOR_TIER_ENTRY > tier) {
            return StarsConfig.ROLE_ENTRY;
        }
        if ((roles & StarsConfig.ROLE_MIDDLE) != 0 && StarsConfig.ROLE_FLOOR_TIER_MIDDLE > tier) {
            return StarsConfig.ROLE_MIDDLE;
        }
        return StarsConfig.ROLE_EXIT;
    }
}
