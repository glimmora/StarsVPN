// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Vm} from "forge-std/Vm.sol";
import {StarsFixture} from "./StarsFixture.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {Vouchers} from "../src/payments/Vouchers.sol";
import {Settlement} from "../src/payments/Settlement.sol";

/**
 * @title VouchersIncremental tests — soundness of the incremental voucher scheme.
 * @notice forge-std suite on the shared StarsFixture proving the cumulative
 *         voucher scheme of docs/contracts/micropayments.md §4.1–§4.4 is sound
 *         end to end: from the client's EIP-712 signature, through
 *         Settlement.submitBatch (the only on-chain redemption path), to the
 *         Vouchers recorder and the escrow booking. Covered properties:
 *         - CUMULATIVE, NEVER ADDITIVE: a chain carries non-decreasing cumulative
 *           amounts; redeeming a chain transfers exactly ONE cumulative amount —
 *           the final voucher's — which equals the telescoped sum of the
 *           per-voucher deltas; no path books the cumulative twice;
 *         - MONOTONICITY: an older voucher is rejected after a newer one
 *           (Vouchers__StaleNonce at the recorder, Settlement__SessionAlreadySettled
 *           once a batch consumed the pair); every rejection is atomic;
 *         - BINDING: a voucher is bound to its provider, its session, the escrow
 *           client's key, the chain id and the verifying contract;
 *         - SIGNATURES: wrong v / wrong s / flipped sign / wrong digest / mutated
 *           bytes revert Settlement__InvalidVoucherSignature; the adapter's
 *           EIP-2-style low-s policy rejects the high-s twin at the gate, and
 *           settlement safety does not rest on that policy alone — the
 *           per-(session, provider) settle-once gate, not the batch content
 *           hash, still carries the replay protection;
 *         - EXPIRY: the boundary second is exact (expiry accepted, expiry + 1 dead);
 *         - SEQUENCES: strictly increasing nonces, gaps allowed, out-of-order rejected;
 *         - EVENTS: exactly one VoucherAuthorized and one SessionSettled per
 *           settled claim, carrying the indexed (session, provider) and the
 *           amount actually released from the escrow remainder;
 *         - FUZZ: random chains redeemed in random orders pay exactly the final
 *           cumulative amount, exactly once.
 * @dev Inputs are bounded through StarsFixture.boundAmount (StdUtils._bound); no
 *      fuzz run is discarded. Recorder-level checks call Vouchers.recordVoucher
 *      pranked as the wired Settlement contract — exactly the call
 *      Settlement.submitBatch makes during verification (micropayments.md §4.7).
 * @dev Run with `forge test --match-contract VouchersIncrementalTest -vvv`.
 */
