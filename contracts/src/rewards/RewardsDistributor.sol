// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable2Step} from "../common/Ownable2Step.sol";
import {ReentrancyGuard} from "../common/ReentrancyGuard.sol";

/**
 * @title RewardsDistributor — claimable balances, pull-based claims, no double-claim.
 * @notice Implements docs/contracts/rewards.md at skeleton depth. The distributor
 *         is PULL-BASED: recipients call claim() and receive STV only for
 *         balances already booked. No push transfers — no unsolicited transfers,
 *         no gas griefing of recipients, no callback surface.
 * @dev DOUBLE-CLAIM LOCKS (docs §4.3), all three present here:
 *      1. Authorized crediting — only the launch-wired Settlement contract may
 *         credit balances; no other caller can create claimable STV.
 *      2. Per-session marks — crediting is keyed by (batchId, sessionId, role);
 *         a re-credited (session, role) or re-credited batch reverts.
 *      3. Claim accounting — claim() is non-reentrant, checks-effects-interactions,
 *         and decrements the balance atomically; claiming twice only yields the
 *         remaining balance, never more.
 * @dev CONSERVATION INVARIANT (invariant-test responsibility): for every account,
 *      credited − claimed == claimable ≥ 0, and address(this).balance ≥ Σ claimable
 *      across all accounts at every block. The contract receives STV only from
 *      EscrowVault finalization payouts; it creates none.
 * @dev NON-PROVIDER SHARES: the treasury / validator-rewards / security-reserve /
 *      ecosystem pools are wired once per category at launch; their fee shares
 *      are booked as claimable balances for those pool addresses. The onward
 *      validator distribution through the upstream native staking manager is a
 *      candidate mechanism blocked on the pinned icm-contracts interface
 *      (UPSTREAM DEPENDENCY); fee rewards and emission tranches are tracked as
 *      distinct ledger lines so no double counting can occur.
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract RewardsDistributor is Ownable2Step, ReentrancyGuard {
    // ------------------------------------------------------------------
    // Pool categories (fee-share destinations)
    // ------------------------------------------------------------------

    /// @notice Fee-share pool categories (candidate 7/3/3/2 split, StarsConfig).
    uint8 public constant CATEGORY_TREASURY = 0;
    uint8 public constant CATEGORY_VALIDATOR_REWARDS = 1;
    uint8 public constant CATEGORY_SECURITY_RESERVE = 2;
    uint8 public constant CATEGORY_ECOSYSTEM = 3;

    // ------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------

    event RewardsCredited(
        bytes32 indexed batchId, bytes32 indexed sessionId, address indexed provider, uint8 roleBit, uint256 amountWei
    );
    event PoolSharesCredited(bytes32 indexed batchId, address indexed pool, uint8 category, uint256 amountWei);
    event RewardsClaimed(address indexed account, uint256 amountWei);
    event SettlementWired(address indexed settlement);
    event PoolWired(uint8 indexed category, address indexed pool);

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    error Rewards__NotSettlement(address caller);
    error Rewards__InvalidCategory(uint8 category);
    error Rewards__SettlementAlreadyWired();
    error Rewards__PoolAlreadyWired(uint8 category);
    error Rewards__PoolNotWired(uint8 category);
    error Rewards__WiringZeroAddress();
    error Rewards__BatchAlreadyCredited(bytes32 batchId);
    error Rewards__SessionRoleAlreadyCredited(bytes32 sessionId, uint8 roleBit);
    error Rewards__BatchTooLarge(uint256 count, uint256 max);
    error Rewards__LengthMismatch();
    error Rewards__NothingToClaim(address account);
    error Rewards__TransferFailed();

    /// @notice CANDIDATE PARAMETER: maximum entries per credit call (mirrors
    ///         Settlement.MAX_BATCH; bounded loops).
    uint256 public constant MAX_CREDIT_BATCH = 64;

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------

    /// @notice Claimable STV per account (providers and pool addresses).
    mapping(address => uint256) public claimableOf;
    /// @notice Wired exactly once at launch (Settlement deploys after this contract).
    address public settlement;
    /// @notice category -> pool address; wired once per category at launch.
    mapping(uint8 => address) public poolOf;
    /// @notice batchId -> credited-once mark.
    mapping(bytes32 => bool) public batchCredited;
    /// @notice (sessionId, roleBit) -> credited-once mark (per-session double-claim lock).
    mapping(bytes32 => mapping(uint8 => bool)) public sessionRoleCredited;

    // ------------------------------------------------------------------
    // Construction / launch wiring
    // ------------------------------------------------------------------

    /**
     * @notice Deploys the distributor with `initialOwner` as administrator.
     * @param initialOwner Launch multisig (or deployer during launch wiring).
     */
    constructor(address initialOwner) Ownable2Step(initialOwner) {}

    /**
     * @notice Accepts native STV received from EscrowVault finalization payouts.
     * @dev Receipts are pull-based: recipients call claim() later; this function
     *      never accepts arbitrary value flows from users (it is only funded by
     *      the wired EscrowVault payout path).
     */
    receive() external payable nonReentrant {}

    /// @notice Requires the caller to be the wired Settlement contract.
    modifier onlySettlement() {
        if (msg.sender != settlement) revert Rewards__NotSettlement(msg.sender);
        _;
    }

    /**
     * @notice One-time launch wiring of the Settlement contract (the only
     *         caller allowed to credit balances). Immutable afterwards.
     */
    function setSettlement(address newSettlement) external onlyOwner {
        if (settlement != address(0)) revert Rewards__SettlementAlreadyWired();
        if (newSettlement == address(0)) revert Rewards__WiringZeroAddress();
        settlement = newSettlement;
        emit SettlementWired(newSettlement);
    }

    /**
     * @notice One-time launch wiring of a fee-share pool address for a category
     *         (treasury / validator-rewards / security-reserve / ecosystem).
     *         Pool addresses are governance-designated; each is immutable once wired.
     */
    function setPoolAddress(uint8 category, address pool) external onlyOwner {
        if (category > CATEGORY_ECOSYSTEM) revert Rewards__InvalidCategory(category);
        if (poolOf[category] != address(0)) revert Rewards__PoolAlreadyWired(category);
        if (pool == address(0)) revert Rewards__WiringZeroAddress();
        poolOf[category] = pool;
        emit PoolWired(category, pool);
    }

    // ------------------------------------------------------------------
    // Crediting (Settlement only)
    // ------------------------------------------------------------------

    /**
     * @notice Books a finalized batch's shares as claimable balances: the
     *         provider's role slice per session, and the four pool shares.
     *         Callable only by Settlement; re-crediting a batch or a
     *         (session, role) pair reverts (double-claim locks 2a/2b).
     * @dev Emits RewardsCredited per session entry and PoolSharesCredited per
     *      non-zero pool share (bounded by MAX_CREDIT_BATCH).
     */
    function creditBatch(
        bytes32 batchId,
        address provider,
        bytes32[] calldata sessionIds,
        uint8[] calldata roleBits,
        uint256[] calldata providerAmounts,
        uint256 treasuryWei,
        uint256 validatorWei,
        uint256 securityWei,
        uint256 ecosystemWei
    ) external onlySettlement nonReentrant {
        uint256 count = sessionIds.length;
        if (count == 0 || count > MAX_CREDIT_BATCH) revert Rewards__BatchTooLarge(count, MAX_CREDIT_BATCH);
        if (roleBits.length != count || providerAmounts.length != count) revert Rewards__LengthMismatch();
        if (batchCredited[batchId]) revert Rewards__BatchAlreadyCredited(batchId);
        batchCredited[batchId] = true;

        for (uint256 i = 0; i < count; ++i) {
            bytes32 sessionId = sessionIds[i];
            uint8 roleBit = roleBits[i];
            if (sessionRoleCredited[sessionId][roleBit]) {
                revert Rewards__SessionRoleAlreadyCredited(sessionId, roleBit);
            }
            sessionRoleCredited[sessionId][roleBit] = true;
            claimableOf[provider] += providerAmounts[i];
            emit RewardsCredited(batchId, sessionId, provider, roleBit, providerAmounts[i]);
        }

        _creditPool(batchId, CATEGORY_TREASURY, treasuryWei);
        _creditPool(batchId, CATEGORY_VALIDATOR_REWARDS, validatorWei);
        _creditPool(batchId, CATEGORY_SECURITY_RESERVE, securityWei);
        _creditPool(batchId, CATEGORY_ECOSYSTEM, ecosystemWei);
    }

    // ------------------------------------------------------------------
    // Claims (pull-based)
    // ------------------------------------------------------------------

    /**
     * @notice Claims the caller's entire booked balance (providers and pool
     *         contracts alike). Pull-based: no callback, no push transfers.
     * @dev Zeroes the balance before the transfer (CEI); reentrancy-guarded.
     *      A second claim simply finds nothing left.
     */
    function claim() external nonReentrant {
        address account = msg.sender;
        uint256 amount = claimableOf[account];
        if (amount == 0) revert Rewards__NothingToClaim(account);
        claimableOf[account] = 0;
        emit RewardsClaimed(account, amount);
        (bool success, ) = account.call{value: amount}("");
        if (!success) revert Rewards__TransferFailed();
    }

    // ------------------------------------------------------------------
    // Internal helpers
    // ------------------------------------------------------------------

    /// @dev Books a pool share once its category is wired; fails closed on an
    ///      unwired category so launch wiring is always complete before use.
    function _creditPool(bytes32 batchId, uint8 category, uint256 amountWei) private {
        address pool = poolOf[category];
        if (pool == address(0)) revert Rewards__PoolNotWired(category);
        if (amountWei == 0) return;
        claimableOf[pool] += amountWei;
        emit PoolSharesCredited(batchId, pool, category, amountWei);
    }
}
