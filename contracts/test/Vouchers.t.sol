// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable2Step} from "../src/common/Ownable2Step.sol";
import {EscrowVault} from "../src/payments/EscrowVault.sol";
import {Vouchers} from "../src/payments/Vouchers.sol";

/**
 * @title Vouchers tests — launch wiring, settlement gate, chain rules, cap bool.
 * @notice forge-std unit suite for contracts/src/payments/Vouchers.sol against
 *         docs/contracts/micropayments.md (status: PROPOSED — these tests
 *         validate skeleton behavior, nothing is deployed). STANDALONE setup:
 *         only the two contracts under test are deployed (no StarsFixture), a
 *         bare authorized address stands in for Settlement (recordVoucher
 *         checks `msg.sender == settlement`, so a makeAddr mock is sufficient
 *         and keeps this suite immune to Settlement changes), and sessions are
 *         opened directly on EscrowVault. Suite scope:
 *         - construction-fixed escrow binding and the one-time Settlement
 *           wiring (SettlementWired, Vouchers__SettlementAlreadyWired,
 *           Vouchers__WiringZeroAddress, Ownable2Step__NotOwner);
 *         - the onlySettlement gate on recordVoucher (Vouchers__NotSettlement);
 *         - the per-(sessionId, provider) chain rules of recordVoucher:
 *           strictly increasing nonce, non-decreasing cumulative amount
 *           (REPLACEMENT, never addition — micropayments.md §4.3), expiry
 *           boundary incl. the inclusive `expiry == block.timestamp` edge
 *           (§4.4), the check precedence nonce -> amount -> expiry, and chain
 *           isolation per session and provider (§4.4 session binding);
 *         - the escrow cap returned as a BOOL, never a revert (§4.6): the
 *           over-cap policy belongs to Settlement (Settlement__VoucherOverCap),
 *           so the over-cap voucher is still recorded and still emits.
 * @dev Fresh instances are owned by the test contract, so the wiring setters
 *      are called directly (msg.sender == owner); every recordVoucher call is
 *      pranked to the wired settlementMock — the only caller that can ever
 *      write vouchers.
 * @dev Run with `forge test --match-contract VouchersTest -vvv`.
 */
