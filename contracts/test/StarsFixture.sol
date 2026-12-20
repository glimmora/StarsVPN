// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ProviderRegistry} from "../src/registry/ProviderRegistry.sol";
import {ProviderStaking} from "../src/staking/ProviderStaking.sol";
import {Marketplace} from "../src/marketplace/Marketplace.sol";
import {EscrowVault} from "../src/payments/EscrowVault.sol";
import {Vouchers} from "../src/payments/Vouchers.sol";
import {Settlement} from "../src/payments/Settlement.sol";
import {RewardsDistributor} from "../src/rewards/RewardsDistributor.sol";
import {Treasury} from "../src/treasury/Treasury.sol";
import {StarsGovernor} from "../src/governance/StarsGovernor.sol";
import {ERC1271Adapter} from "../src/quill/ERC1271Adapter.sol";

/**
 * @title StarsFixture — shared forge-std fixture for the StarsVPN contract system.
 * @notice Deploys the full immutable-first contract generation exactly the way
 *         script/Deploy.s.sol does (same deployment order, same one-time wiring
 *         setters, same two-step ownership handover), funds a fixed actor set,
 *         and brings the three circuit providers to the Active state. Unit and
 *         invariant suites inherit this contract to start from an identical,
 *         fully wired system.
 * @dev OWNERSHIP MIRROR: Deploy.s.sol deploys every owned contract with the
 *      BROADCASTER as temporary owner, runs the launch wiring, then hands
 *      ownership to the launch multisig via two-step transfer. This fixture
 *      mirrors that: contracts deploy with this test contract as temporary
 *      owner, the wiring setters run from here, and ownership is transferred to
 *      `owner` and accepted by it — so `owner` is the real owner for every
 *      onlyOwner path (registry suspend/reinstate, Settlement dispute holds,
 *      governor parameter queueing).
 * @dev TREASURY POOL: mirroring Deploy.s.sol, the RewardsDistributor
 *      CATEGORY_TREASURY pool is the deployed Treasury contract itself
 *      (`rewards.setPoolAddress(CATEGORY_TREASURY, address(treasury))`), so
 *      `treasuryPool == address(treasury)`. The validator/security/ecosystem
 *      pools are plain governance-designated addresses, exactly like the
 *      env-provided pool addresses in Deploy.s.sol.
 * @dev GENESIS: the Treasury starts EMPTY — the genesis pool preload happens in
 *      the reproducible genesis build, outside these contracts (see Treasury
 *      NatSpec). The only STV in the test world is the `setupTotalWei` funded
 *      below; gas is free in the forge VM (gas price 0), so actor balances move
 *      only through contract value transfers.
 * @dev CONSERVATION HOOK: `setupTotalWei` is the exact sum of every vm.deal
 *      amount in setUp(), so invariant suites can assert that the contract
 *      system neither creates nor burns value:
 *      setupTotalWei == sum(actor balances) + address(escrow|staking|rewards|treasury).balance.
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */
abstract contract StarsFixture is Test {
    // ------------------------------------------------------------------
    // Deployed system (deployment order mirrors script/Deploy.s.sol)
    // ------------------------------------------------------------------

    ProviderRegistry public registry;
    ProviderStaking public staking;
    Marketplace public marketplace;
    EscrowVault public escrow;
    Vouchers public vouchers;
    Settlement public settlement;
    RewardsDistributor public rewards;
    Treasury public treasury;
    StarsGovernor public governor;
    ERC1271Adapter public adapter;

    // ------------------------------------------------------------------
    // Fixed actor set
    // ------------------------------------------------------------------

    /// @notice Escrow-locking client; the only actor whose vouchers can be
    ///         signed (EOA derived from `clientKey`).
    address public client;
    uint256 public clientKey;
    /// @notice Circuit providers: entry hop (Starter floor), middle hop
    ///         (Verified floor), exit hop (Professional floor).
    address public pEntry;
    address public pMiddle;
    address public pExit;
    /// @notice Fee-share pools. `treasuryPool` aliases the deployed Treasury
    ///         contract (Deploy.s.sol wiring); the others are plain addresses.
    address public treasuryPool;
    address public validatorPool;
    address public securityPool;
    address public ecosystemPool;
    /// @notice Launch-multisig stand-in; owner of every owned contract after
    ///         the two-step handover in setUp().
    address public owner;
    /// @notice Spare actor: second (unsigned) escrow client and would-be
    ///         provider. Funded so it can lock escrows and stake.
    address public outsider;

    /// @notice Exact sum of every vm.deal amount in setUp() — the total STV
    ///         that exists in the test world (see CONSERVATION HOOK above).
    uint256 public setupTotalWei;

    // ------------------------------------------------------------------
    // Fixture constants
    // ------------------------------------------------------------------

    /// @notice Fixed escrow amount locked by openEscrow().
    uint256 public constant ESCROW_AMOUNT = 1 ether;
    /// @notice Quote hash bound at escrow lock time by openEscrow().
    bytes32 public constant QUOTE_HASH = keccak256("stars-fixture-quote-hash");
    /// @notice Client funding: escrow locks only ( generous buffer for fuzz campaigns).
    uint256 internal constant CLIENT_FUND = 1000 ether;
    /// @notice Outsider funding: enterprise-tier stake plus an escrow buffer.
    uint256 internal constant OUTSIDER_FUND = StarsConfig.TIER_ENTERPRISE_STAKE + 100 ether;

    // ------------------------------------------------------------------
    // Setup
    // ------------------------------------------------------------------

    function setUp() public virtual {
        // ---- Actors ----
        clientKey = 0xA11CE;
        client = vm.addr(clientKey);
        pEntry = makeAddr("pEntry");
        pMiddle = makeAddr("pMiddle");
        pExit = makeAddr("pExit");
        validatorPool = makeAddr("validatorPool");
        securityPool = makeAddr("securityPool");
        ecosystemPool = makeAddr("ecosystemPool");
        owner = makeAddr("owner");
        outsider = makeAddr("outsider");

        // Readable traces (makeAddr already labels its addresses; the client
        // comes from vm.addr, and treasuryPool is assigned below).
        vm.label(client, "client");
        vm.label(pEntry, "pEntry");
        vm.label(pMiddle, "pMiddle");
        vm.label(pExit, "pExit");
        vm.label(validatorPool, "validatorPool");
        vm.label(securityPool, "securityPool");
        vm.label(ecosystemPool, "ecosystemPool");
        vm.label(owner, "owner");
        vm.label(outsider, "outsider");

        // ---- Deployment order (mirrors script/Deploy.s.sol exactly) ----
        // Owned contracts deploy with this test contract as temporary owner
        // (the Deploy.s.sol "broadcaster" role); ownership moves to `owner`
        // via the two-step handover below.
        registry = new ProviderRegistry(address(this));
        staking = new ProviderStaking(address(this));
        marketplace = new Marketplace(address(registry), address(staking));
        escrow = new EscrowVault(address(this));
        vouchers = new Vouchers(address(this), address(escrow));
        settlement = new Settlement(address(this), address(registry), address(escrow), address(vouchers));
        rewards = new RewardsDistributor(address(this));
        treasury = new Treasury(address(this));
        governor = new StarsGovernor(address(this));
        adapter = new ERC1271Adapter();

        // Deploy.s.sol wires the TREASURY fee-share category to the Treasury
        // contract itself; the fixture actor `treasuryPool` aliases it.
        treasuryPool = address(treasury);
        vm.label(treasuryPool, "treasuryPool");

        // ---- One-time launch wiring (mirrors Deploy.s.sol exactly) ----
        registry.setStaking(address(staking)); // role-floor coupling
        escrow.setSettlement(address(settlement)); // trusted escrow callers
        escrow.setRewardsDistributor(address(rewards)); // finalization payout target
        vouchers.setSettlement(address(settlement)); // voucher recording caller
        settlement.setRewards(address(rewards)); // crediting target
        settlement.setAdapter(address(adapter)); // governed signature-gate seam
        rewards.setSettlement(address(settlement)); // authorized creditor
        rewards.setPoolAddress(rewards.CATEGORY_TREASURY(), treasuryPool); // 7% fee share
        rewards.setPoolAddress(rewards.CATEGORY_VALIDATOR_REWARDS(), validatorPool); // 3% fee share
        rewards.setPoolAddress(rewards.CATEGORY_SECURITY_RESERVE(), securityPool); // 3% fee share
        rewards.setPoolAddress(rewards.CATEGORY_ECOSYSTEM(), ecosystemPool); // 2% fee share

        // ---- Two-step ownership handover (broadcaster -> owner) ----
        registry.transferOwnership(owner);
        staking.transferOwnership(owner);
        escrow.transferOwnership(owner);
        vouchers.transferOwnership(owner);
        settlement.transferOwnership(owner);
        rewards.transferOwnership(owner);
        treasury.transferOwnership(owner);
        governor.transferOwnership(owner);
        vm.startPrank(owner);
        registry.acceptOwnership();
        staking.acceptOwnership();
        escrow.acceptOwnership();
        vouchers.acceptOwnership();
        settlement.acceptOwnership();
        rewards.acceptOwnership();
        treasury.acceptOwnership();
        governor.acceptOwnership();
        vm.stopPrank();

        // ---- Funding (every vm.deal amount feeds setupTotalWei) ----
        uint256 entryFund = StarsConfig.TIER_STARTER_STAKE + 1 ether;
        uint256 middleFund = StarsConfig.TIER_VERIFIED_STAKE + 1 ether;
        uint256 exitFund = StarsConfig.TIER_PROFESSIONAL_STAKE + 1 ether;
        vm.deal(pEntry, entryFund);
        vm.deal(pMiddle, middleFund);
        vm.deal(pExit, exitFund);
        vm.deal(client, CLIENT_FUND);
        vm.deal(outsider, OUTSIDER_FUND);
        setupTotalWei = entryFund + middleFund + exitFund + CLIENT_FUND + OUTSIDER_FUND;

        // ---- Circuit providers: stake + register + activate ----
        registerActive(pEntry, StarsConfig.ROLE_ENTRY, StarsConfig.TIER_STARTER);
        registerActive(pMiddle, StarsConfig.ROLE_MIDDLE, StarsConfig.TIER_VERIFIED);
        registerActive(pExit, StarsConfig.ROLE_EXIT, StarsConfig.TIER_PROFESSIONAL);
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    /**
     * @notice Brings `provider` to the Active state: locks exactly the `tier`
     *         stake, registers the `roleBit` role bitmap with an endpoint
     *         commitment, then activates.
     * @dev The caller must fund `provider` first (at least tierStake(tier));
     *      this helper deliberately performs no vm.deal so `setupTotalWei`
     *      stays the exact record of value injected into the test world.
     */
    function registerActive(address provider, uint8 roleBit, uint8 tier) internal {
        vm.startPrank(provider);
        staking.lock{value: StarsConfig.tierStake(tier)}(tier);
        registry.register(roleBit, keccak256(abi.encodePacked("endpoint-", provider)));
        registry.activate();
        vm.stopPrank();
    }

    /**
     * @notice Locks ESCROW_AMOUNT for `circuitHash` as `client` over the fixed
     *         hop set [pEntry, pMiddle, pExit] and activates the escrow, so
     *         settlement claims against it can be submitted immediately.
     * @return escrowId Id of the funded, Active escrow.
     */
    function openEscrow(bytes32 circuitHash) internal returns (uint256 escrowId) {
        address[3] memory providers = [pEntry, pMiddle, pExit];
        vm.prank(client);
        escrow.lockEscrow{value: ESCROW_AMOUNT}(circuitHash, QUOTE_HASH, providers);
        escrowId = escrow.escrowIdOf(circuitHash);
        vm.prank(client);
        escrow.activate(escrowId);
    }

    /**
     * @notice Signs the client's final voucher for (sessionId, provider) and
     *         returns the VoucherClaim struct Settlement.submitBatch expects.
     * @dev Signs with `clientKey` via vm.sign (EOA path through
     *      ERC1271Adapter -> ecrecover). The voucher expires one day after the
     *      current block; the digest is Settlement's EIP-712 voucherDigest.
     */
    function signedClaim(bytes32 sessionId, address provider, uint256 nonce, uint256 amount)
        internal
        view
        returns (Settlement.VoucherClaim memory)
    {
        uint256 expiry = block.timestamp + 1 days;
        bytes32 digest = settlement.voucherDigest(sessionId, provider, amount, nonce, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(clientKey, digest);
        return Settlement.VoucherClaim({
            sessionId: sessionId,
            nonce: nonce,
            cumulativeAmountWei: amount,
            expiry: expiry,
            signature: abi.encodePacked(r, s, v)
        });
    }

    /**
     * @notice Warps forward past the dispute window of `batchId` (anchored at
     *         the batch's settledAt) so finalizeBatch becomes callable.
     * @dev Unknown batches (settledAt == 0) warp relative to the current
     *      block; never warps backward.
     */
    function warpPastDisputeWindow(bytes32 batchId) internal {
        (,,,,,,,,, uint256 settledAt,) = settlement.batches(batchId);
        uint256 closesAt = (settledAt == 0 ? block.timestamp : settledAt) + settlement.DISPUTE_WINDOW();
        if (block.timestamp <= closesAt) {
            vm.warp(closesAt + 1);
        }
    }

    /**
     * @notice Warps forward past LOCK_TIMEOUT for `escrowId` (anchored at the
     *         escrow's lockedAt) so the permissionless refund becomes callable.
     * @dev The escrows() automatic getter omits the static address[3]
     *      `providers` member, so lockedAt is the 7th returned value. Unknown
     *      escrows (lockedAt == 0) warp relative to the current block; never
     *      warps backward.
     */
    function warpPastLockTimeout(uint256 escrowId) internal {
        (,,,,,, uint256 lockedAt,,,,,) = escrow.escrows(escrowId);
        uint256 eligibleAt = (lockedAt == 0 ? block.timestamp : lockedAt) + escrow.LOCK_TIMEOUT();
        if (block.timestamp <= eligibleAt) {
            vm.warp(eligibleAt + 1);
        }
    }

    /**
     * @notice Bounds `seed` into the inclusive range [minAmount, maxAmount].
     * @dev ADAPTATION: the vendored forge-std Vm interface (lib/forge-std
     *      v1.9.7) declares no `bound` cheatcode — `bound` is a StdUtils
     *      Solidity helper. This wraps StdUtils._bound (identical semantics to
     *      the documented forge-std bound, without the console log). Requires
     *      minAmount <= maxAmount.
     */
    function boundAmount(uint256 seed, uint256 minAmount, uint256 maxAmount)
        internal
        pure
        returns (uint256)
    {
        return _bound(seed, minAmount, maxAmount);
    }
}
