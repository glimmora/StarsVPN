// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IERC1271 — contract-account signature validation.
 * @notice Mirrors EIP-1271 (https://eips.ethereum.org/EIPS/eip-1271): a contract
 *         account answers isValidSignature(hash, signature) with the magic value
 *         0x1626ba7e to signal "this account authorizes this hash". EIP-1271
 *         defines no replay protection and no hashing discipline — consumers
 *         must enforce both themselves (EIP-712 domain with chain ID and
 *         operation-class separation, per docs/contracts/quill-integration.md §4.3).
 * @dev The magic value is declared as a file-level constant: Solidity interfaces
 *      do not carry state variables. Consumers compare the returned bytes4 to
 *      this exact value (no partial matches).
 * @dev Quill-compatible smart accounts (Safe-style or Quill Verifier) answer
 *      through this interface. Post-quantum ML-DSA answering inside Quill
 *      Verifiers is an UPSTREAM DEPENDENCY (official precompile,
 *      ava-labs/libevm PR #329) and is not active — never claim otherwise.
 * @dev Status: PROPOSED (adapter seam); precompile: UPSTREAM DEPENDENCY.
 *      Not audited. Not deployed.
 */
bytes4 constant MAGIC_VALUE = 0x1626ba7e;

interface IERC1271 {
    /**
     * @notice Answers whether `signature` is a valid authorization of `hash`
     *         by this contract account.
     * @param hash The typed digest being authorized (EIP-712; never raw user input).
     * @param signature Account-specific signature bytes.
     * @return magicValue MAGIC_VALUE (0x1626ba7e) on acceptance, anything else on rejection.
     */
    function isValidSignature(bytes32 hash, bytes calldata signature) external view returns (bytes4 magicValue);
}
