// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {Disputes} from "../src/marketplace/Disputes.sol";
import {EscrowVault} from "../src/payments/EscrowVault.sol";
import {Pausable} from "../src/common/Pausable.sol";
import {ReentrancyGuard} from "../src/common/ReentrancyGuard.sol";
import {Ownable2Step} from "../src/common/Ownable2Step.sol";
import {StarsFixture} from "./StarsFixture.sol";

/**
 * @title ReentrantClient — hostile escrow client used by the reentrancy test.
 * @notice Locks an escrow for a circuit, files a dispute as that circuit's
 *         client, and on receiving the refund callback tries to re-enter
 *         Disputes.expire() and Disputes.resolve(). The inner reverts are
 *         caught (selector recorded) so the outer refund completes and the
 *         test can assert WHICH error the re-entry saw.
 */
contract ReentrantClient {
    Disputes public immutable disputes;
    EscrowVault public immutable escrow;
    uint256 public targetDisputeId;
    uint256 public reentryAttempts;
    bytes4 public expireError;
    bytes4 public resolveError;

    constructor(Disputes disputes_, EscrowVault escrow_) {
        disputes = disputes_;
        escrow = escrow_;
    }

    function lockAndFile(
        bytes32 circuitId,
        address[3] calldata providers,
        address provider,
        bytes32 evidenceHash,
        uint256 amountWei
    ) external payable returns (uint256 escrowId, uint256 disputeId) {
        escrow.lockEscrow{value: msg.value}(circuitId, keccak256("reentrant-quote"), providers);
        escrowId = escrow.escrowIdOf(circuitId);
        escrow.activate(escrowId);
        disputeId = disputes.fileDispute(circuitId, provider, evidenceHash, amountWei);
        targetDisputeId = disputeId;
    }

    function selectorOf(bytes memory reason) private pure returns (bytes4) {
        return reason.length >= 4 ? bytes4(reason) : bytes4(0);
    }

    receive() external payable {
        uint256 id = targetDisputeId;
        if (id == 0) return;
        targetDisputeId = 0; // exactly one re-entry attempt per refund
        reentryAttempts += 1;
        try disputes.expire(id) {
            expireError = bytes4(0); // unexpected: the guard must block it
        } catch (bytes memory reason) {
            expireError = selectorOf(reason);
        }
        try disputes.resolve(id, Disputes.DisputeState.ResolvedProvider) {
            resolveError = bytes4(0); // unexpected: the guard must block it
        } catch (bytes memory reason) {
            resolveError = selectorOf(reason);
        }
    }
}