contract VouchersTest is Test {
    // Redeclared events (exact signatures) for vm.expectEmit assertions.
    event VoucherAuthorized(bytes32 indexed sessionId, address indexed provider, uint256 nonce, uint256 cumulativeAmountWei);
    event SettlementWired(address indexed settlement);

    // ------------------------------------------------------------------
    // Constants
    // ------------------------------------------------------------------

    /// @notice Default session (circuit hash) the record tests write against.
    bytes32 internal constant SESSION = keccak256("vouchers-test-session");
    /// @notice Quote hash bound at escrow lock time by _openSession().
    bytes32 internal constant QUOTE_HASH = keccak256("vouchers-test-quote-hash");
    /// @notice Default escrow funding per opened session.
    uint256 internal constant SESSION_FUND = 1 ether;
    /// @notice Default cumulative voucher amount (fits the 1-ether session).
    uint256 internal constant AMOUNT = 0.4 ether;

    // ------------------------------------------------------------------
    // Deployed system (standalone: exactly the two contracts under test)
    // ------------------------------------------------------------------

    EscrowVault internal escrow;
    Vouchers internal vouchers;

    // ------------------------------------------------------------------
    // Actors
    // ------------------------------------------------------------------

    /// @notice Escrow-locking client (would-be voucher signer).
    address internal client;
    /// @notice Bare authorized caller standing in for the Settlement contract.
    address internal settlementMock;
    /// @notice Unprivileged address for negative tests.
    address internal outsider;
    /// @notice Circuit hops, in order [entry, middle, exit].
    address internal pEntry;
    address internal pMiddle;
    address internal pExit;

    // ------------------------------------------------------------------
    // Setup
    // ------------------------------------------------------------------

    function setUp() public {
        // The test contract is the launch owner of both fresh instances, so
        // every onlyOwner wiring setter is callable directly (no prank).
        escrow = new EscrowVault(address(this));
        vouchers = new Vouchers(address(this), address(escrow));

        settlementMock = makeAddr("settlementMock");
        vouchers.setSettlement(settlementMock); // bare address is sufficient

        client = makeAddr("client");
        deal(client, 100 ether);
        outsider = makeAddr("outsider");
        pEntry = makeAddr("pEntry");
        pMiddle = makeAddr("pMiddle");
        pExit = makeAddr("pExit");

        vm.label(client, "client");
        vm.label(settlementMock, "settlementMock");
        vm.label(outsider, "outsider");
        vm.label(pEntry, "pEntry");
        vm.label(pMiddle, "pMiddle");
        vm.label(pExit, "pExit");
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    /**
     * @notice Locks `amountWei` escrow for `circuitHash` as `client` over the
     *         fixed hop set [pEntry, pMiddle, pExit] and activates it, so the
     *         session remainder equals amountWei and caps are meaningful.
     * @return escrowId Id of the funded, Active escrow.
     */
    function _openSession(bytes32 circuitHash, uint256 amountWei) internal returns (uint256 escrowId) {
        address[3] memory hops = [pEntry, pMiddle, pExit];
        vm.startPrank(client);
        escrowId = escrow.lockEscrow{value: amountWei}(circuitHash, QUOTE_HASH, hops);
        escrow.activate(escrowId);
        vm.stopPrank();
    }

    /**
     * @notice Records a voucher as the wired Settlement contract.
     * @dev recordVoucher is onlySettlement; the prank mirrors the real caller.
     */
    function _record(bytes32 sessionId, address provider, uint256 nonce, uint256 amount, uint256 expiry)
        internal
        returns (bool withinCap)
    {
        vm.prank(settlementMock);
        withinCap = vouchers.recordVoucher(sessionId, provider, nonce, amount, expiry);
    }

    /// @notice Asserts the full recorded voucher tuple for (sessionId, provider).
    function _assertVoucher(bytes32 sessionId, address provider, uint256 nonce, uint256 amount, uint256 expiry)
        internal
        view
    {
        (uint256 recordedNonce, uint256 recordedAmount, uint256 recordedExpiry) =
            vouchers.getVoucher(sessionId, provider);
        assertEq(recordedNonce, nonce, "recorded nonce");
        assertEq(recordedAmount, amount, "recorded cumulative amount");
        assertEq(recordedExpiry, expiry, "recorded expiry");
    }

    // ------------------------------------------------------------------
    // Construction
    // ------------------------------------------------------------------

    function test_constructor_reverts_on_zero_escrow() public {
        // The derived-constructor escrow check rejects the zero address before
        // any state is built.
        vm.expectRevert(Vouchers.Vouchers__WiringZeroAddress.selector);
        new Vouchers(address(this), address(0));

        // A healthy deployment binds the escrow permanently (immutable).
        Vouchers fresh = new Vouchers(address(this), address(escrow));
        assertEq(address(fresh.escrow()), address(escrow), "escrow bound at construction");
    }

    // ------------------------------------------------------------------
    // setSettlement (one-time launch wiring)
    // ------------------------------------------------------------------

    function test_set_settlement_wires_once_and_emits() public {
        Vouchers fresh = new Vouchers(address(this), address(escrow));
        assertEq(fresh.settlement(), address(0), "unwired at construction");

        // The owner (this test contract) wires the launch caller exactly once.
        vm.expectEmit(true, true, true, true, address(fresh));
        emit SettlementWired(settlementMock);
        fresh.setSettlement(settlementMock);

        assertEq(fresh.settlement(), settlementMock, "settlement recorded");
    }

    function test_set_settlement_reverts() public {
        // Re-wire: the fixture instance is already wired in setUp, and the
        // wiring is immutable for the deployment's lifetime.
        address another = makeAddr("anotherSettlement");
        vm.expectRevert(Vouchers.Vouchers__SettlementAlreadyWired.selector);
        vouchers.setSettlement(another);
        assertEq(vouchers.settlement(), settlementMock, "wiring immutable");

        // Zero address: rejected on a fresh instance, which stays unwired.
        Vouchers fresh = new Vouchers(address(this), address(escrow));
        vm.expectRevert(Vouchers.Vouchers__WiringZeroAddress.selector);
        fresh.setSettlement(address(0));
        assertEq(fresh.settlement(), address(0), "zero address wired nothing");

        // Non-owner: the onlyOwner gate speaks first (no owner backdoor here).
        vm.expectRevert(Ownable2Step.Ownable2Step__NotOwner.selector);
        vm.prank(outsider);
        fresh.setSettlement(settlementMock);
        assertEq(fresh.settlement(), address(0), "non-owner wired nothing");
    }

    // ------------------------------------------------------------------
    // recordVoucher — caller gate
    // ------------------------------------------------------------------

    function test_record_reverts_not_settlement() public {
        _openSession(SESSION, SESSION_FUND);
        uint256 expiry = block.timestamp + 1 days;

        // A random address is not the wired settlement.
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__NotSettlement.selector, outsider));
        vm.prank(outsider);
        vouchers.recordVoucher(SESSION, pExit, 1, AMOUNT, expiry);

        // The owner has no backdoor either (only the wired caller records).
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__NotSettlement.selector, address(this)));
        vouchers.recordVoucher(SESSION, pExit, 1, AMOUNT, expiry);

        // The client (voucher signer) records nothing on-chain by design —
        // the happy path has ZERO on-chain voucher transactions (§4.7).
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__NotSettlement.selector, client));
        vm.prank(client);
        vouchers.recordVoucher(SESSION, pExit, 1, AMOUNT, expiry);

        _assertVoucher(SESSION, pExit, 0, 0, 0);
    }

    // ------------------------------------------------------------------
    // recordVoucher — happy path, cap bool, chain rules
    // ------------------------------------------------------------------

    function test_record_happy_path_emits_updates_state_and_within_cap() public {
        _openSession(SESSION, SESSION_FUND);
        uint256 expiry = block.timestamp + 1 days;
        _assertVoucher(SESSION, pExit, 0, 0, 0); // fresh chain

        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SESSION, pExit, 1, AMOUNT);
        assertTrue(_record(SESSION, pExit, 1, AMOUNT, expiry), "0.4 ether fits the 1-ether remainder");

        // getVoucher returns the full recorded tuple.
        _assertVoucher(SESSION, pExit, 1, AMOUNT, expiry);

        // Monotonic means NON-DECREASING: an equal amount with a higher nonce
        // is accepted (replacement, never addition — micropayments.md §4.3).
        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SESSION, pExit, 2, AMOUNT);
        assertTrue(_record(SESSION, pExit, 2, AMOUNT, expiry), "equal amount accepted");
        _assertVoucher(SESSION, pExit, 2, AMOUNT, expiry);
    }

    function test_record_cap_boundary_is_inclusive_bool_not_revert() public {
        _openSession(SESSION, SESSION_FUND);
        uint256 expiry = block.timestamp + 1 days;
        assertEq(escrow.remainingOfSession(SESSION), SESSION_FUND, "fresh session remainder");

        // Boundary: exactly the escrow remainder is within cap.
        assertTrue(_record(SESSION, pExit, 1, SESSION_FUND, expiry), "amount == remainder is within cap");

        // One wei above the remainder returns false — the cap is a BOOL for
        // Settlement to enforce (Settlement__VoucherOverCap), never a revert.
        assertFalse(_record(SESSION, pExit, 2, SESSION_FUND + 1, expiry), "remainder + 1 wei is over cap");

        // Unknown session: remainingOfSession is 0, so only a zero amount fits.
        bytes32 unknownSession = keccak256("vouchers-unknown-session");
        assertTrue(_record(unknownSession, pExit, 1, 0, expiry), "zero amount fits a zero remainder");
        assertFalse(_record(unknownSession, pExit, 2, 1, expiry), "1 wei exceeds a zero remainder");
    }

    function test_record_over_cap_records_state_but_returns_false() public {
        _openSession(SESSION, SESSION_FUND);
        uint256 expiry = block.timestamp + 1 days;

        // Over-cap vouchers are still recorded and still emit — Settlement
        // decides the over-cap policy and reverts on its own side.
        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SESSION, pExit, 1, 2 ether);
        assertFalse(_record(SESSION, pExit, 1, 2 ether, expiry), "over-cap returns false");

        // State persists: the recorder never enforces the cap itself.
        _assertVoucher(SESSION, pExit, 1, 2 ether, expiry);
        assertEq(escrow.remainingOfSession(SESSION), SESSION_FUND, "escrow untouched by the recorder");
    }

    function test_record_nonce_chain_strictly_increasing() public {
        _openSession(SESSION, SESSION_FUND);
        uint256 expiry = block.timestamp + 1 days;

        // 1 -> 2 -> 3, each write emitting the exact (sessionId, provider,
        // nonce, cumulativeAmountWei) tuple.
        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SESSION, pExit, 1, 0.2 ether);
        assertTrue(_record(SESSION, pExit, 1, 0.2 ether, expiry));

        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SESSION, pExit, 2, 0.5 ether);
        assertTrue(_record(SESSION, pExit, 2, 0.5 ether, expiry));

        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SESSION, pExit, 3, SESSION_FUND);
        assertTrue(_record(SESSION, pExit, 3, SESSION_FUND, expiry));

        _assertVoucher(SESSION, pExit, 3, SESSION_FUND, expiry);
    }

    function test_record_reverts_stale_nonce() public {
        _openSession(SESSION, SESSION_FUND);
        uint256 expiry = block.timestamp + 1 days;

        // Fresh chain: the current nonce is 0, so nonce 0 (<= current) is
        // stale with (staleNonce, currentNonce) == (0, 0).
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, 0, 0));
        _record(SESSION, pExit, 0, AMOUNT, expiry);
        _assertVoucher(SESSION, pExit, 0, 0, 0);

        assertTrue(_record(SESSION, pExit, 1, AMOUNT, expiry));

        // The recorded nonce itself is stale on replay: (1, 1).
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, 1, 1));
        _record(SESSION, pExit, 1, AMOUNT, expiry);

        // ...and so is any lower nonce (replay / reorder): (0, 1).
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, 0, 1));
        _record(SESSION, pExit, 0, AMOUNT, expiry);

        _assertVoucher(SESSION, pExit, 1, AMOUNT, expiry);
    }

    function test_record_reverts_amount_not_monotonic() public {
        _openSession(SESSION, SESSION_FUND);
        uint256 expiry = block.timestamp + 1 days;
        assertTrue(_record(SESSION, pExit, 1, AMOUNT, expiry));

        // A fresh nonce cannot lower the running cumulative total — not even
        // by one wei (revocation is session teardown and refund timeout,
        // never a voucher, micropayments.md §4.3).
        vm.expectRevert(
            abi.encodeWithSelector(
                Vouchers.Vouchers__AmountNotMonotonic.selector, SESSION, pExit, AMOUNT - 1, AMOUNT
            )
        );
        _record(SESSION, pExit, 2, AMOUNT - 1, expiry);
        _assertVoucher(SESSION, pExit, 1, AMOUNT, expiry);
    }

    function test_record_reverts_voucher_expired_with_inclusive_boundary() public {
        _openSession(SESSION, SESSION_FUND);
        uint256 deadExpiry = block.timestamp - 1;

        // Dead by one second: the check is `expiry < block.timestamp`.
        vm.expectRevert(
            abi.encodeWithSelector(
                Vouchers.Vouchers__VoucherExpired.selector, SESSION, deadExpiry, block.timestamp
            )
        );
        _record(SESSION, pExit, 1, AMOUNT, deadExpiry);
        _assertVoucher(SESSION, pExit, 0, 0, 0);

        // Inclusive boundary: expiry == block.timestamp is still accepted.
        assertTrue(_record(SESSION, pExit, 1, AMOUNT, block.timestamp), "boundary expiry accepted");
        _assertVoucher(SESSION, pExit, 1, AMOUNT, block.timestamp);
    }

    function test_record_error_precedence_stale_nonce_first() public {
        _openSession(SESSION, SESSION_FUND);
        uint256 liveExpiry = block.timestamp + 1 days;
        uint256 deadExpiry = block.timestamp - 1;
        assertTrue(_record(SESSION, pExit, 3, 0.5 ether, liveExpiry));

        // Source order is nonce -> amount -> expiry. A voucher violating all
        // three reverts with the stale nonce first.
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, 3, 3));
        _record(SESSION, pExit, 3, 0.4 ether, deadExpiry);

        // Fresh nonce + lower amount + dead expiry: the amount gate speaks
        // before the expiry gate.
        vm.expectRevert(
            abi.encodeWithSelector(
                Vouchers.Vouchers__AmountNotMonotonic.selector, SESSION, pExit, 0.4 ether, 0.5 ether
            )
        );
        _record(SESSION, pExit, 4, 0.4 ether, deadExpiry);

        // Fresh nonce + non-decreasing amount + dead expiry: the expiry is
        // the last gate.
        vm.expectRevert(
            abi.encodeWithSelector(
                Vouchers.Vouchers__VoucherExpired.selector, SESSION, deadExpiry, block.timestamp
            )
        );
        _record(SESSION, pExit, 4, 0.5 ether, deadExpiry);

        // Every rejected attempt left the recorded voucher untouched.
        _assertVoucher(SESSION, pExit, 3, 0.5 ether, liveExpiry);
    }

    function test_record_chains_isolated_per_session_and_provider() public {
        bytes32 session1 = keccak256("vouchers-isolation-session-1");
        bytes32 session2 = keccak256("vouchers-isolation-session-2");
        _openSession(session1, SESSION_FUND);
        _openSession(session2, SESSION_FUND);
        uint256 expiry = block.timestamp + 1 days;

        // Seed three chains with deliberately "conflicting" counters: a lower
        // nonce/amount on a sibling chain is still fresh there.
        assertTrue(_record(session1, pExit, 5, 0.5 ether, expiry));
        assertTrue(_record(session1, pMiddle, 1, 0.1 ether, expiry)); // same session, other provider
        assertTrue(_record(session2, pExit, 1, 0.1 ether, expiry)); // other session, same provider
        _assertVoucher(session1, pExit, 5, 0.5 ether, expiry);
        _assertVoucher(session1, pMiddle, 1, 0.1 ether, expiry);
        _assertVoucher(session2, pExit, 1, 0.1 ether, expiry);

        // The replay of (session1, pExit) is stale on its own chain only.
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, session1, pExit, 5, 5));
        _record(session1, pExit, 5, 0.5 ether, expiry);

        // ...while the sibling chains keep advancing on their own counters.
        assertTrue(_record(session1, pMiddle, 2, 0.1 ether, expiry));
        assertTrue(_record(session2, pExit, 2, 0.2 ether, expiry));

        // Each write touched exactly one chain.
        _assertVoucher(session1, pExit, 5, 0.5 ether, expiry);
        _assertVoucher(session1, pMiddle, 2, 0.1 ether, expiry);
        _assertVoucher(session2, pExit, 2, 0.2 ether, expiry);
    }

    // ------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------

    function test_get_voucher_returns_zero_record_for_unknown() public {
        bytes32 unknownSession = keccak256("vouchers-unknown-session");

        // Unknown session, unknown provider: the zero record.
        (uint256 nonce, uint256 amount, uint256 expiry) = vouchers.getVoucher(unknownSession, pExit);
        assertEq(nonce, 0, "unknown chain nonce");
        assertEq(amount, 0, "unknown chain cumulative amount");
        assertEq(expiry, 0, "unknown chain expiry");

        // The public mapping getter agrees with getVoucher.
        (nonce, amount, expiry) = vouchers.voucherOf(unknownSession, pExit);
        assertEq(nonce, 0, "voucherOf nonce");
        assertEq(amount, 0, "voucherOf cumulative amount");
        assertEq(expiry, 0, "voucherOf expiry");

        // A known session does not leak a record to an untouched provider.
        _openSession(SESSION, SESSION_FUND);
        assertTrue(_record(SESSION, pExit, 1, AMOUNT, block.timestamp + 1 days));
        (nonce, amount, expiry) = vouchers.getVoucher(SESSION, pMiddle);
        assertEq(nonce, 0, "untouched provider nonce");
        assertEq(amount, 0, "untouched provider cumulative amount");
        assertEq(expiry, 0, "untouched provider expiry");
    }
}
