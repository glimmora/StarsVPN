// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC1271, MAGIC_VALUE} from "../interfaces/IERC1271.sol";

/**
 * @title ISignatureGate — the single narrow consumer seam for signature checks.
 * @notice Consumers depend on this one function; the adapter routes. Mirrors the
 *         candidate adapter shape of docs/contracts/quill-integration.md §4.2.
 */
interface ISignatureGate {
    /**
     * @notice Verifies that `account` authorized `hash` via `signature`.
     * @param hash A structured EIP-712 typed digest of the intended operation —
     *        never raw user input (the gate never re-derives or reinterprets the
     *        digest it is handed).
     * @param signature Account-format signature bytes (65-byte ECDSA for EOAs;
     *        account-specific bytes for smart accounts).
     * @return verified True on acceptance.
     */
    function verify(address account, bytes32 hash, bytes calldata signature) external view returns (bool);
}

/**
 * @title ERC1271Adapter — dual-path signature gate (EOA ecrecover / ERC-1271).
 * @notice Stateless routing per docs/contracts/quill-integration.md §4.2:
 *         1. EOA accounts (`account.code.length == 0`): 65-byte ECDSA verified
 *            against the EIP-191/EIP-712 typed digest via ecrecover; the
 *            recovered address must equal the account, and s must be
 *            canonical low-s (s above half the secp256k1 group order returns
 *            false).
 *         2. Contract accounts: staticcall isValidSignature(hash, signature)
 *            through try/catch; accept ONLY the exact magic value 0x1626ba7e
 *            (bytes4-exact comparison — the account may be a Safe, a Quill
 *            Verifier, or any compatible smart account).
 * @dev LOW-S ENFORCEMENT (DEFENSE-IN-DEPTH): every accepted (r, s, v) has a
 *      high-s twin (r, n - s, v flipped 27 <-> 28) that recovers the same
 *      signer, so a lax gate lets anyone flip s in a captured signature
 *      without the key. The EOA path rejects s > n / 2 (n the secp256k1
 *      group order), enforcing canonical low-s — matching the EIP-2
 *      transaction-malleability policy and OpenZeppelin ECDSA behavior;
 *      non-canonical signers (e.g. wallets emitting high-s) are rejected.
 *      This is defense-in-depth only: replay protection remains
 *      consumer-enforced (the REPLAY PROTECTION note below) — the low-s
 *      ceiling never substitutes for the EIP-712 domain and per-account
 *      nonces.
 * @dev REPLAY PROTECTION IS CONSUMER-ENFORCED (docs §4.3): every acceptance must
 *      be bound to (1) the chain ID inside the EIP-712 domain — cross-chain
 *      replay is structurally blocked; (2) per-account, per-operation-class
 *      nonces — e.g. voucher nonce monotonicity via the Vouchers contract;
 *      (3) a distinct EIP-712 domain per operation class (settlement vs session
 *      vs admin) so a signature over one class is invalid for another;
 *      (4) classical/PQ domain separation — a classical signature is never
 *      valid in a PQ-required path and vice versa (fail explicit, never a silent
 *      downgrade). This adapter adds no cryptography of its own anywhere in
 *      the path and no PQ-required mode is configured in this skeleton.
 * @dev UPSTREAM DEPENDENCY: post-quantum smart accounts (Quill Verifiers backed
 *      by ML-DSA) answer through this same ERC-1271 seam once the official
 *      EVM precompile ships (ava-labs/libevm PR #329) and is activated via a
 *      governance-approved network upgrade. Until then, PQ verification is NOT
 *      active and no StarsVPN surface claims ML-DSA account verification is live.
 *      The adapter is one of the two governed expectation-of-change seams
 *      (docs/contracts/overview.md §4.3): its ADDRESS is swappable by governed
 *      update in consumers (Settlement.setAdapter wiring); its code is immutable.
 * @dev Status: PROPOSED (adapter seam) · precompile: UPSTREAM DEPENDENCY.
 *      Not audited. Not deployed.
 */
contract ERC1271Adapter is ISignatureGate {
    /// @notice Reused for the EOA-path signature length check.
    uint256 private constant ECDSA_SIGNATURE_LENGTH = 65;

    /// @notice secp256k1 group order n — the s half of a signature is a
    ///         scalar modulo n, and only its lower half is canonical.
    uint256 private constant SECP256K1_N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;

    /**
     * @notice Routes the verification by account type (see contract NatSpec).
     *         View-only and stateless: the gate holds no storage, no owner,
     *         and no privileged state.
     */
    function verify(address account, bytes32 hash, bytes calldata signature) external view returns (bool) {
        if (account == address(0)) return false;
        if (account.code.length > 0) {
            // Contract account: ERC-1271, magic-value-exact; failures return false.
            try IERC1271(account).isValidSignature(hash, signature) returns (bytes4 magic) {
                return magic == MAGIC_VALUE;
            } catch {
                return false;
            }
        }
        // EOA account: 65-byte ECDSA over the typed digest; ecrecover returns
        // address(0) on any malformation, which cannot equal a non-zero account.
        if (signature.length != ECDSA_SIGNATURE_LENGTH) return false;
        bytes32 r = bytes32(signature[0:32]);
        bytes32 s = bytes32(signature[32:64]);
        uint8 v = uint8(signature[64]);
        // EIP-2-style low-s ceiling: the high-s twin (n - s, v flipped)
        // recovers the same signer, so s above half the group order is
        // non-canonical and rejected outright.
        if (uint256(s) > SECP256K1_N / 2) return false;
        return ecrecover(hash, v, r, s) == account;
    }
}
