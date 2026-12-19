// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title ReentrancyGuard — standard single-guard reentrancy protection.
 * @notice Applies to value-moving externals (escrow, staking, settlement,
 *         rewards — docs/contracts/overview.md §4.4). The guard is per-contract:
 *         it blocks re-entry into the guarded contract, not cross-contract calls.
 * @dev Self-contained; no external dependencies, no assembly.
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract ReentrancyGuard {
    uint256 private constant NOT_ENTERED = 1;
    uint256 private constant ENTERED = 2;

    error ReentrancyGuard__ReentrantCall();

    uint256 private _status;

    constructor() {
        _status = NOT_ENTERED;
    }

    /// @notice Prevents contract re-entry while a guarded function executes.
    modifier nonReentrant() {
        if (_status == ENTERED) revert ReentrancyGuard__ReentrantCall();
        _status = ENTERED;
        _;
        _status = NOT_ENTERED;
    }
}