contract VouchersIncrementalTest is StarsFixture {
    // Redeclared events (exact signatures) for vm.expectEmit / log assertions.
    event VoucherAuthorized(
        bytes32 indexed sessionId, address indexed provider, uint256 nonce, uint256 cumulativeAmountWei
    );
    event SessionSettled(
        bytes32 indexed sessionId, address indexed provider, uint8 roleBit, uint256 claimedWei, uint256 providerWei
    );

    // ------------------------------------------------------------------
    // Constants
    // ------------------------------------------------------------------

    /// @notice Default session (circuit hash) the chains are written against.
    bytes32 internal constant SESSION = keccak256("vouchers-incremental-session");
    /// @notice Second session of the fuzz harness (Settlement layer).
    bytes32 internal constant SETTLE_SESSION = keccak256("vouchers-incremental-settle-session");
    /// @notice Escrow funding of every session opened by _openSession().
    uint256 internal constant FUND = 1 ether;
    /// @notice Vouchers per fuzzed chain.
    uint256 internal constant CHAIN_LEN = 5;
    /// @notice secp256k1 group order (flipped-sign / high-s twin construction).
    uint256 internal constant SECP256K1_N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
    /// @notice Independent EIP-712 derivations (NOT read from Settlement) so the
    ///         domain-separation tests prove the contract's digest, not a copy of it.
    bytes32 internal constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 internal constant VOUCHER_TYPEHASH = keccak256(
        "Voucher(bytes32 sessionId,address provider,uint256 cumulativeAmountWei,uint256 nonce,uint256 expiry,uint256 pricingVersion)"
    );
    bytes32 internal constant VOUCHER_AUTHORIZED_TOPIC =
        keccak256("VoucherAuthorized(bytes32,address,uint256,uint256)");
    bytes32 internal constant SESSION_SETTLED_TOPIC =
        keccak256("SessionSettled(bytes32,address,uint8,uint256,uint256)");

    // ------------------------------------------------------------------
    // Helpers — sessions, claims, submissions, recorder calls
    // ------------------------------------------------------------------

    /// @notice Locks + activates `fund` for `sessionId` as the client over the
    ///         fixed hop set, so the remainder equals `fund`.
    function _openSession(bytes32 sessionId, uint256 fund) internal {
        address[3] memory hops = [pEntry, pMiddle, pExit];
        vm.startPrank(client);
        escrow.lockEscrow{value: fund}(sessionId, QUOTE_HASH, hops);
        escrow.activate(escrow.escrowIdOf(sessionId));
        vm.stopPrank();
    }

    /// @notice Signs `digest` with the escrow client's key (65-byte r ‖ s ‖ v).
    function _signature(bytes32 digest) internal view returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);
        return abi.encodePacked(r, s, v);
    }

    /// @notice Wraps explicit voucher fields + signature bytes into a claim.
    function _claimWithSignature(
        bytes32 sessionId,
        uint256 amount,
        uint256 nonce,
        uint256 expiry,
        bytes memory signature
    ) internal pure returns (Settlement.VoucherClaim memory) {
        return Settlement.VoucherClaim({
            sessionId: sessionId, nonce: nonce, cumulativeAmountWei: amount, expiry: expiry, signature: signature
        });
    }

    /// @notice Client-signed claim with an explicit expiry (digest from `settlement`).
    function _signedAt(bytes32 sessionId, address provider, uint256 amount, uint256 nonce, uint256 expiry)
        internal
        view
        returns (Settlement.VoucherClaim memory)
    {
        return _claimWithSignature(
            sessionId,
            amount,
            nonce,
            expiry,
            _signature(settlement.voucherDigest(sessionId, provider, amount, nonce, expiry))
        );
    }

    /// @notice Client-signed claim expiring one day out.
    function _signed(bytes32 sessionId, address provider, uint256 amount, uint256 nonce)
        internal
        view
        returns (Settlement.VoucherClaim memory)
    {
        return _signedAt(sessionId, provider, amount, nonce, block.timestamp + 1 days);
    }

    /// @notice Submits a one-claim batch as `provider`; returns the batch id.
    function _submit(address provider, bytes32 sessionId, Settlement.VoucherClaim memory claim, bytes32 receiptsRoot)
        internal
        returns (bytes32 batchId)
    {
        bytes32[] memory sessionIds = new bytes32[](1);
        sessionIds[0] = sessionId;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = claim;
        vm.prank(provider);
        batchId = settlement.submitBatch(provider, sessionIds, claims, receiptsRoot);
    }

    /**
     * @notice Expects `revertData` from the one-claim batch built from `claim`.
     * @dev The claim (a view call to Settlement.voucherDigest + vm.sign) is
     *      built by the CALLER before this helper runs vm.expectRevert — the
     *      cheatcode binds to the very next call, staticcalls included.
     */
    function _revertsOnSubmit(
        bytes memory revertData,
        address provider,
        bytes32 sessionId,
        Settlement.VoucherClaim memory claim,
        bytes32 receiptsRoot
    ) internal {
        vm.expectRevert(revertData);
        _submit(provider, sessionId, claim, receiptsRoot);
    }

    /// @notice The recorder call Settlement makes during verification, pranked
    ///         as the wired Settlement contract (the only permitted caller).
    function _record(bytes32 sessionId, address provider, uint256 nonce, uint256 amount, uint256 expiry)
        internal
        returns (bool withinCap)
    {
        vm.prank(address(settlement));
        withinCap = vouchers.recordVoucher(sessionId, provider, nonce, amount, expiry);
    }

    /// @notice Refundable remainder of `sessionId`'s escrow.
    function _remainder(bytes32 sessionId) internal view returns (uint256) {
        return escrow.remainingOfSession(sessionId);
    }

    /// @notice Expects Settlement__InvalidVoucherSignature with the exact args.
    function _expectInvalidSignature(bytes32 sessionId, address provider) internal {
        vm.expectRevert(
            abi.encodeWithSelector(Settlement.Settlement__InvalidVoucherSignature.selector, sessionId, provider)
        );
    }

    /// @notice Asserts a rejected batch booked nothing: escrow, settle mark, record.
    function _assertNothingBooked(bytes32 sessionId, address provider) internal view {
        assertEq(_remainder(sessionId), FUND, "escrow remainder untouched");
        assertFalse(settlement.sessionProviderSettled(sessionId, provider), "no settle mark left behind");
        (uint256 nonce, uint256 amount, uint256 expiry) = vouchers.getVoucher(sessionId, provider);
        assertEq(nonce, 0, "no nonce recorded");
        assertEq(amount, 0, "no amount recorded");
        assertEq(expiry, 0, "no expiry recorded");
    }

    /// @notice Asserts the full recorded voucher tuple.
    function _assertRecorded(bytes32 sessionId, address provider, uint256 nonce, uint256 amount, uint256 expiry)
        internal
        view
    {
        (uint256 n, uint256 a, uint256 e) = vouchers.getVoucher(sessionId, provider);
        assertEq(n, nonce, "recorded nonce");
        assertEq(a, amount, "recorded cumulative amount");
        assertEq(e, expiry, "recorded expiry");
    }

    /// @notice Independent EIP-712 domain separator for (chainId, contract).
    function _domainSeparator(uint256 chainId, address verifyingContract) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH, keccak256("StarsVPN-Settlement"), keccak256("1"), chainId, verifyingContract
            )
        );
    }

    /// @notice Independent Voucher struct hash for the implemented six-field tuple.
    function _structHash(bytes32 sessionId, address provider, uint256 amount, uint256 nonce, uint256 expiry)
        internal
        view
        returns (bytes32)
    {
        return keccak256(
            abi.encode(VOUCHER_TYPEHASH, sessionId, provider, amount, nonce, expiry, settlement.PRICING_VERSION())
        );
    }

    /// @notice Deterministic PRNG for the fuzz harnesses (no vm.assume needed).
    function _random(uint256 seed, uint256 index) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(seed, index)));
    }

    // ------------------------------------------------------------------
    // 1. Cumulative, never additive
    // ------------------------------------------------------------------

    /**
     * @notice A chain of cumulative vouchers (0.1 -> 0.25 -> 0.5 ether, nonces
     *         1..3) is redeemed by submitting its FINAL voucher: the escrow
     *         releases exactly 0.5 ether — the telescoped sum of the deltas —
     *         never the sum of the chain (0.85 ether) and never the cumulative
     *         twice. The earlier vouchers cannot move anything afterwards.
     */
    function test_chain_pays_final_cumulative_once_never_the_sum() public {
        _openSession(SESSION, FUND);
        uint256 a1 = 0.1 ether;
        uint256 a2 = 0.25 ether;
        uint256 a3 = 0.5 ether;

        // Telescoping identity: delta_1 + delta_2 + delta_3 == final cumulative.
        assertEq(a1 + (a2 - a1) + (a3 - a2), a3, "deltas telescope to the final cumulative");
        assertNotEq(a1 + a2 + a3, a3, "an additive scheme would overpay");

        // Redeeming voucher 3 releases exactly its cumulative amount, once.
        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SESSION, pExit, 3, a3);
        _submit(pExit, SESSION, _signed(SESSION, pExit, a3, 3), bytes32(0));
        assertEq(_remainder(SESSION), FUND - a3, "exactly the final cumulative left the remainder");
        assertEq(escrow.totalClaimedWei(), a3, "exactly one booking");
        _assertRecorded(SESSION, pExit, 3, a3, block.timestamp + 1 days);

        // Vouchers 1 and 2 (validly signed, unexpired) add nothing more.
        bytes memory alreadySettled =
            abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, SESSION, pExit);
        _revertsOnSubmit(alreadySettled, pExit, SESSION, _signed(SESSION, pExit, a1, 1), bytes32(uint256(1)));
        _revertsOnSubmit(alreadySettled, pExit, SESSION, _signed(SESSION, pExit, a2, 2), bytes32(uint256(2)));
        assertEq(_remainder(SESSION), FUND - a3, "earlier vouchers moved nothing");
        assertEq(escrow.totalClaimedWei(), a3, "no second booking");
    }

    /**
     * @notice At the recorder, each accepted voucher REPLACES the cumulative
     *         state: the state delta between vouchers k-1 and k equals the
     *         voucher delta, the deltas telescope to the final cumulative, and
     *         the state never holds the sum of the chain.
     */
    function test_recorder_replaces_cumulative_state_delta_equals_voucher_delta() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;
        // Non-decreasing chain including an equal step (replacement, not addition).
        uint256[4] memory cum = [uint256(0.05 ether), 0.2 ether, 0.2 ether, 0.5 ether];

        uint256 paid;
        uint256 previous;
        for (uint256 k = 0; k < cum.length; ++k) {
            vm.expectEmit(true, true, true, true, address(vouchers));
            emit VoucherAuthorized(SESSION, pExit, k + 1, cum[k]);
            assertTrue(_record(SESSION, pExit, k + 1, cum[k], expiry), "within cap");
            _assertRecorded(SESSION, pExit, k + 1, cum[k], expiry);

            // Value newly authorized by voucher k == its delta over voucher k-1.
            assertGe(cum[k], previous, "state never decreases");
            paid += cum[k] - previous;
            previous = cum[k];
            assertEq(paid, cum[k], "running total always equals the current cumulative");
        }
        assertEq(previous, cum[3], "final state is the final cumulative");
        assertNotEq(previous, cum[0] + cum[1] + cum[2] + cum[3], "the sum of the chain never materializes");

        // Replaying any earlier voucher is stale and adds nothing.
        for (uint256 k = 0; k < 3; ++k) {
            vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, k + 1, 4));
            _record(SESSION, pExit, k + 1, cum[k], expiry);
        }
        _assertRecorded(SESSION, pExit, 4, cum[3], expiry);
    }

    // ------------------------------------------------------------------
    // 2. Monotonicity — old voucher after newer one
    // ------------------------------------------------------------------

    /**
     * @notice Once the recorder holds nonce 5, a correctly signed older voucher
     *         (nonce 4) submitted through Settlement reverts
     *         Vouchers__StaleNonce(session, provider, 4, 5) — the exact
     *         registry error (code 3003) — and the batch is atomic. The
     *         recorded nonce itself is stale (5, 5); a higher nonce with a lower
     *         amount is Vouchers__AmountNotMonotonic; a higher nonce with a
     *         non-lower amount settles.
     */
    function test_old_voucher_after_newer_recording_reverts_stale_nonce() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;
        assertTrue(_record(SESSION, pExit, 5, 0.5 ether, expiry), "chain advanced to nonce 5");

        // Older voucher: stale nonce with the exact (stale, current) pair.
        _revertsOnSubmit(
            abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, 4, 5),
            pExit,
            SESSION,
            _signedAt(SESSION, pExit, 0.4 ether, 4, expiry),
            bytes32(0)
        );
        assertFalse(settlement.sessionProviderSettled(SESSION, pExit), "no settle mark left behind");
        assertEq(_remainder(SESSION), FUND, "no funds moved");
        _assertRecorded(SESSION, pExit, 5, 0.5 ether, expiry);

        // The recorded nonce itself: (5, 5).
        _revertsOnSubmit(
            abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, 5, 5),
            pExit,
            SESSION,
            _signedAt(SESSION, pExit, 0.5 ether, 5, expiry),
            bytes32(uint256(1))
        );

        // Higher nonce, lower amount: the amount gate speaks after the nonce gate.
        _revertsOnSubmit(
            abi.encodeWithSelector(
                Vouchers.Vouchers__AmountNotMonotonic.selector, SESSION, pExit, 0.4 ether, 0.5 ether
            ),
            pExit,
            SESSION,
            _signedAt(SESSION, pExit, 0.4 ether, 6, expiry),
            bytes32(uint256(2))
        );
        assertFalse(settlement.sessionProviderSettled(SESSION, pExit), "still unsettled");
        assertEq(_remainder(SESSION), FUND, "still no funds moved");

        // Higher nonce, higher amount: settles and releases exactly the delta over the untouched escrow.
        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SESSION, pExit, 6, 0.6 ether);
        _submit(pExit, SESSION, _signedAt(SESSION, pExit, 0.6 ether, 6, expiry), bytes32(uint256(3)));
        assertEq(_remainder(SESSION), FUND - 0.6 ether, "the settled cumulative left the remainder");
        assertTrue(settlement.sessionProviderSettled(SESSION, pExit), "pair consumed");
    }

    /**
     * @notice After a batch consumed (session, provider) with nonce 3, an older
     *         voucher (nonce 2) in a NEW batch reverts Settlement__SessionAlreadySettled
     *         — the settle-once gate precedes the chain rules — and so does a
     *         newer one (nonce 4): the pair pays at most once. An old, expired,
     *         lower voucher is rejected by the same first gate. Nothing moves.
     */
    function test_old_voucher_after_settled_batch_reverts_session_already_settled() public {
        _openSession(SESSION, FUND);
        _submit(pExit, SESSION, _signed(SESSION, pExit, 0.3 ether, 3), bytes32(0));
        assertEq(_remainder(SESSION), FUND - 0.3 ether);

        bytes memory alreadySettled =
            abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, SESSION, pExit);

        // Older voucher, fresh batch content: settle-once gate.
        _revertsOnSubmit(alreadySettled, pExit, SESSION, _signed(SESSION, pExit, 0.2 ether, 2), bytes32(uint256(1)));

        // Newer voucher: the consumed pair can never settle again either.
        _revertsOnSubmit(alreadySettled, pExit, SESSION, _signed(SESSION, pExit, 0.4 ether, 4), bytes32(uint256(2)));

        // Precedence: old + expired + lower amount still names the settle-once gate.
        _revertsOnSubmit(
            alreadySettled,
            pExit,
            SESSION,
            _signedAt(SESSION, pExit, 0.1 ether, 1, block.timestamp - 1),
            bytes32(uint256(3))
        );

        assertEq(_remainder(SESSION), FUND - 0.3 ether, "no voucher moved additional funds");
        assertEq(escrow.totalClaimedWei(), 0.3 ether, "exactly one booking for the chain");
        _assertRecorded(SESSION, pExit, 3, 0.3 ether, block.timestamp + 1 days);
    }

    // ------------------------------------------------------------------
    // 3. Provider binding
    // ------------------------------------------------------------------

    /**
     * @notice A voucher names its provider in the signed digest. A different
     *         circuit hop (pMiddle) submitting the pExit-signed voucher reverts
     *         Settlement__InvalidVoucherSignature(session, pMiddle); the
     *         symmetric case is identical; an Active provider outside the
     *         circuit is Settlement__ProviderNotInSession. The rejected
     *         attempts leave the vouchers redeemable by their own providers.
     */
    function test_voucher_for_provider_a_cannot_be_redeemed_by_provider_b() public {
        _openSession(SESSION, FUND);
        Settlement.VoucherClaim memory forExit = _signed(SESSION, pExit, 0.3 ether, 1);
        Settlement.VoucherClaim memory forMiddle = _signed(SESSION, pMiddle, 0.2 ether, 1);

        // pMiddle (in the circuit) submits the voucher signed for pExit.
        _expectInvalidSignature(SESSION, pMiddle);
        _submit(pMiddle, SESSION, forExit, bytes32(0));
        assertFalse(settlement.sessionProviderSettled(SESSION, pMiddle), "pMiddle pair untouched");

        // Symmetry: pExit cannot redeem pMiddle's voucher either.
        _expectInvalidSignature(SESSION, pExit);
        _submit(pExit, SESSION, forMiddle, bytes32(uint256(1)));
        assertFalse(settlement.sessionProviderSettled(SESSION, pExit), "pExit pair untouched");

        // An Active provider that is not part of the session is refused earlier
        // in the gate order, by name.
        registerActive(outsider, StarsConfig.ROLE_EXIT, StarsConfig.TIER_ENTERPRISE);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__ProviderNotInSession.selector, SESSION, outsider));
        _submit(outsider, SESSION, forExit, bytes32(uint256(2)));

        _assertNothingBooked(SESSION, pExit);
        assertEq(_remainder(SESSION), FUND, "no funds moved by any foreign redemption");

        // The very same voucher bytes redeem normally for the provider they name.
        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SESSION, pExit, 1, 0.3 ether);
        _submit(pExit, SESSION, forExit, bytes32(uint256(3)));
        _submit(pMiddle, SESSION, forMiddle, bytes32(uint256(4)));
        assertEq(_remainder(SESSION), FUND - 0.5 ether, "each provider redeemed exactly its own chain");
    }

    // ------------------------------------------------------------------
    // 4. Session binding
    // ------------------------------------------------------------------

    /**
     * @notice A voucher is bound to its circuit hash. Signed for session B and
     *         presented for a live session A it reverts
     *         Settlement__InvalidVoucherSignature(A, provider) — the digest
     *         recomputes with A; a claim whose sessionId field disagrees with
     *         its parallel sessionIds entry is Settlement__MalformedBatch; a
     *         voucher for an unopened session is Settlement__UnknownSession.
     */
    function test_voucher_for_another_session_is_rejected() public {
        bytes32 other = keccak256("vouchers-incremental-other-session");
        _openSession(SESSION, FUND);
        _openSession(other, FUND); // live sibling session: same client, same hops

        uint256 expiry = block.timestamp + 1 days;
        // Signed for `other`, presented as SESSION's claim: the digest is
        // recomputed with SESSION and the signature no longer recovers the client.
        _revertsOnSubmit(
            abi.encodeWithSelector(Settlement.Settlement__InvalidVoucherSignature.selector, SESSION, pExit),
            pExit,
            SESSION,
            _claimWithSignature(
                SESSION, 0.3 ether, 1, expiry, _signature(settlement.voucherDigest(other, pExit, 0.3 ether, 1, expiry))
            ),
            bytes32(0)
        );

        // Signed for SESSION, presented as `other`'s claim: same rejection, other side.
        _revertsOnSubmit(
            abi.encodeWithSelector(Settlement.Settlement__InvalidVoucherSignature.selector, other, pExit),
            pExit,
            other,
            _claimWithSignature(
                other, 0.3 ether, 1, expiry, _signature(settlement.voucherDigest(SESSION, pExit, 0.3 ether, 1, expiry))
            ),
            bytes32(uint256(1))
        );

        // Parallel-entry disagreement: the claim's own sessionId must match its slot.
        bytes32[] memory ids = new bytes32[](1);
        ids[0] = SESSION;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](1);
        claims[0] = _signed(other, pExit, 0.3 ether, 1);
        vm.expectRevert(Settlement.Settlement__MalformedBatch.selector);
        vm.prank(pExit);
        settlement.submitBatch(pExit, ids, claims, bytes32(uint256(2)));

        // Unknown session: no escrow exists for it.
        bytes32 ghost = keccak256("vouchers-incremental-ghost-session");
        _revertsOnSubmit(
            abi.encodeWithSelector(Settlement.Settlement__UnknownSession.selector, ghost),
            pExit,
            ghost,
            _signed(ghost, pExit, 0.3 ether, 1),
            bytes32(uint256(3))
        );

        assertEq(_remainder(SESSION), FUND, "SESSION untouched");
        assertEq(_remainder(other), FUND, "other session untouched");
        assertEq(escrow.totalClaimedWei(), 0, "nothing booked anywhere");
    }

    // ------------------------------------------------------------------
    // 5. Signature validity / malleability
    // ------------------------------------------------------------------

    /**
     * @notice A wrong recovery param (v flipped, v out of range) is rejected
     *         with Settlement__InvalidVoucherSignature and books nothing.
     */
    function test_signature_wrong_v_reverts() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;
        bytes32 digest = settlement.voucherDigest(SESSION, pExit, 0.3 ether, 1, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);
        assertTrue(adapter.verify(client, digest, abi.encodePacked(r, s, v)), "control: the real v verifies");

        // v flipped.
        _expectInvalidSignature(SESSION, pExit);
        _submit(
            pExit,
            SESSION,
            _claimWithSignature(SESSION, 0.3 ether, 1, expiry, abi.encodePacked(r, s, uint8(v == 27 ? 28 : 27))),
            bytes32(0)
        );

        // v out of the {27, 28} range.
        _expectInvalidSignature(SESSION, pExit);
        _submit(
            pExit,
            SESSION,
            _claimWithSignature(SESSION, 0.3 ether, 1, expiry, abi.encodePacked(r, s, uint8(29))),
            bytes32(uint256(1))
        );
        _expectInvalidSignature(SESSION, pExit);
        _submit(
            pExit,
            SESSION,
            _claimWithSignature(SESSION, 0.3 ether, 1, expiry, abi.encodePacked(r, s, uint8(255))),
            bytes32(uint256(2))
        );

        // The precompile accepts neither 0 nor 1 as aliases of 27/28 here.
        _expectInvalidSignature(SESSION, pExit);
        _submit(
            pExit,
            SESSION,
            _claimWithSignature(SESSION, 0.3 ether, 1, expiry, abi.encodePacked(r, s, uint8(0))),
            bytes32(uint256(3))
        );
        _expectInvalidSignature(SESSION, pExit);
        _submit(
            pExit,
            SESSION,
            _claimWithSignature(SESSION, 0.3 ether, 1, expiry, abi.encodePacked(r, s, uint8(1))),
            bytes32(uint256(4))
        );

        _assertNothingBooked(SESSION, pExit);
    }

    /**
     * @notice A wrong r or s (one wei off, one bit flipped) is rejected with
     *         Settlement__InvalidVoucherSignature and books nothing.
     */
    function test_signature_wrong_s_or_r_reverts() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;
        bytes32 digest = settlement.voucherDigest(SESSION, pExit, 0.3 ether, 1, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);

        bytes32[4] memory variants =
            [bytes32(uint256(s) + 1), s ^ bytes32(uint256(1)), bytes32(uint256(r) + 1), r ^ bytes32(uint256(1))];
        for (uint256 i = 0; i < 2; ++i) {
            _expectInvalidSignature(SESSION, pExit);
            _submit(
                pExit,
                SESSION,
                _claimWithSignature(SESSION, 0.3 ether, 1, expiry, abi.encodePacked(r, variants[i], v)),
                bytes32(uint256(i))
            );
        }
        for (uint256 i = 2; i < 4; ++i) {
            _expectInvalidSignature(SESSION, pExit);
            _submit(
                pExit,
                SESSION,
                _claimWithSignature(SESSION, 0.3 ether, 1, expiry, abi.encodePacked(variants[i], s, v)),
                bytes32(uint256(i))
            );
        }

        // Malformed encodings: truncated, extended, empty.
        bytes memory truncated = abi.encodePacked(r, s);
        bytes memory extended = bytes.concat(abi.encodePacked(r, s, v), hex"00");
        _expectInvalidSignature(SESSION, pExit);
        _submit(pExit, SESSION, _claimWithSignature(SESSION, 0.3 ether, 1, expiry, truncated), bytes32(uint256(4)));
        _expectInvalidSignature(SESSION, pExit);
        _submit(pExit, SESSION, _claimWithSignature(SESSION, 0.3 ether, 1, expiry, extended), bytes32(uint256(5)));
        _expectInvalidSignature(SESSION, pExit);
        _submit(pExit, SESSION, _claimWithSignature(SESSION, 0.3 ether, 1, expiry, hex""), bytes32(uint256(6)));

        _assertNothingBooked(SESSION, pExit);
    }

    /**
     * @notice A flipped sign (s' = n - s) with the ORIGINAL v is rejected: the
     *         negated point does not recover the client for that v.
     */
    function test_signature_flipped_sign_reverts() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;
        bytes32 digest = settlement.voucherDigest(SESSION, pExit, 0.3 ether, 1, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);
        bytes32 flipped = bytes32(SECP256K1_N - uint256(s));
        assertTrue(flipped != s, "s is not its own negation");

        _expectInvalidSignature(SESSION, pExit);
        _submit(
            pExit,
            SESSION,
            _claimWithSignature(SESSION, 0.3 ether, 1, expiry, abi.encodePacked(r, flipped, v)),
            bytes32(0)
        );

        _assertNothingBooked(SESSION, pExit);
    }

    /**
     * @notice Signatures over the wrong digest are rejected: a different
     *         amount, a different nonce, a foreign byte string, or the right
     *         digest signed by a key that is not the escrow client.
     */
    function test_signature_over_wrong_digest_or_wrong_key_reverts() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;

        // Signed over the digest of a different amount / nonce.
        bytes memory wrongAmount = _signature(settlement.voucherDigest(SESSION, pExit, 0.3 ether + 1, 1, expiry));
        _expectInvalidSignature(SESSION, pExit);
        _submit(pExit, SESSION, _claimWithSignature(SESSION, 0.3 ether, 1, expiry, wrongAmount), bytes32(0));

        bytes memory wrongNonce = _signature(settlement.voucherDigest(SESSION, pExit, 0.3 ether, 2, expiry));
        _expectInvalidSignature(SESSION, pExit);
        _submit(pExit, SESSION, _claimWithSignature(SESSION, 0.3 ether, 1, expiry, wrongNonce), bytes32(uint256(1)));

        // Signed over a byte string that is not the typed digest.
        bytes memory wrongDigest = _signature(keccak256("not-a-voucher-digest"));
        _expectInvalidSignature(SESSION, pExit);
        _submit(pExit, SESSION, _claimWithSignature(SESSION, 0.3 ether, 1, expiry, wrongDigest), bytes32(uint256(2)));

        // Right digest, wrong key (not the escrow client).
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(0xBAD, settlement.voucherDigest(SESSION, pExit, 0.3 ether, 1, expiry));
        _expectInvalidSignature(SESSION, pExit);
        _submit(
            pExit,
            SESSION,
            _claimWithSignature(SESSION, 0.3 ether, 1, expiry, abi.encodePacked(r, s, v)),
            bytes32(uint256(3))
        );

        _assertNothingBooked(SESSION, pExit);
    }

    /**
     * @notice LOW-S POLICY (see ERC1271Adapter.t.sol): the high-s twin
     *         (r, n - s, v flipped) of a valid signature is REJECTED by the
     *         EOA gate — it cannot settle even once, reverting with
     *         Settlement__InvalidVoucherSignature before any booking. The
     *         batch id hashes the signature bytes, so the twin yields a
     *         DIFFERENT batch id (the batch-level replay key is not
     *         canonical), yet safety never rests on that difference alone:
     *         the twin is blocked at the gate before settlement, and the
     *         per-(session, provider) settle-once gate still rejects any
     *         replay after it — defense in depth.
     */
    function test_high_s_twin_rejected_by_gate_cannot_double_settle() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;
        bytes32 digest = settlement.voucherDigest(SESSION, pExit, 0.3 ether, 1, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);
        bytes32 twinS = bytes32(SECP256K1_N - uint256(s));
        uint8 twinV = v == 27 ? 28 : 27;
        bytes memory original = abi.encodePacked(r, s, v);
        bytes memory twin = abi.encodePacked(r, twinS, twinV);

        // The low-s original is a valid credential; the twin is not — the
        // gate's low-s ceiling rejects it outright.
        assertTrue(adapter.verify(client, digest, original), "original verifies");
        assertFalse(adapter.verify(client, digest, twin), "high-s twin rejected (EIP-2-style low-s policy)");

        // First layer: the twin cannot even settle once — the gate rejects it
        // before the settle-once bookkeeping, so nothing is recorded.
        bytes32[] memory ids = new bytes32[](1);
        ids[0] = SESSION;
        Settlement.VoucherClaim[] memory twinClaims = new Settlement.VoucherClaim[](1);
        twinClaims[0] = _claimWithSignature(SESSION, 0.3 ether, 1, expiry, twin);
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__InvalidVoucherSignature.selector, SESSION, pExit));
        vm.prank(pExit);
        settlement.submitBatch(pExit, ids, twinClaims, bytes32(0));
        _assertNothingBooked(SESSION, pExit);

        // The original settles exactly once; the batch id hashes the
        // signature bytes, so the twin's content hash differs from the
        // executed batch id (the batch-level replay key is not canonical).
        bytes32 batchId =
            _submit(pExit, SESSION, _claimWithSignature(SESSION, 0.3 ether, 1, expiry, original), bytes32(0));
        bytes32 twinBatchId = keccak256(abi.encode(pExit, ids, twinClaims, bytes32(0)));
        assertNotEq(twinBatchId, batchId, "signature bytes are hashed into the batch id");

        // Second layer: with the pair consumed, the same twin batch is now
        // rejected by the settle-once gate — one booking, paid once.
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, SESSION, pExit));
        vm.prank(pExit);
        settlement.submitBatch(pExit, ids, twinClaims, bytes32(0));

        assertEq(_remainder(SESSION), FUND - 0.3 ether, "no second booking");
        assertEq(escrow.totalClaimedWei(), 0.3 ether, "paid once");
    }

    // ------------------------------------------------------------------
    // 6. EIP-712 domain separation
    // ------------------------------------------------------------------

    /**
     * @notice The contract's DOMAIN_SEPARATOR and voucherDigest equal an
     *         independent EIP-712 derivation from (name, version, chainId,
     *         verifyingContract) — the baseline for the replay tests below.
     */
    function test_domain_separator_and_digest_match_independent_derivation() public view {
        bytes32 domain = _domainSeparator(block.chainid, address(settlement));
        assertEq(settlement.DOMAIN_SEPARATOR(), domain, "domain separator derivation");

        bytes32 structHash = _structHash(SESSION, pExit, 0.3 ether, 7, 1_700_000_000);
        assertEq(
            settlement.voucherDigest(SESSION, pExit, 0.3 ether, 7, 1_700_000_000),
            keccak256(abi.encodePacked("\x19\x01", domain, structHash)),
            "typed digest derivation"
        );
    }

    /**
     * @notice A voucher signed under ANOTHER chain id's domain is rejected with
     *         Settlement__InvalidVoucherSignature — computed directly, and
     *         fork-like after vm.chainId (the deployed contract's domain stays
     *         pinned to its construction chain id). The home-chain signature
     *         still settles afterwards.
     */
    function test_voucher_signed_for_another_chain_id_is_rejected() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;
        bytes32 structHash = _structHash(SESSION, pExit, 0.3 ether, 1, expiry);
        // The chain ids are read through an EXTERNAL call: the optimizer may
        // re-materialize a bare `block.chainid` local as a fresh CHAINID read
        // after vm.chainId below, which would silently alias home and foreign.
        ChainIdProbe probe = new ChainIdProbe();
        uint256 homeChainId = probe.get();
        uint256 foreignChainId = homeChainId + 1;

        // Direct derivation under the foreign chain id.
        bytes32 foreignDigest =
            keccak256(abi.encodePacked("\x19\x01", _domainSeparator(foreignChainId, address(settlement)), structHash));
        assertNotEq(
            foreignDigest, settlement.voucherDigest(SESSION, pExit, 0.3 ether, 1, expiry), "foreign digest differs"
        );
        _expectInvalidSignature(SESSION, pExit);
        _submit(
            pExit, SESSION, _claimWithSignature(SESSION, 0.3 ether, 1, expiry, _signature(foreignDigest)), bytes32(0)
        );

        // Fork-like: the chain id moves; the contract's immutable domain does not.
        vm.chainId(foreignChainId);
        assertEq(probe.get(), foreignChainId, "chain id changed");
        assertNotEq(probe.get(), homeChainId, "home and foreign chain ids differ");
        bytes32 forkDigest =
            keccak256(abi.encodePacked("\x19\x01", _domainSeparator(probe.get(), address(settlement)), structHash));
        assertEq(forkDigest, foreignDigest, "a wallet on the new chain signs the foreign digest");
        assertEq(
            settlement.DOMAIN_SEPARATOR(),
            _domainSeparator(homeChainId, address(settlement)),
            "domain separator pinned at construction"
        );
        assertNotEq(
            settlement.DOMAIN_SEPARATOR(),
            _domainSeparator(probe.get(), address(settlement)),
            "the new chain id is foreign to the deployed contract"
        );
        _expectInvalidSignature(SESSION, pExit);
        _submit(
            pExit,
            SESSION,
            _claimWithSignature(SESSION, 0.3 ether, 1, expiry, _signature(forkDigest)),
            bytes32(uint256(1))
        );
        _assertNothingBooked(SESSION, pExit);

        // The home-chain signature (digest still derived from the pinned domain) settles.
        _submit(pExit, SESSION, _signed(SESSION, pExit, 0.3 ether, 1), bytes32(uint256(2)));
        assertEq(_remainder(SESSION), FUND - 0.3 ether, "home-chain voucher settled");
    }

    /**
     * @notice A voucher signed for a DIFFERENT verifying contract (a second
     *         Settlement deployment on the same chain) is rejected: the domain
     *         separators and digests differ, the gate rejects the signature
     *         against the home digest, and submitBatch reverts
     *         Settlement__InvalidVoucherSignature.
     */
    function test_voucher_signed_for_another_verifying_contract_is_rejected() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;
        Settlement other = new Settlement(address(this), address(registry), address(escrow), address(vouchers));
        assertNotEq(other.DOMAIN_SEPARATOR(), settlement.DOMAIN_SEPARATOR(), "domain binds the verifying contract");

        bytes32 homeDigest = settlement.voucherDigest(SESSION, pExit, 0.3 ether, 1, expiry);
        bytes32 otherDigest = other.voucherDigest(SESSION, pExit, 0.3 ether, 1, expiry);
        assertNotEq(otherDigest, homeDigest, "typed digests differ per contract");

        bytes memory sig = _signature(otherDigest);
        assertFalse(
            adapter.verify(client, homeDigest, sig), "gate-level: foreign-contract signature does not verify at home"
        );
        assertTrue(adapter.verify(client, otherDigest, sig), "control: it verifies against its own contract's digest");

        _expectInvalidSignature(SESSION, pExit);
        _submit(pExit, SESSION, _claimWithSignature(SESSION, 0.3 ether, 1, expiry, sig), bytes32(0));
        _assertNothingBooked(SESSION, pExit);
    }

    // ------------------------------------------------------------------
    // 8. Expiry — exact boundary second
    // ------------------------------------------------------------------

    /**
     * @notice A voucher expiring at T is accepted when block.timestamp == T and
     *         dead at T + 1: Vouchers__VoucherExpired(session, T, T + 1)
     *         propagates through submitBatch (registry code 3056), the batch is
     *         atomic, and a fresh voucher for the same pair still settles.
     */
    function test_expiry_boundary_exact_second() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 hours;
        Settlement.VoucherClaim memory atBoundary = _signedAt(SESSION, pExit, 0.3 ether, 1, expiry);
        Settlement.VoucherClaim memory dead = _signedAt(SESSION, pMiddle, 0.2 ether, 1, expiry);

        // At the expiry second itself: accepted.
        vm.warp(expiry);
        assertEq(block.timestamp, expiry);
        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SESSION, pExit, 1, 0.3 ether);
        _submit(pExit, SESSION, atBoundary, bytes32(0));
        assertEq(_remainder(SESSION), FUND - 0.3 ether, "boundary voucher settled");

        // One second later: dead, with the exact (expiry, blockTimestamp) args.
        vm.warp(expiry + 1);
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__VoucherExpired.selector, SESSION, expiry, expiry + 1));
        _submit(pMiddle, SESSION, dead, bytes32(uint256(1)));
        assertFalse(settlement.sessionProviderSettled(SESSION, pMiddle), "no settle mark left behind");
        assertEq(_remainder(SESSION), FUND - 0.3 ether, "no funds moved by the dead voucher");
        (uint256 n,,) = vouchers.getVoucher(SESSION, pMiddle);
        assertEq(n, 0, "no record left behind");

        // Liveness: the same pair settles with a fresh voucher.
        _submit(pMiddle, SESSION, _signed(SESSION, pMiddle, 0.2 ether, 1), bytes32(uint256(2)));
        assertEq(_remainder(SESSION), FUND - 0.5 ether, "fresh voucher settled");
    }

    // ------------------------------------------------------------------
    // 9. Replay after settlement
    // ------------------------------------------------------------------

    /**
     * @notice A voucher already included in a settled batch cannot be redeemed
     *         again: identical batch content reverts Settlement__BatchAlreadyExecuted,
     *         new batch content carrying the same voucher reverts
     *         Settlement__SessionAlreadySettled, and that holds after the batch
     *         is finalized. The escrow books the voucher exactly once.
     */
    function test_replay_after_settlement_same_and_new_batch_rejected() public {
        _openSession(SESSION, FUND);
        Settlement.VoucherClaim memory claim = _signed(SESSION, pExit, 0.3 ether, 3);
        bytes32 batchId = _submit(pExit, SESSION, claim, bytes32(0));
        assertEq(_remainder(SESSION), FUND - 0.3 ether);

        // Identical content: the content-hash id already executed.
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__BatchAlreadyExecuted.selector, batchId));
        _submit(pExit, SESSION, claim, bytes32(0));

        // New content (different receipts root), same voucher: settle-once gate.
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, SESSION, pExit));
        _submit(pExit, SESSION, claim, bytes32(uint256(1)));

        // Still true after finalization paid the batch out.
        warpPastDisputeWindow(batchId);
        settlement.finalizeBatch(batchId);
        uint256 roleWei = settlement.providerRoleShare(0.3 ether, StarsConfig.ROLE_EXIT);
        (, uint256 treasuryWei, uint256 validatorWei, uint256 securityWei, uint256 ecosystemWei) =
            settlement.splitAmounts(0.3 ether);
        uint256 bookedWei = roleWei + treasuryWei + validatorWei + securityWei + ecosystemWei;
        assertEq(escrow.totalPaidOutWei(), bookedWei, "batch paid out its booked split");
        assertEq(escrow.totalClaimedWei(), bookedWei, "the unrouted slice returned to the remainder");
        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, SESSION, pExit));
        _submit(pExit, SESSION, claim, bytes32(uint256(2)));

        assertEq(escrow.totalPaidOutWei(), bookedWei, "no second payout");
        assertEq(escrow.totalClaimedWei(), bookedWei, "no second booking");
        assertEq(_remainder(SESSION), FUND - bookedWei, "no second release");
    }

    /**
     * @notice Two claims for the same (session, provider) inside ONE batch
     *         (nonces 1 and 2, both correctly signed) revert
     *         Settlement__SessionAlreadySettled on the second entry and the
     *         whole batch unwinds — no path pays a chain twice, not even in a
     *         single transaction.
     */
    function test_duplicate_pair_inside_one_batch_is_atomic() public {
        _openSession(SESSION, FUND);
        bytes32[] memory ids = new bytes32[](2);
        ids[0] = SESSION;
        ids[1] = SESSION;
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](2);
        claims[0] = _signed(SESSION, pExit, 0.2 ether, 1);
        claims[1] = _signed(SESSION, pExit, 0.5 ether, 2);

        vm.expectRevert(abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, SESSION, pExit));
        vm.prank(pExit);
        settlement.submitBatch(pExit, ids, claims, bytes32(0));

        _assertNothingBooked(SESSION, pExit);
        assertEq(escrow.totalClaimedWei(), 0, "nothing booked");
    }

    // ------------------------------------------------------------------
    // 10. Events — exactly one per settled claim
    // ------------------------------------------------------------------

    /**
     * @notice Every successful redemption emits EXACTLY one VoucherAuthorized
     *         (indexed session + provider, nonce, amount) and one
     *         SessionSettled (claimedWei == the amount that left the escrow
     *         remainder for that session). A three-session batch emits exactly
     *         three of each, in claim order, and nothing from any other emitter.
     */
    function test_redemption_emits_exactly_one_voucher_event_per_claim() public {
        bytes32[3] memory ids = [keccak256("vi-events-1"), keccak256("vi-events-2"), keccak256("vi-events-3")];
        uint256[3] memory amounts = [uint256(0.1 ether), 0.2 ether, 0.3 ether];
        for (uint256 i = 0; i < 3; ++i) {
            _openSession(ids[i], FUND);
        }

        bytes32[] memory sessionIds = new bytes32[](3);
        Settlement.VoucherClaim[] memory claims = new Settlement.VoucherClaim[](3);
        for (uint256 i = 0; i < 3; ++i) {
            sessionIds[i] = ids[i];
            claims[i] = _signed(ids[i], pExit, amounts[i], 1);
        }

        vm.recordLogs();
        vm.prank(pExit);
        settlement.submitBatch(pExit, sessionIds, claims, bytes32(0));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        uint256 voucherEvents;
        uint256 settledEvents;
        for (uint256 i = 0; i < logs.length; ++i) {
            Vm.Log memory log = logs[i];
            if (log.topics.length > 0 && log.topics[0] == VOUCHER_AUTHORIZED_TOPIC) {
                assertEq(log.emitter, address(vouchers), "VoucherAuthorized only from Vouchers");
                voucherEvents++;
                uint256 idx = voucherEvents - 1;
                assertEq(log.topics.length, 3, "two indexed topics");
                assertEq(log.topics[1], ids[idx], "indexed session");
                assertEq(address(uint160(uint256(log.topics[2]))), pExit, "indexed provider");
                (uint256 nonce, uint256 amount) = abi.decode(log.data, (uint256, uint256));
                assertEq(nonce, 1, "event nonce");
                // The event amount is the delta that left this session's remainder.
                assertEq(amount, FUND - _remainder(ids[idx]), "event amount == released delta");
                assertEq(amount, amounts[idx], "event amount == claim");
            } else if (log.topics.length > 0 && log.topics[0] == SESSION_SETTLED_TOPIC) {
                assertEq(log.emitter, address(settlement), "SessionSettled only from Settlement");
                settledEvents++;
                uint256 idx = settledEvents - 1;
                assertEq(log.topics[1], ids[idx], "indexed session");
                assertEq(address(uint160(uint256(log.topics[2]))), pExit, "indexed provider");
                (uint8 roleBit, uint256 claimedWei, uint256 providerWei) =
                    abi.decode(log.data, (uint8, uint256, uint256));
                assertEq(roleBit, StarsConfig.ROLE_EXIT, "role bit");
                assertEq(claimedWei, amounts[idx], "claimed == released delta");
                assertEq(
                    providerWei, settlement.providerRoleShare(amounts[idx], StarsConfig.ROLE_EXIT), "provider slice"
                );
            }
        }
        assertEq(voucherEvents, 3, "exactly one VoucherAuthorized per settled claim");
        assertEq(settledEvents, 3, "exactly one SessionSettled per settled claim");
        for (uint256 i = 0; i < 3; ++i) {
            assertTrue(settlement.sessionProviderSettled(ids[i], pExit), "every claim consumed its pair once");
            assertEq(_remainder(ids[i]), FUND - amounts[i], "every session released exactly its claim");
        }
    }

    // ------------------------------------------------------------------
    // 11. Sequence (nonce) ordering
    // ------------------------------------------------------------------

    /**
     * @notice The sequence is strictly increasing but need not be consecutive:
     *         1 -> 5 is accepted (a gap), 4 and 2 after 5 are stale, the
     *         recorded nonce is stale on replay, an equal amount at a higher
     *         nonce is accepted, a lower amount is not. Through Settlement, a
     *         signed voucher behind the recorded sequence reverts
     *         Vouchers__StaleNonce and the next valid nonce settles.
     */
    function test_out_of_order_sequences_rejected_gaps_allowed() public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;

        assertTrue(_record(SESSION, pExit, 1, 0.1 ether, expiry), "nonce 1");
        assertTrue(_record(SESSION, pExit, 5, 0.5 ether, expiry), "gap to nonce 5 accepted");

        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, 4, 5));
        _record(SESSION, pExit, 4, 0.4 ether, expiry);
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, 2, 5));
        _record(SESSION, pExit, 2, 0.5 ether, expiry);
        vm.expectRevert(abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, 5, 5));
        _record(SESSION, pExit, 5, 0.5 ether, expiry);

        assertTrue(_record(SESSION, pExit, 6, 0.5 ether, expiry), "equal amount, higher nonce");
        vm.expectRevert(
            abi.encodeWithSelector(Vouchers.Vouchers__AmountNotMonotonic.selector, SESSION, pExit, 0.4 ether, 0.5 ether)
        );
        _record(SESSION, pExit, 7, 0.4 ether, expiry);
        _assertRecorded(SESSION, pExit, 6, 0.5 ether, expiry);

        // Settlement path: a signed voucher behind the recorded sequence is stale...
        _revertsOnSubmit(
            abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, 5, 6),
            pExit,
            SESSION,
            _signedAt(SESSION, pExit, 0.5 ether, 5, expiry),
            bytes32(0)
        );
        assertFalse(settlement.sessionProviderSettled(SESSION, pExit), "no settle mark left behind");
        assertEq(_remainder(SESSION), FUND, "no funds moved");

        // ...and the next valid nonce settles the pair.
        _submit(pExit, SESSION, _signedAt(SESSION, pExit, 0.7 ether, 7, expiry), bytes32(uint256(1)));
        assertEq(_remainder(SESSION), FUND - 0.7 ether, "nonce 7 settled");
        _assertRecorded(SESSION, pExit, 7, 0.7 ether, expiry);
    }

    // ------------------------------------------------------------------
    // Fuzz campaigns
    // ------------------------------------------------------------------

    /**
     * @notice PROPERTY: for a random chain of CHAIN_LEN cumulative vouchers and
     *         a random redemption order, (a) the recorder accepts exactly the
     *         prefix maxima of the order, each once; (b) the recorded cumulative
     *         and the telescoped sum of accepted deltas equal the FINAL
     *         cumulative regardless of order; (c) on a fresh session carrying the
     *         same chain, the final voucher settled through Settlement releases
     *         exactly the final cumulative, after which NO voucher of the chain —
     *         any nonce, in the fuzzed order — can pay again.
     */
    function testFuzz_chain_random_redemption_order_pays_final_cumulative_once(uint256 amountSeed, uint256 orderSeed)
        public
    {
        _openSession(SESSION, FUND);
        _openSession(SETTLE_SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;

        // Random non-decreasing chain: strictly increasing cumulatives <= FUND.
        uint256[CHAIN_LEN] memory cum;
        uint256 stepCap = FUND / CHAIN_LEN;
        cum[0] = boundAmount(_random(amountSeed, 0), 1, stepCap);
        for (uint256 i = 1; i < CHAIN_LEN; ++i) {
            cum[i] = cum[i - 1] + boundAmount(_random(amountSeed, i), 1, stepCap);
        }
        assertLe(cum[CHAIN_LEN - 1], FUND, "chain fits the escrow");

        // Random permutation of the voucher indices (Fisher–Yates over _random).
        uint256[CHAIN_LEN] memory order;
        for (uint256 i = 0; i < CHAIN_LEN; ++i) {
            order[i] = i;
        }
        for (uint256 i = CHAIN_LEN - 1; i > 0; --i) {
            uint256 j = _random(orderSeed, i) % (i + 1);
            (order[i], order[j]) = (order[j], order[i]);
        }

        // (a)+(b) Recorder level, fuzzed order.
        uint256 paid;
        uint256 previous;
        uint256 accepted;
        uint256 recordedNonce;
        for (uint256 i = 0; i < CHAIN_LEN; ++i) {
            uint256 idx = order[i];
            uint256 nonce = idx + 1;
            (recordedNonce,,) = vouchers.getVoucher(SESSION, pExit);
            if (nonce > recordedNonce) {
                assertTrue(_record(SESSION, pExit, nonce, cum[idx], expiry), "prefix maximum accepted");
                accepted++;
                (, uint256 recorded,) = vouchers.getVoucher(SESSION, pExit);
                assertGe(recorded, previous, "state never decreases");
                paid += recorded - previous; // the delta newly authorized by this voucher
                previous = recorded;
                assertEq(paid, cum[idx], "telescoped total == current cumulative");
            } else {
                vm.expectRevert(
                    abi.encodeWithSelector(Vouchers.Vouchers__StaleNonce.selector, SESSION, pExit, nonce, recordedNonce)
                );
                _record(SESSION, pExit, nonce, cum[idx], expiry);
            }
        }
        assertGe(accepted, 1, "the first attempt always records");
        assertLe(accepted, CHAIN_LEN, "each voucher records at most once");
        assertEq(previous, cum[CHAIN_LEN - 1], "final state == final cumulative, regardless of order");
        assertEq(paid, cum[CHAIN_LEN - 1], "total paid == final cumulative, regardless of order");

        // (c) Settlement level: the final voucher redeems exactly its cumulative...
        vm.expectEmit(true, true, true, true, address(vouchers));
        emit VoucherAuthorized(SETTLE_SESSION, pExit, CHAIN_LEN, cum[CHAIN_LEN - 1]);
        _submit(
            pExit, SETTLE_SESSION, _signedAt(SETTLE_SESSION, pExit, cum[CHAIN_LEN - 1], CHAIN_LEN, expiry), bytes32(0)
        );
        assertEq(_remainder(SETTLE_SESSION), FUND - cum[CHAIN_LEN - 1], "final cumulative left the escrow");
        assertEq(escrow.totalClaimedWei(), cum[CHAIN_LEN - 1], "one booking");
        _assertRecorded(SETTLE_SESSION, pExit, CHAIN_LEN, cum[CHAIN_LEN - 1], expiry);

        // ...and no voucher of the chain can pay again, in any order.
        bytes memory alreadySettled =
            abi.encodeWithSelector(Settlement.Settlement__SessionAlreadySettled.selector, SETTLE_SESSION, pExit);
        for (uint256 i = 0; i < CHAIN_LEN; ++i) {
            uint256 idx = order[i];
            _revertsOnSubmit(
                alreadySettled,
                pExit,
                SETTLE_SESSION,
                _signedAt(SETTLE_SESSION, pExit, cum[idx], idx + 1, expiry),
                bytes32(uint256(idx + 1))
            );
        }
        assertEq(_remainder(SETTLE_SESSION), FUND - cum[CHAIN_LEN - 1], "no path paid twice");
        assertEq(escrow.totalClaimedWei(), cum[CHAIN_LEN - 1], "still one booking");
    }

    /**
     * @notice PROPERTY: every mutation of a valid voucher signature from a
     *         menu of encoding/curve attacks — v flipped, v out of range, r or s
     *         perturbed by one wei or one bit, flipped sign, a single random bit
     *         flip anywhere in the 65 bytes, truncation, extension, empty bytes,
     *         or a signature over a different amount — is rejected with
     *         Settlement__InvalidVoucherSignature and books nothing.
     */
    function testFuzz_signature_mutations_are_rejected(uint256 mutationSeed) public {
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + 1 days;
        bytes32 digest = settlement.voucherDigest(SESSION, pExit, 0.3 ether, 1, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);
        bytes memory valid = abi.encodePacked(r, s, v);
        assertTrue(adapter.verify(client, digest, valid), "control: the unmodified signature verifies");

        uint256 kind = mutationSeed % 11;
        bytes memory mutated;
        if (kind == 0) {
            mutated = abi.encodePacked(r, s, uint8(v == 27 ? 28 : 27));
        } else if (kind == 1) {
            mutated = abi.encodePacked(r, s, uint8(29 + (mutationSeed >> 8) % 200));
        } else if (kind == 2) {
            mutated = abi.encodePacked(r, bytes32(uint256(s) + 1), v);
        } else if (kind == 3) {
            mutated = abi.encodePacked(bytes32(uint256(r) + 1), s, v);
        } else if (kind == 4) {
            mutated = abi.encodePacked(r, s ^ bytes32(uint256(1) << ((mutationSeed >> 8) % 256)), v);
        } else if (kind == 5) {
            mutated = abi.encodePacked(r ^ bytes32(uint256(1) << ((mutationSeed >> 8) % 256)), s, v);
        } else if (kind == 6) {
            mutated = abi.encodePacked(r, bytes32(SECP256K1_N - uint256(s)), v); // flipped sign, same v
        } else if (kind == 7) {
            // One random bit flip anywhere in the 65 bytes (on a COPY: memory
            // assignment of a dynamic bytes is a reference, not a clone).
            uint256 bit = (mutationSeed >> 8) % 520;
            mutated = bytes.concat(valid);
            mutated[bit / 8] = bytes1(uint8(mutated[bit / 8]) ^ uint8(1 << (bit % 8)));
        } else if (kind == 8) {
            mutated = new bytes(64);
            for (uint256 i = 0; i < 64; ++i) {
                mutated[i] = valid[i];
            }
        } else if (kind == 9) {
            mutated = bytes.concat(valid, hex"00");
        } else {
            // A valid client signature over the digest of a DIFFERENT amount.
            mutated = _signature(settlement.voucherDigest(SESSION, pExit, 0.3 ether + 1, 1, expiry));
        }
        assertNotEq(keccak256(mutated), keccak256(valid), "mutation applied");

        _expectInvalidSignature(SESSION, pExit);
        _submit(pExit, SESSION, _claimWithSignature(SESSION, 0.3 ether, 1, expiry, mutated), bytes32(0));
        _assertNothingBooked(SESSION, pExit);
    }

    /**
     * @notice PROPERTY: for any lifetime and any lateness >= 1 s, a voucher
     *         expiring at T = now + lifetime is accepted exactly at T and dead
     *         at T + lateness with Vouchers__VoucherExpired(session, T,
     *         T + lateness); the dead attempt books nothing and the pair
     *         remains settleable with a fresh voucher.
     */
    function testFuzz_expiry_boundary_accepted_at_expiry_dead_after(uint256 lifetime, uint256 lateness) public {
        lifetime = boundAmount(lifetime, 0, 30 days);
        lateness = boundAmount(lateness, 1, 30 days);
        _openSession(SESSION, FUND);
        uint256 expiry = block.timestamp + lifetime;

        vm.warp(expiry);
        _submit(pExit, SESSION, _signedAt(SESSION, pExit, 0.3 ether, 1, expiry), bytes32(0));
        assertEq(_remainder(SESSION), FUND - 0.3 ether, "accepted at expiry");

        uint256 deadAt = expiry + lateness;
        vm.warp(deadAt);
        _revertsOnSubmit(
            abi.encodeWithSelector(Vouchers.Vouchers__VoucherExpired.selector, SESSION, expiry, deadAt),
            pMiddle,
            SESSION,
            _signedAt(SESSION, pMiddle, 0.2 ether, 1, expiry),
            bytes32(uint256(1))
        );
        assertFalse(settlement.sessionProviderSettled(SESSION, pMiddle), "no settle mark left behind");
        assertEq(_remainder(SESSION), FUND - 0.3 ether, "dead voucher moved nothing");

        _submit(pMiddle, SESSION, _signed(SESSION, pMiddle, 0.2 ether, 1), bytes32(uint256(2)));
        assertEq(_remainder(SESSION), FUND - 0.5 ether, "fresh voucher settled");
    }

    /**
     * @notice PROPERTY: the EIP-712 domain separator (and therefore the typed
     *         digest) of any OTHER chain id or verifying contract differs from
     *         the deployed Settlement's — computed independently, never read
     *         back from the contract.
     */
    function testFuzz_domain_separator_separates_foreign_chain_and_contract(uint256 chainSeed, uint256 addressSeed)
        public
        view
    {
        uint256 foreignChainId = boundAmount(chainSeed, block.chainid + 1, type(uint64).max);
        address foreignContract = address(uint160(boundAmount(addressSeed, 1, type(uint160).max)));
        if (foreignContract == address(settlement)) {
            foreignContract = address(1); // deterministic remap; Settlement is never address(1)
        }
        bytes32 home = settlement.DOMAIN_SEPARATOR();
        assertEq(home, _domainSeparator(block.chainid, address(settlement)), "home domain baseline");

        assertNotEq(_domainSeparator(foreignChainId, address(settlement)), home, "foreign chain id");
        assertNotEq(_domainSeparator(block.chainid, foreignContract), home, "foreign verifying contract");
        assertNotEq(_domainSeparator(foreignChainId, foreignContract), home, "both foreign");

        bytes32 structHash = _structHash(SESSION, pExit, 0.3 ether, 1, block.timestamp + 1 days);
        bytes32 homeDigest = settlement.voucherDigest(SESSION, pExit, 0.3 ether, 1, block.timestamp + 1 days);
        assertNotEq(
            keccak256(abi.encodePacked("\x19\x01", _domainSeparator(foreignChainId, address(settlement)), structHash)),
            homeDigest
        );
        assertNotEq(
            keccak256(abi.encodePacked("\x19\x01", _domainSeparator(block.chainid, foreignContract), structHash)),
            homeDigest
        );
    }
}

/**
 * @title ChainIdProbe — opaque CHAINID reader for the chain-id replay test.
 * @notice The Solidity optimizer treats CHAINID as constant within a call and
 *         may re-materialize a `block.chainid`-derived local at its point of
 *         use — after vm.chainId, that silently yields the NEW chain id. An
 *         external call result cannot be forwarded that way, so the test reads
 *         both chain ids through this probe.
 */
contract ChainIdProbe {
    function get() external view returns (uint256) {
        return block.chainid;
    }
}
