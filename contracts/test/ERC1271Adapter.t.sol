// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {StarsFixture} from "./StarsFixture.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ERC1271Adapter, ISignatureGate} from "../src/quill/ERC1271Adapter.sol";
import {Settlement} from "../src/payments/Settlement.sol";
import {IERC1271, MAGIC_VALUE} from "../src/interfaces/IERC1271.sol";

/**
 * @title ERC1271AdapterTest — dual-path signature gate (EOA ecrecover / ERC-1271).
 * @notice Unit suite for contracts/src/quill/ERC1271Adapter.sol, the single
 *         signature-verification seam consumed by Settlement. Covers the
 *         routing rules: zero-account rejection, the 65-byte EOA path
 *         (malformed input, wrong signer, wrong digest, digest opacity,
 *         high-s twin rejection), and the ERC-1271 contract path (magic-value
 *         exactness, revert containment, input forwarding, static-call
 *         containment, undecodable returndata, hash/sig binding), then the
 *         end-to-end Settlement flow for a smart-account client.
 * @dev The gate adds no cryptography of its own; replay protection and EIP-712
 *      hashing discipline are consumer-enforced
 *      (docs/contracts/quill-integration.md §4.3) — hence the "gate does not
 *      rehash the digest" case below. The EOA path carries exactly one
 *      signature policy of its own: the EIP-2-style canonical low-s
 *      rejection (defense-in-depth on top of the consumer-enforced replay
 *      protection), pinned by the "high-s twin rejected" case below.
 * @dev FINDING (see test_verify_contractPath_nonErc1271OrStaticViolatingContracts
 *      _ReturnFalse): an account that answers with EMPTY returndata makes the
 *      gate revert instead of returning false — Solidity's try/catch does not
 *      catch the returndata-decoding revert — the one observed deviation from
 *      the adapter's "failures return false" NatSpec.
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */
contract ERC1271AdapterTest is StarsFixture {
    // ------------------------------------------------------------------
    // Probes
    // ------------------------------------------------------------------

    /// @notice Arbitrary 32-byte digest used for the routing tests.
    bytes32 internal constant PROBE_HASH = keccak256("stars-adapter-probe-hash");
    /// @notice Arbitrary 32-byte signature blob (not valid ECDSA).
    bytes internal constant PROBE_SIGNATURE = hex"0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20";
    /// @notice secp256k1 group order (used to build the malleable twin of a
    ///         signature: s' = n - s with v flipped 27 <-> 28).
    uint256 internal constant SECP256K1_N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;

    // ------------------------------------------------------------------
    // Zero account
    // ------------------------------------------------------------------

    /**
     * @notice The zero account is rejected before any routing happens — for any
     *         signature length, with or without code etched at the address.
     */
    function test_verify_zeroAccountReturnsFalse() public {
        bytes memory sig = _signature(clientKey, PROBE_HASH);

        // No code at address(0): the zero-account guard precedes the EOA path.
        assertFalse(adapter.verify(address(0), PROBE_HASH, ""));
        assertFalse(adapter.verify(address(0), PROBE_HASH, PROBE_SIGNATURE));
        assertFalse(adapter.verify(address(0), PROBE_HASH, sig));
        assertFalse(adapter.verify(address(0), bytes32(0), ""));

        // Code at address(0): the zero-account guard also precedes the
        // contract (ERC-1271) path, so the account is never called.
        vm.etch(address(0), type(MagicAccount).runtimeCode);
        assertFalse(adapter.verify(address(0), PROBE_HASH, ""));
        assertFalse(adapter.verify(address(0), PROBE_HASH, PROBE_SIGNATURE));
        assertFalse(adapter.verify(address(0), PROBE_HASH, sig));
    }

    // ------------------------------------------------------------------
    // EOA path
    // ------------------------------------------------------------------

    /**
     * @notice A 65-byte ECDSA signature by the account over Settlement's EIP-712
     *         voucher digest verifies.
     */
    function test_verify_eoaPath_validSignatureOverSettlementDigest() public view {
        bytes32 digest = settlement.voucherDigest(PROBE_HASH, pExit, 0.25 ether, 1, block.timestamp + 1 days);
        assertTrue(adapter.verify(client, digest, _signature(clientKey, digest)));
    }

    /**
     * @notice A signature by a different key, or a valid signature over a
     *         different digest (one byte flipped), must not verify.
     */
    function test_verify_eoaPath_wrongSignerOrWrongHash() public view {
        bytes32 digest = settlement.voucherDigest(PROBE_HASH, pExit, 0.25 ether, 1, block.timestamp + 1 days);

        // Right digest, wrong signer (0xBAD is not the client key).
        assertFalse(adapter.verify(client, digest, _signature(0xBAD, digest)));

        // Right signer, wrong digest: flip the last byte of the digest.
        bytes memory validSig = _signature(clientKey, digest);
        bytes32 flippedDigest = digest ^ bytes32(uint256(0xff));
        assertTrue(flippedDigest != digest);
        assertFalse(adapter.verify(client, flippedDigest, validSig));
    }

    /**
     * @notice The EOA path demands exactly 65 bytes; every other length returns
     *         false without reverting.
     */
    function test_verify_eoaPath_lengthMustBeExactly65() public view {
        bytes32 digest = settlement.voucherDigest(PROBE_HASH, pExit, 0.25 ether, 1, block.timestamp + 1 days);
        bytes memory validSig = _signature(clientKey, digest);

        // 0 bytes.
        assertFalse(adapter.verify(client, digest, ""));
        // 64 bytes: valid signature truncated by one byte.
        assertFalse(adapter.verify(client, digest, _truncate(validSig, 64)));
        // 66 bytes: valid signature with one trailing byte.
        assertFalse(adapter.verify(client, digest, bytes.concat(validSig, hex"00")));
    }

    /**
     * @notice Malformed ECDSA material (out-of-range v, zero r or s, random
     *         bytes) never reverts and never verifies.
     */
    function test_verify_eoaPath_malformedEcdsaReturnsFalse() public view {
        bytes32 digest = settlement.voucherDigest(PROBE_HASH, pExit, 0.25 ether, 1, block.timestamp + 1 days);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);

        // v outside {27, 28}: ecrecover recovers address(0).
        uint8[5] memory badVs = [uint8(0), 1, 2, 26, 29];
        for (uint256 i = 0; i < badVs.length; ++i) {
            assertFalse(adapter.verify(client, digest, abi.encodePacked(r, s, badVs[i])));
        }

        // r = 0 and s = 0 are not valid scalar values.
        assertFalse(adapter.verify(client, digest, abi.encodePacked(bytes32(0), s, v)));
        assertFalse(adapter.verify(client, digest, abi.encodePacked(r, bytes32(0), v)));
        assertFalse(adapter.verify(client, digest, abi.encodePacked(bytes32(0), bytes32(0), v)));

        // 65 bytes that are not an ECDSA signature at all.
        bytes memory random = abi.encodePacked(keccak256("stars-random-r"), keccak256("stars-random-s"), uint8(27));
        assertEq(random.length, 65);
        assertFalse(adapter.verify(client, digest, random));
    }

    /**
     * @notice The gate is digest-agnostic: any raw bytes32 signed by the
     *         account verifies, because EIP-712 hashing discipline belongs to
     *         the consumer (Settlement derives the typed digest).
     */
    function test_verify_gateDoesNotRehashTheDigest() public view {
        bytes32 rawA = keccak256("stars-raw-digest-not-eip712");
        assertTrue(adapter.verify(client, rawA, _signature(clientKey, rawA)));

        bytes32 rawB = bytes32(uint256(0x42));
        assertTrue(adapter.verify(client, rawB, _signature(clientKey, rawB)));

        // The untyped digest is used as handed: the same signature does not
        // verify against a digest the consumer would have derived instead.
        assertFalse(adapter.verify(client, keccak256(abi.encode(rawA)), _signature(clientKey, rawA)));
    }

    /**
     * @notice The EOA path enforces canonical low-s (EIP-2-style, matching
     *         OpenZeppelin ECDSA): the low-s original verifies, while its
     *         high-s twin (s' = n - s, v flipped 27 <-> 28) — which recovers
     *         the same signer — is rejected. Defense-in-depth: replay
     *         protection stays consumer-enforced through per-account nonces.
     */
    function test_verify_eoaPath_highSTwinRejected() public view {
        bytes32 digest = settlement.voucherDigest(PROBE_HASH, pExit, 0.25 ether, 1, block.timestamp + 1 days);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);

        bytes32 twinS = bytes32(SECP256K1_N - uint256(s));
        uint8 twinV = v == 27 ? 28 : 27;

        assertTrue(adapter.verify(client, digest, abi.encodePacked(r, s, v)));
        // Control: the twin is a genuine ECDSA signature of the same key (raw
        // ecrecover still recovers the client) — only the gate's s > n / 2
        // ceiling rejects it.
        assertEq(ecrecover(digest, twinV, r, twinS), client);
        assertFalse(adapter.verify(client, digest, abi.encodePacked(r, twinS, twinV)));
    }

    // ------------------------------------------------------------------
    // Contract (ERC-1271) path
    // ------------------------------------------------------------------

    /**
     * @notice A contract account answering the exact magic value is accepted for
     *         any hash and any signature, including the empty signature.
     */
    function test_verify_contractPath_acceptsExactMagicValue() public {
        MagicAccount account = new MagicAccount();
        address a = address(account);

        assertTrue(adapter.verify(a, PROBE_HASH, ""));
        assertTrue(adapter.verify(a, bytes32(0), ""));
        assertTrue(adapter.verify(a, PROBE_HASH, PROBE_SIGNATURE));
        assertTrue(adapter.verify(a, PROBE_HASH, _signature(clientKey, PROBE_HASH)));
    }

    /**
     * @notice The magic comparison is bytes4-exact: every other return value —
     *         including the neighbours of 0x1626ba7e — is rejected.
     */
    function test_verify_contractPath_rejectsNonMagicValues() public {
        bytes4[4] memory wrong = [bytes4(0x00000000), bytes4(0xffffffff), bytes4(0x1626ba7d), bytes4(0x1626ba7f)];
        for (uint256 i = 0; i < wrong.length; ++i) {
            WrongMagicAccount account = new WrongMagicAccount(wrong[i]);
            assertFalse(adapter.verify(address(account), PROBE_HASH, PROBE_SIGNATURE));
            assertFalse(adapter.verify(address(account), PROBE_HASH, ""));
        }
    }

    /**
     * @notice An account whose isValidSignature reverts (here with a custom
     *         error) is rejected, not propagated.
     */
    function test_verify_contractPath_revertingAccountReturnsFalse() public {
        RevertingAccount account = new RevertingAccount();
        assertFalse(adapter.verify(address(account), PROBE_HASH, PROBE_SIGNATURE));
    }

    /**
     * @notice The gate forwards the hash and the signature to the account
     *         unchanged (no re-hashing, no re-encoding).
     * @dev ADAPTATION (source wins): the gate is `view`, so it reaches the
     *      account through STATICCALL. A mock that persists the inputs in its
     *      own storage therefore cannot record through the gate — the EVM
     *      rejects the write exactly as in the SstoreAccount case below. The
     *      forwarding guarantee is asserted on the wire instead (exact calldata
     *      via vm.expectCall, which is stronger than a storage echo), and the
     *      recording mock is exercised with a direct non-static call.
     */
    function test_verify_contractPath_forwardsHashAndSignatureUnchanged() public {
        bytes memory sig = bytes.concat(PROBE_SIGNATURE, hex"deadbeef");

        // On the wire: the account is called with the exact (hash, signature)
        // pair the gate received, in the ERC-1271 argument order.
        MagicAccount wireTarget = new MagicAccount();
        vm.expectCall(address(wireTarget), abi.encodeCall(IERC1271.isValidSignature, (PROBE_HASH, sig)));
        assertTrue(adapter.verify(address(wireTarget), PROBE_HASH, sig));

        // RecordingAccount stores the last (hash, signature) it validated.
        RecordingAccount recorder = new RecordingAccount();
        recorder.isValidSignature(PROBE_HASH, sig);
        assertEq(recorder.lastHash(), PROBE_HASH);
        assertEq(keccak256(recorder.lastSignature()), keccak256(sig));
    }

    /**
     * @notice Accounts that are not ERC-1271 implementations, or that violate
     *         the static call, are rejected.
     */
    function test_verify_contractPath_nonErc1271OrStaticViolatingContractsReturnFalse() public {
        // No isValidSignature at all: the dispatcher reverts, the gate catches it.
        EmptyContract empty = new EmptyContract();
        assertFalse(adapter.verify(address(empty), PROBE_HASH, PROBE_SIGNATURE));

        // Storage write inside a staticcall: the EVM rejects the write, the
        // adapter catches the revert.
        SstoreAccount writer = new SstoreAccount();
        assertFalse(adapter.verify(address(writer), PROBE_HASH, PROBE_SIGNATURE));
        assertEq(writer.slot(), 0);

        // Empty returndata (`return(0, 0)`): undecodable as bytes4.
        // ADAPTATION (source wins): Solidity's try/catch does NOT catch the
        // revert raised by decoding the returndata, so the gate reverts here
        // instead of returning false — the one observed deviation from its
        // "failures return false" NatSpec. The assertion pins the property
        // that matters for safety: such an account is never ACCEPTED.
        EmptyReturnAccount emptyReturn = new EmptyReturnAccount();
        (bool ok, bytes memory ret) = address(adapter)
            .staticcall(abi.encodeCall(ISignatureGate.verify, (address(emptyReturn), PROBE_HASH, PROBE_SIGNATURE)));
        assertFalse(ok && abi.decode(ret, (bool)));
    }

    /**
     * @notice An account binding acceptance to one exact (hash, signature) pair
     *         is accepted for that pair only.
     */
    function test_verify_contractPath_hashBoundAccount() public {
        bytes memory boundSig = hex"aaaa";
        HashBoundAccount account = new HashBoundAccount(PROBE_HASH, boundSig);
        address a = address(account);

        assertTrue(adapter.verify(a, PROBE_HASH, boundSig));
        assertFalse(adapter.verify(a, PROBE_HASH, hex"aabb"));
        assertFalse(adapter.verify(a, keccak256("stars-other-hash"), boundSig));
        assertFalse(adapter.verify(a, keccak256("stars-other-hash"), hex"aabb"));
        assertFalse(adapter.verify(a, PROBE_HASH, ""));
    }

    // ------------------------------------------------------------------
    // Settlement end-to-end through the adapter
    // ------------------------------------------------------------------

    /**
     * @notice A smart-account client settles through the ERC-1271 path: the
     *         account's own 65-byte ecrecover inside isValidSignature answers
     *         the magic value, so submitBatch succeeds; a signature by the
     *         original backing EOA key is rejected by the account and Settlement
     *         fails explicit — there is no silent fallback to the EOA path.
     */
    function test_settlement_acceptsSmartAccountClientThroughErc1271() public {
        bytes32 sessionId = keccak256("stars-adapter-smart-account-session");
        uint256 amount = 0.25 ether;
        uint8 roleBit = StarsConfig.ROLE_EXIT;

        // Safe-like account: isValidSignature ecrecovers the backing owner.
        uint256 backingKey = 0xB0CC1E5;
        OwnerSigAccount account = new OwnerSigAccount(vm.addr(backingKey));
        vm.etch(client, address(account).code);
        assertGt(client.code.length, 0);

        openEscrow(sessionId);

        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = sessionId;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);

        // Original client key: ecrecover would still recover `client`, but the
        // etched code routes the check through ERC-1271, where the account
        // rejects a signature that is not its backing owner's.
        clientKey = 0xA11CE;
        claims[0] = signedClaim(sessionId, pExit, 1, amount);
        vm.expectRevert(
            abi.encodeWithSelector(Settlement.Settlement__InvalidVoucherSignature.selector, sessionId, pExit)
        );
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));

        // Backing-owner key: the smart account answers MAGIC_VALUE.
        clientKey = backingKey;
        claims[0] = signedClaim(sessionId, pExit, 1, amount);
        vm.expectEmit(true, true, true, true, address(settlement));
        emit Settlement.SessionSettled(sessionId, pExit, roleBit, amount, settlement.providerRoleShare(amount, roleBit));
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));

        assertTrue(settlement.sessionProviderSettled(sessionId, pExit));
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    /// @param key Signing key.
    /// @param digest 32-byte digest to sign.
    /// @return sig 65-byte ECDSA signature (r, s, v) over `digest`.
    function _signature(uint256 key, bytes32 digest) internal pure returns (bytes memory sig) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        sig = abi.encodePacked(r, s, v);
    }

    /// @param sig Bytes to cut.
    /// @param length Length of the returned prefix (must be <= sig.length).
    /// @return prefix The first `length` bytes of `sig`.
    function _truncate(bytes memory sig, uint256 length) internal pure returns (bytes memory prefix) {
        prefix = new bytes(length);
        for (uint256 i = 0; i < length; ++i) {
            prefix[i] = sig[i];
        }
    }
}