/**
 * @title DisputesTest — dispute lifecycle over the real StarsVPN fixture.
 * @notice Deploys Disputes over the fully wired StarsFixture system (real
 *         EscrowVault / Settlement / ProviderStaking / ProviderRegistry) and
 *         covers filing authorization and validation, both resolution paths,
 *         escalation (slash request — no slash entry point exists), expiry
 *         refunds, every illegal transition, pause scope, the reentrancy
 *         guard, event arguments, the EIP-712 digest, and bounded fuzzing over
 *         amounts and timings.
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */
contract DisputesTest is StarsFixture {
    // Redeclared events (exact signatures) for vm.expectEmit assertions.
    event DisputeFiled(
        uint256 indexed disputeId,
        bytes32 indexed circuitId,
        address indexed provider,
        address client,
        address filer,
        uint256 amountWei,
        bytes32 evidenceHash
    );
    event DisputeEscalated(uint256 indexed disputeId, address indexed caller, uint256 escalatedAt);
    event SlashRequested(
        uint256 indexed disputeId, address indexed provider, bytes32 indexed evidenceHash, uint256 stakeWei
    );
    event DisputeResolved(
        uint256 indexed disputeId,
        address indexed resolver,
        Disputes.DisputeState outcome,
        uint256 amountWei,
        uint256 refundedWei
    );
    event ProviderReleaseRequested(
        uint256 indexed disputeId, address indexed provider, address recipient, uint256 amountWei
    );
    event DisputeExpired(uint256 indexed disputeId, address indexed caller, uint256 expiredAt, uint256 refundedWei);
    event ResolverUpdated(address indexed resolver, bool authorized);
    event AuthorizedFilerUpdated(address indexed filer, bool authorized);
    event EscrowRefunded(uint256 indexed escrowId, address indexed client, uint256 amountWei);

    Disputes internal disputes;
    address internal resolver;

    bytes32 internal constant EVIDENCE = keccak256("evidence-bundle-voucher-receipt-contradiction");
    uint256 internal constant DISPUTED = 0.4 ether;

    // ------------------------------------------------------------------
    // Setup / helpers
    // ------------------------------------------------------------------

    function setUp() public override {
        super.setUp();
        // Deployed over the real wired system with the launch-multisig stand-in
        // as owner (no launch wiring setter exists for Disputes).
        disputes = new Disputes(owner, address(escrow), address(settlement), address(staking), address(registry));
        resolver = makeAddr("resolver");
        vm.label(resolver, "resolver");
        vm.prank(owner);
        disputes.setResolver(resolver, true);
    }

    function circuit(string memory tag) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked("dispute-circuit-", tag));
    }

    function hops() internal view returns (address[3] memory) {
        return [pEntry, pMiddle, pExit];
    }

    /// @notice Opens a 1 STV escrow for `circuitId` and files a dispute by
    ///         the client against the exit provider.
    function openAndFile(bytes32 circuitId, uint256 amountWei) internal returns (uint256 escrowId, uint256 id) {
        escrowId = openEscrow(circuitId);
        vm.prank(client);
        id = disputes.fileDispute(circuitId, pExit, EVIDENCE, amountWei);
    }

    function getDispute(uint256 id) internal view returns (Disputes.Dispute memory d) {
        (
            d.id,
            d.circuitId,
            d.escrowId,
            d.client,
            d.filer,
            d.provider,
            d.amountWei,
            d.evidenceHash,
            d.filedAt,
            d.state,
            d.resolver,
            d.closedAt,
            d.refundedWei
        ) = disputes.disputes(id);
    }

    function filedAtOf(uint256 id) internal view returns (uint256) {
        return disputes.escalationEligibleAt(id) - disputes.ESCALATION_DELAY();
    }

    function lockedAtOf(uint256 escrowId) internal view returns (uint256) {
        (,,,,,, uint256 lockedAt,,,,,) = escrow.escrows(escrowId);
        return lockedAt;
    }

    /// @notice Brings dispute `id` into `target` (Escalated or a terminal
    ///         state) through the legitimate transitions.
    function bringTo(uint256 escrowId, uint256 id, Disputes.DisputeState target) internal {
        if (target == Disputes.DisputeState.Escalated) {
            vm.warp(filedAtOf(id) + disputes.ESCALATION_DELAY());
            vm.prank(client);
            disputes.escalate(id);
        } else if (target == Disputes.DisputeState.ResolvedClient) {
            warpPastLockTimeout(escrowId);
            vm.prank(resolver);
            disputes.resolve(id, Disputes.DisputeState.ResolvedClient);
        } else if (target == Disputes.DisputeState.ResolvedProvider) {
            vm.prank(resolver);
            disputes.resolve(id, Disputes.DisputeState.ResolvedProvider);
        } else if (target == Disputes.DisputeState.Expired) {
            vm.warp(filedAtOf(id) + disputes.EXPIRY_DELAY());
            disputes.expire(id);
        }
    }

    // ------------------------------------------------------------------
    // Filing
    // ------------------------------------------------------------------

    function test_file_records_dispute_and_emits_event_with_exact_args() public {
        bytes32 c = circuit("filed");
        uint256 escrowId = openEscrow(c);

        vm.expectEmit(true, true, true, true, address(disputes));
        emit DisputeFiled(1, c, pExit, client, client, DISPUTED, EVIDENCE);
        vm.prank(client);
        uint256 id = disputes.fileDispute(c, pExit, EVIDENCE, DISPUTED);

        assertEq(id, 1, "first dispute id");
        assertEq(disputes.nextDisputeId(), 2);
        assertEq(disputes.openDisputeOfCircuit(c), 1);
        Disputes.Dispute memory d = getDispute(id);
        assertEq(d.id, 1);
        assertEq(d.circuitId, c);
        assertEq(d.escrowId, escrowId);
        assertEq(d.client, client);
        assertEq(d.filer, client);
        assertEq(d.provider, pExit);
        assertEq(d.amountWei, DISPUTED);
        assertEq(d.evidenceHash, EVIDENCE);
        assertEq(d.filedAt, block.timestamp);
        assertEq(uint8(d.state), uint8(Disputes.DisputeState.Open));
        assertEq(d.resolver, address(0));
        assertEq(d.closedAt, 0);
        assertEq(d.refundedWei, 0);
        // Filing is payable-free and moves nothing.
        assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT);
        assertEq(address(disputes).balance, 0);
    }

    function test_file_rejects_zero_amount() public {
        bytes32 c = circuit("zero-amount");
        openEscrow(c);
        vm.prank(client);
        vm.expectRevert(Disputes.Disputes__ZeroAmount.selector);
        disputes.fileDispute(c, pExit, EVIDENCE, 0);
        assertEq(disputes.nextDisputeId(), 1);
    }

    function test_file_rejects_zero_provider_address() public {
        bytes32 c = circuit("zero-provider");
        openEscrow(c);
        vm.prank(client);
        vm.expectRevert(Disputes.Disputes__ZeroAddress.selector);
        disputes.fileDispute(c, address(0), EVIDENCE, DISPUTED);
    }

    function test_file_rejects_zero_evidence_hash() public {
        bytes32 c = circuit("zero-evidence");
        openEscrow(c);
        vm.prank(client);
        vm.expectRevert(Disputes.Disputes__ZeroEvidenceHash.selector);
        disputes.fileDispute(c, pExit, bytes32(0), DISPUTED);
    }

    function test_file_rejects_unknown_circuit() public {
        bytes32 c = circuit("never-locked");
        vm.prank(client);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__UnknownCircuit.selector, c));
        disputes.fileDispute(c, pExit, EVIDENCE, DISPUTED);
    }

    function test_file_rejects_caller_that_is_not_the_client() public {
        bytes32 c = circuit("not-client");
        openEscrow(c);
        vm.prank(outsider);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__NotClient.selector, c, outsider));
        disputes.fileDispute(c, pExit, EVIDENCE, DISPUTED);
    }

    function test_file_rejects_resolver_filing_as_client() public {
        bytes32 c = circuit("resolver-filing");
        openEscrow(c);
        vm.prank(resolver);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__NotClient.selector, c, resolver));
        disputes.fileDispute(c, pExit, EVIDENCE, DISPUTED);
    }

    function test_file_accepts_owner_authorized_filer() public {
        bytes32 c = circuit("authorized-filer");
        uint256 escrowId = openEscrow(c);
        vm.expectEmit(true, true, true, true, address(disputes));
        emit AuthorizedFilerUpdated(outsider, true);
        vm.prank(owner);
        disputes.setAuthorizedFiler(outsider, true);
        assertTrue(disputes.authorizedFilers(outsider));

        vm.prank(outsider);
        uint256 id = disputes.fileDispute(c, pExit, EVIDENCE, DISPUTED);
        Disputes.Dispute memory d = getDispute(id);
        assertEq(d.filer, outsider, "filer recorded");
        assertEq(d.client, client, "client stays the escrow client");
        assertEq(d.escrowId, escrowId);

        // Revocation removes the right.
        vm.prank(owner);
        disputes.setAuthorizedFiler(outsider, false);
        bringTo(escrowId, id, Disputes.DisputeState.ResolvedProvider);
        vm.prank(outsider);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__NotClient.selector, c, outsider));
        disputes.fileDispute(c, pExit, EVIDENCE, DISPUTED);
    }

    function test_file_accepts_settlement_as_authorized_caller() public {
        bytes32 c = circuit("settlement-filer");
        openEscrow(c);
        vm.prank(address(settlement));
        uint256 id = disputes.fileDispute(c, pMiddle, EVIDENCE, DISPUTED);
        Disputes.Dispute memory d = getDispute(id);
        assertEq(d.filer, address(settlement));
        assertEq(d.client, client);
        assertEq(d.provider, pMiddle);
    }

    function test_file_rejects_duplicate_open_dispute_for_circuit() public {
        bytes32 c = circuit("duplicate");
        openEscrow(c);
        vm.prank(client);
        uint256 first = disputes.fileDispute(c, pExit, EVIDENCE, DISPUTED);
        vm.prank(client);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__DisputeAlreadyOpen.selector, c, first));
        disputes.fileDispute(c, pMiddle, keccak256("other-evidence"), 0.1 ether);
        assertEq(disputes.nextDisputeId(), first + 1, "nothing recorded");
    }

    function test_file_rejects_amount_over_escrow_remainder() public {
        bytes32 c = circuit("over-remaining");
        openEscrow(c);
        vm.prank(client);
        vm.expectRevert(
            abi.encodeWithSelector(Disputes.Disputes__AmountOverRemaining.selector, c, ESCROW_AMOUNT + 1, ESCROW_AMOUNT)
        );
        disputes.fileDispute(c, pExit, EVIDENCE, ESCROW_AMOUNT + 1);
    }

    function test_file_rejects_provider_outside_the_circuit() public {
        bytes32 c = circuit("foreign-provider");
        openEscrow(c);
        vm.prank(client);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__ProviderNotInCircuit.selector, c, outsider));
        disputes.fileDispute(c, outsider, EVIDENCE, DISPUTED);
    }

    // ------------------------------------------------------------------
    // Role management
    // ------------------------------------------------------------------

    function test_resolver_and_filer_roles_are_owner_managed() public {
        vm.prank(outsider);
        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        disputes.setResolver(outsider, true);

        vm.prank(owner);
        vm.expectRevert(Disputes.Disputes__ZeroAddress.selector);
        disputes.setResolver(address(0), true);
        vm.prank(owner);
        vm.expectRevert(Disputes.Disputes__ZeroAddress.selector);
        disputes.setAuthorizedFiler(address(0), true);

        vm.prank(owner);
        vm.expectEmit(true, true, true, true, address(disputes));
        emit ResolverUpdated(outsider, true);
        disputes.setResolver(outsider, true);
        assertTrue(disputes.resolvers(outsider));

        vm.prank(owner);
        vm.expectEmit(true, true, true, true, address(disputes));
        emit ResolverUpdated(outsider, false);
        disputes.setResolver(outsider, false);
        assertFalse(disputes.resolvers(outsider));
    }

    function test_constructor_rejects_zero_wiring_addresses() public {
        vm.expectRevert(Disputes.Disputes__WiringZeroAddress.selector);
        new Disputes(owner, address(0), address(settlement), address(staking), address(registry));
        vm.expectRevert(Disputes.Disputes__WiringZeroAddress.selector);
        new Disputes(owner, address(escrow), address(0), address(staking), address(registry));
        vm.expectRevert(Disputes.Disputes__WiringZeroAddress.selector);
        new Disputes(owner, address(escrow), address(settlement), address(0), address(registry));
        vm.expectRevert(Disputes.Disputes__WiringZeroAddress.selector);
        new Disputes(owner, address(escrow), address(settlement), address(staking), address(0));
    }

    // ------------------------------------------------------------------
    // Resolution
    // ------------------------------------------------------------------

    function test_resolve_client_outcome_refunds_client_happy_path() public {
        (uint256 escrowId, uint256 id) = openAndFile(circuit("client-win"), DISPUTED);
        warpPastLockTimeout(escrowId);
        uint256 clientBefore = client.balance;

        vm.expectEmit(true, true, true, true, address(disputes));
        emit DisputeResolved(id, resolver, Disputes.DisputeState.ResolvedClient, DISPUTED, ESCROW_AMOUNT);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit EscrowRefunded(escrowId, client, ESCROW_AMOUNT);
        vm.prank(resolver);
        disputes.resolve(id, Disputes.DisputeState.ResolvedClient);

        assertEq(client.balance, clientBefore + ESCROW_AMOUNT, "whole refundable remainder pushed");
        assertEq(escrow.remainingOf(escrowId), 0);
        assertEq(uint8(escrow.stateOf(escrowId)), uint8(EscrowVault.EscrowState.Refunded));
        Disputes.Dispute memory d = getDispute(id);
        assertEq(uint8(d.state), uint8(Disputes.DisputeState.ResolvedClient));
        assertEq(d.resolver, resolver);
        assertEq(d.closedAt, block.timestamp);
        assertEq(d.refundedWei, ESCROW_AMOUNT);
        assertEq(disputes.openDisputeOfCircuit(d.circuitId), 0, "circuit slot released");
    }

    function test_resolve_client_outcome_before_lock_timeout_reverts_and_keeps_state() public {
        (uint256 escrowId, uint256 id) = openAndFile(circuit("client-win-early"), DISPUTED);
        uint256 eligibleAt = lockedAtOf(escrowId) + escrow.LOCK_TIMEOUT();
        uint256 clientBefore = client.balance;

        vm.prank(resolver);
        vm.expectRevert(abi.encodeWithSelector(EscrowVault.Escrow__RefundLocked.selector, escrowId, eligibleAt));
        disputes.resolve(id, Disputes.DisputeState.ResolvedClient);

        assertEq(client.balance, clientBefore);
        assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.Open), "atomic: still Open");
        assertEq(disputes.openDisputeOfCircuit(circuit("client-win-early")), id);

        // Later the same ruling succeeds.
        vm.warp(eligibleAt);
        vm.prank(resolver);
        disputes.resolve(id, Disputes.DisputeState.ResolvedClient);
        assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.ResolvedClient));
    }

    function test_resolve_client_outcome_with_zero_remainder_records_zero_refund() public {
        (uint256 escrowId, uint256 id) = openAndFile(circuit("client-win-empty"), DISPUTED);
        warpPastLockTimeout(escrowId);
        vm.prank(client);
        escrow.refund(escrowId); // client self-refunds first
        uint256 clientBefore = client.balance;

        vm.prank(resolver);
        disputes.resolve(id, Disputes.DisputeState.ResolvedClient);

        Disputes.Dispute memory d = getDispute(id);
        assertEq(uint8(d.state), uint8(Disputes.DisputeState.ResolvedClient));
        assertEq(d.refundedWei, 0);
        assertEq(client.balance, clientBefore, "nothing left to push");
    }

    function test_resolve_provider_outcome_records_release_request_happy_path() public {
        bytes32 c = circuit("provider-win");
        (, uint256 id) = openAndFile(c, DISPUTED);
        uint256 clientBefore = client.balance;
        uint256 providerBefore = pExit.balance;
        uint256 escrowBefore = address(escrow).balance;
        assertEq(registry.payoutOf(pExit), pExit, "registry payout pointer is the provider");

        vm.expectEmit(true, true, true, true, address(disputes));
        emit DisputeResolved(id, resolver, Disputes.DisputeState.ResolvedProvider, DISPUTED, 0);
        vm.expectEmit(true, true, true, true, address(disputes));
        emit ProviderReleaseRequested(id, pExit, pExit, DISPUTED);
        vm.prank(resolver);
        disputes.resolve(id, Disputes.DisputeState.ResolvedProvider);

        Disputes.Dispute memory d = getDispute(id);
        assertEq(uint8(d.state), uint8(Disputes.DisputeState.ResolvedProvider));
        assertEq(d.resolver, resolver);
        assertEq(d.refundedWei, 0);
        assertEq(d.closedAt, block.timestamp);
        // No wired provider-release path exists: nothing moves.
        assertEq(client.balance, clientBefore);
        assertEq(pExit.balance, providerBefore);
        assertEq(address(escrow).balance, escrowBefore);
        assertEq(escrow.remainingOf(d.escrowId), ESCROW_AMOUNT);

        // The circuit's open-dispute slot is released: a new dispute may be filed.
        vm.prank(client);
        uint256 second = disputes.fileDispute(c, pMiddle, keccak256("second-evidence"), DISPUTED);
        assertEq(second, id + 1);
        assertEq(disputes.openDisputeOfCircuit(c), second);
    }

    function test_resolve_rejects_client_as_caller() public {
        (, uint256 id) = openAndFile(circuit("client-cannot-resolve"), DISPUTED);
        vm.prank(client);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__NotResolver.selector, client));
        disputes.resolve(id, Disputes.DisputeState.ResolvedClient);
        assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.Open));
    }

    function test_resolve_rejects_unknown_dispute() public {
        vm.prank(resolver);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__UnknownDispute.selector, 42));
        disputes.resolve(42, Disputes.DisputeState.ResolvedClient);
    }

    function test_resolve_rejects_outcomes_that_are_not_resolved_states() public {
        (, uint256 id) = openAndFile(circuit("bad-outcome"), DISPUTED);
        Disputes.DisputeState[3] memory bad =
            [Disputes.DisputeState.Open, Disputes.DisputeState.Escalated, Disputes.DisputeState.Expired];
        for (uint256 i = 0; i < bad.length; ++i) {
            vm.prank(resolver);
            vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__InvalidOutcome.selector, bad[i]));
            disputes.resolve(id, bad[i]);
        }
        assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.Open));
    }

    // ------------------------------------------------------------------
    // Escalation
    // ------------------------------------------------------------------

    function test_escalate_after_delay_emits_slash_request_without_touching_stake() public {
        (, uint256 id) = openAndFile(circuit("escalate"), DISPUTED);
        uint256 stakeBefore = staking.stakeOf(pExit);
        uint256 totalStakedBefore = staking.totalStaked();
        assertEq(stakeBefore, StarsConfig.TIER_PROFESSIONAL_STAKE);
        uint256 escalateAt = filedAtOf(id) + disputes.ESCALATION_DELAY();
        vm.warp(escalateAt);

        vm.expectEmit(true, true, true, true, address(disputes));
        emit DisputeEscalated(id, client, escalateAt);
        vm.expectEmit(true, true, true, true, address(disputes));
        emit SlashRequested(id, pExit, EVIDENCE, stakeBefore);
        vm.prank(client);
        disputes.escalate(id);

        Disputes.Dispute memory d = getDispute(id);
        assertEq(uint8(d.state), uint8(Disputes.DisputeState.Escalated));
        assertEq(d.resolver, address(0));
        assertEq(d.closedAt, 0);
        assertEq(disputes.openDisputeOfCircuit(d.circuitId), id, "still open for the circuit");
        // No slashing entry point exists: stake is untouched, only requested.
        assertEq(staking.stakeOf(pExit), stakeBefore);
        assertEq(staking.totalStaked(), totalStakedBefore);

        // An escalated dispute is resolved by a resolver (never expires).
        vm.warp(filedAtOf(id) + disputes.EXPIRY_DELAY());
        vm.expectRevert(
            abi.encodeWithSelector(Disputes.Disputes__InvalidState.selector, id, Disputes.DisputeState.Escalated)
        );
        disputes.expire(id);
        vm.prank(resolver);
        disputes.resolve(id, Disputes.DisputeState.ResolvedProvider);
        assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.ResolvedProvider));
    }

    function test_escalate_reverts_before_delay() public {
        (, uint256 id) = openAndFile(circuit("escalate-early"), DISPUTED);
        uint256 eligibleAt = disputes.escalationEligibleAt(id);
        vm.warp(eligibleAt - 1);
        vm.prank(client);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__TooEarly.selector, id, eligibleAt));
        disputes.escalate(id);
        assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.Open));
    }

    function test_escalate_rejects_non_party() public {
        (, uint256 id) = openAndFile(circuit("escalate-outsider"), DISPUTED);
        vm.warp(disputes.escalationEligibleAt(id));
        vm.prank(outsider);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__NotParty.selector, id, outsider));
        disputes.escalate(id);
    }

    function test_escalate_allowed_for_provider_and_resolver() public {
        (, uint256 byProvider) = openAndFile(circuit("escalate-provider"), DISPUTED);
        (, uint256 byResolver) = openAndFile(circuit("escalate-resolver"), DISPUTED);
        vm.warp(disputes.escalationEligibleAt(byProvider));
        vm.prank(pExit);
        disputes.escalate(byProvider);
        vm.prank(resolver);
        disputes.escalate(byResolver);
        assertEq(uint8(getDispute(byProvider).state), uint8(Disputes.DisputeState.Escalated));
        assertEq(uint8(getDispute(byResolver).state), uint8(Disputes.DisputeState.Escalated));
    }

    // ------------------------------------------------------------------
    // Expiry
    // ------------------------------------------------------------------

    function test_expire_after_delay_refunds_client_permissionlessly() public {
        (uint256 escrowId, uint256 id) = openAndFile(circuit("expire"), DISPUTED);
        uint256 expireAt = disputes.expiryEligibleAt(id);
        vm.warp(expireAt);
        uint256 clientBefore = client.balance;

        vm.expectEmit(true, true, true, true, address(disputes));
        emit DisputeExpired(id, outsider, expireAt, ESCROW_AMOUNT);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit EscrowRefunded(escrowId, client, ESCROW_AMOUNT);
        vm.prank(outsider); // anyone may trigger the liveness path
        disputes.expire(id);

        assertEq(client.balance, clientBefore + ESCROW_AMOUNT);
        assertEq(escrow.remainingOf(escrowId), 0);
        Disputes.Dispute memory d = getDispute(id);
        assertEq(uint8(d.state), uint8(Disputes.DisputeState.Expired));
        assertEq(d.resolver, address(0));
        assertEq(d.closedAt, expireAt);
        assertEq(d.refundedWei, ESCROW_AMOUNT);
        assertEq(disputes.openDisputeOfCircuit(d.circuitId), 0);
    }

    function test_expire_reverts_before_delay() public {
        (, uint256 id) = openAndFile(circuit("expire-early"), DISPUTED);
        uint256 eligibleAt = disputes.expiryEligibleAt(id);
        vm.warp(eligibleAt - 1);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__TooEarly.selector, id, eligibleAt));
        disputes.expire(id);
    }

    function test_expire_with_zero_remainder_records_zero_refund() public {
        (uint256 escrowId, uint256 id) = openAndFile(circuit("expire-empty"), DISPUTED);
        warpPastLockTimeout(escrowId);
        vm.prank(client);
        escrow.refund(escrowId);
        uint256 clientBefore = client.balance;
        vm.warp(disputes.expiryEligibleAt(id));

        disputes.expire(id);
        Disputes.Dispute memory d = getDispute(id);
        assertEq(uint8(d.state), uint8(Disputes.DisputeState.Expired));
        assertEq(d.refundedWei, 0);
        assertEq(client.balance, clientBefore);
    }

    // ------------------------------------------------------------------
    // Illegal transitions
    // ------------------------------------------------------------------

    function test_illegal_transitions_revert_with_typed_state_error() public {
        Disputes.DisputeState[4] memory terminals = [
            Disputes.DisputeState.Escalated,
            Disputes.DisputeState.ResolvedClient,
            Disputes.DisputeState.ResolvedProvider,
            Disputes.DisputeState.Expired
        ];
        for (uint256 i = 0; i < terminals.length; ++i) {
            (uint256 escrowId, uint256 id) = openAndFile(circuit(string.concat("illegal-", vm.toString(i))), DISPUTED);
            bringTo(escrowId, id, terminals[i]);
            Disputes.DisputeState s = terminals[i];
            bytes32 c = getDispute(id).circuitId;

            // resolve: only Open/Escalated are resolvable (provider outcome:
            // no escrow timing involved).
            if (s == Disputes.DisputeState.Escalated) {
                vm.prank(resolver);
                disputes.resolve(id, Disputes.DisputeState.ResolvedProvider);
                s = Disputes.DisputeState.ResolvedProvider;
            } else {
                vm.prank(resolver);
                vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__InvalidState.selector, id, s));
                disputes.resolve(id, Disputes.DisputeState.ResolvedClient);
            }

            // escalate: only Open is escalatable (client is always a party).
            vm.prank(client);
            vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__InvalidState.selector, id, s));
            disputes.escalate(id);

            // expire: only Open expires.
            vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__InvalidState.selector, id, s));
            disputes.expire(id);

            assertEq(uint8(getDispute(id).state), uint8(s));
            assertEq(disputes.openDisputeOfCircuit(c), 0);
        }
    }

    function test_unknown_dispute_reverts_on_every_lifecycle_entry_point() public {
        vm.prank(resolver);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__UnknownDispute.selector, 7));
        disputes.escalate(7);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__UnknownDispute.selector, 7));
        disputes.expire(7);
        vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__UnknownDispute.selector, 7));
        disputes.disputeDigest(7);
    }

    // ------------------------------------------------------------------
    // Pause scope
    // ------------------------------------------------------------------

    function test_pause_blocks_filing_but_never_the_lifecycle() public {
        // Three disputes are filed BEFORE the pause; the fresh circuit stays
        // unfilled to prove the pause blocks new filings only.
        (uint256 escrowId, uint256 id) = openAndFile(circuit("paused"), DISPUTED);
        (, uint256 id2) = openAndFile(circuit("paused-escalate"), DISPUTED);
        (uint256 escrow3, uint256 id3) = openAndFile(circuit("paused-expire"), DISPUTED);
        bytes32 fresh = circuit("paused-fresh");
        openEscrow(fresh);

        vm.prank(outsider);
        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        disputes.pause();
        vm.prank(owner);
        disputes.pause();
        assertTrue(disputes.paused());

        vm.prank(client);
        vm.expectRevert(Pausable.Pausable__EnforcedPause.selector);
        disputes.fileDispute(fresh, pExit, EVIDENCE, DISPUTED);
        assertEq(disputes.nextDisputeId(), id3 + 1, "no filing while paused");

        // Resolution, escalation and expiry keep working under pause.
        warpPastLockTimeout(escrowId);
        vm.prank(resolver);
        disputes.resolve(id, Disputes.DisputeState.ResolvedClient);
        assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.ResolvedClient));

        vm.warp(disputes.escalationEligibleAt(id2));
        vm.prank(client);
        disputes.escalate(id2);
        assertEq(uint8(getDispute(id2).state), uint8(Disputes.DisputeState.Escalated));

        vm.warp(disputes.expiryEligibleAt(id3));
        disputes.expire(id3);
        assertEq(uint8(getDispute(id3).state), uint8(Disputes.DisputeState.Expired));
        assertEq(escrow.remainingOf(escrow3), 0);

        vm.prank(owner);
        disputes.unpause();
        vm.prank(client);
        disputes.fileDispute(fresh, pExit, EVIDENCE, DISPUTED);
    }

    // ------------------------------------------------------------------
    // Reentrancy
    // ------------------------------------------------------------------

    function test_reentrancy_guard_blocks_reentry_during_refund() public {
        ReentrantClient attacker = new ReentrantClient(disputes, escrow);
        vm.label(address(attacker), "ReentrantClient");
        vm.deal(address(attacker), ESCROW_AMOUNT);
        bytes32 c = circuit("reentrancy");
        (uint256 escrowId, uint256 id) =
            attacker.lockAndFile{value: ESCROW_AMOUNT}(c, hops(), pExit, EVIDENCE, DISPUTED);
        warpPastLockTimeout(escrowId);
        uint256 attackerBefore = address(attacker).balance;

        vm.prank(resolver);
        disputes.resolve(id, Disputes.DisputeState.ResolvedClient);

        assertEq(attacker.reentryAttempts(), 1, "refund callback fired once");
        assertEq(attacker.expireError(), ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector);
        assertEq(attacker.resolveError(), ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector);
        assertEq(address(attacker).balance, attackerBefore + ESCROW_AMOUNT, "outer refund completed");
        Disputes.Dispute memory d = getDispute(id);
        assertEq(uint8(d.state), uint8(Disputes.DisputeState.ResolvedClient));
        assertEq(d.refundedWei, ESCROW_AMOUNT);

        // Outside the callback the same calls fail for the STATE reason,
        // proving the guard (not the body) blocked them during the callback.
        vm.prank(address(attacker));
        vm.expectRevert(
            abi.encodeWithSelector(Disputes.Disputes__InvalidState.selector, id, Disputes.DisputeState.ResolvedClient)
        );
        disputes.expire(id);
    }

    // ------------------------------------------------------------------
    // EIP-712
    // ------------------------------------------------------------------

    function test_eip712_dispute_digest_matches_offchain_computation() public {
        (, uint256 id) = openAndFile(circuit("digest"), DISPUTED);
        bytes32 domainTypehash =
            keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
        bytes32 domain = keccak256(
            abi.encode(domainTypehash, keccak256("StarsVPN-Disputes"), keccak256("1"), block.chainid, address(disputes))
        );
        assertEq(disputes.DOMAIN_SEPARATOR(), domain);
        bytes32 typehash = keccak256(
            "Dispute(uint256 disputeId,bytes32 circuitId,address client,address provider,uint256 amountWei,bytes32 evidenceHash)"
        );
        bytes32 structHash = keccak256(abi.encode(typehash, id, circuit("digest"), client, pExit, DISPUTED, EVIDENCE));
        assertEq(disputes.disputeDigest(id), keccak256(abi.encodePacked("\x19\x01", domain, structHash)));
    }

    // ------------------------------------------------------------------
    // Fuzz
    // ------------------------------------------------------------------

    /// @dev Bound fuzz over the disputed amount and the time elapsed since
    ///      filing: every branch of the timeout ladder (too early, escalatable,
    ///      expirable) is exercised against the real escrow.
    function testFuzz_lifecycle_timing_and_amounts(uint256 amountSeed, uint256 elapsedSeed) public {
        uint256 amount = boundAmount(amountSeed, 1, ESCROW_AMOUNT);
        uint256 elapsed = boundAmount(elapsedSeed, 0, 30 days);

        bytes32 c = circuit("fuzz");
        (uint256 escrowId, uint256 id) = openAndFile(c, amount);
        uint256 escalateAt = disputes.escalationEligibleAt(id);
        uint256 expireAt = disputes.expiryEligibleAt(id);
        assertLt(escalateAt, expireAt);
        vm.warp(filedAtOf(id) + elapsed);
        uint256 clientBefore = client.balance;

        if (elapsed < disputes.ESCALATION_DELAY()) {
            vm.prank(client);
            vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__TooEarly.selector, id, escalateAt));
            disputes.escalate(id);
            vm.expectRevert(abi.encodeWithSelector(Disputes.Disputes__TooEarly.selector, id, expireAt));
            disputes.expire(id);
            assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.Open));
            assertEq(disputes.openDisputeOfCircuit(c), id);
        } else if (elapsed < disputes.EXPIRY_DELAY()) {
            vm.prank(pExit); // the provider is a party and may escalate
            disputes.escalate(id);
            assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.Escalated));
            vm.expectRevert(
                abi.encodeWithSelector(Disputes.Disputes__InvalidState.selector, id, Disputes.DisputeState.Escalated)
            );
            disputes.expire(id);
            vm.prank(resolver);
            disputes.resolve(id, Disputes.DisputeState.ResolvedProvider);
            assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.ResolvedProvider));
            assertEq(client.balance, clientBefore, "provider outcome moves nothing");
            assertEq(escrow.remainingOf(escrowId), ESCROW_AMOUNT);
        } else {
            vm.prank(outsider);
            disputes.expire(id);
            assertEq(uint8(getDispute(id).state), uint8(Disputes.DisputeState.Expired));
            assertEq(client.balance, clientBefore + ESCROW_AMOUNT);
            assertEq(escrow.remainingOf(escrowId), 0);
            vm.prank(client);
            vm.expectRevert(
                abi.encodeWithSelector(Disputes.Disputes__InvalidState.selector, id, Disputes.DisputeState.Expired)
            );
            disputes.escalate(id);
        }

        Disputes.Dispute memory d = getDispute(id);
        assertEq(d.amountWei, amount);
        assertEq(d.evidenceHash, EVIDENCE);
        bool stillOpen = d.state == Disputes.DisputeState.Open;
        assertEq(disputes.openDisputeOfCircuit(c), stillOpen ? id : 0);
    }

    function testFuzz_amount_above_remainder_reverts(uint256 excess) public {
        uint256 extra = boundAmount(excess, 1, 1e30);
        bytes32 c = circuit("fuzz-over");
        openEscrow(c);
        vm.prank(client);
        vm.expectRevert(
            abi.encodeWithSelector(
                Disputes.Disputes__AmountOverRemaining.selector, c, ESCROW_AMOUNT + extra, ESCROW_AMOUNT
            )
        );
        disputes.fileDispute(c, pExit, EVIDENCE, ESCROW_AMOUNT + extra);
        assertEq(disputes.nextDisputeId(), 1);
    }
}
