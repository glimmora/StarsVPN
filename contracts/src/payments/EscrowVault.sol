// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Pausable} from "../common/Pausable.sol";
import {ReentrancyGuard} from "../common/ReentrancyGuard.sol";

/**
 * @title EscrowVault — session escrow lifecycle, refunds, conservation.
 * @notice Implements docs/contracts/escrow.md at skeleton depth, in NATIVE STV
 *         only (no ERC-20 anywhere): lock at circuit start (payable, quote hash
 *         + circuit-hash session binding), Active on circuit start, then
 *         SETTLED / REFUNDED / DISPUTE_HOLD terminals. EscrowVault is the
 *         SINGLE EMITTER of escrow events (consistency rule from
 *         docs/api/events.md §4.10) and every escrow event carries `escrowId`
 *         as its first, indexed parameter.
 * @dev STATE MODEL: LOCKED -> ACTIVE -> (SETTLED | REFUNDED | DISPUTE_HOLD).
 *      Release to settlement BOOKS a claim (claimed bucket, EscrowReleased);
 *      STV leaves the vault only at payout finalization (EscrowPaidOut) or
 *      refund (EscrowRefunded) — funds stay in escrow custody across the
 *      dispute window (docs/contracts/settlement.md §4.5).
 *      TERMINAL-STATE RULES: a session with claims becomes Settled when every
 *      released claim has been paid out and nothing is held; it becomes
 *      Refunded when everything locked returned without any claim or hold.
 *      Mixed sessions (partial claims + partial refund) end Settled.
 * @dev CONSERVATION INVARIANT (per escrow, tested):
 *      amountWei == claimedTotalWei + refundedWei + heldWei + remainingWei,
 *      where remainingWei = amountWei - claimedTotalWei - refundedWei - heldWei.
 *      GLOBAL INVARIANT: address(this).balance == totalLockedWei - totalPaidOutWei
 *      - totalRefundedWei at every block — escrow only moves STV, never creates it.
 * @dev PERMISSIONLESS REFUND: after LOCK_TIMEOUT (candidate) from lock time,
 *      anyone can trigger refund(); funds go to the exact wallet that locked —
 *      a hostile, absent, or censoring provider cannot strand funds, and the
 *      refund path is deliberately NEVER pausable (docs/contracts/security.md §4.5).
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract EscrowVault is Pausable, ReentrancyGuard {
    // ------------------------------------------------------------------
    // Types
    // ------------------------------------------------------------------

    enum EscrowState {
        None, // escrowId unused
        Locked, // funded, circuit not started
        Active, // circuit running
        Settled, // all released claims paid out, nothing held
        Refunded, // fully returned to the client, no claims/holds
        DisputeHold // a frozen slice is under dispute
    }

    /// @notice Full escrow record; buckets never overlap.
    struct EscrowRecord {
        EscrowState state;
        bool exists;
        address client;
        bytes32 circuitHash;
        bytes32 quoteHash;
        address[3] providers;
        uint256 amountWei;
        uint256 lockedAt;
        uint256 claimedTotalWei; // released to settlement (booked, not yet paid out)
        uint256 paidOutWei; // transferred to the rewards distributor
        uint256 refundedWei;
        uint256 heldWei; // frozen slice under an active dispute
        bytes32 activeDisputeRef;
    }

    // ------------------------------------------------------------------
    // Events (EscrowVault is the single emitter of escrow events)
    // ------------------------------------------------------------------

    event EscrowLocked(
        uint256 indexed escrowId, address indexed client, bytes32 circuitHash, uint256 amountWei, bytes32 quoteHash
    );
    event EscrowActivated(uint256 indexed escrowId);
    event EscrowReleased(uint256 indexed escrowId, bytes32 indexed batchId, uint256 amountWei);
    event EscrowPaidOut(uint256 indexed escrowId, address indexed distributor, uint256 amountWei);
    event EscrowUnclaimedReturned(uint256 indexed escrowId, bytes32 indexed batchId, uint256 amountWei);
    event EscrowRefunded(uint256 indexed escrowId, address indexed client, uint256 amountWei);
    event EscrowDisputed(uint256 indexed escrowId, bytes32 indexed disputeRef, uint256 amountWei);
    event EscrowHoldReleased(uint256 indexed escrowId, bytes32 indexed disputeRef, uint256 amountWei);
    event SettlementWired(address indexed settlement);
    event RewardsDistributorWired(address indexed distributor);

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    error Escrow__ZeroAmount();
    error Escrow__ZeroProvider(uint8 index);
    error Escrow__SessionAlreadyFunded(bytes32 circuitHash);
    error Escrow__UnknownEscrow(uint256 escrowId);
    error Escrow__NotClient(uint256 escrowId, address caller);
    error Escrow__InvalidState(uint256 escrowId, EscrowState state);
    error Escrow__RefundLocked(uint256 escrowId, uint256 eligibleAt);
    error Escrow__NothingToRefund(uint256 escrowId);
    error Escrow__InsufficientRemaining(uint256 escrowId, uint256 requestedWei, uint256 availableWei);
    error Escrow__NotSettlement(address caller);
    error Escrow__SettlementAlreadyWired();
    error Escrow__RewardsAlreadyWired();
    error Escrow__RewardsNotWired();
    error Escrow__WiringZeroAddress();
    error Escrow__HoldAlreadyActive(uint256 escrowId, bytes32 disputeRef);
    error Escrow__HoldMismatch(uint256 escrowId, bytes32 disputeRef);
    error Escrow__TransferFailed();

    // ------------------------------------------------------------------
    // Candidate constants
    // ------------------------------------------------------------------

    /**
     * @notice CANDIDATE PARAMETER: seconds after lock time from which a
     *         permissionless refund of the unclaimed remainder is possible.
     *         Policy: LOCK_TIMEOUT must be >= the settlement dispute-window
     *         candidate (3 days) plus a safety margin.
     */
    uint256 public constant LOCK_TIMEOUT = 7 days;

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------

    /// @notice escrowId -> record; ids start at 1 (0 means "absent").
    mapping(uint256 => EscrowRecord) public escrows;
    /// @notice circuitHash (session binding) -> escrowId; single funding per circuit.
    mapping(bytes32 => uint256) public escrowIdOfCircuit;
    uint256 public nextEscrowId = 1;

    /// @notice Wired exactly once at launch (Settlement is deployed after this vault).
    address public settlement;
    /// @notice Wired exactly once at launch (RewardsDistributor is deployed after this vault).
    address public rewardsDistributor;

    // Global conservation counters (reconstructible from events).
    uint256 public totalLockedWei;
    uint256 public totalClaimedWei;
    uint256 public totalPaidOutWei;
    uint256 public totalRefundedWei;
    uint256 public totalHeldWei;

    // ------------------------------------------------------------------
    // Construction / launch wiring
    // ------------------------------------------------------------------

    /**
     * @notice Deploys the vault with `initialOwner` as administrator (launch
     *         multisig, or the deployer during launch wiring).
     */
    constructor(address initialOwner) Pausable(initialOwner) {}

    /// @notice Requires the caller to be the wired Settlement contract.
    modifier onlySettlement() {
        if (msg.sender != settlement) revert Escrow__NotSettlement(msg.sender);
        _;
    }

    /**
     * @notice One-time launch wiring of the Settlement contract address.
     *         Second calls revert; the wiring is immutable for this deployment.
     */
    function setSettlement(address newSettlement) external onlyOwner {
        if (settlement != address(0)) revert Escrow__SettlementAlreadyWired();
        if (newSettlement == address(0)) revert Escrow__WiringZeroAddress();
        settlement = newSettlement;
        emit SettlementWired(newSettlement);
    }

    /**
     * @notice One-time launch wiring of the RewardsDistributor address that
     *         finalized batches pay into. Immutable afterwards.
     */
    function setRewardsDistributor(address newDistributor) external onlyOwner {
        if (rewardsDistributor != address(0)) revert Escrow__RewardsAlreadyWired();
        if (newDistributor == address(0)) revert Escrow__WiringZeroAddress();
        rewardsDistributor = newDistributor;
        emit RewardsDistributorWired(newDistributor);
    }

    // ------------------------------------------------------------------
    // Client paths
    // ------------------------------------------------------------------

    /**
     * @notice Locks escrow for a circuit (payable, msg.sender is the client —
     *         the wallet that signs vouchers and receives refunds). Binds the
     *         circuit hash and the quote hash; overpayment beyond the quote's
     *         max charge is allowed as a buffer but is never forfeited.
     * @dev Reverts Escrow__ZeroAmount on value 0, Escrow__ZeroProvider on an
     *      empty hop, Escrow__SessionAlreadyFunded (duplicate circuit hash —
     *      docs error registry code 3001). Pausable: pause halts NEW locks only.
     *      Eligibility is re-checked off-chain and at settlement; on-chain
     *      lock-time eligibility re-checks are a candidate policy
     *      (marketplace.md §7) not wired in this skeleton.
     * @param circuitHash Session binding (keccak256 over circuit nonce, hop
     *        identities, client wallet, quote hash) — the same `sessionId` the
     *        vouchers and settlement use.
     * @param quoteHash Marketplace quote hash bound at lock time.
     * @param providers The circuit hops in order [entry, middle, exit].
     * @return escrowId Id used by every escrow event and settlement call.
     */
    function lockEscrow(bytes32 circuitHash, bytes32 quoteHash, address[3] calldata providers)
        external
        payable
        whenNotPaused
        nonReentrant
        returns (uint256 escrowId)
    {
        if (msg.value == 0) revert Escrow__ZeroAmount();
        for (uint256 i = 0; i < 3; ++i) {
            if (providers[i] == address(0)) revert Escrow__ZeroProvider(uint8(i));
        }
        if (escrowIdOfCircuit[circuitHash] != 0) revert Escrow__SessionAlreadyFunded(circuitHash);

        escrowId = nextEscrowId;
        nextEscrowId = escrowId + 1;

        EscrowRecord storage e = escrows[escrowId];
        e.exists = true;
        e.state = EscrowState.Locked;
        e.client = msg.sender;
        e.circuitHash = circuitHash;
        e.quoteHash = quoteHash;
        e.providers = providers;
        e.amountWei = msg.value;
        e.lockedAt = block.timestamp;
        escrowIdOfCircuit[circuitHash] = escrowId;

        totalLockedWei += msg.value;
        emit EscrowLocked(escrowId, msg.sender, circuitHash, msg.value, quoteHash);
    }

    /**
     * @notice Marks the circuit started: LOCKED -> ACTIVE. Callable only by the
     *         client that locked. Settlement claims require the Active state.
     */
    function activate(uint256 escrowId) external whenNotPaused {
        EscrowRecord storage e = escrows[escrowId];
        if (!e.exists) revert Escrow__UnknownEscrow(escrowId);
        if (msg.sender != e.client) revert Escrow__NotClient(escrowId, msg.sender);
        if (e.state != EscrowState.Locked) revert Escrow__InvalidState(escrowId, e.state);
        e.state = EscrowState.Active;
        emit EscrowActivated(escrowId);
    }

    /**
     * @notice Permissionless refund of the unclaimed remainder after
     *         LOCK_TIMEOUT. Anyone can trigger; funds go to the exact wallet
     *         that locked (no redirect). Held slices are never refunded.
     * @dev Deliberately NOT pausable (permissionless invariant,
     *      docs/contracts/security.md §4.5). Reentrancy-guarded, CEI-ordered.
     */
    function refund(uint256 escrowId) external nonReentrant {
        EscrowRecord storage e = escrows[escrowId];
        if (!e.exists) revert Escrow__UnknownEscrow(escrowId);
        uint256 eligibleAt = e.lockedAt + LOCK_TIMEOUT;
        if (block.timestamp < eligibleAt) revert Escrow__RefundLocked(escrowId, eligibleAt);
        uint256 remaining = e.amountWei - e.claimedTotalWei - e.refundedWei - e.heldWei;
        if (remaining == 0) revert Escrow__NothingToRefund(escrowId);

        e.refundedWei += remaining;
        totalRefundedWei += remaining;
        if (e.claimedTotalWei == 0 && e.heldWei == 0) {
            e.state = EscrowState.Refunded;
        }
        emit EscrowRefunded(escrowId, e.client, remaining);

        (bool success,) = e.client.call{value: remaining}("");
        if (!success) revert Escrow__TransferFailed();
    }

    // ------------------------------------------------------------------
    // Settlement paths (trusted, construction/wiring-fixed caller)
    // ------------------------------------------------------------------

    /**
     * @notice Books a verified settlement claim against the escrow: moves
     *         `amountWei` from the refundable remainder into the claimed
     *         bucket. STV stays in the vault until payout finalization —
     *         no provider STV leaves escrow before the dispute window closes
     *         (docs/contracts/settlement.md §4.5). Callable only by Settlement.
     * @dev Single emitter: emits EscrowReleased here; the batch-side events
     *      (BatchSettled/BatchFinalized) are Settlement's.
     */
    function releaseToSettlement(uint256 escrowId, uint256 amountWei, bytes32 batchId)
        external
        onlySettlement
        nonReentrant
    {
        EscrowRecord storage e = escrows[escrowId];
        if (!e.exists) revert Escrow__UnknownEscrow(escrowId);
        if (e.state != EscrowState.Active && e.state != EscrowState.Settled) {
            revert Escrow__InvalidState(escrowId, e.state);
        }
        uint256 remaining = e.amountWei - e.claimedTotalWei - e.refundedWei - e.heldWei;
        if (amountWei > remaining) {
            revert Escrow__InsufficientRemaining(escrowId, amountWei, remaining);
        }
        e.claimedTotalWei += amountWei;
        totalClaimedWei += amountWei;
        if (e.state == EscrowState.Settled) e.state = EscrowState.Active; // late claims reopen the record
        emit EscrowReleased(escrowId, batchId, amountWei);
    }

    /**
     * @notice Pays a previously booked claim out to the rewards distributor.
     *         Callable only by Settlement at batch finalization (dispute
     *         window closed). Decrements the claimed bucket and moves STV.
     * @dev Reverts Escrow__RewardsNotWired (error registry code 3085) when no
     *      distributor has been wired, BEFORE any state change: a native call
     *      to address(0) succeeds silently, so without this gate the payout
     *      would be burned while paidOutWei and the terminal state commit.
     */
    function payoutToDistributor(uint256 escrowId, uint256 amountWei) external onlySettlement nonReentrant {
        EscrowRecord storage e = escrows[escrowId];
        if (!e.exists) revert Escrow__UnknownEscrow(escrowId);
        if (e.paidOutWei + amountWei > e.claimedTotalWei) {
            revert Escrow__InsufficientRemaining(escrowId, amountWei, e.claimedTotalWei - e.paidOutWei);
        }
        address distributor = rewardsDistributor;
        // Wiring gate before the effects (checks-effects-interactions): an
        // unwired distributor must never be paid — address(0) accepts STV.
        if (distributor == address(0)) revert Escrow__RewardsNotWired();
        e.paidOutWei += amountWei;
        totalPaidOutWei += amountWei;
        if (e.claimedTotalWei == e.paidOutWei && e.heldWei == 0) {
            e.state = EscrowState.Settled;
        }
        emit EscrowPaidOut(escrowId, distributor, amountWei);
        (bool success,) = distributor.call{value: amountWei}("");
        if (!success) revert Escrow__TransferFailed();
    }

    /**
     * @notice Returns a claim's unrouted slice (the part of the released claim
     *         that no split bucket booked) from the claimed bucket back to the
     *         REFUNDABLE remainder. Callable only by Settlement at batch
     *         finalization; the client recovers it through the normal,
     *         permissionless refund path after LOCK_TIMEOUT.
     * @dev Split-closure logic: a claim books the claimant's role slice plus the
     *      four pool shares; the other roles' weights of the claim's provider
     *      share are unattributed (docs/tokenomics/fee-distribution.md §4.2
     *      open question) and return to the client — never stranded, never
     *      paid twice.
     */
    function returnUnclaimedToRemainder(uint256 escrowId, uint256 amountWei, bytes32 batchId)
        external
        onlySettlement
        nonReentrant
    {
        EscrowRecord storage e = escrows[escrowId];
        if (!e.exists) revert Escrow__UnknownEscrow(escrowId);
        if (amountWei > e.claimedTotalWei - e.paidOutWei) {
            revert Escrow__InsufficientRemaining(escrowId, amountWei, e.claimedTotalWei - e.paidOutWei);
        }
        e.claimedTotalWei -= amountWei;
        totalClaimedWei -= amountWei;
        if (e.claimedTotalWei == e.paidOutWei && e.heldWei == 0) {
            e.state = EscrowState.Settled;
        }
        emit EscrowUnclaimedReturned(escrowId, batchId, amountWei);
    }

    /**
     * @notice Freezes `amountWei` of the refundable remainder under a dispute
     *         reference (state -> DISPUTE_HOLD). Callable only by Settlement
     *         (its governance/multisig dispute path in this skeleton; the
     *         Disputes contract replaces that wiring via governed migration).
     * @dev v1 skeleton policy: one active dispute per escrow — a second hold
     *      reverts until the first is released.
     */
    function disputeHold(uint256 escrowId, uint256 amountWei, bytes32 disputeRef) external onlySettlement nonReentrant {
        EscrowRecord storage e = escrows[escrowId];
        if (!e.exists) revert Escrow__UnknownEscrow(escrowId);
        if (e.state != EscrowState.Active && e.state != EscrowState.Settled && e.state != EscrowState.DisputeHold) {
            revert Escrow__InvalidState(escrowId, e.state);
        }
        if (e.activeDisputeRef != bytes32(0)) revert Escrow__HoldAlreadyActive(escrowId, e.activeDisputeRef);
        uint256 remaining = e.amountWei - e.claimedTotalWei - e.refundedWei - e.heldWei;
        if (amountWei > remaining) {
            revert Escrow__InsufficientRemaining(escrowId, amountWei, remaining);
        }
        e.heldWei += amountWei;
        totalHeldWei += amountWei;
        e.activeDisputeRef = disputeRef;
        e.state = EscrowState.DisputeHold;
        emit EscrowDisputed(escrowId, disputeRef, amountWei);
    }

    /**
     * @notice Releases a dispute hold back to the refundable remainder
     *         (client-favorable resolution). Callable only by Settlement.
     * @dev SCOPE NOTE (honest gap): the provider-favorable ruling path —
     *      releasing a held slice INTO a paid claim with split application,
     *      bonds, and appeals — belongs to the Disputes contract
     *      (docs/contracts/disputes.md §4.4) and is not implemented in this
     *      skeleton. Until that contract exists, governance holds resolve to
     *      the refundable remainder only.
     */
    function releaseHold(uint256 escrowId, bytes32 disputeRef) external onlySettlement nonReentrant {
        EscrowRecord storage e = escrows[escrowId];
        if (!e.exists) revert Escrow__UnknownEscrow(escrowId);
        if (e.activeDisputeRef != disputeRef) revert Escrow__HoldMismatch(escrowId, disputeRef);
        uint256 amount = e.heldWei;
        e.heldWei = 0;
        totalHeldWei -= amount;
        e.activeDisputeRef = bytes32(0);
        // Terminal state re-derivation: Settled only when every released claim
        // has been paid out; otherwise the record is Active again.
        e.state =
            (e.claimedTotalWei > 0 && e.claimedTotalWei == e.paidOutWei) ? EscrowState.Settled : EscrowState.Active;
        emit EscrowHoldReleased(escrowId, disputeRef, amount);
    }

    // ------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------

    /// @notice escrowId bound to a circuit hash (0 when absent).
    function escrowIdOf(bytes32 circuitHash) external view returns (uint256) {
        return escrowIdOfCircuit[circuitHash];
    }

    /// @notice Refundable remainder of an escrow (excludes claimed, refunded, held).
    function remainingOf(uint256 escrowId) public view returns (uint256) {
        EscrowRecord storage e = escrows[escrowId];
        return e.amountWei - e.claimedTotalWei - e.refundedWei - e.heldWei;
    }

    /// @notice Refundable remainder by session binding (used by Vouchers cap checks).
    function remainingOfSession(bytes32 circuitHash) external view returns (uint256) {
        uint256 escrowId = escrowIdOfCircuit[circuitHash];
        if (escrowId == 0) return 0;
        return remainingOf(escrowId);
    }

    /// @notice Escrow-authorizing wallet (voucher signature must recover to it).
    function clientOf(uint256 escrowId) external view returns (address) {
        return escrows[escrowId].client;
    }

    /**
     * @notice Role bit the provider occupies in the circuit (entry/middle/exit),
     *         or 0 when the provider is not part of the session.
     */
    function roleOfProvider(uint256 escrowId, address provider) external view returns (uint8) {
        EscrowRecord storage e = escrows[escrowId];
        for (uint8 i = 0; i < 3; ++i) {
            if (e.providers[i] == provider) {
                return uint8(2 ** i); // 1 = ENTRY, 2 = MIDDLE, 4 = EXIT
            }
        }
        return 0;
    }

    /// @notice Current lifecycle state of an escrow.
    function stateOf(uint256 escrowId) external view returns (EscrowState) {
        return escrows[escrowId].state;
    }
}
