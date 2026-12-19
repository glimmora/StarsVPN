// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IValidatorManager — ACP-99-shaped validator-set manager interface.
 *
 *         UPSTREAM DEPENDENCY HONESTY BANNER
 *         ----------------------------------
 *         This interface is a SHAPE ONLY — a minimal, ACP-99-styled silhouette
 *         of the upstream `icm-contracts` ValidatorManager (ACP-99,
 *         https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract).
 *         It is NOT upstream-verbatim code and MUST be pinned to the actual
 *         icm-contracts release before any deployment (docs/contracts/validator-manager.md
 *         §4.4/§4.5 checklist). Function names, parameter lists, units, and event
 *         semantics must all be re-verified against the pinned release; proceeding
 *         on an invented interface is forbidden (ADR-0004). No StarsVPN contract
 *         in this skeleton consumes this interface yet — it ships so the
 *         integration seam is explicit and honest.
 * @dev Status: PROPOSED (shape) · upstream contracts: UPSTREAM DEPENDENCY.
 *      Not audited. Not deployed. Never modified from upstream once pinned.
 */
interface IValidatorManager {
    /// @notice Membership window of a validator in the L1 set (upstream shape).
    struct ValidationPeriod {
        uint64 startTime;
        uint64 endTime;
    }

    /**
     * @notice Phase 1 of registration: record a pending registration on the L1
     *         (operator-supplied BLS key material and weight, upstream shape).
     */
    function initializeRegistration(
        uint64 registrationExpiry,
        bytes calldata blsPublicKey,
        uint64 weight,
        bytes calldata blsSignature
    ) external;

    /**
     * @notice Phase 2 of registration: verify the P-Chain Warp attestation and
     *         finalize membership. Returns the validation end time (upstream shape).
     */
    function completeRegistration(uint32 messageIndex, bytes calldata signedMessage) external returns (uint64 endTime);

    /**
     * @notice Phase 1 of removal: start removing a validator from the L1 set.
     */
    function initializeRemoval(address nodeID) external;

    /**
     * @notice Phase 2 of removal: verify the P-Chain Warp attestation and
     *         complete the removal.
     */
    function completeRemoval(uint32 messageIndex, bytes calldata signedMessage) external;

    /**
     * @notice Current validation period of a registered node (zero window if absent).
     */
    function getValidationPeriod(address nodeID) external view returns (ValidationPeriod memory);
}
