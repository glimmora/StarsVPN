// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable2Step} from "../src/common/Ownable2Step.sol";
import {RewardsDistributor} from "../src/rewards/RewardsDistributor.sol";
import {Treasury} from "../src/treasury/Treasury.sol";

/**
 * @title Treasury tests — receive accounting, fee-share pull, timelock-lite
 *        withdrawals, conservation.
 * @notice forge-std unit suite for the treasury skeleton (status: PROPOSED —
 *         these tests validate skeleton behavior, nothing is deployed).
 * @dev Events are redeclared locally with the exact source signatures for
 *      vm.expectEmit assertions.
 * @dev ABI ADAPTATIONS (adapted to the source, docs/contracts/treasury.md):
 *      - The treasury exposes a payable `receive()` guarded by `nonReentrant`
 *        and NO payable fallback, so every deposit is sent with empty
 *        calldata. `vm.deal` is never used on the treasury itself: it would
 *        bypass receive() and desynchronize `totalDepositedWei` from the
 *        native balance (the deposit accounting IS the tested surface).
 *      - `withdrawals(uint256)` is the auto-generated getter and returns the
 *        whole struct as (to, amountWei, executableAfter, status), with
 *        `status` as uint8 (None=0, Queued=1, Executed=2, Canceled=3).
 *      - `cancelWithdrawal` reverts Treasury__AlreadyResolved for EVERY
 *        non-Queued id — including unknown (None) ids — not
 *        Treasury__NothingQueued.
 *      - `executeWithdrawal` marks the withdrawal Executed and emits the
 *        event BEFORE the external call; a failing transfer reverts the whole
 *        transaction, rolling the status back to Queued (proven in test 12).
 *      - `executeWithdrawal` and `claimFeeShare` are permissionless;
 *        `requestWithdrawal` and `cancelWithdrawal` are onlyOwner.
 *      - The fee-share e2e wires a fresh RewardsDistributor with this test
 *        contract as the settlement (the repo pattern for pranked
 *        creditBatch). ALL FOUR pool categories are wired because
 *        `_creditPool` fails closed on unwired categories even for zero
 *        shares; only CATEGORY_TREASURY points at the real treasury.
 *      - NO pause tests: the treasury skeleton has no pause surface.
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */

/// @dev Recipient that rejects every native transfer (no receive/fallback),
///      driving the Treasury__TransferFailed path of executeWithdrawal.
contract Rejector {}

