// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title ZK verification seam — statement types, verifier interface, registry interface.
 * @notice v1 ships the interface and registry SHAPE only: no circuits exist, no
 *         verifiers are registered at launch, and no gas numbers are published
 *         (docs/contracts/zk-verification.md §4.1). A statement type with no
 *         registered verifier always resolves to UNVERIFIED and every consumer
 *         must treat unverified as reject — absence can never make a proof pass.
 * @dev Proof-system direction is STARK-family-first (ADR-0015; elliptic-curve
 *      SNARKs are never post-quantum and must be labeled non-PQ everywhere).
 *      Registration/rotation is a governance + timelock action in the real
 *      system; no implementing registry contract ships in this skeleton.
 * @dev Status: PROPOSED (interface only; proof-system selection partly RESEARCH
 *      REQUIRED). Not audited. Not deployed.
 */

/// @notice Reserved statement types (docs/contracts/zk-verification.md §4.3).
enum StatementType {
    MEMBERSHIP,
    RANGE,
    ACCOUNTING_BATCH
}

/// @notice Statement-type identifiers (bytes32) used by the verify API. Consumers
///         encode the enum into these identifiers when calling verifiers.
bytes32 constant STATEMENT_TYPE_MEMBERSHIP = keccak256("MEMBERSHIP");
bytes32 constant STATEMENT_TYPE_RANGE = keccak256("RANGE");
bytes32 constant STATEMENT_TYPE_ACCOUNTING_BATCH = keccak256("ACCOUNTING_BATCH");

/**
 * @notice Verification-only seam: proof + public inputs -> bool, nothing more.
 *         No payout logic, no statement interpretation, no privileged state
 *         inside a verifier — consumers bind the boolean to a specific on-chain
 *         meaning.
 */
interface IZKVerifier {
    /**
     * @notice Verifies `proof` against `publicInputs` for `statementType`.
     * @param statementType Statement-type identifier (see STATEMENT_TYPE_*).
     * @param proof Proof-system-specific proof bytes (calldata caps are a
     *        candidate parameter set before any registration — bounded gas policy).
     * @param publicInputs Public-input commitments.
     * @return verified True only if the proof verifies for the statement type.
     */
    function verify(
        bytes32 statementType,
        bytes calldata proof,
        bytes32[] calldata publicInputs
    ) external view returns (bool);
}

/**
 * @notice Registry binding statement types to verifier contracts. Governance +
 *         timelock only in the real system; each rotation records the statement
 *         type, proof-system identifier, verifier address, and activation block.
 */
interface IZKVerifierRegistry {
    /// @notice Registers (or rotates) the verifier for a statement type.
    function registerVerifier(bytes32 statementType, address verifier) external;

    /// @notice Verifier bound to a statement type (address(0) if none).
    function verifierFor(bytes32 statementType) external view returns (address);

    /// @notice Verifies through the registry-bound verifier; false when no
    ///         verifier is registered for the statement type (fail-closed).
    function verify(
        bytes32 statementType,
        bytes calldata proof,
        bytes32[] calldata publicInputs
    ) external view returns (bool);
}
