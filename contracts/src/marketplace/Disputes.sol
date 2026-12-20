// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Pausable} from "../common/Pausable.sol";
import {ReentrancyGuard} from "../common/ReentrancyGuard.sol";

// ------------------------------------------------------------------
// Minimal dependency interfaces (real EscrowVault / ProviderStaking /
// ProviderRegistry function names and signatures — the wired subset only).
// ------------------------------------------------------------------

/// @notice EscrowVault subset consumed by Disputes (views + the
///         permissionless refund path). No hold functions: see the gap notes
///         on the Disputes contract.
interface IDisputesEscrow {
    function escrowIdOf(bytes32 circuitHash) external view returns (uint256);
    function clientOf(uint256 escrowId) external view returns (address);
    function roleOfProvider(uint256 escrowId, address provider) external view returns (uint8);
    function remainingOf(uint256 escrowId) external view returns (uint256);
    function refund(uint256 escrowId) external;
}

/// @notice ProviderStaking subset consumed by Disputes (stake context for the
///         slash request emitted on escalation). ProviderStaking exposes no
///         slashing entry point.
interface IDisputesStaking {
    function stakeOf(address provider) external view returns (uint256);
}

/// @notice ProviderRegistry subset consumed by Disputes (the provider's
///         designated payout pointer for the provider-release request).
interface IDisputesRegistry {
    function payoutOf(address provider) external view returns (address);
}

/**
 * @title Disputes — dispute lifecycle over circuit escrows.
 * @notice Implements the lifecycle slice of docs/contracts/disputes.md at
 *         skeleton depth: a dispute binds (circuit, provider, amount,
 *         evidence hash) to the state machine
 *         Open -> Escalated -> ResolvedClient | ResolvedProvider and
 *         Open -> Expired. Filing is the right of the escrow client (the
 *         wallet that locked the circuit) or of an authorized settlement
 *         caller; resolution is a RESOLVER role managed by the owner
 *         (launch multisig); escalation (after ESCALATION_DELAY) and expiry
 *         (after EXPIRY_DELAY) are timeout-gated transitions. Every state
 *         change emits an event indexed by the dispute id.
 * @dev WIRING (no existing contract is modified): EscrowVault, Settlement,
 *      ProviderStaking and ProviderRegistry are injected at construction.
 *      WIRED PATHS: filing validates against EscrowVault views
 *      (escrowIdOf / clientOf / roleOfProvider / remainingOf); a
 *      client-favorable resolution or an expiry pushes the escrow's
 *      refundable remainder to the client through EscrowVault.refund
 *      (permissionless after LOCK_TIMEOUT); the settlement address is the
 *      authorized non-client filer; escalation reads ProviderStaking.stakeOf;
 *      a provider-favorable resolution reads ProviderRegistry.payoutOf.
 * @dev DOCUMENTED GAPS (events are emitted, no call is invented):
 *      1. Escalation records a slash REQUEST (SlashRequested) — ProviderStaking
 *         implements no slashing function on purpose (evidence-gated policy,
 *         docs/contracts/disputes.md §4.7); stake is never touched here.
 *      2. A provider-favorable ruling records a release REQUEST
 *         (ProviderReleaseRequested) — EscrowVault has no provider-release
 *         path (releaseHold only returns a held slice to the refundable
 *         remainder), so no STV moves on ResolvedProvider.
 *      3. Dispute holds are not placed: EscrowVault.disputeHold/releaseHold are
 *         callable only by the wired Settlement, whose own wrappers
 *         (placeDisputeHold/releaseDisputeHold) are owner-only — this contract
 *         is not Settlement's owner in the current launch wiring.
 *      4. EscrowVault.refund returns the WHOLE refundable remainder, never a
 *         booked claim; reversing a settled claim has no permissioned path
 *         available to this contract.
 * @dev REFUND TIMING: EscrowVault.refund is locked until LOCK_TIMEOUT after
 *      the escrow lock. A client-favorable resolution before that moment
 *      reverts (Escrow__RefundLocked) with no dispute state change; call it
 *      again later. EXPIRY_DELAY >= EscrowVault.LOCK_TIMEOUT and a dispute is
 *      filed no earlier than the lock, so the expiry refund is never locked.
 * @dev PAUSE POLICY: pause halts NEW filings only. Resolution, escalation and
 *      expiry stay available so a pause can never strand escrowed funds.
 * @dev EIP-712: DOMAIN_SEPARATOR binds dispute digests to this chain and
 *      contract (disputeDigest) for off-chain signed rulings/evidence bundles.
 * @dev Status: IMPLEMENTED (unaudited) — SPEC-CANON.md §0 vocabulary.
 *      Not audited. Not deployed.
 */
