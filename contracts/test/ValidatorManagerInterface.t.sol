// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IValidatorManager} from "../src/interfaces/IValidatorManager.sol";

/**
 * @title IValidatorManager — interface-conformance scaffold.
 * @notice Status: PROPOSED interface-conformance scaffold. This suite does NOT test
 *         upstream code or Warp/BLS/P-Chain semantics; it pins the repo-side mirror
 *         (src/interfaces/IValidatorManager.sol) so the doc-verified upstream surface
 *         (docs/validators/acp-99-integration.md §2/§4/§6) compiles and round-trips
 *         THROUGH the interface type against an in-memory mock. Upstream verification
 *         stays with the pin checklist (docs/contracts/validator-manager.md §4.4/§4.5).
 * @dev Mock-only drivers stand in for (a) the Warp precompile's verified-message store
 *      (one queued P-Chain ack per `messageIndex`, consumed exactly once) and (b) the
 *      staking/PoA-manager layer that owns the external wrappers of ACP-99's internal
 *      `_initiate*` hooks (§2/§3) — the mirror itself carries no initiate* function.
 */
contract MockValidatorManager is IValidatorManager {
    struct PChainAck {
        uint8 kind; // 1 = registration-status ack, 2 = weight ack
        bytes32 validationID;
        bool registered;
        uint64 nonce;
        uint64 weight;
    }

    uint64 internal constant REGISTRATION_EXPIRY = 1 days; // §3 REGISTRATION_EXPIRY_LENGTH
    uint64 internal _churnPeriodSeconds = 1 days; // manager setting (§3: churnPeriodSeconds)

    bool internal _initialized;
    bytes32 internal _subnetID;
    uint64 internal _totalWeight;
    mapping(bytes32 => Validator) internal _validators;
    mapping(bytes => bytes32) internal _registeredValidators;
    mapping(uint32 => PChainAck) internal _acks;
    uint32 internal _nextAckIndex;

    error Mock__NotInitialized();
    error Mock__AlreadyInitialized();
    error Mock__NoAck(uint32 messageIndex);
    error Mock__WrongAck();
    error Mock__WrongStatus(ValidatorStatus status);

    /// @dev Deterministic stand-in for the Warp message ID of an outbound send.
    function messageIDFor(uint8 kind, bytes32 validationID, uint64 nonce) public pure returns (bytes32) {
        return keccak256(abi.encodePacked(kind, validationID, nonce));
    }

    // ---- mock-only drivers: the staking/PoA-manager layer, NOT part of the mirror ----

    /// @dev Mirrors `_initiateValidatorRegistration` (§2): PendingAdded, startTime 0;
    ///      upstream enters the weight into the set at initiation (churn tracker).
    function initiateValidatorRegistration(
        bytes memory nodeID,
        bytes memory blsPublicKey,
        PChainOwner memory,
        PChainOwner memory,
        uint64 weight
    ) external returns (bytes32 validationID) {
        if (!_initialized) revert Mock__NotInitialized();
        uint64 ts = uint64(block.timestamp);
        // Upstream: SHA-256 of the packed RegisterL1ValidatorMessage (§2); mock hashes the same inputs.
        validationID = sha256(abi.encode(_subnetID, nodeID, blsPublicKey, weight));
        // Validator fields, in order: status, nodeID, startingWeight, sentNonce,
        // receivedNonce, weight, startTime, endTime.
        _validators[validationID] = Validator(ValidatorStatus.PendingAdded, nodeID, weight, 0, 0, weight, 0, 0);
        _registeredValidators[nodeID] = validationID;
        _totalWeight += weight;
        _acks[_nextAckIndex++] = PChainAck(1, validationID, true, 0, weight);
        emit InitiatedValidatorRegistration(
            validationID, bytes20(nodeID), messageIDFor(1, validationID, 0), ts + REGISTRATION_EXPIRY, weight
        );
    }

    /// @dev Mirrors `_initiateValidatorRemoval` (§2): PendingRemoved, endTime set, weight
    ///      zeroed via the weight-0 update path (weight leaves the set here).
    function initiateValidatorRemoval(bytes32 validationID) external {
        Validator storage v = _validators[validationID];
        if (v.status != ValidatorStatus.Active) revert Mock__WrongStatus(v.status);
        uint64 ts = uint64(block.timestamp);
        uint64 oldWeight = v.weight;
        v.sentNonce++;
        v.weight = 0;
        v.status = ValidatorStatus.PendingRemoved;
        v.endTime = ts;
        _totalWeight -= oldWeight;
        _acks[_nextAckIndex++] = PChainAck(1, validationID, false, v.sentNonce, 0);
        emit InitiatedValidatorRemoval(validationID, messageIDFor(2, validationID, v.sentNonce), oldWeight, ts);
    }

    /// @dev Mirrors `_initiateValidatorWeightUpdate` (§2): nonce bumped, weight applied
    ///      optimistically, ack queued.
    function initiateValidatorWeightUpdate(bytes32 validationID, uint64 newWeight)
        external
        returns (uint64 nonce, bytes32 messageID)
    {
        Validator storage v = _validators[validationID];
        if (v.status != ValidatorStatus.Active) revert Mock__WrongStatus(v.status);
        nonce = ++v.sentNonce;
        _totalWeight = _totalWeight + newWeight - v.weight;
        v.weight = newWeight;
        messageID = messageIDFor(2, validationID, nonce);
        _acks[_nextAckIndex++] = PChainAck(2, validationID, false, nonce, newWeight);
        emit InitiatedValidatorWeightUpdate(validationID, nonce, messageID, newWeight);
    }

    // ---- IValidatorManager surface (upstream shapes; mock semantics) ----

    function initializeValidatorSet(ConversionData calldata conversionData, uint32) external {
        if (_initialized) revert Mock__AlreadyInitialized();
        uint64 ts = uint64(block.timestamp);
        _subnetID = conversionData.subnetID;
        uint64 totalWeight;
        for (uint32 i = 0; i < conversionData.initialValidators.length; ++i) {
            InitialValidator calldata iv = conversionData.initialValidators[i];
            bytes32 validationID = sha256(abi.encodePacked(conversionData.subnetID, i)); // §2 formula
            _validators[validationID] = Validator(ValidatorStatus.Active, iv.nodeID, iv.weight, 0, 0, iv.weight, ts, 0);
            _registeredValidators[iv.nodeID] = validationID;
            totalWeight += iv.weight;
            emit RegisteredInitialValidator(validationID, bytes20(iv.nodeID), conversionData.subnetID, iv.weight);
        }
        _totalWeight = totalWeight;
        _initialized = true;
    }

    function completeValidatorRegistration(uint32 messageIndex) external returns (bytes32 validationID) {
        PChainAck memory ack = _consumeAck(messageIndex, 1, true);
        Validator storage v = _validators[ack.validationID];
        if (v.status != ValidatorStatus.PendingAdded) revert Mock__WrongStatus(v.status);
        v.status = ValidatorStatus.Active;
        v.startTime = uint64(block.timestamp);
        emit CompletedValidatorRegistration(ack.validationID, v.weight);
        return ack.validationID;
    }

    function completeValidatorRemoval(uint32 messageIndex) external returns (bytes32 validationID) {
        PChainAck memory ack = _consumeAck(messageIndex, 1, false);
        Validator storage v = _validators[ack.validationID];
        if (v.status == ValidatorStatus.PendingRemoved) {
            v.status = ValidatorStatus.Completed; // weight already left at initiation
        } else if (v.status == ValidatorStatus.PendingAdded) {
            _totalWeight -= v.weight; // expired, never-registered cleanup (§4)
            v.status = ValidatorStatus.Invalidated;
        } else {
            revert Mock__WrongStatus(v.status);
        }
        delete _registeredValidators[v.nodeID];
        emit CompletedValidatorRemoval(ack.validationID);
        return ack.validationID;
    }

    function completeValidatorWeightUpdate(uint32 messageIndex) external returns (bytes32 validationID, uint64 nonce) {
        PChainAck memory ack = _consumeAck(messageIndex, 2, false);
        Validator storage v = _validators[ack.validationID];
        if (v.sentNonce < ack.nonce) revert Mock__WrongAck(); // upstream: InvalidNonce
        v.receivedNonce = ack.nonce;
        emit CompletedValidatorWeightUpdate(ack.validationID, ack.nonce, ack.weight);
        return (ack.validationID, ack.nonce);
    }

    function subnetID() external view returns (bytes32 id) {
        id = _subnetID;
    }

    function getValidator(bytes32 validationID) external view returns (Validator memory validator) {
        validator = _validators[validationID];
    }

    function l1TotalWeight() external view returns (uint64 weight) {
        weight = _totalWeight;
    }

    function getNodeValidationID(bytes calldata nodeID) external view returns (bytes32) {
        return _registeredValidators[nodeID];
    }

    function getChurnPeriodSeconds() external view returns (uint64) {
        return _churnPeriodSeconds;
    }

    function isValidatorSetInitialized() external view returns (bool) {
        return _initialized;
    }

    function _consumeAck(uint32 messageIndex, uint8 kind, bool registered) internal returns (PChainAck memory ack) {
        ack = _acks[messageIndex];
        if (ack.validationID == bytes32(0)) revert Mock__NoAck(messageIndex);
        delete _acks[messageIndex]; // one-time consumption: replaying a used index fails
        if (ack.kind != kind || ack.registered != registered) revert Mock__WrongAck();
    }
}

