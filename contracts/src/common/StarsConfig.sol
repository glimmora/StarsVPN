// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title StarsConfig — canonical candidate constants for the StarsVPN contract system.
 * @notice SINGLE SOURCE OF ECONOMIC NUMBERS. Every value in this file is a
 *         CANDIDATE PARAMETER pending economic simulation and governance
 *         ratification (SPEC-CANON.md §7). They ship as compile-time constants
 *         because v1 is immutable-first: changing one means deploying a new
 *         contract generation plus a governed migration (docs/contracts/overview.md §4.3).
 * @dev Library of `internal` constants and pure helpers — inlined into consumers
 *      at compile time; there is nothing to deploy for this library.
 * @dev STV is the native coin (18 decimals). Amounts are wei units. There is no
 *      ERC-20 STV anywhere (ADR-0003).
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
library StarsConfig {
    // ------------------------------------------------------------------
    // Units
    // ------------------------------------------------------------------

    /// @notice 1 STV in wei (18 decimals).
    uint256 internal constant STV_WEI = 1e18;

    // ------------------------------------------------------------------
    // Provider stake tiers (CANDIDATE — docs/contracts/provider-staking.md §4.1)
    // ------------------------------------------------------------------

    /// @notice Tier indexes accepted by ProviderStaking.lock(uint8 tier).
    uint8 internal constant TIER_STARTER = 0;
    uint8 internal constant TIER_VERIFIED = 1;
    uint8 internal constant TIER_PROFESSIONAL = 2;
    uint8 internal constant TIER_ENTERPRISE = 3;

    /// @notice CANDIDATE PARAMETER: Starter tier stake, 100 STV.
    uint256 internal constant TIER_STARTER_STAKE = 100 * STV_WEI;
    /// @notice CANDIDATE PARAMETER: Verified tier stake, 500 STV.
    uint256 internal constant TIER_VERIFIED_STAKE = 500 * STV_WEI;
    /// @notice CANDIDATE PARAMETER: Professional tier stake, 2,500 STV.
    uint256 internal constant TIER_PROFESSIONAL_STAKE = 2500 * STV_WEI;
    /// @notice CANDIDATE PARAMETER: Enterprise tier stake, 10,000 STV.
    uint256 internal constant TIER_ENTERPRISE_STAKE = 10000 * STV_WEI;

    // ------------------------------------------------------------------
    // Provider role bitmap (docs/contracts/provider-registry.md §4.2)
    // ------------------------------------------------------------------

    uint8 internal constant ROLE_ENTRY = 1;
    uint8 internal constant ROLE_MIDDLE = 2;
    uint8 internal constant ROLE_EXIT = 4;

    // ------------------------------------------------------------------
    // Revenue split in basis points of each settled claim (CANDIDATE —
    // docs/contracts/pricing.md §4.5, SPEC-CANON.md §7).
    // 8500 + 700 + 300 + 300 + 200 = 10000 (invariant, tested).
    // ------------------------------------------------------------------

    /// @notice CANDIDATE PARAMETER: provider share, 85%.
    uint256 internal constant BPS_PROVIDERS = 8500;
    /// @notice CANDIDATE PARAMETER: treasury share, 7%.
    uint256 internal constant BPS_TREASURY = 700;
    /// @notice CANDIDATE PARAMETER: validator rewards share, 3%.
    uint256 internal constant BPS_VALIDATOR_REWARDS = 300;
    /// @notice CANDIDATE PARAMETER: security reserve share, 3%.
    uint256 internal constant BPS_SECURITY_RESERVE = 300;
    /// @notice CANDIDATE PARAMETER: ecosystem share, 2%.
    uint256 internal constant BPS_ECOSYSTEM = 200;
    /// @notice Basis-point scale (100%).
    uint256 internal constant BPS_SCALE = 10000;
    /// @notice CANDIDATE PARAMETER: total platform fee line (15%), quote display only.
    uint256 internal constant BPS_PLATFORM_FEE_TOTAL = 1500;

    // ------------------------------------------------------------------
    // Role sub-split of the provider share, basis points (CANDIDATE —
    // SPEC-CANON.md §7: entry 20 / middle 25 / exit 55; sum = 10000, tested).
    // ------------------------------------------------------------------

    uint256 internal constant ROLE_SUB_BPS_ENTRY = 2000;
    uint256 internal constant ROLE_SUB_BPS_MIDDLE = 2500;
    uint256 internal constant ROLE_SUB_BPS_EXIT = 5500;

    // ------------------------------------------------------------------
    // Role stake floors (CANDIDATE — docs/contracts/provider-staking.md §4.2;
    // invariant exitFloor >= middleFloor >= entryFloor holds by construction).
    // ------------------------------------------------------------------

    uint8 internal constant ROLE_FLOOR_TIER_ENTRY = TIER_STARTER;
    uint8 internal constant ROLE_FLOOR_TIER_MIDDLE = TIER_VERIFIED;
    uint8 internal constant ROLE_FLOOR_TIER_EXIT = TIER_PROFESSIONAL;

    // ------------------------------------------------------------------
    // Price publication sanity caps (CANDIDATE griefing bounds —
    // docs/contracts/pricing.md §4.2).
    // ------------------------------------------------------------------

    /// @notice CANDIDATE PARAMETER: maximum publishable per-GB price (1 STV/GB).
    uint256 internal constant PRICE_SANITY_CAP_PER_GB_WEI = 1 * STV_WEI;
    /// @notice CANDIDATE PARAMETER: maximum publishable per-minute price (0.01 STV/min).
    uint256 internal constant PRICE_SANITY_CAP_PER_MINUTE_WEI = 1 * STV_WEI / 100;

    /// @notice CANDIDATE PARAMETER: split-scheme version recorded in settlement
    ///         events so historical batches stay interpretable after migration.
    uint256 internal constant FEE_SPLIT_VERSION = 1;

    // ------------------------------------------------------------------
    // Pure helpers
    // ------------------------------------------------------------------

    /**
     * @notice Stake amount (wei) required by tier index.
     * @dev Returns 0 for an unknown tier index; callers must treat 0 as invalid
     *      because all valid tiers are strictly positive.
     */
    function tierStake(uint8 tier) internal pure returns (uint256) {
        if (tier == TIER_STARTER) return TIER_STARTER_STAKE;
        if (tier == TIER_VERIFIED) return TIER_VERIFIED_STAKE;
        if (tier == TIER_PROFESSIONAL) return TIER_PROFESSIONAL_STAKE;
        if (tier == TIER_ENTERPRISE) return TIER_ENTERPRISE_STAKE;
        return 0;
    }

    /**
     * @notice Role sub-split (basis points of the provider share) for a role bit.
     * @dev Returns 0 for an unknown role bit; callers must reject it.
     */
    function roleSubBps(uint8 roleBit) internal pure returns (uint256) {
        if (roleBit == ROLE_ENTRY) return ROLE_SUB_BPS_ENTRY;
        if (roleBit == ROLE_MIDDLE) return ROLE_SUB_BPS_MIDDLE;
        if (roleBit == ROLE_EXIT) return ROLE_SUB_BPS_EXIT;
        return 0;
    }

    /**
     * @notice Minimum tier index a provider must hold to keep a role flag
     *         (CANDIDATE floors; exit highest).
     * @dev Returns type(uint8).max for an unknown role bit; callers must reject it.
     */
    function roleFloorTier(uint8 roleBit) internal pure returns (uint8) {
        if (roleBit == ROLE_ENTRY) return ROLE_FLOOR_TIER_ENTRY;
        if (roleBit == ROLE_MIDDLE) return ROLE_FLOOR_TIER_MIDDLE;
        if (roleBit == ROLE_EXIT) return ROLE_FLOOR_TIER_EXIT;
        return type(uint8).max;
    }
}
