// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable2Step} from "../common/Ownable2Step.sol";
import {ReentrancyGuard} from "../common/ReentrancyGuard.sol";
import {EscrowVault} from "./EscrowVault.sol";

/**
 * @title Vouchers — cumulative voucher state per (sessionId, provider).
 * @notice Implements docs/contracts/micropayments.md at skeleton depth. The
 *         happy path has ZERO on-chain voucher transactions: vouchers are
 *         signed incrementally by the client and travel on the control plane.
 *         On-chain state is written only when Settlement consumes the FINAL
 *         voucher of a (session, provider) chain as settlement evidence —
 *         one write per settled claim, never per incremental voucher.
 *
 *         OFF-CHAIN VOUCHER FORMAT (candidate v1, documented here as the norm):
 *         A voucher authorizes a CUMULATIVE amount for one (session, provider):
 *           (sessionId, provider, cumulativeAmountWei, nonce, expiry, pricingVersion)
 *         where
 *           - sessionId is the escrow's circuit hash (session binding —
 *             cross-session replay is impossible by construction);
 *           - cumulativeAmountWei is monotonically non-decreasing per chain;
 *           - nonce is strictly increasing per (session, provider);
 *           - expiry bounds the evidence window (dead vouchers are unusable);
 *           - pricingVersion pins the pricing table for dispute provenance.
 *         The client signs the EIP-712 typed digest of that tuple
 *         (domain: chainId-bound StarsVPN settlement domain, see Settlement);
 *         the signature credential follows the wallet tier: CLASSICAL (EOA
 *         ECDSA, quantum-vulnerable — labeled as such), HYBRID, or
 *         POST-QUANTUM SMART ACCOUNT (ERC-1271 via the adapter).
 *
 *         LAST-VALID-WINS: settlement consumes exactly one voucher per
 *         (session, provider) — the valid one with the highest nonce. Amounts
 *         are cumulative, so a higher-nonce voucher supersedes earlier ones by
 *         REPLACEMENT, never addition; a lower nonce can never re-maximize a
 *         claim (replay/reorder rejection is structural).
 * @dev Events: per docs/api/events.md §4.10 no per-voucher event exists on the
 *      incremental path; VoucherAuthorized here fires ONLY inside settlement
 *      verification (once per settled claim, matching the gas discipline of
 *      docs/contracts/settlement.md §4.2). Naming deviation is recorded in
 *      contracts/README.md.
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract Vouchers is Ownable2Step, ReentrancyGuard {
    // ------------------------------------------------------------------
    // Types
    // ------------------------------------------------------------------

    /// @notice Highest recorded voucher per (sessionId, provider).
    struct VoucherRecord {
        uint256 nonce;
        uint256 cumulativeAmountWei;
        uint256 expiry;
    }

    // ------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------

    event VoucherAuthorized(
        bytes32 indexed sessionId, address indexed provider, uint256 nonce, uint256 cumulativeAmountWei
    );
    event SettlementWired(address indexed settlement);

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    error Vouchers__StaleNonce(bytes32 sessionId, address provider, uint256 staleNonce, uint256 currentNonce);
    error Vouchers__AmountNotMonotonic(
        bytes32 sessionId, address provider, uint256 amountWei, uint256 currentAmountWei
    );
    error Vouchers__VoucherExpired(bytes32 sessionId, uint256 expiry, uint256 blockTimestamp);
    error Vouchers__NotSettlement(address caller);
    error Vouchers__SettlementAlreadyWired();
    error Vouchers__WiringZeroAddress();

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------

    /// @notice sessionId -> provider -> highest recorded voucher.
    mapping(bytes32 => mapping(address => VoucherRecord)) public voucherOf;
    /// @notice Wired exactly once at launch (Settlement is deployed after this contract).
    address public settlement;
    /// @notice Escrow cap source (construction-fixed; deployed before this contract).
    EscrowVault public immutable escrow;

    // ------------------------------------------------------------------
    // Construction / launch wiring
    // ------------------------------------------------------------------

    /**
     * @notice Deploys the voucher recorder bound to the escrow vault (cap checks).
     * @param initialOwner Launch multisig (or deployer during launch wiring).
     * @param escrow_ The EscrowVault whose session remainders bound voucher caps.
     */
    constructor(address initialOwner, address escrow_) Ownable2Step(initialOwner) {
        if (escrow_ == address(0)) revert Vouchers__WiringZeroAddress();
        escrow = EscrowVault(escrow_);
    }

    /// @notice Requires the caller to be the wired Settlement contract.
    modifier onlySettlement() {
        if (msg.sender != settlement) revert Vouchers__NotSettlement(msg.sender);
        _;
    }

    /**
     * @notice One-time launch wiring of the Settlement contract (the only
     *         caller allowed to record vouchers). Immutable afterwards.
     */
    function setSettlement(address newSettlement) external onlyOwner {
        if (settlement != address(0)) revert Vouchers__SettlementAlreadyWired();
        if (newSettlement == address(0)) revert Vouchers__WiringZeroAddress();
        settlement = newSettlement;
        emit SettlementWired(newSettlement);
    }

    // ------------------------------------------------------------------
    // Recording (settlement-verification path only)
    // ------------------------------------------------------------------

    /**
     * @notice Records the final voucher of a (sessionId, provider) chain during
     *         settlement verification. Enforces the chain rules: strictly
     *         increasing nonce, non-decreasing cumulative amount, unexpired.
     * @dev Reverts Vouchers__StaleNonce (docs error registry code 3003),
     *      Vouchers__AmountNotMonotonic, Vouchers__VoucherExpired. The ESCROW
     *      CAP check is returned as a BOOL (never a revert) so Settlement
     *      decides policy and reverts Settlement__VoucherOverCap (code 3002)
     *      when the claim exceeds the session's escrow remainder.
     * @return withinCap True when cumulativeAmountWei fits the escrow remainder.
     */
    function recordVoucher(
        bytes32 sessionId,
        address provider,
        uint256 nonce,
        uint256 cumulativeAmountWei,
        uint256 expiry
    ) external onlySettlement returns (bool withinCap) {
        VoucherRecord storage current = voucherOf[sessionId][provider];
        if (nonce <= current.nonce) {
            revert Vouchers__StaleNonce(sessionId, provider, nonce, current.nonce);
        }
        if (cumulativeAmountWei < current.cumulativeAmountWei) {
            revert Vouchers__AmountNotMonotonic(sessionId, provider, cumulativeAmountWei, current.cumulativeAmountWei);
        }
        if (expiry < block.timestamp) {
            revert Vouchers__VoucherExpired(sessionId, expiry, block.timestamp);
        }

        current.nonce = nonce;
        current.cumulativeAmountWei = cumulativeAmountWei;
        current.expiry = expiry;

        emit VoucherAuthorized(sessionId, provider, nonce, cumulativeAmountWei);

        withinCap = cumulativeAmountWei <= escrow.remainingOfSession(sessionId);
    }

    // ------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------

    /**
     * @notice Highest recorded voucher for (sessionId, provider) — the maximum
     *         a provider may claim, bounded by the escrow cap.
     */
    function getVoucher(bytes32 sessionId, address provider)
        external
        view
        returns (uint256 nonce, uint256 cumulativeAmountWei, uint256 expiry)
    {
        VoucherRecord storage v = voucherOf[sessionId][provider];
        return (v.nonce, v.cumulativeAmountWei, v.expiry);
    }
}
