// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable2Step} from "../common/Ownable2Step.sol";
import {StarsConfig} from "../common/StarsConfig.sol";
import {ProviderStaking} from "../staking/ProviderStaking.sol";

/**
 * @title ProviderRegistry — provider identity, roles, commitments, capacity, prices.
 * @notice Implements docs/contracts/provider-registry.md at skeleton depth:
 *         provider identity (address), role bitmap (ENTRY/MIDDLE/EXIT), endpoint
 *         commitment hash + version, capacity advertisement, per-role price
 *         publication with candidate sanity caps and rate limits, geo/AS tags,
 *         reputation pointer, and the lifecycle
 *         Registered -> Active -> (Suspended <-> Active) -> Deregistered.
 * @dev PRIVACY RULE: the registry stores commitments and metadata only — never
 *      client-identifying data of any kind (no such field exists by design).
 *      Geo/AS tags and capacity are self-attested at v1 (honest limitation).
 * @dev ROLE-FLOOR COUPLING: role flags require the role stake floor to be met in
 *      ProviderStaking at the time of the change. ProviderStaking is deployed
 *      after this registry, so the address is wired exactly once via
 *      setStaking() (launch wiring, immutable afterwards). While the staking
 *      address is unwired, role-floor checks are skipped — the Marketplace
 *      still enforces floors for eligibility, so no unbacked route can form;
 *      permanent launch state must always have staking wired.
 * @dev GOVERNANCE HOOK (noted, not wired in this skeleton): suspension and
 *      reinstatement are owner actions (the launch multisig). In the target
 *      design they run through the timelocked StarsGovernor path
 *      (docs/contracts/governance.md §4.2); that wiring is a governed migration.
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract ProviderRegistry is Ownable2Step {
    // ------------------------------------------------------------------
    // Types
    // ------------------------------------------------------------------

    enum ProviderState {
        None, // never registered
        Registered, // registered, not yet activated
        Active, // serving-eligible
        Suspended, // governance suspension (documented cause)
        Deregistered // terminal
    }

    enum UpdateKind {
        Roles,
        EndpointCommitment,
        Capacity,
        Prices,
        GeoTags,
        PayoutAddress,
        Reputation
    }

    /// @notice Per-(provider, role) published price (docs/contracts/pricing.md §4.2).
    struct RolePrice {
        uint256 perGbWei;
        uint256 perMinuteWei;
        uint256 version;
        uint256 updatedAt;
    }

    /// @notice Full registry record; commitments and metadata only.
    struct ProviderRecord {
        ProviderState state;
        uint8 roles;
        address payout;
        bytes32 endpointCommitment;
        uint256 endpointVersion;
        uint256 endpointUpdatedAt;
        uint256 advertisedBandwidth;
        uint256 sessionSlots;
        uint256 capacityEpoch;
        uint256 capacityUpdatedAt;
        bytes2 country; // ISO 3166-1 alpha-2
        string city;
        uint256 asNumber;
        address reputationContract;
        bytes32 reputationContentHash;
        uint256 registeredAt;
        uint256 payoutUpdatedAt;
    }

    // ------------------------------------------------------------------
    // Events (candidate mapping of docs/contracts/provider-registry.md §4.9;
    // per-field update events are consolidated into ProviderUpdated here —
    // see contracts/README.md naming-deviation table)
    // ------------------------------------------------------------------

    event ProviderRegistered(address indexed provider, uint8 roles);
    event ProviderActivated(address indexed provider);
    event ProviderUpdated(address indexed provider, UpdateKind kind);
    event ProviderSuspended(address indexed provider, bytes32 indexed causeRef);
    event ProviderReinstated(address indexed provider);
    event ProviderDeregistered(address indexed provider);
    event StakingWired(address indexed staking);

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    error ProviderRegistry__AlreadyRegistered(address provider);
    error ProviderRegistry__NotRegistered(address provider);
    error ProviderRegistry__Deregistered(address provider);
    error ProviderRegistry__InvalidRoles(uint8 roles);
    error ProviderRegistry__InvalidState(address provider, ProviderState state);
    error ProviderRegistry__RoleNotHeld(address provider, uint8 roleBit);
    error ProviderRegistry__RoleFloorNotMet(address provider, uint8 roleBit);
    error ProviderRegistry__StakeStillBonded(address provider);
    error ProviderRegistry__StakingAlreadyWired();
    error ProviderRegistry__WiringZeroAddress();
    error ProviderRegistry__PayoutCooldown(address provider, uint256 tryAgainAt);
    error Pricing__RateLimited(address provider, uint8 roleBit, uint256 tryAgainAt);
    error Pricing__AboveSanityCap(uint256 value, uint256 cap);
    error Pricing__FreeServiceForbidden();

    // ------------------------------------------------------------------
    // Candidate constants
    // ------------------------------------------------------------------

    /// @notice CANDIDATE PARAMETER: maximum page size for bounded reads.
    uint256 public constant MAX_PAGE = 100;
    /// @notice CANDIDATE PARAMETER: minimum interval between price updates
    ///         per (provider, role) — bait-and-switch bound
    ///         (docs/contracts/pricing.md §4.4).
    uint256 public constant PRICE_UPDATE_COOLDOWN = 1 hours;
    /// @notice CANDIDATE PARAMETER: minimum interval between payout-address
    ///         changes (docs/contracts/provider-registry.md §4.1; the target
    ///         design adds a candidate security delay — implementation review item).
    uint256 public constant PAYOUT_CHANGE_COOLDOWN = 1 days;

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------

    mapping(address => ProviderRecord) private _providers;
    /// @notice roleBit -> per-role published price.
    mapping(address => mapping(uint8 => RolePrice)) public rolePrices;
    /// @notice Wired exactly once at launch (immutable afterwards).
    address public staking;
    address[] private _providerList;

    // ------------------------------------------------------------------
    // Construction / launch wiring
    // ------------------------------------------------------------------

    /**
     * @notice Deploys the registry with `initialOwner` as the administrator
     *         (launch multisig, or deployer that hands over during wiring).
     * @param initialOwner Cannot be the zero address.
     */
    constructor(address initialOwner) Ownable2Step(initialOwner) {}

    /**
     * @notice One-time launch wiring of the ProviderStaking address used for
     *         role-floor checks. Callable by the owner only while unwired;
     *         a second call reverts — the wiring is immutable for the life of
     *         this deployment.
     */
    function setStaking(address newStaking) external onlyOwner {
        if (staking != address(0)) revert ProviderRegistry__StakingAlreadyWired();
        if (newStaking == address(0)) revert ProviderRegistry__WiringZeroAddress();
        staking = newStaking;
        emit StakingWired(newStaking);
    }

    // ------------------------------------------------------------------
    // Provider lifecycle
    // ------------------------------------------------------------------

    /**
     * @notice Registers the caller as a provider with a non-empty role bitmap
     *         and an initial endpoint commitment hash.
     * @dev Permissionless once stake floors are satisfied: role floors are
     *      checked against ProviderStaking when wired; skipped while unwired
     *      (see contract NatSpec). Emits ProviderRegistered. State becomes
     *      Registered; call activate() to become Active.
     * @param roles Bitmap of ROLE_ENTRY / ROLE_MIDDLE / ROLE_EXIT.
     * @param endpointCommitment Hash over the endpoint descriptor (hosts/ports,
     *        transport version, node public keys) — never raw endpoints on-chain.
     */
    function register(uint8 roles, bytes32 endpointCommitment) external {
        address provider = msg.sender;
        ProviderState existing = _providers[provider].state;
        if (existing != ProviderState.None) revert ProviderRegistry__AlreadyRegistered(provider);
        if (roles == 0) revert ProviderRegistry__InvalidRoles(roles);
        _checkRoleFloors(provider, roles);

        ProviderRecord storage r = _providers[provider];
        r.state = ProviderState.Registered;
        r.roles = roles;
        r.payout = provider;
        r.endpointCommitment = endpointCommitment;
        r.endpointVersion = 1;
        r.endpointUpdatedAt = block.timestamp;
        r.registeredAt = block.timestamp;
        _providerList.push(provider);

        emit ProviderRegistered(provider, roles);
    }

    /**
     * @notice Moves the caller from Registered to Active. Requires every held
     *         role's stake floor to be met (when staking is wired).
     * @dev Marketplace eligibility requires the Active state.
     */
    function activate() external {
        address provider = msg.sender;
        if (_providers[provider].state != ProviderState.Registered) {
            revert ProviderRegistry__InvalidState(provider, _providers[provider].state);
        }
        _checkRoleFloors(provider, _providers[provider].roles);
        _providers[provider].state = ProviderState.Active;
        emit ProviderActivated(provider);
    }

    /**
     * @notice Replaces the caller's role bitmap. Each newly set role must meet
     *         its stake floor (when staking is wired); removing flags is free.
     * @dev Emits ProviderUpdated(Roles).
     */
    function updateRoles(uint8 newRoles) external {
        address provider = msg.sender;
        _requireLive(provider);
        if (newRoles == 0) revert ProviderRegistry__InvalidRoles(newRoles);
        _checkRoleFloors(provider, newRoles);
        _providers[provider].roles = newRoles;
        emit ProviderUpdated(provider, UpdateKind.Roles);
    }

    /**
     * @notice Rotates the endpoint commitment (version increments monotonically).
     * @dev Consumers verify discovery data against the committed hash; stale
     *      commitments degrade Marketplace eligibility (freshness window).
     */
    function updateEndpointCommitment(bytes32 newCommitment) external {
        address provider = msg.sender;
        _requireLive(provider);
        ProviderRecord storage r = _providers[provider];
        r.endpointCommitment = newCommitment;
        r.endpointVersion += 1;
        r.endpointUpdatedAt = block.timestamp;
        emit ProviderUpdated(provider, UpdateKind.EndpointCommitment);
    }

    /**
     * @notice Self-declared capacity advertisement (docs/contracts/provider-registry.md §4.4).
     * @param advertisedBandwidth Self-declared bandwidth (bytes/second).
     * @param sessionSlots Concurrent-session slots.
     * @param capacityEpoch Operator-declared capacity epoch/timestamp.
     */
    function updateCapacity(uint256 advertisedBandwidth, uint256 sessionSlots, uint256 capacityEpoch) external {
        address provider = msg.sender;
        _requireLive(provider);
        ProviderRecord storage r = _providers[provider];
        r.advertisedBandwidth = advertisedBandwidth;
        r.sessionSlots = sessionSlots;
        r.capacityEpoch = capacityEpoch;
        r.capacityUpdatedAt = block.timestamp;
        emit ProviderUpdated(provider, UpdateKind.Capacity);
    }

    /**
     * @notice Publishes per-GB and per-minute prices for one held role
     *         (wei units, docs/contracts/pricing.md §4.2). Version increments
     *         strictly; updates are rate-limited per (provider, role).
     * @dev Reverts Pricing__FreeServiceForbidden when both prices are zero
     *      (no free-service combination), Pricing__AboveSanityCap when either
     *      price exceeds its candidate sanity cap, Pricing__RateLimited inside
     *      the cooldown.
     */
    function publishPrices(uint8 roleBit, uint256 perGbWei, uint256 perMinuteWei) external {
        address provider = msg.sender;
        _requireLive(provider);
        if ((_providers[provider].roles & roleBit) == 0) revert ProviderRegistry__RoleNotHeld(provider, roleBit);
        if (perGbWei == 0 && perMinuteWei == 0) revert Pricing__FreeServiceForbidden();
        if (perGbWei > StarsConfig.PRICE_SANITY_CAP_PER_GB_WEI) {
            revert Pricing__AboveSanityCap(perGbWei, StarsConfig.PRICE_SANITY_CAP_PER_GB_WEI);
        }
        if (perMinuteWei > StarsConfig.PRICE_SANITY_CAP_PER_MINUTE_WEI) {
            revert Pricing__AboveSanityCap(perMinuteWei, StarsConfig.PRICE_SANITY_CAP_PER_MINUTE_WEI);
        }
        RolePrice storage p = rolePrices[provider][roleBit];
        if (p.updatedAt != 0 && block.timestamp < p.updatedAt + PRICE_UPDATE_COOLDOWN) {
            revert Pricing__RateLimited(provider, roleBit, p.updatedAt + PRICE_UPDATE_COOLDOWN);
        }
        p.perGbWei = perGbWei;
        p.perMinuteWei = perMinuteWei;
        p.version += 1;
        p.updatedAt = block.timestamp;
        emit ProviderUpdated(provider, UpdateKind.Prices);
    }

    /**
     * @notice Self-attested geo/AS tags (honest limitation: unverified at v1).
     * @param country ISO 3166-1 alpha-2 packed into bytes2.
     * @param city Free-form city tag.
     * @param asNumber Autonomous-system number.
     */
    function updateGeoTags(bytes2 country, string calldata city, uint256 asNumber) external {
        address provider = msg.sender;
        _requireLive(provider);
        ProviderRecord storage r = _providers[provider];
        r.country = country;
        r.city = city;
        r.asNumber = asNumber;
        emit ProviderUpdated(provider, UpdateKind.GeoTags);
    }

    /**
     * @notice Replaces the caller's payout address (where settlement rewards are
     *         sent for this provider), rate-limited by PAYOUT_CHANGE_COOLDOWN.
     * @dev v1 skeleton: immediate + rate-limited. The candidate target design
     *      adds a security delay (two-step rotation); fixing that is an
     *      implementation-review item.
     */
    function setPayoutAddress(address newPayout) external {
        address provider = msg.sender;
        _requireLive(provider);
        if (newPayout == address(0)) revert ProviderRegistry__WiringZeroAddress();
        ProviderRecord storage r = _providers[provider];
        if (r.payoutUpdatedAt != 0 && block.timestamp < r.payoutUpdatedAt + PAYOUT_CHANGE_COOLDOWN) {
            revert ProviderRegistry__PayoutCooldown(provider, r.payoutUpdatedAt + PAYOUT_CHANGE_COOLDOWN);
        }
        r.payout = newPayout;
        r.payoutUpdatedAt = block.timestamp;
        emit ProviderUpdated(provider, UpdateKind.PayoutAddress);
    }

    /**
     * @notice Sets the reputation pointer (contract address + content hash).
     * @dev Reputation influences client-side selection weighting only — never an
     *      admission gate (ADR-0006).
     */
    function setReputationPointer(address reputationContract, bytes32 contentHash) external {
        address provider = msg.sender;
        _requireLive(provider);
        ProviderRecord storage r = _providers[provider];
        r.reputationContract = reputationContract;
        r.reputationContentHash = contentHash;
        emit ProviderUpdated(provider, UpdateKind.Reputation);
    }

    /**
     * @notice Suspends a provider (owner only — launch multisig; governance-hook
     *         migration noted in the contract NatSpec). For objective, documented
     *         cause only; never moves stake; Marketplace eligibility is lost
     *         while suspended.
     * @param causeRef Reference to the documented cause (hash/URI digest).
     */
    function suspend(address provider, bytes32 causeRef) external onlyOwner {
        ProviderState state = _providers[provider].state;
        if (state != ProviderState.Active && state != ProviderState.Registered) {
            revert ProviderRegistry__InvalidState(provider, state);
        }
        _providers[provider].state = ProviderState.Suspended;
        emit ProviderSuspended(provider, causeRef);
    }

    /**
     * @notice Reinstates a suspended provider (owner only).
     */
    function reinstate(address provider) external onlyOwner {
        if (_providers[provider].state != ProviderState.Suspended) {
            revert ProviderRegistry__InvalidState(provider, _providers[provider].state);
        }
        _providers[provider].state = ProviderState.Active;
        emit ProviderReinstated(provider);
    }

    /**
     * @notice Deregisters the caller (terminal). Requires ProviderStaking
     *         unbonding to have completed first when staking is wired, so a
     *         departing provider cannot escape an open dispute window
     *         (docs/contracts/provider-registry.md §4.8).
     */
    function deregister() external {
        address provider = msg.sender;
        ProviderState state = _providers[provider].state;
        if (state == ProviderState.None) revert ProviderRegistry__NotRegistered(provider);
        if (state == ProviderState.Deregistered) revert ProviderRegistry__Deregistered(provider);
        if (staking != address(0) && !ProviderStaking(staking).unbondingCompleted(provider)) {
            revert ProviderRegistry__StakeStillBonded(provider);
        }
        _providers[provider].state = ProviderState.Deregistered;
        emit ProviderDeregistered(provider);
    }

    // ------------------------------------------------------------------
    // Views (bounded)
    // ------------------------------------------------------------------

    /// @notice Lifecycle state of a provider.
    function stateOf(address provider) external view returns (ProviderState) {
        return _providers[provider].state;
    }

    /// @notice True while the provider is registered AND Active (eligibility base).
    function isActiveProvider(address provider) external view returns (bool) {
        return _providers[provider].state == ProviderState.Active;
    }

    /// @notice Role bitmap of a provider.
    function rolesOf(address provider) external view returns (uint8) {
        return _providers[provider].roles;
    }

    /// @notice Payout address recorded for a provider.
    function payoutOf(address provider) external view returns (address) {
        return _providers[provider].payout;
    }

    /// @notice Number of providers ever registered (including deregistered).
    function providerCount() external view returns (uint256) {
        return _providerList.length;
    }

    /**
     * @notice Bounded page of provider addresses, ordered by registration.
     * @dev `limit` is clamped to MAX_PAGE; out-of-range offsets return an empty
     *      page. Never iterates beyond the requested window.
     */
    function getProviders(uint256 offset, uint256 limit) external view returns (address[] memory page) {
        uint256 count = _providerList.length;
        if (offset >= count) return new address[](0);
        uint256 size = limit;
        if (size > MAX_PAGE) size = MAX_PAGE;
        uint256 end = offset + size;
        if (end > count) end = count;
        page = new address[](end - offset);
        for (uint256 i = offset; i < end; ++i) {
            page[i - offset] = _providerList[i];
        }
    }

    /// @notice Full record for a provider.
    function getProvider(address provider) external view returns (ProviderRecord memory) {
        return _providers[provider];
    }

    /// @notice Published price record for (provider, roleBit).
    function rolePriceOf(address provider, uint8 roleBit) external view returns (RolePrice memory) {
        return rolePrices[provider][roleBit];
    }

    /// @notice Endpoint commitment, its version, and its last-update time.
    function endpointCommitmentOf(address provider)
        external
        view
        returns (bytes32 commitment, uint256 version, uint256 updatedAt)
    {
        ProviderRecord storage r = _providers[provider];
        return (r.endpointCommitment, r.endpointVersion, r.endpointUpdatedAt);
    }

    // ------------------------------------------------------------------
    // Internal helpers
    // ------------------------------------------------------------------

    /// @dev Reverts unless the provider is registered and not deregistered.
    function _requireLive(address provider) private view {
        ProviderState state = _providers[provider].state;
        if (state == ProviderState.None) revert ProviderRegistry__NotRegistered(provider);
        if (state == ProviderState.Deregistered) revert ProviderRegistry__Deregistered(provider);
    }

    /**
     * @dev Every role bit in `roles` must meet its stake floor in ProviderStaking.
     *      Skipped while staking is unwired (launch wiring not yet performed) —
     *      the Marketplace enforces floors for eligibility regardless.
     */
    function _checkRoleFloors(address provider, uint8 roles) private view {
        if (staking == address(0)) return;
        if (
            ((roles & StarsConfig.ROLE_ENTRY) != 0)
                && !ProviderStaking(staking).meetsRoleFloor(provider, StarsConfig.ROLE_ENTRY)
        ) {
            revert ProviderRegistry__RoleFloorNotMet(provider, StarsConfig.ROLE_ENTRY);
        }
        if (
            ((roles & StarsConfig.ROLE_MIDDLE) != 0)
                && !ProviderStaking(staking).meetsRoleFloor(provider, StarsConfig.ROLE_MIDDLE)
        ) {
            revert ProviderRegistry__RoleFloorNotMet(provider, StarsConfig.ROLE_MIDDLE);
        }
        if (
            ((roles & StarsConfig.ROLE_EXIT) != 0)
                && !ProviderStaking(staking).meetsRoleFloor(provider, StarsConfig.ROLE_EXIT)
        ) {
            revert ProviderRegistry__RoleFloorNotMet(provider, StarsConfig.ROLE_EXIT);
        }
    }
}
