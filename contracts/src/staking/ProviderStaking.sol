// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable2Step} from "../common/Ownable2Step.sol";
import {ReentrancyGuard} from "../common/ReentrancyGuard.sol";
import {StarsConfig} from "../common/StarsConfig.sol";

/**
 * @title ProviderStaking — tiered VPN-provider stake in native STV.
 * @notice Implements docs/contracts/provider-staking.md at skeleton depth:
 *         tier lock (payable, exact tier value), tier upgrades by paying the
 *         difference, two-step unbonding with a candidate delay (which is >=
 *         the settlement dispute window candidate), and withdrawal to a
 *         provider-controlled payout address. A single stake bucket backs all
 *         held role flags. Role floors: EXIT requires at least the Professional
 *         tier (candidate, ADR-0006).
 * @dev PENALTIES POLICY (honest scope note): stake reductions are EVIDENCE-GATED
 *      and executed only by a Disputes flow on finalized dispute outcomes
 *      (docs/contracts/provider-registry.md §4.4, disputes.md §4.7). This v1
 *      skeleton implements NO slashing function on purpose — allegations and
 *      raw uptime never reduce stake, and the missing slash entry point is a
 *      documented gap to be filled by the Disputes contract, not improvised.
 * @dev CONSERVATION INVARIANT (tested): totalStaked == sum of provider stake
 *      balances, and address(this).balance >= totalStaked at every block — the
 *      contract only custody-accounts native STV it received via lock(); every
 *      wei leaving is exactly a completed unbonding withdrawal. There is no
 *      admin withdrawal path.
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract ProviderStaking is Ownable2Step, ReentrancyGuard {
    // ------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------

    event StakeLocked(address indexed provider, uint8 tier, uint256 amountWei);
    event TierIncreased(address indexed provider, uint8 newTier, uint256 addedAmountWei);
    event UnbondInitiated(address indexed provider, uint256 eligibleAt);
    event StakeWithdrawn(address indexed provider, uint256 amountWei);
    event PayoutAddressUpdated(address indexed provider, address indexed newPayout);

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    error Staking__InvalidTier(uint8 tier);
    error Staking__WrongAmount(uint256 expectedWei, uint256 receivedWei);
    error Staking__NotStaked(address provider);
    error Staking__UnbondPending(address provider);
    error Staking__UnbondNotInitiated(address provider);
    error Staking__UnbondTooEarly(uint256 eligibleAt);
    error Staking__PayoutCooldown(uint256 tryAgainAt);
    error Staking__ZeroAddress();
    error Staking__TransferFailed();

    // ------------------------------------------------------------------
    // Candidate constants
    // ------------------------------------------------------------------

    /**
     * @notice CANDIDATE PARAMETER: unbonding delay before withdrawal becomes
     *         possible. Purpose: cover the open dispute window — the invariant
     *         `UNBOND_DELAY >= Settlement.DISPUTE_WINDOW` must hold (candidate
     *         dispute window is 3 days; this delay is 14 days).
     */
    uint256 public constant UNBOND_DELAY = 14 days;
    /// @notice CANDIDATE PARAMETER: minimum interval between payout-address changes.
    uint256 public constant PAYOUT_CHANGE_COOLDOWN = 1 days;

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------

    /// @notice Stake balance per provider identity (wei).
    mapping(address => uint256) public stakeOf;
    /**
     * @notice Timestamp from which withdrawal is possible. 0 until
     *         initiateUnbonding(); non-zero afterwards until the next lock();
     *         after withdraw() it persists as the withdrawn marker that
     *         unbondingCompleted() reads (stake == 0 && unbondEligibleAt != 0).
     */
    mapping(address => uint256) public unbondEligibleAt;
    /// @notice Withdrawal destination per provider (defaults to the provider identity).
    mapping(address => address) public payoutOf;
    mapping(address => uint256) private _payoutUpdatedAt;
    /// @notice Sum of live provider stakes — conservation counter.
    uint256 public totalStaked;

    // ------------------------------------------------------------------
    // Construction
    // ------------------------------------------------------------------

    /**
     * @notice Deploys the staking contract with `initialOwner` as administrator.
     * @param initialOwner Launch multisig (or deployer during launch wiring).
     */
    constructor(address initialOwner) Ownable2Step(initialOwner) {}

    // ------------------------------------------------------------------
    // Staking
    // ------------------------------------------------------------------

    /**
     * @notice Locks stake at `tier` (payable). First lock: msg.value must equal
     *         the tier's stake constant exactly. Existing stake: moving UP tiers
     *         by paying exactly the difference; moving down requires unbonding,
     *         withdrawing, and re-locking — the re-lock clears the
     *         completed-unbond marker and starts a fresh stake generation under
     *         the same identity.
     * @dev Reverts Staking__InvalidTier for an unknown tier, Staking__WrongAmount
     *      on a value mismatch, Staking__UnbondPending while an unbond is open on
     *      a still-bonded stake.
     * @dev ROLE-AGNOSTIC BY DESIGN: lock() reads no registry state — the
     *      ProviderRegistry owns the role-floor coupling at role-change time.
     *      A re-lock below a held role's floor therefore succeeds here and
     *      leaves the provider registered-but-ineligible (the Marketplace floor
     *      gate excludes it) until it tops up or drops the flag.
     * @param tier One of StarsConfig.TIER_STARTER..TIER_ENTERPRISE.
     */
    function lock(uint8 tier) external payable nonReentrant {
        address provider = msg.sender;
        uint256 required = StarsConfig.tierStake(tier);
        if (required == 0) revert Staking__InvalidTier(tier);

        uint256 current = stakeOf[provider];
        uint256 eligibleAt = unbondEligibleAt[provider];
        // An open unbond request blocks lock() only while the stake is still
        // bonded. After withdraw() the stake is zero and the stale timestamp is
        // only the withdrawn marker read by unbondingCompleted(); the fresh lock
        // below clears it, so the provider can re-stake (including moving down a
        // tier) under the same identity.
        if (current != 0 && eligibleAt != 0) revert Staking__UnbondPending(provider);
        if (current == 0) {
            if (msg.value != required) revert Staking__WrongAmount(required, msg.value);
            stakeOf[provider] = required;
            totalStaked += required;
            if (eligibleAt != 0) unbondEligibleAt[provider] = 0;
            if (payoutOf[provider] == address(0)) payoutOf[provider] = provider;
            emit StakeLocked(provider, tier, required);
        } else {
            if (required <= current) revert Staking__InvalidTier(tier);
            uint256 added = required - current;
            if (msg.value != added) revert Staking__WrongAmount(added, msg.value);
            stakeOf[provider] = required;
            totalStaked += added;
            emit TierIncreased(provider, tier, added);
        }
    }

    /**
     * @notice Starts the two-step unbonding: after UNBOND_DELAY the full stake
     *         becomes withdrawable. While a request is pending the stake STILL
     *         satisfies role floors (candidate policy, provider-staking.md §4.3);
     *      initiate a lock again to cancel a pending unbond is not possible —
     *      lock() reverts Staking__UnbondPending while a request is open on a
     *      still-bonded stake (after withdraw() the next lock() is a fresh
     *      stake generation, not a cancellation).
     */
    function initiateUnbonding() external {
        address provider = msg.sender;
        if (stakeOf[provider] == 0) revert Staking__NotStaked(provider);
        if (unbondEligibleAt[provider] != 0) revert Staking__UnbondPending(provider);
        uint256 eligibleAt = block.timestamp + UNBOND_DELAY;
        unbondEligibleAt[provider] = eligibleAt;
        emit UnbondInitiated(provider, eligibleAt);
    }

    /**
     * @notice Withdraws the full stake to the provider's payout address once the
     *         unbond delay has elapsed. Zeroes the stake accounting first
     *         (checks-effects-interactions); reentrancy-guarded.
     */
    function withdraw() external nonReentrant {
        address provider = msg.sender;
        uint256 eligibleAt = unbondEligibleAt[provider];
        if (eligibleAt == 0) revert Staking__UnbondNotInitiated(provider);
        if (block.timestamp < eligibleAt) revert Staking__UnbondTooEarly(eligibleAt);
        uint256 amount = stakeOf[provider];
        if (amount == 0) revert Staking__NotStaked(provider);
        stakeOf[provider] = 0;
        totalStaked -= amount;
        address destination = payoutOf[provider];
        emit StakeWithdrawn(provider, amount);
        (bool success, ) = destination.call{value: amount}("");
        if (!success) revert Staking__TransferFailed();
    }

    /**
     * @notice Replaces the caller's withdrawal payout address (rate-limited).
     * @dev This is the STAKING payout destination, distinct from the registry's
     *      reward payout pointer; unifying both is an implementation-review item.
     */
    function setPayoutAddress(address newPayout) external {
        address provider = msg.sender;
        if (newPayout == address(0)) revert Staking__ZeroAddress();
        uint256 lastChange = _payoutUpdatedAt[provider];
        if (lastChange != 0 && block.timestamp < lastChange + PAYOUT_CHANGE_COOLDOWN) {
            revert Staking__PayoutCooldown(lastChange + PAYOUT_CHANGE_COOLDOWN);
        }
        payoutOf[provider] = newPayout;
        _payoutUpdatedAt[provider] = block.timestamp;
        emit PayoutAddressUpdated(provider, newPayout);
    }

    // ------------------------------------------------------------------
    // Floor / tier views
    // ------------------------------------------------------------------

    /**
     * @notice True while the provider's stake meets the floor for `roleBit`.
     * @dev Floors are CANDIDATE (docs/contracts/provider-staking.md §4.2):
     *      ENTRY >= Starter, MIDDLE >= Verified, EXIT >= Professional.
     */
    function meetsRoleFloor(address provider, uint8 roleBit) public view returns (bool) {
        uint256 required = StarsConfig.tierStake(StarsConfig.roleFloorTier(roleBit));
        return stakeOf[provider] >= required;
    }

    /**
     * @notice Highest tier whose stake constant is covered by the provider's
     *         stake balance.
     * @return tier Highest satisfied tier index.
     * @return hasTier False when the provider has no stake at all.
     */
    function tierOf(address provider) external view returns (uint8 tier, bool hasTier) {
        uint256 stake = stakeOf[provider];
        if (stake == 0) return (0, false);
        if (stake >= StarsConfig.TIER_ENTERPRISE_STAKE) return (StarsConfig.TIER_ENTERPRISE, true);
        if (stake >= StarsConfig.TIER_PROFESSIONAL_STAKE) return (StarsConfig.TIER_PROFESSIONAL, true);
        if (stake >= StarsConfig.TIER_VERIFIED_STAKE) return (StarsConfig.TIER_VERIFIED, true);
        return (StarsConfig.TIER_STARTER, true);
    }

    /**
     * @notice True when the provider held a stake, finished unbonding, and
     *         withdrew — the precondition for ProviderRegistry.deregister().
     * @dev False again once the provider re-locks; a fresh stake generation must
     *      complete its own unbonding before deregistration.
     */
    function unbondingCompleted(address provider) external view returns (bool) {
        return stakeOf[provider] == 0 && unbondEligibleAt[provider] != 0;
    }
}