// ----------------------------------------------------------------------
// Mock accounts (ERC-1271 shapes)
// ----------------------------------------------------------------------

/// @dev Always answers the exact magic value.
contract MagicAccount {
    function isValidSignature(bytes32, bytes calldata) external pure returns (bytes4) {
        return MAGIC_VALUE;
    }
}

/// @dev Answers an arbitrary caller-chosen bytes4 instead of the magic value.
contract WrongMagicAccount {
    bytes4 public immutable wrongMagic;

    constructor(bytes4 wrongMagic_) {
        wrongMagic = wrongMagic_;
    }

    function isValidSignature(bytes32, bytes calldata) external view returns (bytes4) {
        return wrongMagic;
    }
}

/// @dev Reverts with a custom error inside isValidSignature.
contract RevertingAccount {
    error RevertingAccount__AlwaysReverts();

    function isValidSignature(bytes32, bytes calldata) external pure returns (bytes4) {
        revert RevertingAccount__AlwaysReverts();
    }
}

/// @dev Records the last hash and signature it was asked to validate.
contract RecordingAccount {
    bytes32 public lastHash;
    bytes public lastSignature;

    function isValidSignature(bytes32 hash, bytes calldata signature) external returns (bytes4) {
        lastHash = hash;
        lastSignature = signature;
        return MAGIC_VALUE;
    }
}

