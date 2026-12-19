// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";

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
 * @title Deploy — launch wiring script for the StarsVPN contract system.
 * @notice DESIGN ARTIFACT ONLY: this script encodes the deployment order and
 *         the one-time launch wiring of the immutable-first contract generation.
 *         Nothing has been deployed to any network with it, and the genesis
 *         allocations (treasury pool etc.) are preloaded by the reproducible
 *         genesis build, NOT by this script.
 *
 *         Required environment (public launch decisions, never secrets):
 *           STARS_LAUNCH_MULTISIG        — the CANDIDATE 3-of-5 launch multisig
 *           STARS_VALIDATOR_REWARDS_POOL — governance-designated pool address
 *           STARS_SECURITY_RESERVE_POOL  — governance-designated pool address
 *           STARS_ECOSYSTEM_POOL         — governance-designated pool address
 *
 * @dev ORDER: StarsConfig (a library of internal constants — inlined at compile
 *      time, nothing to deploy), registry, staking, [marketplace — stateless
 *      reader over registry+staking, inserted here because it needs both and
 *      holds no wiring], escrow, vouchers, settlement, rewards, treasury,
 *      governor, adapter; then the explicit wiring below.
 *
 * @dev OWNERSHIP MODEL: contracts deploy with the BROADCASTER as temporary
 *      owner so the one-time wiring setters can run inside this broadcast;
 *      ownership is then handed to the launch multisig via two-step transfer.
 *      Launch runbook step 1 (outside this script): the multisig calls
 *      acceptOwnership() on every owned contract; the deployer key is retired
 *      after handover (docs/contracts/governance.md §4.3).
 *
 * @dev Status: PROPOSED design artifact (SPEC-CANON.md §0). Not audited.
 *      Not executed against any network.
 */
contract Deploy is Script {
    function run() external {
        address multisig = vm.envAddress("STARS_LAUNCH_MULTISIG");
        address validatorRewardsPool = vm.envAddress("STARS_VALIDATOR_REWARDS_POOL");
        address securityPool = vm.envAddress("STARS_SECURITY_RESERVE_POOL");
        address ecosystemPool = vm.envAddress("STARS_ECOSYSTEM_POOL");

        vm.startBroadcast();
        address deployer = msg.sender;

        // ---- Deployment order (immutable contracts, no proxies, no upgrades) ----

        ProviderRegistry registry = new ProviderRegistry(deployer);
        ProviderStaking staking = new ProviderStaking(deployer);
        Marketplace marketplace = new Marketplace(address(registry), address(staking));
        EscrowVault escrow = new EscrowVault(deployer);
        Vouchers vouchers = new Vouchers(deployer, address(escrow));
        Settlement settlement = new Settlement(deployer, address(registry), address(escrow), address(vouchers));
        RewardsDistributor rewards = new RewardsDistributor(deployer);
        Treasury treasury = new Treasury(deployer);
        StarsGovernor governor = new StarsGovernor(deployer);
        ERC1271Adapter adapter = new ERC1271Adapter();

        // ---- One-time launch wiring (each setter is immutable after first use) ----

        registry.setStaking(address(staking)); // role-floor coupling
        escrow.setSettlement(address(settlement)); // trusted escrow callers
        escrow.setRewardsDistributor(address(rewards)); // finalization payout target
        vouchers.setSettlement(address(settlement)); // voucher recording caller
        settlement.setRewards(address(rewards)); // crediting target
        settlement.setAdapter(address(adapter)); // governed signature-gate seam
        rewards.setSettlement(address(settlement)); // authorized creditor
        rewards.setPoolAddress(rewards.CATEGORY_TREASURY(), address(treasury)); // 7% fee share
        rewards.setPoolAddress(rewards.CATEGORY_VALIDATOR_REWARDS(), validatorRewardsPool); // 3% fee share
        rewards.setPoolAddress(rewards.CATEGORY_SECURITY_RESERVE(), securityPool); // 3% fee share
        rewards.setPoolAddress(rewards.CATEGORY_ECOSYSTEM(), ecosystemPool); // 2% fee share

        // ---- Two-step ownership handover to the launch multisig ----

        registry.transferOwnership(multisig);
        staking.transferOwnership(multisig);
        escrow.transferOwnership(multisig);
        vouchers.transferOwnership(multisig);
        settlement.transferOwnership(multisig);
        rewards.transferOwnership(multisig);
        treasury.transferOwnership(multisig);
        governor.transferOwnership(multisig);

        vm.stopBroadcast();

        // ---- Deployment addresses (console record; the deployment manifest
        //      records addresses, chain ID candidate 42661, and artifact hashes) ----

        console2.log("ProviderRegistry:", address(registry));
        console2.log("ProviderStaking:", address(staking));
        console2.log("Marketplace:", address(marketplace));
        console2.log("EscrowVault:", address(escrow));
        console2.log("Vouchers:", address(vouchers));
        console2.log("Settlement:", address(settlement));
        console2.log("RewardsDistributor:", address(rewards));
        console2.log("Treasury:", address(treasury));
        console2.log("StarsGovernor:", address(governor));
        console2.log("ERC1271Adapter:", address(adapter));
        console2.log("Launch multisig (pending owner, must acceptOwnership):", multisig);
    }
}
