// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title Ownable2Step — two-step ownership transfer, no dependencies.
 * @notice Ownership is a single address (the launch multisig at deployment,
 *         per SPEC-CANON.md §10). Transfers are two-step: the owner proposes a
 *         pending owner; the pending owner must accept or may explicitly reject.
 *         A pending proposal can be replaced by a newer one until accepted.
 * @dev Self-contained replacement for OpenZeppelin's Ownable2Step: no external
 *      imports, custom errors, events for every state change.
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract Ownable2Step {
    /// @notice Current owner (launch multisig after handover).
    address public owner;
    /// @notice Pending owner awaiting acceptOwnership()/rejectOwnership().
    address public pendingOwner;

    event OwnershipTransferStarted(address indexed currentOwner, address indexed newPendingOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferRejected(address indexed rejectedPendingOwner);

    error Ownable2Step__ZeroAddress();
    error Ownable2Step__NotOwner();
    error Ownable2Step__NotPendingOwner();

    /**
     * @notice Sets the initial owner (the deploy script passes the launch
     *         multisig, or the deployer EOA that hands over during launch wiring).
     * @param initialOwner Cannot be the zero address.
     */
    constructor(address initialOwner) {
        if (initialOwner == address(0)) revert Ownable2Step__ZeroAddress();
        owner = initialOwner;
        emit OwnershipTransferred(address(0), initialOwner);
    }

    /// @notice Requires the caller to be the current owner.
    modifier onlyOwner() {
        if (msg.sender != owner) revert Ownable2Step__NotOwner();
        _;
    }

    /**
     * @notice Begins a two-step transfer of ownership to `newOwner`.
     * @dev Replaces any previous pending proposal. The new owner is not active
     *      until it calls acceptOwnership().
     */
    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert Ownable2Step__ZeroAddress();
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(owner, newOwner);
    }

    /**
     * @notice Accepts ownership. Callable only by the pending owner; makes it
     *         the active owner immediately.
     */
    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert Ownable2Step__NotPendingOwner();
        address previousOwner = owner;
        owner = msg.sender;
        pendingOwner = address(0);
        emit OwnershipTransferred(previousOwner, msg.sender);
    }

    /**
     * @notice Rejects a pending ownership transfer. Callable only by the
     *         pending owner; clears the proposal and leaves the owner unchanged.
     */
    function rejectOwnership() external {
        if (msg.sender != pendingOwner) revert Ownable2Step__NotPendingOwner();
        address rejected = pendingOwner;
        pendingOwner = address(0);
        emit OwnershipTransferRejected(rejected);
    }
}
