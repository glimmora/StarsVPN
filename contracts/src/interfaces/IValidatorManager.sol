// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IValidatorManager — mirror of the upstream ACP-99 validator-manager surface.
 *
 *         UPSTREAM DEPENDENCY HONESTY BANNER
 *         ----------------------------------
 *         This interface mirrors the public surface of upstream `icm-contracts`
 *         `IACP99Manager` (plus the concrete manager's own views) at tag
 *         `validator-manager-v2.1.0` (commit 4d5ab0b6dbc653770cfe9709878c9406eb28b71c),
 *         as verified in docs/validators/acp-99-integration.md §6 (gap table;
 *         facts in §2/§3). It is NOT verbatim upstream code and MUST be
 *         re-verified against the pinned release before deployment; the
 *         deployment-pinning checklist lives in docs/contracts/validator-manager.md
 *         §4.4/§4.5 (verbatim use, no forks, no patched copies). No StarsVPN
 *         contract consumes this interface yet — it ships so the integration
 *         seam matches the verified upstream names instead of the previously
 *         removed shape-only silhouette (acp-99-integration.md §6).
 *
 *         Details the research doc does NOT verify, filled from the pinned tag
 *         (checked 2026-12-25) and still owed re-verification at pin time:
 *         - Event argument shapes and order: the doc (§2) verifies the seven
 *           event NAMES only. The argument lists below were taken from the
 *           tag's `IACP99Manager.sol` — e.g. `RegisteredInitialValidator`
 *           carries `bytes20 indexed nodeID` and `bytes32 indexed subnetID`;
 *           `CompletedValidatorRegistration` carries `uint64 weight` (not an
 *           end time); the initiate/removal/weight events carry Warp
 *           message-ID fields. Every topic and data field must be re-checked
 *           against the pinned release before any indexer consumes them.
 *         - `ConversionData.initialValidators` element type: the doc lists the
 *           field name only; the tag types it as `InitialValidator[]`
 *           (`nodeID`, `blsPublicKey`, `weight`).
 *         - Scope: upstream's concrete-manager interface additionally exposes
 *           `initiateValidatorRegistration`, `initiateValidatorRemoval`,
 *           `initiateValidatorWeightUpdate`, `resendRegisterValidatorMessage`,
 *           `resendValidatorRemovalMessage`, and `migrateFromV1`. Per the doc
 *           (§2/§3) the `_initiate*` hooks are internal and their external
 *           wrappers belong to the staking/PoA-manager layer, so this mirror
 *           ships only the doc-verified surface enumerated below.
 * @dev Status: PROPOSED (doc-verified upstream-surface mirror) · upstream
 *      contracts: UPSTREAM DEPENDENCY. Not audited. Not deployed. Never
 *      modified from upstream once pinned.
 */
interface IValidatorManager {
    /// @notice L1 validator lifecycle states (acp-99-integration.md §2).
    enum ValidatorStatus {
        Unknown,
        PendingAdded,
        Active,
        PendingRemoved,
        Completed,
        Invalidated
    }

    /// @notice An initial validator named in the subnet-to-L1 conversion data.
    struct InitialValidator {
        bytes nodeID;
        bytes blsPublicKey;
        uint64 weight;
    }

    /// @notice Owner of a validator's P-Chain balance and disable rights (§2).
    struct PChainOwner {
        uint32 threshold;
        address[] addresses;
    }

    /// @notice Conversion data pre-imaged by the P-Chain and consumed by the
    ///         manager at L1 initialization (§2, §5).
    struct ConversionData {
        bytes32 subnetID;
        bytes32 validatorManagerBlockchainID;
        address validatorManagerAddress;
        InitialValidator[] initialValidators;
    }

    /// @notice Active state of an L1 validator, keyed by `validationID` (§2).
    struct Validator {
        ValidatorStatus status;
        bytes nodeID;
        uint64 startingWeight;
        uint64 sentNonce;
        uint64 receivedNonce;
        uint64 weight;
        uint64 startTime;
        uint64 endTime;
    }

    /// @notice An initial validator was registered during set initialization.
    event RegisteredInitialValidator(
        bytes32 indexed validationID, bytes20 indexed nodeID, bytes32 indexed subnetID, uint64 weight
    );

    /// @notice Registration of a validator was initiated on the L1 (status
    ///         becomes `PendingAdded`; the P-Chain `RegisterL1ValidatorTx` must
    ///         still confirm before completion).
    event InitiatedValidatorRegistration(
        bytes32 indexed validationID,
        bytes20 indexed nodeID,
        bytes32 registrationMessageID,
        uint64 registrationExpiry,
        uint64 weight
    );

    /// @notice The P-Chain acknowledgement arrived; the validator is `Active`.
    event CompletedValidatorRegistration(bytes32 indexed validationID, uint64 weight);

    /// @notice Removal of an `Active` validator was initiated (status becomes
    ///         `PendingRemoved`, `endTime` recorded, weight set to zero on the
    ///         L1 via the weight-0 update path).
    event InitiatedValidatorRemoval(
        bytes32 indexed validationID, bytes32 validatorWeightMessageID, uint64 weight, uint64 endTime
    );

    /// @notice The P-Chain confirmed removal; status is `Completed` (or
    ///         `Invalidated` when an expired, never-registered validator is
    ///         cleaned up through the same function).
    event CompletedValidatorRemoval(bytes32 indexed validationID);

    /// @notice A weight change was initiated toward the P-Chain.
    event InitiatedValidatorWeightUpdate(
        bytes32 indexed validationID, uint64 nonce, bytes32 weightUpdateMessageID, uint64 weight
    );

    /// @notice The P-Chain acknowledged a weight change; `receivedNonce` set.
    event CompletedValidatorWeightUpdate(bytes32 indexed validationID, uint64 nonce, uint64 weight);

    /// @notice Verifies the P-Chain conversion message and registers the
    ///         initial validator set (one `RegisteredInitialValidator` per
    ///         initial validator; may be called exactly once).
    function initializeValidatorSet(ConversionData calldata conversionData, uint32 messageIndex) external;

    /// @notice Consumes the P-Chain `L1ValidatorRegistrationMessage`
    ///         acknowledgement and activates the pending validator.
    /// @return validationID The ID of the now-`Active` validator.
    function completeValidatorRegistration(uint32 messageIndex) external returns (bytes32 validationID);

    /// @notice Consumes the P-Chain registration message acknowledging removal
    ///         (or expiry of a never-registered validator) and completes it.
    /// @return validationID The ID of the removed validator.
    function completeValidatorRemoval(uint32 messageIndex) external returns (bytes32 validationID);

    /// @notice Consumes the P-Chain `L1ValidatorWeightMessage` acknowledgement.
    /// @return validationID The ID of the re-weighted validator.
    /// @return nonce The weight-update nonce carried by the message.
    function completeValidatorWeightUpdate(uint32 messageIndex) external returns (bytes32 validationID, uint64 nonce);

    /// @notice Subnet ID of the L1 tied to this manager.
    function subnetID() external view returns (bytes32 id);

    /// @notice Full validator record for a validation ID (zeroed if unknown).
    function getValidator(bytes32 validationID) external view returns (Validator memory validator);

    /// @notice Total weight of the current L1 validator set.
    function l1TotalWeight() external view returns (uint64 weight);

    /// @notice Validation ID a node ID is registered under (zero if none).
    function getNodeValidationID(bytes calldata nodeID) external view returns (bytes32);

    /// @notice Churn period length in seconds (configuration of the manager).
    function getChurnPeriodSeconds() external view returns (uint64);

    /// @notice True once `initializeValidatorSet` has succeeded.
    function isValidatorSetInitialized() external view returns (bool);
}