contract Disputes is Pausable, ReentrancyGuard {
    // ------------------------------------------------------------------
    // Types
    // ------------------------------------------------------------------

    /// @notice Lifecycle states. `Open` is the zero value; a stored record is
    ///         distinguished from an unused mapping slot by its non-zero `id`.
    enum DisputeState {
        Open, // filed, awaiting a resolver ruling or a timeout path
        Escalated, // past ESCALATION_DELAY, flagged for a resolver ruling + slash request
        ResolvedClient, // terminal: client-favorable ruling (refund path)
        ResolvedProvider, // terminal: provider-favorable ruling (release request)
        Expired // terminal: no ruling within EXPIRY_DELAY (refund path)
    }

    /// @notice Full dispute record (evidence hashes and amounts only — never
    ///         raw evidence, docs/contracts/disputes.md §6).
    struct Dispute {
        uint256 id; // 1-based; 0 marks an unused record
        bytes32 circuitId; // session binding (EscrowVault circuit hash)
        uint256 escrowId; // escrow bound to the circuit at filing time
        address client; // escrow client (refund recipient)
        address filer; // caller that filed (client, Settlement, or an authorized filer)
        address provider; // disputed circuit provider
        uint256 amountWei; // disputed amount, <= escrow remainder at filing
        bytes32 evidenceHash; // content hash of the evidence bundle
        uint256 filedAt; // filing timestamp (timeout anchor)
        DisputeState state;
        address resolver; // resolver that closed the dispute (zero while open)
        uint256 closedAt; // terminal transition timestamp (zero while open)
        uint256 refundedWei; // STV pushed to the client by this contract
    }

    // ------------------------------------------------------------------
    // Events (every state change is indexed by dispute id)
    // ------------------------------------------------------------------

    event DisputeFiled(
        uint256 indexed disputeId,
        bytes32 indexed circuitId,
        address indexed provider,
        address client,
        address filer,
        uint256 amountWei,
        bytes32 evidenceHash
    );
    event DisputeEscalated(uint256 indexed disputeId, address indexed caller, uint256 escalatedAt);
    /// @notice Gap surface: ProviderStaking has no slashing entry point; this
    ///         records the request for the evidence-gated penalty procedure.
    event SlashRequested(
        uint256 indexed disputeId, address indexed provider, bytes32 indexed evidenceHash, uint256 stakeWei
    );
    event DisputeResolved(
        uint256 indexed disputeId,
        address indexed resolver,
        DisputeState outcome,
        uint256 amountWei,
        uint256 refundedWei
    );
    /// @notice Gap surface: no provider-release path exists in EscrowVault;
    ///         this records the intended recipient and amount.
    event ProviderReleaseRequested(
        uint256 indexed disputeId, address indexed provider, address recipient, uint256 amountWei
    );
    event DisputeExpired(uint256 indexed disputeId, address indexed caller, uint256 expiredAt, uint256 refundedWei);
    event ResolverUpdated(address indexed resolver, bool authorized);
    event AuthorizedFilerUpdated(address indexed filer, bool authorized);

    // ------------------------------------------------------------------
    // Errors (codes: docs/api/errors.md §4.2; "candidate" = not yet listed)
    // ------------------------------------------------------------------

    /// @notice code 3085 WIRING_INVALID (deploy-time zero dependency address).
    error Disputes__WiringZeroAddress();
    /// @notice code 9000 INVALID_INPUT (zero provider / resolver / filer address).
    error Disputes__ZeroAddress();
    /// @notice code 9000 INVALID_INPUT (zero disputed amount).
    error Disputes__ZeroAmount();
    /// @notice code 9000 INVALID_INPUT (no evidence hash attached).
    error Disputes__ZeroEvidenceHash();
    /// @notice candidate 3086 DISPUTE_UNKNOWN_CIRCUIT (circuit has no escrow).
    error Disputes__UnknownCircuit(bytes32 circuitId);
    /// @notice candidate 3087 DISPUTE_UNKNOWN (dispute id does not exist).
    error Disputes__UnknownDispute(uint256 disputeId);
    /// @notice candidate 3088 DISPUTE_NOT_CLIENT (caller is neither the escrow
    ///         client nor an authorized settlement caller).
    error Disputes__NotClient(bytes32 circuitId, address caller);
    /// @notice candidate 3089 DISPUTE_NOT_RESOLVER (caller holds no resolver role).
    error Disputes__NotResolver(address caller);
    /// @notice candidate 3090 DISPUTE_NOT_PARTY (escalation by a caller that is
    ///         neither filer, provider, nor a resolver).
    error Disputes__NotParty(uint256 disputeId, address caller);
    /// @notice candidate 3091 DISPUTE_ALREADY_OPEN (open dispute exists for the circuit).
    error Disputes__DisputeAlreadyOpen(bytes32 circuitId, uint256 disputeId);
    /// @notice candidate 3092 DISPUTE_INVALID_STATE (illegal transition).
    error Disputes__InvalidState(uint256 disputeId, DisputeState state);
    /// @notice candidate 3093 DISPUTE_INVALID_OUTCOME (outcome is not a resolved state).
    error Disputes__InvalidOutcome(DisputeState outcome);
    /// @notice candidate 3094 DISPUTE_PROVIDER_NOT_IN_CIRCUIT.
    error Disputes__ProviderNotInCircuit(bytes32 circuitId, address provider);
    /// @notice candidate 3095 DISPUTE_AMOUNT_OVER_REMAINING (disputed amount
    ///         above the escrow's refundable remainder).
    error Disputes__AmountOverRemaining(bytes32 circuitId, uint256 requestedWei, uint256 availableWei);
    /// @notice candidate 3096 DISPUTE_TOO_EARLY (timeout not yet elapsed).
    error Disputes__TooEarly(uint256 disputeId, uint256 eligibleAt);

    // ------------------------------------------------------------------
    // Candidate constants
    // ------------------------------------------------------------------

    /// @notice CANDIDATE PARAMETER: filing-to-escalation delay (mirrors the
    ///         settlement dispute-window candidate of 3 days).
    uint256 public constant ESCALATION_DELAY = 3 days;
    /// @notice CANDIDATE PARAMETER: filing-to-expiry delay. Invariant:
    ///         EXPIRY_DELAY >= EscrowVault.LOCK_TIMEOUT (7 days), so the
    ///         expiry refund path is never locked.
    uint256 public constant EXPIRY_DELAY = 7 days;

    // ------------------------------------------------------------------
    // EIP-712 domain (chain-id replay protection)
    // ------------------------------------------------------------------

    string public constant EIP712_NAME = "StarsVPN-Disputes";
    string public constant EIP712_VERSION = "1";
    bytes32 private constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant DISPUTE_TYPEHASH = keccak256(
        "Dispute(uint256 disputeId,bytes32 circuitId,address client,address provider,uint256 amountWei,bytes32 evidenceHash)"
    );
    /// @notice Chain-id-bound domain separator; dispute digests are invalid cross-chain.
    bytes32 public immutable DOMAIN_SEPARATOR;

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------

    /// @notice Construction-fixed dependencies (no setter exists).
    IDisputesEscrow public immutable escrow;
    /// @notice Settlement contract address — the authorized non-client filer.
    address public immutable settlement;
    IDisputesStaking public immutable staking;
    IDisputesRegistry public immutable registry;

    /// @notice disputeId -> record; ids start at 1 (0 = absent).
    mapping(uint256 => Dispute) public disputes;
    /// @notice circuitId -> id of its open (non-terminal) dispute; 0 = none.
    mapping(bytes32 => uint256) public openDisputeOfCircuit;
    uint256 public nextDisputeId = 1;

    /// @notice Resolver role (owner-managed) — the only callers allowed to resolve.
    mapping(address => bool) public resolvers;
    /// @notice Owner-managed non-client filers (e.g. a settlement helper).
    mapping(address => bool) public authorizedFilers;

    // ------------------------------------------------------------------
    // Construction
    // ------------------------------------------------------------------

    /**
     * @notice Deploys Disputes over construction-fixed dependencies.
     * @param initialOwner Launch multisig (manages resolvers, filers, pause).
     * @param escrow_ EscrowVault (session binding, client, remainder, refund).
     * @param settlement_ Settlement address (authorized non-client filer).
     * @param staking_ ProviderStaking (stake context for slash requests).
     * @param registry_ ProviderRegistry (provider payout pointer).
     */
    constructor(address initialOwner, address escrow_, address settlement_, address staking_, address registry_)
        Pausable(initialOwner)
    {
        if (escrow_ == address(0) || settlement_ == address(0) || staking_ == address(0) || registry_ == address(0)) {
            revert Disputes__WiringZeroAddress();
        }
        escrow = IDisputesEscrow(escrow_);
        settlement = settlement_;
        staking = IDisputesStaking(staking_);
        registry = IDisputesRegistry(registry_);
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

    // ------------------------------------------------------------------
    // Filing
    // ------------------------------------------------------------------

    /**
     * @notice Files a dispute against `provider` for `circuitId`. Callable by
     *         the escrow client of the circuit, by the wired Settlement, or by
     *         an authorized filer. The disputed amount must fit the escrow's
     *         refundable remainder and an open dispute must not already exist
     *         for the circuit. No funds are attached (no bond in this slice).
     * @dev Reverts (in order): Disputes__ZeroAddress, Disputes__ZeroAmount,
     *      Disputes__ZeroEvidenceHash, Disputes__UnknownCircuit,
     *      Disputes__NotClient, Disputes__ProviderNotInCircuit,
     *      Disputes__DisputeAlreadyOpen, Disputes__AmountOverRemaining.
     *      Pausable (new filings only).
     * @return disputeId Id used by every dispute event and call.
     */
    function fileDispute(bytes32 circuitId, address provider, bytes32 evidenceHash, uint256 amountWei)
        external
        nonReentrant
        whenNotPaused
        returns (uint256 disputeId)
    {
        if (provider == address(0)) revert Disputes__ZeroAddress();
        if (amountWei == 0) revert Disputes__ZeroAmount();
        if (evidenceHash == bytes32(0)) revert Disputes__ZeroEvidenceHash();

        uint256 escrowId = escrow.escrowIdOf(circuitId);
        if (escrowId == 0) revert Disputes__UnknownCircuit(circuitId);
        address client = escrow.clientOf(escrowId);
        if (msg.sender != client && msg.sender != settlement && !authorizedFilers[msg.sender]) {
            revert Disputes__NotClient(circuitId, msg.sender);
        }
        if (escrow.roleOfProvider(escrowId, provider) == 0) revert Disputes__ProviderNotInCircuit(circuitId, provider);
        uint256 openId = openDisputeOfCircuit[circuitId];
        if (openId != 0) revert Disputes__DisputeAlreadyOpen(circuitId, openId);
        uint256 availableWei = escrow.remainingOf(escrowId);
        if (amountWei > availableWei) revert Disputes__AmountOverRemaining(circuitId, amountWei, availableWei);

        disputeId = nextDisputeId;
        nextDisputeId = disputeId + 1;

        Dispute storage d = disputes[disputeId];
        d.id = disputeId;
        d.circuitId = circuitId;
        d.escrowId = escrowId;
        d.client = client;
        d.filer = msg.sender;
        d.provider = provider;
        d.amountWei = amountWei;
        d.evidenceHash = evidenceHash;
        d.filedAt = block.timestamp;
        d.state = DisputeState.Open;
        openDisputeOfCircuit[circuitId] = disputeId;

        emit DisputeFiled(disputeId, circuitId, provider, client, msg.sender, amountWei, evidenceHash);
    }

    // ------------------------------------------------------------------
    // Resolution (resolver role)
    // ------------------------------------------------------------------

    /**
     * @notice Resolves an Open or Escalated dispute. `outcome` must be
     *         ResolvedClient or ResolvedProvider.
     *         ResolvedClient pushes the escrow's refundable remainder to the
     *         client through EscrowVault.refund (nothing to push when the
     *         remainder is already zero); ResolvedProvider records a
     *         ProviderReleaseRequested (no wired provider-release path exists).
     * @dev Reverts Disputes__UnknownDispute, Disputes__NotResolver,
     *      Disputes__InvalidState (terminal state), Disputes__InvalidOutcome,
     *      or Escrow__RefundLocked when the escrow lock timeout has not yet
     *      elapsed (nothing changes; retry later). Not pausable.
     */
    function resolve(uint256 disputeId, DisputeState outcome) external nonReentrant {
        Dispute storage d = disputes[disputeId];
        if (d.id == 0) revert Disputes__UnknownDispute(disputeId);
        if (!resolvers[msg.sender]) revert Disputes__NotResolver(msg.sender);
        if (d.state != DisputeState.Open && d.state != DisputeState.Escalated) {
            revert Disputes__InvalidState(disputeId, d.state);
        }
        if (outcome != DisputeState.ResolvedClient && outcome != DisputeState.ResolvedProvider) {
            revert Disputes__InvalidOutcome(outcome);
        }

        // Effects first; the only external call (refund) happens after every
        // write and is atomic with them.
        uint256 refundedWei = (outcome == DisputeState.ResolvedClient) ? escrow.remainingOf(d.escrowId) : 0;
        d.state = outcome;
        d.resolver = msg.sender;
        d.closedAt = block.timestamp;
        d.refundedWei = refundedWei;
        openDisputeOfCircuit[d.circuitId] = 0;
        emit DisputeResolved(disputeId, msg.sender, outcome, d.amountWei, refundedWei);

        if (outcome == DisputeState.ResolvedClient) {
            if (refundedWei > 0) escrow.refund(d.escrowId);
        } else {
            emit ProviderReleaseRequested(disputeId, d.provider, registry.payoutOf(d.provider), d.amountWei);
        }
    }

    // ------------------------------------------------------------------
    // Escalation (timeout-gated; slash REQUEST only)
    // ------------------------------------------------------------------

    /**
     * @notice Moves an Open dispute to Escalated once ESCALATION_DELAY has
     *         passed since filing. Callable by the filer, the provider, or a
     *         resolver (either party may appeal; the resolver may flag).
     *         Emits DisputeEscalated and SlashRequested — a request, never a
     *         slash: ProviderStaking has no slashing entry point and stake is
     *         never reduced on a dispute filing alone.
     * @dev Reverts Disputes__UnknownDispute, Disputes__NotParty,
     *      Disputes__InvalidState (not Open), Disputes__TooEarly. Not pausable.
     */
    function escalate(uint256 disputeId) external nonReentrant {
        Dispute storage d = disputes[disputeId];
        if (d.id == 0) revert Disputes__UnknownDispute(disputeId);
        if (msg.sender != d.filer && msg.sender != d.provider && !resolvers[msg.sender]) {
            revert Disputes__NotParty(disputeId, msg.sender);
        }
        if (d.state != DisputeState.Open) revert Disputes__InvalidState(disputeId, d.state);
        uint256 eligibleAt = d.filedAt + ESCALATION_DELAY;
        if (block.timestamp < eligibleAt) revert Disputes__TooEarly(disputeId, eligibleAt);

        d.state = DisputeState.Escalated;
        uint256 stakeWei = staking.stakeOf(d.provider);
        emit DisputeEscalated(disputeId, msg.sender, block.timestamp);
        emit SlashRequested(disputeId, d.provider, d.evidenceHash, stakeWei);
    }

    // ------------------------------------------------------------------
    // Expiry (permissionless liveness; refund path)
    // ------------------------------------------------------------------

    /**
     * @notice Moves an Open dispute to Expired once EXPIRY_DELAY has passed
     *         since filing and pushes the escrow's refundable remainder to the
     *         client through EscrowVault.refund (skipped when the remainder is
     *         already zero, e.g. the client refunded first). Callable by anyone
     *         (liveness); an Escalated dispute never expires — a resolver must
     *         rule on it.
     * @dev Reverts Disputes__UnknownDispute, Disputes__InvalidState (not
     *      Open), Disputes__TooEarly. Not pausable.
     */
    function expire(uint256 disputeId) external nonReentrant {
        Dispute storage d = disputes[disputeId];
        if (d.id == 0) revert Disputes__UnknownDispute(disputeId);
        if (d.state != DisputeState.Open) revert Disputes__InvalidState(disputeId, d.state);
        uint256 eligibleAt = d.filedAt + EXPIRY_DELAY;
        if (block.timestamp < eligibleAt) revert Disputes__TooEarly(disputeId, eligibleAt);

        uint256 refundedWei = escrow.remainingOf(d.escrowId);
        d.state = DisputeState.Expired;
        d.closedAt = block.timestamp;
        d.refundedWei = refundedWei;
        openDisputeOfCircuit[d.circuitId] = 0;
        emit DisputeExpired(disputeId, msg.sender, d.closedAt, refundedWei);

        if (refundedWei > 0) escrow.refund(d.escrowId);
    }

    // ------------------------------------------------------------------
    // Role management (owner)
    // ------------------------------------------------------------------

    /// @notice Grants or revokes the resolver role. Emits ResolverUpdated.
    function setResolver(address resolver, bool authorized) external nonReentrant onlyOwner {
        if (resolver == address(0)) revert Disputes__ZeroAddress();
        resolvers[resolver] = authorized;
        emit ResolverUpdated(resolver, authorized);
    }

    /// @notice Grants or revokes a non-client filer. Emits AuthorizedFilerUpdated.
    function setAuthorizedFiler(address filer, bool authorized) external nonReentrant onlyOwner {
        if (filer == address(0)) revert Disputes__ZeroAddress();
        authorizedFilers[filer] = authorized;
        emit AuthorizedFilerUpdated(filer, authorized);
    }

    // ------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------

    /**
     * @notice EIP-712 typed digest of a filed dispute's immutable fields
     *         (id, circuit, client, provider, amount, evidence hash) for
     *         off-chain signed rulings referencing the exact dispute.
     * @dev Reverts Disputes__UnknownDispute for an unknown id.
     */
    function disputeDigest(uint256 disputeId) public view returns (bytes32) {
        Dispute storage d = disputes[disputeId];
        if (d.id == 0) revert Disputes__UnknownDispute(disputeId);
        bytes32 structHash = keccak256(
            abi.encode(DISPUTE_TYPEHASH, d.id, d.circuitId, d.client, d.provider, d.amountWei, d.evidenceHash)
        );
        return keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash));
    }

    /// @notice Timestamp from which `disputeId` may be escalated (filing + ESCALATION_DELAY).
    function escalationEligibleAt(uint256 disputeId) external view returns (uint256) {
        return disputes[disputeId].filedAt + ESCALATION_DELAY;
    }

    /// @notice Timestamp from which `disputeId` may expire (filing + EXPIRY_DELAY).
    function expiryEligibleAt(uint256 disputeId) external view returns (uint256) {
        return disputes[disputeId].filedAt + EXPIRY_DELAY;
    }
}
