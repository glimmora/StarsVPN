// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable2Step} from "./Ownable2Step.sol";

/**
 * @title Pausable — emergency pause with owner-guarded switch.
 * @notice pause()/unpause() are callable only by the owner (the launch multisig
 *         = guardian at launch, docs/contracts/governance.md §4.5). Consumers
 *         gate new activity with `whenNotPaused`. Policy rule (candidate,
 *         docs/contracts/security.md §4.5): permissionless refund paths and
 *         pull-based reward claims are NEVER pausable — only session-facing
 *         entry points (new escrow locks, activation, new batch submission and
 *         finalization) carry the modifier in this codebase.
 * @dev Intended usage: the multisig records the pause intent in StarsGovernor
 *      (scoped, auto-lapsing) and enforces it by calling pause() here. Both
 *      actions are part of the documented emergency procedure; a pause can
 *      never move funds or change parameters.
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract Pausable is Ownable2Step {
    bool private _paused;

    event Paused(address indexed account);
    event Unpaused(address indexed account);

    error Pausable__EnforcedPause();
    error Pausable__ExpectedPause();

    /**
     * @notice Forwards the initial owner to Ownable2Step so inheriting contracts
     *         can pass the launch multisig through `Pausable(initialOwner)`.
     */
    constructor(address initialOwner) Ownable2Step(initialOwner) {}

    /**
     * @notice Pauses the contract (owner only). Idempotent attempts revert.
     * @dev Emits Paused(msg.sender). Refunds, claims, and settlement marks stay
     *      available by design even while paused.
     */
    function pause() external onlyOwner {
        if (_paused) revert Pausable__EnforcedPause();
        _paused = true;
        emit Paused(msg.sender);
    }

    /**
     * @notice Unpauses the contract (owner only). Unpausing an unpaused contract reverts.
     */
    function unpause() external onlyOwner {
        if (!_paused) revert Pausable__ExpectedPause();
        _paused = false;
        emit Unpaused(msg.sender);
    }

    /// @notice True while the contract is paused.
    function paused() public view returns (bool) {
        return _paused;
    }

    /// @notice Reverts while paused.
    modifier whenNotPaused() {
        if (_paused) revert Pausable__EnforcedPause();
        _;
    }
}