contract TreasuryTest is Test {
    // Redeclared events (exact signatures) for vm.expectEmit assertions.
    event TreasuryDeposit(address indexed source, uint256 amountWei);
    event WithdrawalQueued(
        uint256 indexed withdrawalId, address indexed to, uint256 amountWei, uint256 executableAfter
    );
    event WithdrawalCanceled(uint256 indexed withdrawalId);
    event TreasuryWithdrawal(uint256 indexed withdrawalId, address indexed to, uint256 amountWei);
    event RewardsClaimed(address indexed account, uint256 amountWei);

    Treasury internal treasury;
    address internal owner;
    address internal payer;
    address internal recipient;
    address internal anyone;
    // Timestamp anchor kept in STORAGE: under via_ir, a local `block.timestamp`
    // read can be rematerialized after vm.warp calls, which would silently
    // shift every expectation below (see StarsSystemHandler's NatSpec note).
    uint256 internal t0Anchor;

    function setUp() public {
        owner = makeAddr("owner");
        treasury = new Treasury(owner);
        payer = makeAddr("payer");
        recipient = makeAddr("recipient");
        anyone = makeAddr("anyone");
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    /// @dev Deposits `amountWei` into the treasury strictly through receive()
    ///      so totalDepositedWei and the native balance stay in sync.
    function _deposit(address source, uint256 amountWei) internal {
        deal(source, amountWei);
        vm.prank(source);
        (bool ok,) = address(treasury).call{value: amountWei}("");
        assertTrue(ok, "deposit must succeed");
    }

    /// @dev Queues a withdrawal as the owner and returns the assigned id.
    function _queue(address to, uint256 amountWei) internal returns (uint256 withdrawalId) {
        withdrawalId = treasury.nextWithdrawalId();
        vm.prank(owner);
        treasury.requestWithdrawal(to, amountWei);
    }

    // ------------------------------------------------------------------
    // 1. Deposits (receive)
    // ------------------------------------------------------------------

    function test_receive_deposit_emits_and_accumulates() public {
        deal(payer, 10 ether);
        vm.expectEmit(true, true, true, true, address(treasury));
        emit TreasuryDeposit(payer, 10 ether);
        vm.prank(payer);
        (bool okFirst,) = address(treasury).call{value: 10 ether}("");
        assertTrue(okFirst, "first deposit must succeed");

        address payerTwo = makeAddr("payerTwo");
        deal(payerTwo, 4 ether);
        vm.expectEmit(true, true, true, true, address(treasury));
        emit TreasuryDeposit(payerTwo, 4 ether);
        vm.prank(payerTwo);
        (bool okSecond,) = address(treasury).call{value: 4 ether}("");
        assertTrue(okSecond, "second deposit must succeed");

        assertEq(treasury.totalDepositedWei(), 14 ether, "deposits accumulate");
        assertEq(treasury.balance(), 14 ether, "native balance matches the accounting");
    }

    // ------------------------------------------------------------------
    // 2-3. Fee-share pulls (permissionless claimFeeShare)
    // ------------------------------------------------------------------

    function test_claim_fee_share_pulls_treasury_balance_from_distributor() public {
        // Minimal fresh distributor wired like the launch script: the treasury
        // address IS the CATEGORY_TREASURY pool; the other three categories
        // must be wired too (_creditPool fails closed) and get dummy pools.
        // The test contract itself is the settlement so creditBatch is
        // drivable directly (repo pattern for pranked crediting).
        RewardsDistributor rewards = new RewardsDistributor(owner);
        vm.startPrank(owner);
        rewards.setSettlement(address(this));
        rewards.setPoolAddress(rewards.CATEGORY_TREASURY(), address(treasury));
        rewards.setPoolAddress(rewards.CATEGORY_VALIDATOR_REWARDS(), makeAddr("validatorPool"));
        rewards.setPoolAddress(rewards.CATEGORY_SECURITY_RESERVE(), makeAddr("securityPool"));
        rewards.setPoolAddress(rewards.CATEGORY_ECOSYSTEM(), makeAddr("ecosystemPool"));
        vm.stopPrank();

        // One settled batch: one provider session entry plus the treasury share.
        bytes32 batchId = keccak256("treasury-e2e-batch");
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = keccak256("treasury-e2e-session");
        uint8[] memory roleBits = new uint8[](1);
        roleBits[0] = 1;
        uint256[] memory providerAmounts = new uint256[](1);
        providerAmounts[0] = 1 ether;
        uint256 treasuryWei = 7 ether;

        rewards.creditBatch(batchId, makeAddr("provider"), sessionIds, roleBits, providerAmounts, treasuryWei, 0, 0, 0);
        assertEq(rewards.claimableOf(address(treasury)), treasuryWei, "treasury share booked");

        // Fund the distributor with exactly the treasury share. vm.deal is
        // safe here: the distributor keeps no total-deposits accounting, only
        // claimableOf balances.
        deal(address(rewards), treasuryWei);

        // Strict event order: the distributor's RewardsClaimed fires BEFORE
        // the treasury's TreasuryDeposit (the pull lands through receive()).
        vm.expectEmit(true, true, true, true, address(rewards));
        emit RewardsClaimed(address(treasury), treasuryWei);
        vm.expectEmit(true, true, true, true, address(treasury));
        emit TreasuryDeposit(address(rewards), treasuryWei);
        vm.prank(anyone); // claimFeeShare is permissionless
        treasury.claimFeeShare(address(rewards));

        assertEq(rewards.claimableOf(address(treasury)), 0, "claim decremented the booking");
        assertEq(address(rewards).balance, 0, "distributor drained");
        assertEq(treasury.balance(), treasuryWei, "treasury holds the fee share");
        assertEq(treasury.totalDepositedWei(), treasuryWei, "pull accounted as a deposit");
    }

    function test_claim_fee_share_reverts_on_zero_address() public {
        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__ZeroAddress.selector));
        vm.prank(anyone);
        treasury.claimFeeShare(address(0));
    }

    // ------------------------------------------------------------------
    // 4-6. Queuing (owner only)
    // ------------------------------------------------------------------

    function test_request_withdrawal_only_owner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotOwner.selector));
        vm.prank(anyone);
        treasury.requestWithdrawal(recipient, 1 ether);

        assertEq(treasury.nextWithdrawalId(), 1, "failed call must not consume an id");
    }

    function test_request_withdrawal_reverts_zero_address_and_zero_amount() public {
        vm.startPrank(owner);
        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__ZeroAddress.selector));
        treasury.requestWithdrawal(address(0), 1 ether);
        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__ZeroAmount.selector));
        treasury.requestWithdrawal(recipient, 0);
        vm.stopPrank();

        assertEq(treasury.nextWithdrawalId(), 1, "reverted calls must not consume ids");
    }

    function test_request_withdrawal_queues_with_delay_and_monotonic_ids() public {
        uint256 delay = treasury.WITHDRAWAL_DELAY();
        assertEq(delay, 2 days, "candidate delay");
        assertEq(treasury.nextWithdrawalId(), 1, "ids start at 1");

        t0Anchor = block.timestamp;
        vm.expectEmit(true, true, true, true, address(treasury));
        emit WithdrawalQueued(1, recipient, 3 ether, t0Anchor + delay);
        vm.prank(owner);
        treasury.requestWithdrawal(recipient, 3 ether);

        address recipientTwo = makeAddr("recipientTwo");
        vm.warp(t0Anchor + 100);
        vm.prank(owner);
        treasury.requestWithdrawal(recipientTwo, 5 ether);

        vm.warp(t0Anchor + 250);
        vm.prank(owner);
        treasury.requestWithdrawal(recipient, 1 ether);

        assertEq(treasury.nextWithdrawalId(), 4, "ids are monotonic");

        (address toOne, uint256 amountOne, uint256 executableOne, Treasury.WithdrawalStatus statusOne) =
            treasury.withdrawals(1);
        assertEq(toOne, recipient);
        assertEq(amountOne, 3 ether);
        assertEq(executableOne, t0Anchor + delay, "executableAfter anchors at queue time");
        assertEq(uint8(statusOne), uint8(Treasury.WithdrawalStatus.Queued));

        (address toTwo, uint256 amountTwo, uint256 executableTwo, Treasury.WithdrawalStatus statusTwo) =
            treasury.withdrawals(2);
        assertEq(toTwo, recipientTwo);
        assertEq(amountTwo, 5 ether);
        assertEq(executableTwo, t0Anchor + 100 + delay, "second id uses its own queue time");
        assertEq(uint8(statusTwo), uint8(Treasury.WithdrawalStatus.Queued));

        (address toThree, uint256 amountThree, uint256 executableThree, Treasury.WithdrawalStatus statusThree) =
            treasury.withdrawals(3);
        assertEq(toThree, recipient);
        assertEq(amountThree, 1 ether);
        assertEq(executableThree, t0Anchor + 250 + delay, "third id uses its own queue time");
        assertEq(uint8(statusThree), uint8(Treasury.WithdrawalStatus.Queued));
    }

    // ------------------------------------------------------------------
    // 7-10. Execution (permissionless, delay-gated)
    // ------------------------------------------------------------------

    function test_execute_withdrawal_reverts_before_delay() public {
        uint256 withdrawalId = _queue(recipient, 2 ether);
        (,, uint256 executableAfter,) = treasury.withdrawals(withdrawalId);
        assertGt(executableAfter, block.timestamp, "delay must be in the future");

        vm.warp(executableAfter - 1);
        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__TooEarly.selector, withdrawalId, executableAfter));
        vm.prank(anyone);
        treasury.executeWithdrawal(withdrawalId);

        // Untouched: still queued, nothing moved.
        (,,, Treasury.WithdrawalStatus status) = treasury.withdrawals(withdrawalId);
        assertEq(uint8(status), uint8(Treasury.WithdrawalStatus.Queued));
        assertEq(treasury.balance(), 0);
    }

    function test_execute_withdrawal_permissionless_at_boundary() public {
        _deposit(payer, 2 ether);
        uint256 withdrawalId = _queue(recipient, 2 ether);
        (,, uint256 executableAfter,) = treasury.withdrawals(withdrawalId);

        // The guard is `block.timestamp < executableAfter`: the exact boundary
        // second is executable.
        vm.warp(executableAfter);
        uint256 recipientBefore = recipient.balance;

        vm.expectEmit(true, true, true, true, address(treasury));
        emit TreasuryWithdrawal(withdrawalId, recipient, 2 ether);
        vm.prank(anyone); // execution is permissionless
        treasury.executeWithdrawal(withdrawalId);

        assertEq(recipient.balance, recipientBefore + 2 ether, "recipient paid");
        assertEq(treasury.balance(), 0, "treasury drained by the payout");
        (,,, Treasury.WithdrawalStatus status) = treasury.withdrawals(withdrawalId);
        assertEq(uint8(status), uint8(Treasury.WithdrawalStatus.Executed));
    }

    function test_execute_withdrawal_reverts_unknown_id() public {
        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__NothingQueued.selector, 999));
        vm.prank(anyone);
        treasury.executeWithdrawal(999);
    }

    function test_execute_withdrawal_reverts_already_resolved() public {
        _deposit(payer, 4 ether);
        uint256 executedId = _queue(recipient, 1 ether);
        uint256 canceledId = _queue(recipient, 1 ether);
        vm.warp(block.timestamp + treasury.WITHDRAWAL_DELAY());

        // Executed history is immutable: a second execute reverts.
        vm.prank(anyone);
        treasury.executeWithdrawal(executedId);
        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__AlreadyResolved.selector, executedId));
        vm.prank(anyone);
        treasury.executeWithdrawal(executedId);

        // A canceled withdrawal can no longer be executed.
        vm.prank(owner);
        treasury.cancelWithdrawal(canceledId);
        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__AlreadyResolved.selector, canceledId));
        vm.prank(anyone);
        treasury.executeWithdrawal(canceledId);

        assertEq(recipient.balance, 1 ether, "only the executed payout landed");
    }

    // ------------------------------------------------------------------
    // 11. Cancellation (owner only)
    // ------------------------------------------------------------------

    function test_cancel_withdrawal_only_owner_events_and_unknown() public {
        uint256 withdrawalId = _queue(recipient, 1 ether);

        // Cancellation is owner-only.
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotOwner.selector));
        vm.prank(anyone);
        treasury.cancelWithdrawal(withdrawalId);

        vm.expectEmit(true, true, true, true, address(treasury));
        emit WithdrawalCanceled(withdrawalId);
        vm.prank(owner);
        treasury.cancelWithdrawal(withdrawalId);
        (,,, Treasury.WithdrawalStatus status) = treasury.withdrawals(withdrawalId);
        assertEq(uint8(status), uint8(Treasury.WithdrawalStatus.Canceled));

        // Unknown (None) ids go through Treasury__AlreadyResolved — the same
        // guard as executed/canceled withdrawals (actual selector, not
        // Treasury__NothingQueued).
        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__AlreadyResolved.selector, 999));
        vm.prank(owner);
        treasury.cancelWithdrawal(999);

        // And an already-canceled id cannot be canceled twice.
        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__AlreadyResolved.selector, withdrawalId));
        vm.prank(owner);
        treasury.cancelWithdrawal(withdrawalId);
    }

    // ------------------------------------------------------------------
    // 12-13. Failed payouts
    // ------------------------------------------------------------------

    function test_execute_withdrawal_transfer_failed_rolls_back() public {
        Rejector rejector = new Rejector();
        _deposit(payer, 1 ether);
        uint256 withdrawalId = _queue(address(rejector), 1 ether);
        (,, uint256 executableAfter,) = treasury.withdrawals(withdrawalId);
        vm.warp(executableAfter);
        uint256 balanceBefore = treasury.balance();

        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__TransferFailed.selector));
        vm.prank(anyone);
        treasury.executeWithdrawal(withdrawalId);

        // The whole transaction reverted: the withdrawal is still Queued and
        // the funds never left the treasury.
        (,,, Treasury.WithdrawalStatus status) = treasury.withdrawals(withdrawalId);
        assertEq(uint8(status), uint8(Treasury.WithdrawalStatus.Queued), "status rolled back");
        assertEq(treasury.balance(), balanceBefore, "balance unchanged");
        assertEq(treasury.nextWithdrawalId(), withdrawalId + 1, "id allocation unchanged");
    }

    function test_execute_withdrawal_reverts_when_amount_exceeds_balance() public {
        // requestWithdrawal has no balance pre-check, so an overdrawn queue is
        // possible; the payout's low-level call fails and surfaces as
        // Treasury__TransferFailed.
        assertEq(treasury.balance(), 0, "precondition: empty treasury");
        uint256 withdrawalId = _queue(recipient, 5 ether);
        (,, uint256 executableAfter,) = treasury.withdrawals(withdrawalId);
        vm.warp(executableAfter);

        vm.expectRevert(abi.encodeWithSelector(Treasury.Treasury__TransferFailed.selector));
        vm.prank(anyone);
        treasury.executeWithdrawal(withdrawalId);

        (,,, Treasury.WithdrawalStatus status) = treasury.withdrawals(withdrawalId);
        assertEq(uint8(status), uint8(Treasury.WithdrawalStatus.Queued), "failed payout stays queued");
        assertEq(recipient.balance, 0);
    }

    // ------------------------------------------------------------------
    // 14. Conservation
    // ------------------------------------------------------------------

    function test_conservation_outflows_never_exceed_deposits() public {
        uint256 deposited = 10 ether;
        _deposit(payer, deposited);

        uint256 withdrawalId = _queue(recipient, deposited / 2);
        vm.warp(block.timestamp + treasury.WITHDRAWAL_DELAY());
        vm.prank(anyone);
        treasury.executeWithdrawal(withdrawalId);

        // Deposit accounting is immutable; the outflow is reconstructible
        // from the withdrawal events.
        assertEq(treasury.totalDepositedWei(), deposited, "deposit record unchanged");
        assertEq(treasury.balance(), deposited - deposited / 2, "balance equals deposits minus outflows");
        assertEq(recipient.balance, deposited / 2, "outflow reached the recipient");
    }
}
