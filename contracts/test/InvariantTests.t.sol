// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {StarsFixture} from "./StarsFixture.sol";
import {StarsSystemHandler} from "./StarsSystemHandler.sol";
import {StarsConfig} from "../src/common/StarsConfig.sol";
import {ProviderRegistry} from "../src/registry/ProviderRegistry.sol";

/**
 * @title InvariantTests — handler-based stateful invariant campaign for StarsVPN.
 * @notice Enforces the standing system-invariant catalog INV-1..INV-7
 *         (docs/testing/invariant-testing.md §4.1) over the fully wired system
 *         deployed by StarsFixture, through the ghost-variable handler
 *         StarsSystemHandler (docs/testing/invariant-testing.md §4.2). The
 *         invariant fuzzer calls ONLY the handler's bounded, pre-checked
 *         actions (`targetContract(address(handler))` in setUp) — raw contract
 *         entry points are never fuzzed, so every fuzzed sequence is a
 *         realistic actor sequence.
 *
 * @dev SCOPE AND DEFERRALS (honest, per the catalog):
 *      - INV-1 is asserted here as the in-memory conservation proxy: the sum
 *        of every fixed actor balance plus every deployed contract balance is
 *        constant at `setupTotalWei` — the contract system neither creates nor
 *        burns value. The chain-level form of INV-1 (total native supply cap,
 *        observable only on a forked local L1) is deferred to
 *        docs/testing/blockchain-testing.md.
 *      - INV-7 is asserted as its currently enforceable subset (StarsConfig BPS
 *        closure, role sub-split closure, window ordering, governor parameter
 *        version mirroring). The governance-consumer half of INV-7 is deferred:
 *        parameters are inert in this contract generation — consumers read
 *        StarsConfig constants at compile time (StarsGovernor NatSpec).
 *      - INV-6 is asserted in its defensible form: withdrawing a stake does not
 *        touch registry state, so an Active provider may legitimately hold zero
 *        stake (known non-bug); role-floor consistency is therefore guarded by
 *        `stake > 0` on live (non-Deregistered) records, never by the Active
 *        registry state.
 *
 * @dev fail_on_revert = false (foundry.toml [invariant]): every handler action
 *      pre-checks its path and skips gracefully when the path is closed; a
 *      skipped action is not a failure. Assertion failures inside the
 *      invariant_* functions always fail the campaign.
 *
 * @dev via_ir NOTE: no invariant below compares block.timestamp against a value
 *      captured in a local — every check reads contract storage or live
 *      getters, so timestamp rematerialization around vm.warp cannot skew a
 *      comparison.
 *
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */
contract InvariantTests is StarsFixture {
    /// @notice Ghost-variable handler; the ONLY fuzz target of this campaign.
    StarsSystemHandler public handler;

    // ------------------------------------------------------------------
    // Setup
    // ------------------------------------------------------------------

    /**
     * @notice Brings up the fully wired fixture system, then deploys the
     *         handler over it and restricts the invariant fuzzer to the
     *         handler's action surface.
     */
    function setUp() public override {
        super.setUp();

        // Exact 21-argument constructor: 10 deployed system addresses, the
        // keyed client (clientKey signs its vouchers), the three circuit
        // providers, the four fee-share pools, the owner, and the outsider.
        handler = new StarsSystemHandler(
            address(registry),
            address(staking),
            address(marketplace),
            address(escrow),
            address(vouchers),
            address(settlement),
            address(rewards),
            address(treasury),
            address(governor),
            address(adapter),
            client,
            clientKey,
            pEntry,
            pMiddle,
            pExit,
            treasuryPool,
            validatorPool,
            securityPool,
            ecosystemPool,
            owner,
            outsider
        );

        // MANDATORY: the fuzzer must never fuzz raw contract entry points —
        // only the handler's bounded actions (invariant-testing.md §4.2).
        targetContract(address(handler));
    }

    // ------------------------------------------------------------------
    // INV-1 — STV conservation (in-memory proxy; forked-L1 form deferred)
    // ------------------------------------------------------------------

    /**
     * @notice INV-1: no state action creates or burns value.
     *         Σ(actor balances) + Σ(deployed contract balances) == setupTotalWei,
     *         the exact sum of every vm.deal in StarsFixture.setUp (gas is free
     *         in the forge VM, so balances move only through contract transfers).
     * @dev Adaptations, documented:
     *      - `treasuryPool` IS the deployed Treasury contract (Deploy.s.sol
     *        wiring mirrored by the fixture), so the four fee-share pools
     *        contribute only three addresses beyond the contract set; counting
     *        the pool alias separately would double-count treasury balance.
     *      - The ERC1271Adapter (the 10th deployed contract) is included even
     *        though it has no payable entry points (its balance is structurally
     *        zero), so the conservation sum covers every deployed contract.
     *      - Neither the handler nor this test contract can receive value in
     *        this campaign (no payable entry points, no transfer destination),
     *        so both are deliberately outside the sum: value leaking into
     *        either would surface here as a failed conservation check.
     */
    function invariant_noValueCreationByContracts() public view {
        assertEq(_systemValue(), setupTotalWei, "INV-1: contract system created or burned value");
    }

    /// @dev Sum of every tracked balance: 10 deployed contracts + 9 distinct
    ///      actors (client, 3 circuit providers, owner, outsider, and the 3
    ///      non-treasury pools; treasuryPool aliases the Treasury contract).
    function _systemValue() internal view returns (uint256 total) {
        address[10] memory systemContracts = [
            address(registry),
            address(staking),
            address(marketplace),
            address(escrow),
            address(vouchers),
            address(settlement),
            address(rewards),
            address(treasury),
            address(governor),
            address(adapter)
        ];
        address[9] memory actors = [
            client,
            pEntry,
            pMiddle,
            pExit,
            owner,
            outsider,
            validatorPool,
            securityPool,
            ecosystemPool
        ];
        for (uint256 i = 0; i < systemContracts.length; ++i) {
            total += systemContracts[i].balance;
        }
        for (uint256 i = 0; i < actors.length; ++i) {
            total += actors[i].balance;
        }
    }

    // ------------------------------------------------------------------
    // INV-2 — Escrow conservation (global and per session)
    // ------------------------------------------------------------------

    /**
     * @notice INV-2 (global): the vault only moves STV, never creates it.
     *         address(escrow).balance == totalLockedWei - totalPaidOutWei
     *         - totalRefundedWei, payouts plus refunds never exceed locks, and
     *         the handler's lock/refund ghosts mirror the live counters.
     */
    function invariant_escrowGlobalConservation() public view {
        assertEq(
            address(escrow).balance,
            escrow.totalLockedWei() - escrow.totalPaidOutWei() - escrow.totalRefundedWei(),
            "INV-2: vault balance != locked - paidOut - refunded"
        );
        assertLe(
            escrow.totalPaidOutWei() + escrow.totalRefundedWei(),
            escrow.totalLockedWei(),
            "INV-2: payouts plus refunds exceed total locked"
        );
        assertEq(escrow.totalLockedWei(), handler.ghostTotalLocked(), "INV-2: ghost total-locked drift");
        assertEq(handler.ghostTotalRefunded(), escrow.totalRefundedWei(), "INV-2: ghost total-refunded drift");
    }

    /**
     * @notice INV-2 (per session): every escrow's buckets are bounded by its
     *         locked amount, the ghost amount mirrors the lock, and nothing is
     *         paid out that was not claimed.
     *         amountWei == claimedTotalWei + refundedWei + heldWei + remainingWei
     *         (EscrowVault NatSpec) is asserted through its load-bearing parts:
     *         claimed + refunded + held <= amountWei (the remainder identity
     *         itself is tautological and not asserted).
     */
    function invariant_escrowPerSessionConservation() public view {
        uint256 count = handler.ghostEscrowIdsLength();
        for (uint256 i = 0; i < count; ++i) {
            uint256 escrowId = handler.ghostEscrowIds(i);
            (
                ,
                ,
                ,
                ,
                ,
                uint256 amountWei,
                ,
                uint256 claimedTotalWei,
                uint256 paidOutWei,
                uint256 refundedWei,
                uint256 heldWei,
            ) = escrow.escrows(escrowId);

            assertEq(amountWei, handler.ghostEscrowAmount(escrowId), "INV-2: per-session ghost amount drift");
            assertGe(claimedTotalWei, paidOutWei, "INV-2: paid out exceeds claimed");
            assertLe(
                claimedTotalWei + refundedWei + heldWei,
                amountWei,
                "INV-2: session buckets exceed locked amount"
            );
        }
    }

    // ------------------------------------------------------------------
    // INV-3 — Stake accounting
    // ------------------------------------------------------------------

    /**
     * @notice INV-3: the staking contract custody-accounts exactly the live
     *         stakes. address(staking).balance >= totalStaked (documented
     *         direction), the per-provider ghost mirrors stakeOf, and the sum
     *         of ghosts equals totalStaked EXACTLY.
     * @dev Exactness holds because a pending unbond moves no stake
     *         (initiateUnbonding only records unbondEligibleAt); stake leaves
     *         exclusively through withdraw(), which the ghost mirrors in the
     *         same amount. No slashing path exists in this generation
     *         (ProviderStaking NatSpec), so no other decrement is possible.
     */
    function invariant_stakeAccounting() public view {
        assertGe(address(staking).balance, staking.totalStaked(), "INV-3: custody below accounted stake");

        uint256 ghostSum;
        uint256 providerCount = handler.ghostProvidersLength();
        for (uint256 i = 0; i < providerCount; ++i) {
            address provider = handler.ghostProviders(i);
            ghostSum += handler.ghostStaked(provider);
            assertEq(
                handler.ghostStaked(provider),
                staking.stakeOf(provider),
                "INV-3: per-provider stake ghost drift"
            );
        }
        assertEq(ghostSum, staking.totalStaked(), "INV-3: ghost stake sum != totalStaked");
    }

    // ------------------------------------------------------------------
    // INV-4 — No double settlement
    // ------------------------------------------------------------------

    /**
     * @notice INV-4: each batch executes at most once and each
     *         (session, provider) pair settles at most once.
     *         Ghost counts are asserted over the full reconstructed key space
     *         (every ghost escrow circuit x the handler's fixed provider set,
     *         keyed by the handler's public settleKey helper) and cross-checked
     *         against Settlement's live settle marks and batch records.
     */
    function invariant_noDoubleSettlement() public view {
        uint256 batchCount = handler.ghostBatchIdsLength();
        for (uint256 i = 0; i < batchCount; ++i) {
            bytes32 batchId = handler.ghostBatchIds(i);
            assertLe(handler.ghostBatchCount(batchId), 1, "INV-4: batch submitted more than once");
            (,,,,,,,,, uint256 settledAt,) = settlement.batches(batchId);
            assertGt(settledAt, 0, "INV-4: ghost batch unknown to Settlement");
        }

        uint256 escrowCount = handler.ghostEscrowIdsLength();
        for (uint256 i = 0; i < escrowCount; ++i) {
            uint256 escrowId = handler.ghostEscrowIds(i);
            (,,, bytes32 circuitHash,,,,,,,,) = escrow.escrows(escrowId);
            for (uint256 j = 0; j < 4; ++j) {
                address provider = handler.providers(j);
                bytes32 key = handler.settleKey(circuitHash, provider);
                uint256 settleCount = handler.ghostSettleCount(key);
                assertLe(settleCount, 1, "INV-4: (session, provider) settled more than once");
                // The live mark and the ghost count must agree in BOTH
                // directions: submitBatch sets the mark and bumps the ghost in
                // the same transaction, and nothing ever unsets either.
                assertEq(
                    settlement.sessionProviderSettled(circuitHash, provider),
                    settleCount == 1,
                    "INV-4: ghost settle count diverges from live settle mark"
                );
            }
        }
    }

    // ------------------------------------------------------------------
    // INV-5 — Reward claim accounting
    // ------------------------------------------------------------------

    /**
     * @notice INV-5: credited - claimed == claimable >= 0 for every account,
     *         and the distributor holds exactly the sum of all claimables.
     *         The distributor receives STV only from escrow finalization
     *         payouts and every credited account is one of the handler's 8
     *         claim actors, so the equality is exact.
     */
    function invariant_rewardClaimAccounting() public view {
        uint256 totalClaimable;
        for (uint256 i = 0; i < 8; ++i) {
            address actor = handler.claimActors(i);
            uint256 claimable = rewards.claimableOf(actor);
            totalClaimable += claimable;
            assertGe(handler.ghostCredited(actor), handler.ghostClaimed(actor), "INV-5: claimed exceeds credited");
            assertEq(
                handler.ghostCredited(actor) - handler.ghostClaimed(actor),
                claimable,
                "INV-5: per-actor credit/claim ghost drift"
            );
        }
        assertEq(address(rewards).balance, totalClaimable, "INV-5: distributor balance != sum of claimables");
        assertEq(
            handler.ghostTotalCredited() - handler.ghostTotalClaimed(),
            totalClaimable,
            "INV-5: ghost credit/claim totals drift"
        );
    }

    // ------------------------------------------------------------------
    // INV-6 — Registry role/state consistency (defensible form)
    // ------------------------------------------------------------------

    /**
     * @notice INV-6 (defensible form): a provider's roles, stake, eligibility,
     *         and terminal registry state stay mutually consistent.
     *         - If a LIVE record (anything but Deregistered) holds any stake,
     *           every role bit it holds meets its stake floor (stake only ever
     *           grows while bonded, and every role change re-checks floors).
     *         - Marketplace eligibility implies the role floor is met.
     *           (Currently vacuous-by-coverage: the handler publishes no
     *           capacity or prices, so isEligible is always false; the check
     *           stays as the catalog's stated form.)
     *         - Deregistration is terminal: a ghost-deregistered provider is
     *           never revived.
     * @dev The naive form "Active implies floors met" is FALSE by design: a
     *      provider may withdraw its whole stake while the registry keeps it
     *      Active (known non-bug, documented above), so the guard is
     *      `stake > 0`, not the registry state.
     * @dev ProviderStaking.lock() is ROLE-AGNOSTIC — the registry owns the
     *      role-floor coupling — so a direct re-lock below a held role's floor
     *      is reachable and leaves the provider registered-but-ineligible (the
     *      Marketplace floor gate excludes it) until it tops up or drops the
     *      flag. That state cannot be produced through this handler: stake()
     *      lifts the tier to the strictest floor of a live provider's held
     *      roles, so the strong guard below holds for the campaign's actor
     *      model. A Deregistered record's roles are historical (the record is
     *      terminal and its roles are never re-checked), so Deregistered
     *      providers are excluded from the strong guard.
     */
    function invariant_registryRoleStateConsistency() public view {
        for (uint256 i = 0; i < 4; ++i) {
            address provider = handler.providers(i);
            uint256 stake = staking.stakeOf(provider);
            uint8 roles = registry.rolesOf(provider);

            if (stake > 0 && registry.stateOf(provider) != ProviderRegistry.ProviderState.Deregistered) {
                if ((roles & StarsConfig.ROLE_ENTRY) != 0) {
                    assertTrue(
                        staking.meetsRoleFloor(provider, StarsConfig.ROLE_ENTRY),
                        "INV-6: entry role held below its stake floor"
                    );
                }
                if ((roles & StarsConfig.ROLE_MIDDLE) != 0) {
                    assertTrue(
                        staking.meetsRoleFloor(provider, StarsConfig.ROLE_MIDDLE),
                        "INV-6: middle role held below its stake floor"
                    );
                }
                if ((roles & StarsConfig.ROLE_EXIT) != 0) {
                    assertTrue(
                        staking.meetsRoleFloor(provider, StarsConfig.ROLE_EXIT),
                        "INV-6: exit role held below its stake floor"
                    );
                }
            }

            if (marketplace.isEligible(provider, StarsConfig.ROLE_ENTRY)) {
                assertTrue(
                    staking.meetsRoleFloor(provider, StarsConfig.ROLE_ENTRY),
                    "INV-6: entry eligibility without the entry stake floor"
                );
            }
            if (marketplace.isEligible(provider, StarsConfig.ROLE_MIDDLE)) {
                assertTrue(
                    staking.meetsRoleFloor(provider, StarsConfig.ROLE_MIDDLE),
                    "INV-6: middle eligibility without the middle stake floor"
                );
            }
            if (marketplace.isEligible(provider, StarsConfig.ROLE_EXIT)) {
                assertTrue(
                    staking.meetsRoleFloor(provider, StarsConfig.ROLE_EXIT),
                    "INV-6: exit eligibility without the exit stake floor"
                );
            }

            if (handler.ghostDeregistered(provider)) {
                assertTrue(
                    registry.stateOf(provider) == ProviderRegistry.ProviderState.Deregistered,
                    "INV-6: deregistered provider left the terminal state"
                );
            }
        }
    }

    // ------------------------------------------------------------------
    // INV-7 — Parameter sanity (enforceable subset)
    // ------------------------------------------------------------------

    /**
     * @notice INV-7 (enforceable subset): the fee split and the role sub-split
     *         close to exactly 100% in basis points, the settlement dispute
     *         window never exceeds the escrow lock timeout or the staking
     *         unbond delay, and the governor's live parameter versions mirror
     *         the handler's ghost versions for every queued key.
     * @dev The live-consumer half of INV-7 (consumers reading governed
     *      parameters within recorded bounds) is deferred: parameters are
     *      inert in this generation (StarsGovernor NatSpec).
     */
    function invariant_parameterRegistrySanity() public view {
        assertEq(
            StarsConfig.BPS_PROVIDERS + StarsConfig.BPS_TREASURY + StarsConfig.BPS_VALIDATOR_REWARDS
                + StarsConfig.BPS_SECURITY_RESERVE + StarsConfig.BPS_ECOSYSTEM,
            StarsConfig.BPS_SCALE,
            "INV-7: fee split does not close to 100%"
        );
        assertEq(
            StarsConfig.ROLE_SUB_BPS_ENTRY + StarsConfig.ROLE_SUB_BPS_MIDDLE + StarsConfig.ROLE_SUB_BPS_EXIT,
            StarsConfig.BPS_SCALE,
            "INV-7: role sub-split does not close to 100%"
        );
        assertLe(
            settlement.DISPUTE_WINDOW(),
            escrow.LOCK_TIMEOUT(),
            "INV-7: dispute window exceeds the escrow lock timeout"
        );
        assertLe(
            settlement.DISPUTE_WINDOW(),
            staking.UNBOND_DELAY(),
            "INV-7: dispute window exceeds the staking unbond delay"
        );

        uint256 keyCount = handler.ghostParamKeysLength();
        for (uint256 i = 0; i < keyCount; ++i) {
            bytes32 key = handler.ghostParamKeys(i);
            assertEq(
                governor.parameterVersions(key),
                handler.ghostParamVersion(key),
                "INV-7: governor parameter version drift"
            );
        }
    }
}