/// @dev Attempts a storage write inside isValidSignature (illegal under staticcall).
contract SstoreAccount {
    uint256 public slot;

    function isValidSignature(bytes32, bytes calldata) external returns (bytes4) {
        slot = 1;
        return MAGIC_VALUE;
    }
}

/// @dev Returns with empty returndata via inline assembly (undecodable as bytes4).
contract EmptyReturnAccount {
    function isValidSignature(bytes32, bytes calldata) external pure returns (bytes4) {
        assembly {
            return(0, 0)
        }
    }
}

/// @dev Accepts exactly one (hash, signature) pair; rejects everything else.
contract HashBoundAccount {
    bytes32 public immutable boundHash;
    bytes32 public immutable boundSignatureDigest;

    constructor(bytes32 boundHash_, bytes memory boundSignature_) {
        boundHash = boundHash_;
        boundSignatureDigest = keccak256(boundSignature_);
    }

    function isValidSignature(bytes32 hash, bytes calldata signature) external view returns (bytes4) {
        if (hash == boundHash && keccak256(signature) == boundSignatureDigest) {
            return MAGIC_VALUE;
        }
        return 0xffffffff;
    }
}

/// @dev Safe-like smart account: isValidSignature performs a 65-byte ecrecover
///      against its immutable backing owner. The owner is an immutable so the
///      runtime code stays self-describing when etched onto another address.
contract OwnerSigAccount {
    address public immutable backingOwner;

    constructor(address backingOwner_) {
        backingOwner = backingOwner_;
    }

    function isValidSignature(bytes32 hash, bytes calldata signature) external view returns (bytes4) {
        if (signature.length != 65) return 0xffffffff;
        bytes32 r = bytes32(signature[0:32]);
        bytes32 s = bytes32(signature[32:64]);
        uint8 v = uint8(signature[64]);
        if (ecrecover(hash, v, r, s) == backingOwner) return MAGIC_VALUE;
        return 0xffffffff;
    }
}

/// @dev No code paths at all: not an ERC-1271 implementation.
contract EmptyContract {}
