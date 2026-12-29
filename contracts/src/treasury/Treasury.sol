// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable2Step} from "../common/Ownable2Step.sol";
import {ReentrancyGuard} from "../common/ReentrancyGuard.sol";

/// @notice Minimal claim surface the RewardsDistributor exposes to pools.
interface IClaimableRewards {
    function claim() external;
}

/**
 * @title Treasury — genesis pool and fee-share custody with timelock-lite releases.
 * @notice Implements docs/contracts/treasury.md at skeleton depth. The treasury
 *         holds two inflows in native STV only: the CANDIDATE 15% genesis pool
 *         (3,150,000 STV — preloaded via the reproducible genesis build, NOT by
 *         this contract's constructor, which accepts no value) and the CANDIDATE
 *         7% fee share, which the RewardsDistributor books and the treasury
 *         pulls via claimFeeShare(). Every outflow is owner-queued with a
 *         timelock-lite delay (candidate) before it is executable, and the
 *         purpose/destination of every action is reconstructible from events.
 * @dev STANDING CONSERVATION INVARIANT (docs §4.6): treasury outflows <= genesis
 *      allocation + fee-share credits, at every block. Governance can never mint
 *      STV, break the 21,000,000 STV supply invariant, confiscate client escrow
 *      or provider rewards (different contracts), or rewrite executed history.
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract Treasury is Ownable2Step, ReentrancyGuard {
    // ------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------

    event TreasuryDeposit(address indexed source, uint256 amountWei);
    event WithdrawalQueued(
        uint256 indexed withdrawalId, address indexed to, uint256 amountWei, uint256 executableAfter
    );
    event WithdrawalCanceled(uint256 indexed withdrawalId);
    event TreasuryWithdrawal(uint256 indexed withdrawalId, address indexed to, uint256 amountWei);

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    error Treasury__ZeroAmount();
    error Treasury__ZeroAddress();
    error Treasury__NothingQueued(uint256 withdrawalId);
    error Treasury__AlreadyResolved(uint256 withdrawalId);
    error Treasury__TooEarly(uint256 withdrawalId, uint256 executableAfter);
    error Treasury__TransferFailed();

    // ------------------------------------------------------------------
    // Candidate constants
    // ------------------------------------------------------------------

    /// @notice CANDIDATE PARAMETER: timelock-lite delay between queuing a
    ///         withdrawal and executing it (docs/contracts/treasury.md §4.3 —
    ///         the observation window before any outflow).
    uint256 public constant WITHDRAWAL_DELAY = 2 days;

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------

    enum WithdrawalStatus {
        None,
        Queued,
        Executed,
        Canceled
    }

    struct QueuedWithdrawal {
        address to;
        uint256 amountWei;
        uint256 executableAfter;
        WithdrawalStatus status;
    }

    uint256 public nextWithdrawalId = 1;
    mapping(uint256 => QueuedWithdrawal) public withdrawals;
    /// @notice Total STV ever received by the treasury (deposits minus nothing;
    ///         outflows are reconstructible from the withdrawal events).
    uint256 public totalDepositedWei;

    // ------------------------------------------------------------------
    // Construction
    // ------------------------------------------------------------------

    /**
     * @notice Deploys the treasury with `initialOwner` as administrator. The
     *         constructor accepts NO value: the genesis pool is preloaded in
     *         the reproducible genesis build (docs/blockchain/genesis.md) and
     *         recorded in the deployment artifacts.
     */
    constructor(address initialOwner) Ownable2Step(initialOwner) {}

    /**
     * @notice Receives native STV (genesis preload, fee-share pulls, or any
     *         plain transfer) and records it. Emits TreasuryDeposit so every
     *         balance change is reconstructible from events alone.
     */
    receive() external payable nonReentrant {
        totalDepositedWei += msg.value;
        emit TreasuryDeposit(msg.sender, msg.value);
    }

    // ------------------------------------------------------------------
    // Fee-share pulls
    // ------------------------------------------------------------------

    /**
     * @notice Pulls the treasury's booked fee share from the RewardsDistributor
     *         (the treasury address is wired as the TREASURY pool there).
     *         Permissionless trigger: the STV can only land in this contract,
     *         so a wrong address wastes the caller's gas and moves nothing.
     * @param rewardsDistributor The canonical RewardsDistributor address.
     */
    function claimFeeShare(address rewardsDistributor) external {
        if (rewardsDistributor == address(0)) revert Treasury__ZeroAddress();
        IClaimableRewards(rewardsDistributor).claim();
    }

    // ------------------------------------------------------------------
    // Timelock-lite withdrawals
    // ------------------------------------------------------------------

    /**
     * @notice Queues a withdrawal (owner only): recipient, amount, and the
     *         earliest execution time are recorded and become public during the
     *         delay. Cancellation is possible until execution.
     */
    function requestWithdrawal(address to, uint256 amountWei) external onlyOwner {
        if (to == address(0)) revert Treasury__ZeroAddress();
        if (amountWei == 0) revert Treasury__ZeroAmount();
        uint256 withdrawalId = nextWithdrawalId;
        nextWithdrawalId = withdrawalId + 1;
        uint256 executableAfter = block.timestamp + WITHDRAWAL_DELAY;
        withdrawals[withdrawalId] = QueuedWithdrawal({
            to: to, amountWei: amountWei, executableAfter: executableAfter, status: WithdrawalStatus.Queued
        });
        emit WithdrawalQueued(withdrawalId, to, amountWei, executableAfter);
    }

    /**
     * @notice Cancels a queued withdrawal (owner only, inside the delay).
     *         Executed history is immutable — only Queued entries can be canceled.
     */
    function cancelWithdrawal(uint256 withdrawalId) external onlyOwner {
        QueuedWithdrawal storage w = withdrawals[withdrawalId];
        if (w.status != WithdrawalStatus.Queued) revert Treasury__AlreadyResolved(withdrawalId);
        w.status = WithdrawalStatus.Canceled;
        emit WithdrawalCanceled(withdrawalId);
    }

    /**
     * @notice Executes a queued withdrawal once the delay has passed.
     *         Permissionless execution (deterministic once unlock time arrives;
     *         the multisig already fixed recipient and amount) — a stuck queue
     *         cannot strand funds.
     */
    function executeWithdrawal(uint256 withdrawalId) external nonReentrant {
        QueuedWithdrawal storage w = withdrawals[withdrawalId];
        if (w.status == WithdrawalStatus.None) revert Treasury__NothingQueued(withdrawalId);
        if (w.status != WithdrawalStatus.Queued) revert Treasury__AlreadyResolved(withdrawalId);
        if (block.timestamp < w.executableAfter) revert Treasury__TooEarly(withdrawalId, w.executableAfter);
        w.status = WithdrawalStatus.Executed;
        emit TreasuryWithdrawal(withdrawalId, w.to, w.amountWei);
        (bool success,) = w.to.call{value: w.amountWei}("");
        if (!success) revert Treasury__TransferFailed();
    }

    // ------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------

    /// @notice Current treasury balance (native STV), reconstructible from events.
    function balance() external view returns (uint256) {
        return address(this).balance;
    }
}
