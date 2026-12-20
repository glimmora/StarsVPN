// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Pausable} from "../common/Pausable.sol";
import {ReentrancyGuard} from "../common/ReentrancyGuard.sol";
import {StarsConfig} from "../common/StarsConfig.sol";
import {ProviderRegistry} from "../registry/ProviderRegistry.sol";
import {RewardsDistributor} from "../rewards/RewardsDistributor.sol";
import {EscrowVault} from "./EscrowVault.sol";
import {Vouchers} from "./Vouchers.sol";
import {ISignatureGate} from "../quill/ERC1271Adapter.sol";

/**
 * @title Settlement — idempotent batch verification, split, dispute window.
 * @notice Implements docs/contracts/settlement.md at skeleton depth. Providers
 *         submit their OWN claim batches (settlement must never become a single
 *         privileged role); every claim carries the client's final voucher
 *         signature, so any client can recompute and independently verify a
 *         batch against its own vouchers. Batches are bounded (MAX_BATCH
 *         candidate = 64 sessions); rejection is atomic — a rejected batch
 *         moves no funds and marks nothing (rejection is by revert, and a
 *         corrected batch is a new submission).
 * @dev VERIFICATION GATES (all must pass, docs §4.2):
 *      1. client voucher signature per claim via the ERC-1271 adapter
 *         (ecrecover for EOAs, ERC-1271 magic value for smart accounts —
 *         Quill-ready; PQ activation is an UPSTREAM DEPENDENCY on the official
 *         ML-DSA precompile and is not claimed active);
 *      2. nonce/amount monotonicity per (session, provider) via Vouchers
 *         (last-valid-wins);
 *      3. escrow balance: each claim fits the session's refundable remainder
 *         (cap check — Settlement__VoucherOverCap), so per-session totals
 *         across providers can never exceed the escrow.
 * @dev IDEMPOTENCY (docs §4.3): per batch — the batchId is a content hash and
 *      executes at most once (replay reverts); per session — each
 *      (session, provider) pair settles at most once.
 * @dev PAYOUT TIMING: batch execution is CREDIT-ONLY — it marks sessions and
 *      books the split, and the STV stays in EscrowVault custody. Provider
 *      payout happens at finalization, DISPUTE_WINDOW (candidate) after
 *      settlement, when the window closed without an upheld dispute; only then
 *      does the settled STV move escrow -> RewardsDistributor (pull-based).
 * @dev SPLIT (all values CANDIDATE constants in StarsConfig): each settled fee F
 *      splits 85% provider share / 15% pools (7/3/3/2 treasury/validator/
 *      security/ecosystem — docs/tokenomics/fee-distribution.md §4.2), and the
 *      claimant receives its role weight of the provider share: entry 20%,
 *      middle 25%, exit 55% (i.e. 17% / 21.25% / 46.75% of F). The claim's
 *      unrouted slice (the other roles' weights, which no split bucket booked)
 *      is returned to the escrow's refundable remainder at finalization and
 *      refunds to the client — the price-competition-vs-role-weights mapping is
 *      an explicit OPEN QUESTION preserved from the design docs; this
 *      candidate reading never strands STV and never pays twice. The five-way
 *      rounding residue is credited to the treasury share (candidate policy,
 *      chosen for determinism — docs §4.4).
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract Settlement is Pausable, ReentrancyGuard {
    // ------------------------------------------------------------------
    // Types
    // ------------------------------------------------------------------

    /// @notice One provider claim: the final voucher of a (session, provider) chain.
    struct VoucherClaim {
        bytes32 sessionId; // circuit hash — must match the parallel sessionIds array entry
        uint256 nonce; // strictly increasing per (session, provider)
        uint256 cumulativeAmountWei; // cumulative, non-decreasing
        uint256 expiry; // dead after this timestamp
        bytes signature; // client signature over the EIP-712 voucher digest
    }

    /// @notice A booked session claim inside a batch (storage, bounded by MAX_BATCH).
    struct SessionClaim {
        bytes32 sessionId;
        uint256 escrowId;
        uint8 roleBit; // 1 = ENTRY, 2 = MIDDLE, 4 = EXIT
        uint256 claimWei; // full released claim (escrow cap + refund blocking)
        uint256 payoutWei; // booked split (role slice + pools) paid out at finalization
        uint256 providerWei; // the provider's own role slice, claimable by the provider
        uint256 unclaimedWei; // the claim's unrouted slice, returned to the refundable remainder
    }

    /// @notice Batch bookkeeping.
    struct BatchRecord {
        address provider;
        bytes32 receiptsRoot; // plain-receipts v1: off-chain dispute evidence anchor
        uint256 totalWei; // sum of released claims
        uint256 payoutWei; // sum of booked splits (moves to the distributor)
        uint256 providerWei;
        uint256 treasuryWei;
        uint256 validatorWei;
        uint256 securityWei;
        uint256 ecosystemWei;
        uint256 settledAt; // dispute-window anchor; 0 = unknown batch
        bool finalized;
    }

    // ------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------

    event BatchSubmitted(bytes32 indexed batchId, address indexed provider, uint256 sessionCount, uint256 splitVersion);
    event SessionSettled(
        bytes32 indexed sessionId, address indexed provider, uint8 roleBit, uint256 claimedWei, uint256 providerWei
    );
    event BatchSettled(
        bytes32 indexed batchId,
        address indexed provider,
        uint256 providerWei,
        uint256 treasuryWei,
        uint256 validatorWei,
        uint256 securityWei,
        uint256 ecosystemWei,
        uint256 splitVersion
    );
    event BatchFinalized(
        bytes32 indexed batchId, address indexed provider, uint256 movedWei, address indexed distributor
    );
    event RewardsWired(address indexed rewardsDistributor);
    event AdapterWired(address indexed adapter);

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    error Settlement__NotSubmitter(address caller, address provider);
    error Settlement__ProviderNotActive(address provider);
    error Settlement__MalformedBatch();
    error Settlement__BatchTooLarge(uint256 count, uint256 max);
    error Settlement__BatchAlreadyExecuted(bytes32 batchId);
    error Settlement__UnknownSession(bytes32 sessionId);
    error Settlement__SessionAlreadySettled(bytes32 sessionId, address provider);
    error Settlement__ProviderNotInSession(bytes32 sessionId, address provider);
    error Settlement__InvalidVoucherSignature(bytes32 sessionId, address provider);
    error Settlement__VoucherOverCap(bytes32 sessionId, uint256 cumulativeAmountWei);
    error Settlement__AdapterNotWired();
    error Settlement__RewardsNotWired();
    error Settlement__RewardsAlreadyWired();
    error Settlement__AdapterAlreadyWired();
    error Settlement__WiringZeroAddress();
    error Settlement__UnknownBatch(bytes32 batchId);
    error Settlement__BatchAlreadyFinalized(bytes32 batchId);
    error Settlement__DisputeWindowOpen(bytes32 batchId, uint256 closesAt);

    // ------------------------------------------------------------------
    // Candidate constants
    // ------------------------------------------------------------------

    /// @notice CANDIDATE PARAMETER: maximum sessions per batch (bounded loops,
    ///         docs/contracts/settlement.md §4.7). Gas per maximal batch must
    ///         be measured on the pinned Subnet-EVM release before deployment.
    uint256 public constant MAX_BATCH = 64;
    /**
     * @notice CANDIDATE PARAMETER: dispute window between batch settlement and
     *         payout finalization (docs §4.5). Invariant:
     *         DISPUTE_WINDOW <= EscrowVault.LOCK_TIMEOUT and
     *         DISPUTE_WINDOW <= ProviderStaking.UNBOND_DELAY.
     */
    uint256 public constant DISPUTE_WINDOW = 3 days;
    /// @notice CANDIDATE PARAMETER: pricing-table version pinned into voucher
    ///         digests (quote provenance for disputes).
    uint256 public constant PRICING_VERSION = 1;

    // ------------------------------------------------------------------
    // EIP-712 domain (chain-id replay protection)
    // ------------------------------------------------------------------

    string public constant EIP712_NAME = "StarsVPN-Settlement";
    string public constant EIP712_VERSION = "1";
    bytes32 private constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant VOUCHER_TYPEHASH = keccak256(
        "Voucher(bytes32 sessionId,address provider,uint256 cumulativeAmountWei,uint256 nonce,uint256 expiry,uint256 pricingVersion)"
    );
    /// @notice Chain-id-bound domain separator; vouchers are invalid cross-chain.
    bytes32 public immutable DOMAIN_SEPARATOR;

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------

    /// @notice Construction-fixed dependencies.
    ProviderRegistry public immutable registry;
    EscrowVault public immutable escrow;
    /// @notice Cumulative-voucher state contract (named distinctly from the
    ///         `vouchers[]` calldata parameter of submitBatch).
    Vouchers public immutable voucherState;

    /// @notice Wired exactly once at launch (RewardsDistributor deploys after this contract).
    address public rewardsDistributor;
    /// @notice Wired exactly once at launch (the ERC-1271 adapter deploys after this contract).
    address public adapter;

    /// @notice batchId -> batch bookkeeping.
    mapping(bytes32 => BatchRecord) public batches;
    /// @notice batchId -> booked session claims (length <= MAX_BATCH).
    mapping(bytes32 => SessionClaim[]) public batchClaims;
    /// @notice (sessionId, provider) settle-once marks.
    mapping(bytes32 => mapping(address => bool)) public sessionProviderSettled;

    // ------------------------------------------------------------------
    // Construction / launch wiring
    // ------------------------------------------------------------------

    /**
     * @notice Deploys Settlement over its construction-fixed dependencies.
     * @param initialOwner Launch multisig (or deployer during launch wiring).
     * @param registry_ ProviderRegistry (submitter must be an Active provider).
     * @param escrow_ EscrowVault (claim booking + finalization payouts).
     * @param vouchers_ Vouchers (nonce/amount monotonicity + escrow cap check).
     */
    constructor(address initialOwner, address registry_, address escrow_, address vouchers_) Pausable(initialOwner) {
        if (registry_ == address(0) || escrow_ == address(0) || vouchers_ == address(0)) {
            revert Settlement__WiringZeroAddress();
        }
        registry = ProviderRegistry(registry_);
        escrow = EscrowVault(escrow_);
        voucherState = Vouchers(vouchers_);
        DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(EIP712_NAME)),
                keccak256(bytes(EIP712_VERSION)),
                block.chainid,
                address(this)
            )
        );
    }

    /**
     * @notice One-time launch wiring of the RewardsDistributor address.
     *         Immutable afterwards.
     */
    function setRewards(address newRewards) external onlyOwner {
        if (rewardsDistributor != address(0)) revert Settlement__RewardsAlreadyWired();
        if (newRewards == address(0)) revert Settlement__WiringZeroAddress();
        rewardsDistributor = newRewards;
        emit RewardsWired(newRewards);
    }

    /**
     * @notice One-time launch wiring of the ERC-1271 adapter (the governed
     *         expectation-of-change seam — swappable only by deploying a new
     *         Settlement generation, docs/contracts/overview.md §4.3).
     */
    function setAdapter(address newAdapter) external onlyOwner {
        if (adapter != address(0)) revert Settlement__AdapterAlreadyWired();
        if (newAdapter == address(0)) revert Settlement__WiringZeroAddress();
        adapter = newAdapter;
        emit AdapterWired(newAdapter);
    }

    // ------------------------------------------------------------------
    // Digest + split helpers (public for independent verification and tests)
    // ------------------------------------------------------------------

    /**
     * @notice EIP-712 typed digest of a final voucher. Clients sign THIS digest;
     *         verification is via ecrecover (EOA) or ERC-1271 (smart accounts)
     *         through the adapter. Chain ID + verifying contract + operation
     *         typehash give replay protection across chains, contracts, and
     *         operation classes (docs/contracts/quill-integration.md §4.3).
     */
    function voucherDigest(
        bytes32 sessionId,
        address provider,
        uint256 cumulativeAmountWei,
        uint256 nonce,
        uint256 expiry
    ) public view returns (bytes32) {
        bytes32 structHash = keccak256(
            abi.encode(VOUCHER_TYPEHASH, sessionId, provider, cumulativeAmountWei, nonce, expiry, PRICING_VERSION)
        );
        return keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash));
    }

    /**
     * @notice CANDIDATE split: 85/7/3/3/2 of a claim in wei. The five-way
     *         rounding residue is added to the treasury share so the shares sum
     *         to EXACTLY the claim amount (split-closure invariant, tested).
     * @return providerWei Full provider share (before role sub-split).
     * @return treasuryWei Treasury share including the rounding residue.
     * @return validatorWei Validator-rewards share.
     * @return securityWei Security-reserve share.
     * @return ecosystemWei Ecosystem share.
     */
    function splitAmounts(uint256 amountWei)
        public
        pure
        returns (
            uint256 providerWei,
            uint256 treasuryWei,
            uint256 validatorWei,
            uint256 securityWei,
            uint256 ecosystemWei
        )
    {
        providerWei = (amountWei * StarsConfig.BPS_PROVIDERS) / StarsConfig.BPS_SCALE;
        uint256 treasuryBase = (amountWei * StarsConfig.BPS_TREASURY) / StarsConfig.BPS_SCALE;
        validatorWei = (amountWei * StarsConfig.BPS_VALIDATOR_REWARDS) / StarsConfig.BPS_SCALE;
        securityWei = (amountWei * StarsConfig.BPS_SECURITY_RESERVE) / StarsConfig.BPS_SCALE;
        ecosystemWei = (amountWei * StarsConfig.BPS_ECOSYSTEM) / StarsConfig.BPS_SCALE;
        treasuryWei =
            treasuryBase + (amountWei - providerWei - treasuryBase - validatorWei - securityWei - ecosystemWei);
    }

    /**
     * @notice Role slice of a claim: the claim's 85% provider share times the
     *         role sub-split (entry 20 / middle 25 / exit 55 — CANDIDATE).
     * @dev Each of the circuit's providers applies this to its own claim, so a
     *      full 3-hop settlement routes 20%+25%+55% of the (equal-claims)
     *      provider share; per-claim flooring residue stays refundable.
     */
    function providerRoleShare(uint256 amountWei, uint8 roleBit) public pure returns (uint256) {
        (uint256 providerWei,,,,) = splitAmounts(amountWei);
        return (providerWei * StarsConfig.roleSubBps(roleBit)) / StarsConfig.BPS_SCALE;
    }

    // ------------------------------------------------------------------
    // Batch submission (verification + credit-only booking)
    // ------------------------------------------------------------------

    /**
     * @notice Submits a settlement batch for the caller's own claims
     *         (msg.sender == provider; submitters must be Active providers).
     *         Verifies every claim (voucher signature, monotonicity, escrow cap),
     *         marks (session, provider) pairs settled, books the escrow claims,
     *         and emits BatchSubmitted / SessionSettled / BatchSettled.
     *         A rejected batch reverts atomically and marks nothing.
     * @dev Rejection is typed and ordered: a batch above MAX_BATCH reverts
     *      Settlement__BatchTooLarge(count, MAX_BATCH) (error registry code
     *      3043) — the size gate runs BEFORE the shape checks so SDKs can
     *      always decode the size error; an empty batch, a sessionIds/vouchers
     *      length mismatch, or a claim whose sessionId disagrees with its
     *      parallel sessionIds entry reverts Settlement__MalformedBatch (code
     *      3042).
     * @dev Idempotency: the batchId is the keccak256 content hash of the
     *      submission; re-submitting an executed batch reverts
     *      Settlement__BatchAlreadyExecuted, and a settled (session, provider)
     *      can never settle again (Settlement__SessionAlreadySettled).
     * @param provider The submitting provider (must equal msg.sender).
     * @param sessionIds Session bindings (circuit hashes) in claim order.
     * @param vouchers Final-voucher claims parallel to sessionIds.
     * @param receiptsRoot Optional anchor of the off-chain ML-DSA receipts
     *        (plain-receipts v1: receipts stay off-chain dispute evidence —
     *        on-chain receipt verification is blocked on the official precompile,
     *        an UPSTREAM DEPENDENCY).
     * @return batchId Content-hash id used for finalization and replay checks.
     */
    function submitBatch(
        address provider,
        bytes32[] calldata sessionIds,
        VoucherClaim[] calldata vouchers,
        bytes32 receiptsRoot
    ) external whenNotPaused nonReentrant returns (bytes32 batchId) {
        if (msg.sender != provider) revert Settlement__NotSubmitter(msg.sender, provider);
        if (!registry.isActiveProvider(provider)) revert Settlement__ProviderNotActive(provider);
        uint256 count = sessionIds.length;
        // Size gate first: an over-MAX_BATCH batch must surface its own typed
        // error (Settlement__BatchTooLarge, code 3043) rather than being
        // swallowed by the generic malformed-batch branch below.
        if (count > MAX_BATCH) revert Settlement__BatchTooLarge(count, MAX_BATCH);
        if (count == 0 || count != vouchers.length) {
            revert Settlement__MalformedBatch();
        }
        if (adapter == address(0)) revert Settlement__AdapterNotWired();

        batchId = keccak256(abi.encode(provider, sessionIds, vouchers, receiptsRoot));
        if (batches[batchId].settledAt != 0) revert Settlement__BatchAlreadyExecuted(batchId);

        BatchRecord storage b = batches[batchId];
        b.provider = provider;
        b.receiptsRoot = receiptsRoot;
        b.settledAt = block.timestamp;
        emit BatchSubmitted(batchId, provider, count, StarsConfig.FEE_SPLIT_VERSION);

        address gate = adapter;
        for (uint256 i = 0; i < count; ++i) {
            VoucherClaim calldata claim = vouchers[i];
            bytes32 sessionId = claim.sessionId;
            if (sessionId != sessionIds[i]) revert Settlement__MalformedBatch();

            uint256 escrowId = escrow.escrowIdOf(sessionId);
            if (escrowId == 0) revert Settlement__UnknownSession(sessionId);
            if (sessionProviderSettled[sessionId][provider]) {
                revert Settlement__SessionAlreadySettled(sessionId, provider);
            }
            uint8 roleBit = escrow.roleOfProvider(escrowId, provider);
            if (roleBit == 0) revert Settlement__ProviderNotInSession(sessionId, provider);

            address client = escrow.clientOf(escrowId);
            bytes32 digest = voucherDigest(sessionId, provider, claim.cumulativeAmountWei, claim.nonce, claim.expiry);
            if (!ISignatureGate(gate).verify(client, digest, claim.signature)) {
                revert Settlement__InvalidVoucherSignature(sessionId, provider);
            }

            // Mark first (revert unmarks atomically), then chain-rule + cap checks.
            sessionProviderSettled[sessionId][provider] = true;
            bool withinCap =
                voucherState.recordVoucher(sessionId, provider, claim.nonce, claim.cumulativeAmountWei, claim.expiry);
            if (!withinCap) revert Settlement__VoucherOverCap(sessionId, claim.cumulativeAmountWei);

            escrow.releaseToSettlement(escrowId, claim.cumulativeAmountWei, batchId);

            uint256 roleWei = providerRoleShare(claim.cumulativeAmountWei, roleBit);
            (, uint256 treasuryWei, uint256 validatorWei, uint256 securityWei, uint256 ecosystemWei) =
                splitAmounts(claim.cumulativeAmountWei);
            uint256 bookedWei = roleWei + treasuryWei + validatorWei + securityWei + ecosystemWei;
            uint256 unclaimedWei = claim.cumulativeAmountWei - bookedWei;

            batchClaims[batchId].push(
                SessionClaim({
                    sessionId: sessionId,
                    escrowId: escrowId,
                    roleBit: roleBit,
                    claimWei: claim.cumulativeAmountWei,
                    payoutWei: bookedWei,
                    providerWei: roleWei,
                    unclaimedWei: unclaimedWei
                })
            );

            b.totalWei += claim.cumulativeAmountWei;
            b.payoutWei += bookedWei;
            b.providerWei += roleWei;
            b.treasuryWei += treasuryWei;
            b.validatorWei += validatorWei;
            b.securityWei += securityWei;
            b.ecosystemWei += ecosystemWei;

            emit SessionSettled(sessionId, provider, roleBit, claim.cumulativeAmountWei, roleWei);
        }

        emit BatchSettled(
            batchId,
            provider,
            b.providerWei,
            b.treasuryWei,
            b.validatorWei,
            b.securityWei,
            b.ecosystemWei,
            StarsConfig.FEE_SPLIT_VERSION
        );
    }

    // ------------------------------------------------------------------
    // Finalization (dispute window -> escrow payout -> distributor crediting)
    // ------------------------------------------------------------------

    /**
     * @notice Finalizes a settled batch once the dispute window has closed:
     *         pays each claim's booked split (role slice + pools) from escrow
     *         custody to the RewardsDistributor and returns each claim's
     *         unrouted slice to the escrow's refundable remainder. The
     *         distributor books claimable balances (pull-based claims).
     *         Callable by anyone (liveness); a second call reverts.
     * @dev Per-session dispute blocking of finalization, provider-favorable
     *      dispute rulings, bonds, and appeals belong to the Disputes contract
     *      and are documented gaps of this skeleton (see contracts/README.md).
     */
    function finalizeBatch(bytes32 batchId) external whenNotPaused nonReentrant {
        BatchRecord storage b = batches[batchId];
        if (b.settledAt == 0) revert Settlement__UnknownBatch(batchId);
        if (b.finalized) revert Settlement__BatchAlreadyFinalized(batchId);
        uint256 closesAt = b.settledAt + DISPUTE_WINDOW;
        if (block.timestamp < closesAt) revert Settlement__DisputeWindowOpen(batchId, closesAt);
        address payable distributor = payable(rewardsDistributor);
        if (distributor == address(0)) revert Settlement__RewardsNotWired();

        SessionClaim[] storage claims = batchClaims[batchId];
        uint256 count = claims.length;
        bytes32[] memory sessionIds = new bytes32[](count);
        uint8[] memory roleBits = new uint8[](count);
        uint256[] memory providerAmounts = new uint256[](count);
        for (uint256 i = 0; i < count; ++i) {
            SessionClaim storage claim = claims[i];
            sessionIds[i] = claim.sessionId;
            roleBits[i] = claim.roleBit;
            providerAmounts[i] = claim.providerWei;
            escrow.payoutToDistributor(claim.escrowId, claim.payoutWei);
            if (claim.unclaimedWei > 0) {
                escrow.returnUnclaimedToRemainder(claim.escrowId, claim.unclaimedWei, batchId);
            }
        }

        _creditDistributor(distributor, batchId, b, sessionIds, roleBits, providerAmounts);

        b.finalized = true;
        emit BatchFinalized(batchId, b.provider, b.payoutWei, distributor);
    }

    // ------------------------------------------------------------------
    // Dispute holds (launch-multisig path; Disputes contract is the target owner)
    // ------------------------------------------------------------------

    /**
     * @notice Places a dispute hold on an escrow's unclaimed remainder (owner
     *         only — at launch the multisig through the documented governance
     *         procedure; the Disputes contract replaces this wiring via a
     *         governed migration). The EscrowVault emits EscrowDisputed.
     */
    function placeDisputeHold(uint256 escrowId, uint256 amountWei, bytes32 disputeRef) external onlyOwner {
        escrow.disputeHold(escrowId, amountWei, disputeRef); // vault validates the escrowId and amount
    }

    /**
     * @notice Releases a dispute hold back to the refundable remainder
     *         (client-favorable resolution path — see EscrowVault.releaseHold
     *         for the honest provider-ruling scope note). Owner only.
     */
    function releaseDisputeHold(uint256 escrowId, bytes32 disputeRef) external onlyOwner {
        escrow.releaseHold(escrowId, disputeRef);
    }

    // ------------------------------------------------------------------
    // Internal helpers
    // ------------------------------------------------------------------

    /// @dev Books all credited shares in the distributor with a typed call.
    ///      The distributor address is launch-wired once; the call is atomic
    ///      with the payout loop above (any revert unwinds the transfers).
    function _creditDistributor(
        address payable distributor,
        bytes32 batchId,
        BatchRecord storage b,
        bytes32[] memory sessionIds,
        uint8[] memory roleBits,
        uint256[] memory providerAmounts
    ) private {
        RewardsDistributor(distributor)
            .creditBatch(
                batchId,
                b.provider,
                sessionIds,
                roleBits,
                providerAmounts,
                b.treasuryWei,
                b.validatorWei,
                b.securityWei,
                b.ecosystemWei
            );
    }
}
