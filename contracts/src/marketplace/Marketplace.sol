// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {StarsConfig} from "../common/StarsConfig.sol";
import {ProviderRegistry} from "../registry/ProviderRegistry.sol";
import {ProviderStaking} from "../staking/ProviderStaking.sol";

/**
 * @title Marketplace — eligibility views, route quotation composition, policy filters.
 * @notice Implements docs/contracts/marketplace.md at skeleton depth. The
 *         marketplace is READ-MOSTLY by design: it composes quotations
 *         deterministically from published registry/staking state and stores
 *         NOTHING per client request — per-request state would publish
 *         route-composition metadata per session, which the settlement plane
 *         forbids.
 * @dev CLIENT-SIDE SELECTION (documented contract behavior): entry and middle
 *      hops are selected randomly BY THE CLIENT from the eligible sets using a
 *      local OS CSPRNG, re-seeded per session, weighted by the diversity rules
 *      of SPEC-CANON.md §6. This contract deliberately provides no on-chain
 *      randomness (biasable or extra trust surface). Selection bias is a
 *      client bug, not a chain bug; the shared client protocol must fix the
 *      algorithm so all platforms select identically.
 * @dev NO EVENTS BY DESIGN: quotes are informational and recomputable; the
 *      binding commitment is the escrow lock. No quote or session event is
 *      emitted (route composition must not leak on-chain).
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract Marketplace {
    // ------------------------------------------------------------------
    // Types
    // ------------------------------------------------------------------

    /// @notice One hop's published price used in quotation composition.
    struct HopQuote {
        address provider;
        uint8 roleBit;
        uint256 perGbWei;
        uint256 perMinuteWei;
        uint256 priceVersion;
    }

    /// @notice Composed route quotation (informational, recomputable).
    struct RouteQuote {
        uint256 perGbTotalWei;
        uint256 perMinuteTotalWei;
        uint256 platformFeeBps;
        uint256 validUntil;
        bytes32 quoteHash;
    }

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    error Marketplace__ZeroAddress();
    error Marketplace__MalformedRoute();

    // ------------------------------------------------------------------
    // Candidate constants
    // ------------------------------------------------------------------

    /// @notice CANDIDATE PARAMETER: quote TTL — after expiry the quote must be
    ///         recomputed from current registry state (docs/contracts/pricing.md §4.4).
    uint256 public constant QUOTE_TTL_SECONDS = 300;
    /// @notice CANDIDATE PARAMETER: maximum page size for filter views (bounded loops).
    uint256 public constant MAX_PAGE = 100;
    /// @notice CANDIDATE PARAMETER: capacity-advertisement freshness window.
    uint256 public constant CAPACITY_FRESHNESS_WINDOW = 1 days;
    /// @notice CANDIDATE PARAMETER: price-publication freshness window.
    uint256 public constant PRICE_FRESHNESS_WINDOW = 3 days;
    /// @notice CANDIDATE PARAMETER: endpoint-commitment freshness window.
    uint256 public constant ENDPOINT_FRESHNESS_WINDOW = 30 days;

    // ------------------------------------------------------------------
    // Storage (addresses only — no per-request state, ever)
    // ------------------------------------------------------------------

    ProviderRegistry public immutable registry;
    ProviderStaking public immutable staking;

    /**
     * @notice Deploys the marketplace over the registry and staking contracts.
     * @dev Both dependencies are construction-fixed and immutable (immutable-first);
     *      replacing either means a new marketplace deployment.
     */
    constructor(address registry_, address staking_) {
        if (registry_ == address(0) || staking_ == address(0)) revert Marketplace__ZeroAddress();
        registry = ProviderRegistry(registry_);
        staking = ProviderStaking(staking_);
    }

    // ------------------------------------------------------------------
    // Eligibility (pure functions over registry state — never cached)
    // ------------------------------------------------------------------

    /**
     * @notice Eligibility matrix for one (provider, role) — all six rules must
     *         hold (docs/contracts/marketplace.md §4.1): registered+Active, role
     *         flag, stake floor, fresh capacity, fresh prices, fresh endpoint
     *         commitment. Eligibility is a snapshot: between read and circuit
     *         start a provider can be suspended.
     */
    function isEligible(address provider, uint8 roleBit) public view returns (bool) {
        ProviderRegistry.ProviderRecord memory r = registry.getProvider(provider);
        if (r.state != ProviderRegistry.ProviderState.Active) return false;
        if ((r.roles & roleBit) == 0) return false;
        if (!staking.meetsRoleFloor(provider, roleBit)) return false;
        if (r.capacityUpdatedAt == 0 || block.timestamp > r.capacityUpdatedAt + CAPACITY_FRESHNESS_WINDOW) {
            return false;
        }
        ProviderRegistry.RolePrice memory p = registry.rolePriceOf(provider, roleBit);
        if (p.updatedAt == 0 || block.timestamp > p.updatedAt + PRICE_FRESHNESS_WINDOW) return false;
        if (r.endpointUpdatedAt == 0 || block.timestamp > r.endpointUpdatedAt + ENDPOINT_FRESHNESS_WINDOW) {
            return false;
        }
        return true;
    }

    /**
     * @notice Bounded page of eligible provider addresses for a role, ordered by
     *         registration. Two passes over at most MAX_PAGE entries.
     */
    function eligibleByRole(uint8 roleBit, uint256 offset, uint256 limit)
        external
        view
        returns (address[] memory matches)
    {
        return _filter(roleBit, offset, limit, 0, 0, bytes2(0), 0);
    }

    /**
     * @notice Bounded page of eligible providers for a role filtered by country
     *         tag (policy filter over self-attested geo data).
     */
    function filterByCountry(uint8 roleBit, bytes2 country, uint256 offset, uint256 limit)
        external
        view
        returns (address[] memory matches)
    {
        return _filter(roleBit, offset, limit, 1, 0, country, 0);
    }

    /**
     * @notice Bounded page of eligible providers for a role filtered by
     *         capacity thresholds (minBandwidth bytes/sec, minSlots sessions).
     */
    function filterByCapacity(uint8 roleBit, uint256 minBandwidth, uint256 minSlots, uint256 offset, uint256 limit)
        external
        view
        returns (address[] memory matches)
    {
        return _filter(roleBit, offset, limit, 2, minBandwidth, bytes2(0), minSlots);
    }

    // ------------------------------------------------------------------
    // Quotation composition
    // ------------------------------------------------------------------

    /**
     * @notice Composes the current 3-hop quote for (entry, middle, exit) from
     *         published registry prices; `validUntil` is block.timestamp + TTL.
     * @dev 2-hop routes are permitted by policy but unsupported by this helper —
     *      an implementation-review item.
     */
    function quote(address entry, address middle, address exitAddr) external view returns (RouteQuote memory) {
        if (entry == address(0) || middle == address(0) || exitAddr == address(0)) {
            revert Marketplace__MalformedRoute();
        }
        HopQuote[3] memory hops;
        hops[0] = _hop(entry, StarsConfig.ROLE_ENTRY);
        hops[1] = _hop(middle, StarsConfig.ROLE_MIDDLE);
        hops[2] = _hop(exitAddr, StarsConfig.ROLE_EXIT);
        return composeQuote(hops, block.timestamp + QUOTE_TTL_SECONDS);
    }

    /**
     * @notice PURE composition helper: sums hop prices, adds the explicit
     *         platform-fee line (candidate 15%, never called a provider price),
     *         binds the TTL, and returns the quote hash over (hops, fee bps, TTL).
     * @dev Takes a memory array so it is callable both internally (from the
     *      quote view) and externally. The quote is informational and
     *      recomputable — it is never stored and never trusted without
     *      re-derivation; the binding commitment is the escrow lock.
     *      Mid-session price changes never apply to an open session because
     *      session amounts are fixed by the quote hash bound at escrow lock
     *      time (TTL binding, docs/contracts/pricing.md §4.4).
     */
    function composeQuote(HopQuote[3] memory hops, uint256 validUntil) public pure returns (RouteQuote memory q) {
        uint256 perGbTotal;
        uint256 perMinuteTotal;
        for (uint256 i = 0; i < 3; ++i) {
            if (hops[i].provider == address(0)) revert Marketplace__MalformedRoute();
            perGbTotal += hops[i].perGbWei;
            perMinuteTotal += hops[i].perMinuteWei;
        }
        q.perGbTotalWei = perGbTotal;
        q.perMinuteTotalWei = perMinuteTotal;
        q.platformFeeBps = StarsConfig.BPS_PLATFORM_FEE_TOTAL;
        q.validUntil = validUntil;
        q.quoteHash = keccak256(
            abi.encode(
                hops[0].provider,
                hops[0].perGbWei,
                hops[0].perMinuteWei,
                hops[0].priceVersion,
                hops[1].provider,
                hops[1].perGbWei,
                hops[1].perMinuteWei,
                hops[1].priceVersion,
                hops[2].provider,
                hops[2].perGbWei,
                hops[2].perMinuteWei,
                hops[2].priceVersion,
                StarsConfig.BPS_PLATFORM_FEE_TOTAL,
                StarsConfig.FEE_SPLIT_VERSION,
                validUntil
            )
        );
    }

    // ------------------------------------------------------------------
    // Internal helpers
    // ------------------------------------------------------------------

    /// @dev Builds a HopQuote from the registry's published prices for (provider, role).
    function _hop(address provider, uint8 roleBit) private view returns (HopQuote memory) {
        ProviderRegistry.RolePrice memory p = registry.rolePriceOf(provider, roleBit);
        return HopQuote({
            provider: provider,
            roleBit: roleBit,
            perGbWei: p.perGbWei,
            perMinuteWei: p.perMinuteWei,
            priceVersion: p.version
        });
    }

    /**
     * @dev Single bounded scan over one page of the provider list applying a
     *      filter kind: 0 = none, 1 = country, 2 = capacity. Never touches more
     *      than MAX_PAGE entries per call.
     */
    function _filter(
        uint8 roleBit,
        uint256 offset,
        uint256 limit,
        uint8 filterKind,
        uint256 minBandwidth,
        bytes2 country,
        uint256 minSlots
    ) private view returns (address[] memory matches) {
        uint256 count = registry.providerCount();
        if (offset >= count) return new address[](0);
        uint256 size = limit;
        if (size > MAX_PAGE) size = MAX_PAGE;
        uint256 end = offset + size;
        if (end > count) end = count;

        address[] memory window = registry.getProviders(offset, end - offset);
        uint256 found;
        for (uint256 i = 0; i < window.length; ++i) {
            if (_matches(window[i], roleBit, filterKind, minBandwidth, country, minSlots)) {
                ++found;
            }
        }
        matches = new address[](found);
        uint256 j;
        for (uint256 i = 0; i < window.length; ++i) {
            if (_matches(window[i], roleBit, filterKind, minBandwidth, country, minSlots)) {
                matches[j] = window[i];
                ++j;
            }
        }
    }

    /// @dev One provider against eligibility plus the active filter kind.
    function _matches(
        address provider,
        uint8 roleBit,
        uint8 filterKind,
        uint256 minBandwidth,
        bytes2 country,
        uint256 minSlots
    ) private view returns (bool) {
        if (!isEligible(provider, roleBit)) return false;
        if (filterKind == 1) {
            return registry.getProvider(provider).country == country;
        }
        if (filterKind == 2) {
            ProviderRegistry.ProviderRecord memory r = registry.getProvider(provider);
            return r.advertisedBandwidth >= minBandwidth && r.sessionSlots >= minSlots;
        }
        return true;
    }
}