contract ValidatorManagerInterfaceTest is Test {
    MockValidatorManager internal mock;
    IValidatorManager internal manager; // every assertion below goes through the interface type

    bytes32 internal constant SUBNET_ID = keccak256("starsvpn-test-subnet");
    bytes internal constant NODE_ID = hex"1111111111111111111111111111111111111111";
    bytes internal constant NODE_ID2 = hex"2222222222222222222222222222222222222222";
    bytes internal constant BLS_KEY =
        hex"010101010101010101010101010101010101010101010101010101010101010101010101010101010101010101010101";
    uint64 internal constant INITIAL_WEIGHT = 100;
    uint64 internal constant POS_WEIGHT = 20_000;

    function setUp() public {
        vm.warp(1_700_000_000);
        mock = new MockValidatorManager();
        manager = IValidatorManager(address(mock));
    }

    function _conversionData() internal view returns (IValidatorManager.ConversionData memory cd) {
        cd.subnetID = SUBNET_ID;
        cd.validatorManagerBlockchainID = bytes32(block.chainid);
        cd.validatorManagerAddress = address(manager);
        IValidatorManager.InitialValidator[] memory initial = new IValidatorManager.InitialValidator[](1);
        initial[0] = IValidatorManager.InitialValidator(NODE_ID, BLS_KEY, INITIAL_WEIGHT);
        cd.initialValidators = initial;
    }

    function _initialID() internal pure returns (bytes32) {
        return sha256(abi.encodePacked(SUBNET_ID, uint32(0))); // §2 formula
    }

    function _owner() internal pure returns (IValidatorManager.PChainOwner memory) {
        address[] memory addresses = new address[](1);
        addresses[0] = address(0xA11ce);
        return IValidatorManager.PChainOwner(1, addresses);
    }

    // (a) Full lifecycle through the public surface: initializeValidatorSet ->
    //     PendingAdded -> completeValidatorRegistration -> Active, startTime > 0 ->
    //     initiate/complete removal (initiation via the §2 mock driver). Also
    //     (b) for five of the seven events, checked with exact topics.
    function test_lifecycle_roundTrip() external {
        uint64 ts = uint64(block.timestamp);
        IValidatorManager.ConversionData memory cd = _conversionData();
        bytes32 initialID = _initialID();

        vm.expectEmit(true, true, true, true, address(manager));
        emit IValidatorManager.RegisteredInitialValidator(initialID, bytes20(NODE_ID), SUBNET_ID, INITIAL_WEIGHT);
        manager.initializeValidatorSet(cd, 0);
        assertTrue(manager.isValidatorSetInitialized());
        assertEq(manager.subnetID(), cd.subnetID);
        assertEq(manager.l1TotalWeight(), INITIAL_WEIGHT);
        assertTrue(manager.getValidator(initialID).status == IValidatorManager.ValidatorStatus.Active);

        // Registration initiation is NOT on the mirrored surface (§2: the `_initiate*`
        // hooks are internal; the staking/PoA layer wraps them) — hence the driver.
        bytes32 posID = sha256(abi.encode(SUBNET_ID, NODE_ID2, BLS_KEY, POS_WEIGHT));
        vm.expectEmit(true, true, true, false, address(manager));
        emit IValidatorManager.InitiatedValidatorRegistration(
            posID, bytes20(NODE_ID2), mock.messageIDFor(1, posID, 0), ts + 1 days, POS_WEIGHT
        );
        mock.initiateValidatorRegistration(NODE_ID2, BLS_KEY, _owner(), _owner(), POS_WEIGHT);

        IValidatorManager.Validator memory v = manager.getValidator(posID);
        assertTrue(v.status == IValidatorManager.ValidatorStatus.PendingAdded);
        assertEq(v.startTime, 0);
        assertEq(manager.getNodeValidationID(NODE_ID2), posID);

        vm.expectEmit(true, true, false, false, address(manager));
        emit IValidatorManager.CompletedValidatorRegistration(posID, POS_WEIGHT);
        assertEq(manager.completeValidatorRegistration(0), posID);

        v = manager.getValidator(posID);
        assertTrue(v.status == IValidatorManager.ValidatorStatus.Active);
        assertTrue(v.startTime > 0);
        assertEq(manager.l1TotalWeight(), INITIAL_WEIGHT + POS_WEIGHT); // entered at initiation

        vm.expectEmit(true, true, false, false, address(manager));
        emit IValidatorManager.InitiatedValidatorRemoval(posID, mock.messageIDFor(2, posID, 1), POS_WEIGHT, ts);
        mock.initiateValidatorRemoval(posID);

        v = manager.getValidator(posID);
        assertTrue(v.status == IValidatorManager.ValidatorStatus.PendingRemoved);
        assertEq(v.endTime, ts);
        assertEq(manager.l1TotalWeight(), INITIAL_WEIGHT); // left at initiation

        vm.expectEmit(true, true, false, false, address(manager));
        emit IValidatorManager.CompletedValidatorRemoval(posID);
        assertEq(manager.completeValidatorRemoval(1), posID);

        v = manager.getValidator(posID);
        assertTrue(v.status == IValidatorManager.ValidatorStatus.Completed);
        assertEq(manager.getNodeValidationID(NODE_ID2), bytes32(0));
    }

    // (b) The weight-update event pair exists and round-trips with expected topics.
    function test_weightUpdate_roundTrip() external {
        manager.initializeValidatorSet(_conversionData(), 0);
        bytes32 initialID = _initialID();

        vm.expectEmit(true, true, false, false, address(manager));
        emit IValidatorManager.InitiatedValidatorWeightUpdate(initialID, 1, mock.messageIDFor(2, initialID, 1), 50);
        mock.initiateValidatorWeightUpdate(initialID, 50);

        vm.expectEmit(true, true, false, false, address(manager));
        emit IValidatorManager.CompletedValidatorWeightUpdate(initialID, 1, 50);
        (bytes32 returnedID, uint64 nonce) = manager.completeValidatorWeightUpdate(0);
        assertEq(returnedID, initialID);
        assertEq(nonce, 1);

        IValidatorManager.Validator memory v = manager.getValidator(initialID);
        assertEq(v.weight, 50);
        assertEq(v.sentNonce, 1);
        assertEq(v.receivedNonce, 1);
        assertEq(manager.l1TotalWeight(), 50);
        assertTrue(v.status == IValidatorManager.ValidatorStatus.Active);
    }

    // (c) Views return stored values before and after initialization.
    function test_views_returnStoredValues() external {
        assertFalse(manager.isValidatorSetInitialized());
        assertEq(manager.subnetID(), bytes32(0));
        assertEq(manager.l1TotalWeight(), 0);
        assertEq(manager.getChurnPeriodSeconds(), 86_400);
        assertEq(manager.getNodeValidationID(NODE_ID), bytes32(0));
        assertTrue(manager.getValidator(bytes32("none")).status == IValidatorManager.ValidatorStatus.Unknown);

        IValidatorManager.ConversionData memory cd = _conversionData();
        manager.initializeValidatorSet(cd, 0);
        bytes32 initialID = _initialID();
        assertEq(manager.subnetID(), cd.subnetID);
        assertEq(manager.l1TotalWeight(), INITIAL_WEIGHT);
        assertEq(manager.getNodeValidationID(NODE_ID), initialID);
        IValidatorManager.Validator memory v = manager.getValidator(initialID);
        assertEq(v.nodeID, NODE_ID);
        assertEq(v.startingWeight, INITIAL_WEIGHT);
        assertEq(v.weight, INITIAL_WEIGHT);
        assertEq(v.receivedNonce, 0);
        assertEq(v.endTime, 0);
    }
}
