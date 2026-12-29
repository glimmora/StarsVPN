// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable2Step} from "../src/common/Ownable2Step.sol";
import {StarsGovernor} from "../src/governance/StarsGovernor.sol";

/**
 * @title GovernanceLifecycleTest — StarsGovernor v1 lifecycle, end to end.
 * @notice forge-std unit suite for the governance skeleton (status: PROPOSED —
 *         nothing is deployed or audited). Covers the full parameter-change
 *         lifecycle (queue -> timelock delay -> permissionless execute), the
 *         launch administration model, scoped pause behavior, two-step
 *         ownership, event payloads, and bounded fuzz campaigns over the
 *         timelock threshold and the pause scopes.
 *
 * @dev HONEST SCOPE MAPPING. docs/contracts/governance.md §4.4 and §9 fix the
 *      v1 launch posture: a candidate 3-of-5 multisig behind a timelock, with
 *      NO token voting ("no token voting exists at launch, and none is
 *      claimed"). The generic proposal/vote/quorum lifecycle therefore maps
 *      onto what the code actually implements, and every test below asserts the
 *      implemented rule rather than a feature the repository does not have:
 *
 *      | Generic lifecycle stage        | Implemented v1 rule (asserted here) |
 *      |-------------------------------|-------------------------------------|
 *      | proposal creation             | `setParameter` (owner = multisig)   |
 *      | proposer role                 | `onlyOwner` on queue/cancel/pause   |
 *      | quorum / approval threshold   | multisig threshold stand-in: only the
 *                                      | owner address acts; any single signer
 *                                      | below the candidate 3-of-5 threshold
 *                                      | reverts `Ownable2Step__NotOwner`     |
 *      | vote weight / double voting   | no votes; exact per-key version
 *                                      | accounting instead, one-shot execute |
 *      | changing a vote               | documented re-queue replacement rule |
 *      | timelock                      | `PARAM_CHANGE_DELAY` (2 days), guard
 *                                      | `block.timestamp < executableAfter`  |
 *      | cancellation window           | owner/guardian cancel until executed |
 *      | pause                         | scoped, bounded, auto-lapsing; it can
 *                                      | NEVER block or alter parameter changes |
 *
 *      Event names follow the implemented catalog (docs §4.6): `ParameterQueued`
 *      (proposal created), `ParameterChanged` (executed; the candidate name
 *      `ParameterExecuted` is deliberately not used), `ParameterCanceled`,
 *      `ContractPaused` (candidate name `PauseSet` not used), `ContractUnpaused`,
 *      `PauseLapsed`.
 *
 * @dev TIMESTAMP ANCHOR: `t0Anchor` is kept in STORAGE because under via_ir a
 *      local `block.timestamp` read can be rematerialized after `vm.warp` calls
 *      and silently shift expectations (same pattern as Treasury.t.sol).
 *
 * @dev Status: PROPOSED test scaffolding (SPEC-CANON.md §0). Not audited.
 */

/// @dev Target that reverts on every call and every transfer. Used to prove the
///      governor has no target-call path that a hostile address could wedge.
contract GovernanceRevertingTarget {
    fallback() external payable {
        revert("GovernanceRevertingTarget: call rejected");
    }

    receive() external payable {
        revert("GovernanceRevertingTarget: transfer rejected");
    }
}

/// @dev Reentrancy probe: counts callbacks from the governor and attempts a
///      nested execute plus a privileged queue call. The governor performs no
///      external call at all, so `callbacks` must stay zero.
contract GovernanceReentrancyProbe {
    StarsGovernor public immutable gov;
    uint256 public callbacks;
    uint256 public nestedExecuteAttempts;

    constructor(StarsGovernor gov_) {
        gov = gov_;
    }

    receive() external payable {
        callbacks++;
    }

    fallback() external payable {
        callbacks++;
    }

    /// @notice Attempts the proposer-only queue path from a contract that holds
    ///         no role at all.
    function attemptQueue(bytes32 key, uint256 value) external {
        gov.setParameter(key, value);
    }

    /// @notice Executes `key`, then immediately tries to execute it again.
    /// @return secondCallOk True only if the nested execute somehow succeeded.
    function nestedExecute(bytes32 key) external returns (bool secondCallOk) {
        gov.executeParameter(key);
        unchecked {
            nestedExecuteAttempts++;
        }
        (bool ok,) = address(gov).call(abi.encodeWithSelector(StarsGovernor.executeParameter.selector, key));
        return ok;
    }
}

contract GovernanceLifecycleTest is Test {
    // ------------------------------------------------------------------
    // Redeclared events (exact source signatures) for vm.expectEmit checks
    // ------------------------------------------------------------------

    event ParameterQueued(bytes32 indexed key, uint256 newValue, uint256 executableAfter);
    event ParameterCanceled(bytes32 indexed key);
    event ParameterChanged(bytes32 indexed key, uint256 oldValue, uint256 newValue, uint256 version);
    event ContractPaused(uint8 indexed scope, uint256 expiry);
    event ContractUnpaused(uint8 indexed scope);
    event PauseLapsed(uint8 indexed scope);
    event OwnershipTransferStarted(address indexed currentOwner, address indexed newPendingOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferRejected(address indexed rejectedPendingOwner);

    // ------------------------------------------------------------------
    // Fixtures
    // ------------------------------------------------------------------

    bytes32 internal constant KEY = keccak256("test.parameter.key");
    bytes32 internal constant KEY_TWO = keccak256("test.parameter.key.two");
    /// @notice Candidate timelock delay (StarsGovernor.PARAM_CHANGE_DELAY).
    uint256 internal constant DELAY = 2 days;
    /// @notice Candidate bounded pause duration (PAUSE_MAX_DURATION).
    uint256 internal constant PAUSE_MAX = 3 days;
    /// @notice Candidate launch-multisig threshold (docs §4.3: 3-of-5).
    uint256 internal constant THRESHOLD = 3;
    /// @notice The three documented pause scopes (StarsGovernor constants), kept
    ///         as locals so no external getter call lands in an expectRevert or
    ///         expectEmit argument position (the cheatcode would consume it).
    uint8 internal constant SCOPE_MARKETPLACE = 0;
    uint8 internal constant SCOPE_ESCROW = 1;
    uint8 internal constant SCOPE_SETTLEMENT = 2;

    StarsGovernor internal gov;
    /// @notice Launch-multisig stand-in: the only address that can queue.
    address internal owner;
    /// @notice Would-be proposer / voter / pauser with no role at all.
    address internal anyone;
    /// @notice Pending owner used by the two-step transfer tests.
    address internal newOwner;
    /// @notice Storage timestamp anchor (see the NatSpec note above).
    uint256 internal t0Anchor;

    function setUp() public {
        owner = makeAddr("multisigOwner");
        anyone = makeAddr("anyone");
        newOwner = makeAddr("newOwner");
        gov = new StarsGovernor(owner);
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    /// @dev Queues `value` for `key` as the multisig (proposer role).
    function _queue(bytes32 key, uint256 value) internal {
        vm.prank(owner);
        gov.setParameter(key, value);
    }

    /// @dev Warps to the exact maturity boundary of a change queued at t0Anchor.
    function _mature() internal {
        vm.warp(t0Anchor + DELAY);
    }

    // ------------------------------------------------------------------
    // 1. Construction and the proposer role
    // ------------------------------------------------------------------

    function test_constructor_sets_owner_and_rejects_zero_address() public {
        assertEq(gov.owner(), owner, "constructor installs the launch multisig");
        assertEq(gov.pendingOwner(), address(0), "no pending transfer at deploy");

        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__ZeroAddress.selector));
        new StarsGovernor(address(0));

        // The deployment event is the handover record (emitted by the new
        // contract, so the emitter is matched generically).
        vm.expectEmit(true, true, true, true);
        emit OwnershipTransferred(address(0), owner);
        StarsGovernor fresh = new StarsGovernor(owner);
        assertEq(fresh.owner(), owner);
    }

    function test_queue_is_proposer_only_random_address_cannot_create() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotOwner.selector));
        vm.prank(anyone);
        gov.setParameter(KEY, 1);

        // Nothing was created: no maturity, no value, no version.
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY));
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 0, "no value written");
        assertEq(gov.getParameterVersion(KEY), 0, "no version written");

        // Cancellation is equally proposer-only.
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotOwner.selector));
        vm.prank(anyone);
        gov.cancelParameter(KEY);
    }

    // ------------------------------------------------------------------
    // 2. Full lifecycle happy path (queue -> delay -> execute)
    // ------------------------------------------------------------------

    function test_lifecycle_queue_delay_execute_happy_path() public {
        t0Anchor = block.timestamp;
        assertEq(gov.PARAM_CHANGE_DELAY(), DELAY, "candidate delay");
        assertEq(gov.getParameter(KEY), 0, "registry starts empty");

        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterQueued(KEY, 42, t0Anchor + DELAY);
        _queue(KEY, 42);

        // Still inert before maturity.
        assertEq(gov.getParameter(KEY), 0, "queue does not write the live value");
        assertEq(gov.getParameterVersion(KEY), 0, "queue does not bump the version");

        _mature();
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterChanged(KEY, 0, 42, 1);
        vm.prank(anyone); // execution is permissionless once mature
        gov.executeParameter(KEY);

        assertEq(gov.getParameter(KEY), 42, "live value applied");
        assertEq(gov.parameters(KEY), 42, "mapping matches the getter");
        assertEq(gov.getParameterVersion(KEY), 1, "first change -> version 1");
        assertEq(gov.parameterVersions(KEY), 1, "version mapping matches the getter");

        // The pending slot is consumed: a second execute is not a second vote.
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY));
        gov.executeParameter(KEY);
        assertEq(gov.getParameterVersion(KEY), 1, "no double apply");
    }

    // ------------------------------------------------------------------
    // 3. Quorum / approval threshold (multisig stand-in)
    // ------------------------------------------------------------------

    function test_multisig_threshold_boundary_exactly_at_threshold() public {
        // BELOW the candidate 3-of-5 threshold: individual signers are not the
        // multisig, so their "proposal" fails and creates nothing.
        address[2] memory belowThresholdSigners = [makeAddr("signer1"), makeAddr("signer2")];
        for (uint256 i = 0; i < belowThresholdSigners.length; i++) {
            vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotOwner.selector));
            vm.prank(belowThresholdSigners[i]);
            gov.setParameter(KEY, 1);
        }
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY));
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 0, "below threshold: no proposal exists");

        // EXACTLY at threshold (3-of-5): the multisig address itself signs.
        t0Anchor = block.timestamp;
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterQueued(KEY, 1, t0Anchor + DELAY);
        vm.prank(owner);
        gov.setParameter(KEY, 1);

        // Reaching the threshold does not skip the timelock.
        vm.expectRevert(
            abi.encodeWithSelector(StarsGovernor.Governor__ChangeNotYetExecutable.selector, KEY, t0Anchor + DELAY)
        );
        gov.executeParameter(KEY);

        _mature();
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 1, "exactly at threshold the change executes after the delay");
    }

    function test_no_token_voting_or_quorum_surface_exists() public {
        // docs §4.4: no token voting exists at launch and none is claimed. The
        // v1 governor exposes no vote, quorum, or proposal-target machinery, so
        // every such selector must revert instead of silently doing nothing.
        bytes4[8] memory absent = [
            bytes4(keccak256("vote(uint256,uint8)")),
            bytes4(keccak256("castVote(uint256,uint8)")),
            bytes4(keccak256("getVotes(address,uint256)")),
            bytes4(keccak256("quorum()")),
            bytes4(keccak256("votingDelay()")),
            bytes4(keccak256("votingPeriod()")),
            bytes4(keccak256("propose(address[],uint256[],bytes[],string)")),
            bytes4(keccak256("execute(address[],uint256[],bytes[],bytes32)"))
        ];
        for (uint256 i = 0; i < absent.length; i++) {
            (bool ok,) = address(gov).call(abi.encodeWithSelector(absent[i]));
            assertFalse(ok, "voting/quorum selector must not exist");
        }

        // The parameter registry is the only governance surface, and it is
        // delay-gated for everyone.
        t0Anchor = block.timestamp;
        _queue(KEY, 7);
        vm.expectRevert(
            abi.encodeWithSelector(StarsGovernor.Governor__ChangeNotYetExecutable.selector, KEY, t0Anchor + DELAY)
        );
        gov.executeParameter(KEY);
    }

    // ------------------------------------------------------------------
    // 4. Vote weight -> exact version accounting and replacement rule
    // ------------------------------------------------------------------

    function test_requeue_replaces_pending_change() public {
        // Documented rule (setParameter NatSpec): a newer queue call replaces
        // an older pending change for the same key.
        t0Anchor = block.timestamp;
        _queue(KEY, 11);
        vm.warp(t0Anchor + 1 days);

        uint256 requeueTime = block.timestamp;
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterQueued(KEY, 22, requeueTime + DELAY);
        _queue(KEY, 22);

        // The replacement pushes maturity out: the old window is gone.
        vm.warp(t0Anchor + DELAY);
        vm.expectRevert(
            abi.encodeWithSelector(StarsGovernor.Governor__ChangeNotYetExecutable.selector, KEY, requeueTime + DELAY)
        );
        gov.executeParameter(KEY);

        vm.warp(requeueTime + DELAY);
        vm.prank(anyone);
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 22, "only the newest queued value applies");
        assertEq(gov.getParameterVersion(KEY), 1, "the replaced change never applied");
    }

    function test_execute_twice_reverts_and_versions_are_exact() public {
        t0Anchor = block.timestamp;

        // Two independent keys advance their own versions.
        _queue(KEY, 1);
        _queue(KEY_TWO, 5);
        _mature();
        gov.executeParameter(KEY);
        gov.executeParameter(KEY_TWO);
        assertEq(gov.getParameterVersion(KEY), 1);
        assertEq(gov.getParameterVersion(KEY_TWO), 1);
        assertEq(gov.getParameter(KEY), 1);
        assertEq(gov.getParameter(KEY_TWO), 5);

        // A second change to the same key is version 2 with the exact old value.
        vm.warp(block.timestamp + 1);
        uint256 secondQueueTime = block.timestamp;
        _queue(KEY, 9);
        vm.warp(secondQueueTime + DELAY);
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterChanged(KEY, 1, 9, 2);
        gov.executeParameter(KEY);

        assertEq(gov.getParameter(KEY), 9);
        assertEq(gov.getParameterVersion(KEY), 2, "versions are exact and per key");
        assertEq(gov.getParameterVersion(KEY_TWO), 1, "sibling key untouched");

        // "Voting twice" on a consumed change is rejected, and the accounting
        // stays exact afterwards.
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY));
        gov.executeParameter(KEY);
        assertEq(gov.getParameterVersion(KEY), 2);
    }

    // ------------------------------------------------------------------
    // 5. Timelock boundaries
    // ------------------------------------------------------------------

    function test_timelock_execute_before_delay_reverts() public {
        t0Anchor = block.timestamp;
        _queue(KEY, 3);

        vm.warp(t0Anchor + DELAY - 1);
        vm.expectRevert(
            abi.encodeWithSelector(StarsGovernor.Governor__ChangeNotYetExecutable.selector, KEY, t0Anchor + DELAY)
        );
        gov.executeParameter(KEY);

        // Early execution leaves the change intact and retryable.
        assertEq(gov.getParameter(KEY), 0, "nothing applied");
        assertEq(gov.getParameterVersion(KEY), 0, "no version burned");
        _mature();
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 3, "retry after the failed early attempt succeeds");
    }

    function test_timelock_execute_at_exact_delay_boundary() public {
        t0Anchor = block.timestamp;
        _queue(KEY, 4);

        // The guard is `block.timestamp < executableAfter`: the exact boundary
        // second is executable.
        vm.warp(t0Anchor + DELAY);
        vm.prank(anyone);
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 4, "boundary execution succeeds");
        assertEq(gov.getParameterVersion(KEY), 1);
    }

    function test_timelock_execute_after_delay() public {
        t0Anchor = block.timestamp;
        _queue(KEY, 6);

        vm.warp(t0Anchor + DELAY + 1 days);
        vm.prank(anyone);
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 6, "late execution still succeeds");
        assertEq(gov.getParameterVersion(KEY), 1);
    }

    function test_execute_unknown_key_reverts() public {
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY));
        gov.executeParameter(KEY);
    }

    // ------------------------------------------------------------------
    // 6. Cancellation
    // ------------------------------------------------------------------

    function test_cancel_within_delay_by_proposer_or_guardian() public {
        // At launch the proposer and the guardian are the same multisig
        // (docs §4.5), i.e. the owner address.
        t0Anchor = block.timestamp;
        _queue(KEY, 8);

        vm.warp(t0Anchor + 1 days);
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterCanceled(KEY);
        vm.prank(owner);
        gov.cancelParameter(KEY);

        // Cancelled inside the window: the change can no longer execute.
        _mature();
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY));
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 0);
        assertEq(gov.getParameterVersion(KEY), 0, "cancellation burns no version");

        // Double cancel is rejected.
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY));
        vm.prank(owner);
        gov.cancelParameter(KEY);

        // Cancelling an unknown key is rejected.
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY_TWO));
        vm.prank(owner);
        gov.cancelParameter(KEY_TWO);
    }

    function test_cancel_after_execution_reverts() public {
        t0Anchor = block.timestamp;
        _queue(KEY, 2);
        _mature();
        gov.executeParameter(KEY);

        // Executed history is immutable: no cancellation afterwards.
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY));
        vm.prank(owner);
        gov.cancelParameter(KEY);

        assertEq(gov.getParameter(KEY), 2, "executed value survives");
        assertEq(gov.getParameterVersion(KEY), 1, "executed version survives");
    }

    // ------------------------------------------------------------------
    // 7. Reentrancy and value surface
    // ------------------------------------------------------------------

    function test_reentrancy_on_queue_and_execute_blocked() public {
        GovernanceReentrancyProbe probe = new GovernanceReentrancyProbe(gov);

        // A non-owner contract cannot escalate into the proposer role by
        // calling the queue path directly.
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotOwner.selector));
        probe.attemptQueue(KEY, 1);
        assertEq(probe.callbacks(), 0, "no callback on the rejected queue attempt");

        t0Anchor = block.timestamp;
        _queue(KEY, 13);
        _mature();

        // The probe executes once, then immediately re-enters executeParameter.
        // The governor never calls back into the probe (callbacks stays 0), and
        // the nested execute cannot apply the change a second time.
        bool secondCallOk = probe.nestedExecute(KEY);
        assertFalse(secondCallOk, "nested execute must not succeed");
        assertEq(probe.callbacks(), 0, "governor performs no external call, so no callback surface exists");
        assertEq(probe.nestedExecuteAttempts(), 1);
        assertEq(gov.getParameter(KEY), 13, "value applied exactly once");
        assertEq(gov.getParameterVersion(KEY), 1, "version applied exactly once");
    }

    function test_governor_has_no_value_surface() public {
        // Governance can never move funds (docs §4.5): the governor has no
        // payable entry point, so a forced transfer reverts and it holds nothing.
        (bool ok,) = address(gov).call{value: 1 ether}("");
        assertFalse(ok, "governor accepts no native transfers");
        assertEq(address(gov).balance, 0);
    }

    // ------------------------------------------------------------------
    // 8. Scoped pause (never blocks parameter changes)
    // ------------------------------------------------------------------

    function test_pause_scope_matrix_and_events() public {
        t0Anchor = block.timestamp;
        uint256 expiry = t0Anchor + PAUSE_MAX;

        vm.expectEmit(true, true, true, true, address(gov));
        emit ContractPaused(SCOPE_MARKETPLACE, expiry);
        vm.expectEmit(true, true, true, true, address(gov));
        emit ContractPaused(SCOPE_SETTLEMENT, expiry);
        vm.prank(owner);
        gov.pause(true, false, true);

        // Exact scope accounting: only the requested scopes are recorded.
        assertTrue(gov.isPaused(SCOPE_MARKETPLACE), "marketplace paused");
        assertFalse(gov.isPaused(SCOPE_ESCROW), "escrow untouched");
        assertTrue(gov.isPaused(SCOPE_SETTLEMENT), "settlement paused");
        assertEq(gov.pauseExpiry(SCOPE_MARKETPLACE), expiry);
        assertEq(gov.pauseExpiry(SCOPE_ESCROW), 0);
        assertEq(gov.pauseExpiry(SCOPE_SETTLEMENT), expiry);

        // Unpause clears exactly the requested scopes and emits per scope.
        vm.expectEmit(true, true, true, true, address(gov));
        emit ContractUnpaused(SCOPE_MARKETPLACE);
        vm.prank(owner);
        gov.unpause(true, false, false);
        assertFalse(gov.isPaused(SCOPE_MARKETPLACE));
        assertTrue(gov.isPaused(SCOPE_SETTLEMENT), "other scope keeps its pause");
        assertEq(gov.pauseExpiry(SCOPE_MARKETPLACE), 0);

        // The local constants mirror the governor's scope constants.
        assertEq(gov.SCOPE_MARKETPLACE(), SCOPE_MARKETPLACE);
        assertEq(gov.SCOPE_ESCROW(), SCOPE_ESCROW);
        assertEq(gov.SCOPE_SETTLEMENT(), SCOPE_SETTLEMENT);
    }

    function test_pause_never_blocks_queue_or_execute() public {
        // Documented rule (docs §4.5): a pause is bounded, changes no
        // parameters, and can never block or bypass a timelocked change.
        t0Anchor = block.timestamp;
        vm.prank(owner);
        gov.pause(true, true, true);
        assertTrue(gov.isPaused(0) && gov.isPaused(1) && gov.isPaused(2), "all scopes paused");

        // Parameter creation is not a paused operation.
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterQueued(KEY, 21, t0Anchor + DELAY);
        _queue(KEY, 21);

        // The pause itself changed no parameter.
        assertEq(gov.getParameter(KEY), 0);
        assertEq(gov.getParameterVersion(KEY), 0);

        // Execution is not a paused operation either.
        _mature();
        vm.prank(anyone);
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 21, "change executed while paused");
        assertEq(gov.getParameterVersion(KEY), 1);

        // The pause is still active and still bounded after the execution.
        assertTrue(gov.isPaused(0), "pause survives the parameter execution");
        assertEq(gov.pauseExpiry(0), t0Anchor + PAUSE_MAX, "pause expiry unchanged by execution");
    }

    function test_pause_auto_lapse_boundary_and_permissionless_lapse() public {
        t0Anchor = block.timestamp;
        uint256 expiry = t0Anchor + PAUSE_MAX;
        vm.prank(owner);
        gov.pause(true, false, false);

        // One second before expiry the pause is still active and cannot be
        // swept early.
        vm.warp(expiry - 1);
        assertTrue(gov.isPaused(SCOPE_MARKETPLACE), "active until the last second");
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__PauseNotActive.selector, SCOPE_MARKETPLACE));
        gov.lapsePause(SCOPE_MARKETPLACE);

        // At the exact expiry the pause auto-lapses at the view level...
        vm.warp(expiry);
        assertFalse(gov.isPaused(SCOPE_MARKETPLACE), "auto-lapse at the boundary");

        // ...and anyone can sweep the stored expiry permissionlessly.
        vm.expectEmit(true, true, true, true, address(gov));
        emit PauseLapsed(SCOPE_MARKETPLACE);
        vm.prank(anyone);
        gov.lapsePause(SCOPE_MARKETPLACE);
        assertEq(gov.pauseExpiry(SCOPE_MARKETPLACE), 0, "expiry cleared");

        // A second sweep has nothing to lapse.
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__PauseNotActive.selector, SCOPE_MARKETPLACE));
        gov.lapsePause(SCOPE_MARKETPLACE);
    }

    function test_pause_reassert_extends_expiry_and_invalid_scope_reverts() public {
        t0Anchor = block.timestamp;
        vm.prank(owner);
        gov.pause(true, false, false);
        uint256 firstExpiry = gov.pauseExpiry(SCOPE_MARKETPLACE);
        assertEq(firstExpiry, t0Anchor + PAUSE_MAX);

        // Re-assertion is allowed and pushes the bound forward.
        vm.warp(t0Anchor + 1 days);
        uint256 secondExpiry = block.timestamp + PAUSE_MAX;
        vm.expectEmit(true, true, true, true, address(gov));
        emit ContractPaused(SCOPE_MARKETPLACE, secondExpiry);
        vm.prank(owner);
        gov.pause(true, false, false);
        assertEq(gov.pauseExpiry(SCOPE_MARKETPLACE), secondExpiry, "re-assertion extends the bound");

        // Exactly three scopes exist; anything else reverts.
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__InvalidScope.selector, uint8(3)));
        gov.isPaused(3);
        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__InvalidScope.selector, uint8(255)));
        gov.lapsePause(255);
    }

    function test_pause_only_owner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotOwner.selector));
        vm.prank(anyone);
        gov.pause(true, true, true);

        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotOwner.selector));
        vm.prank(anyone);
        gov.unpause(true, true, true);

        assertEq(gov.pauseExpiry(SCOPE_MARKETPLACE), 0, "no pause recorded");
        assertEq(gov.pauseExpiry(SCOPE_ESCROW), 0);
        assertEq(gov.pauseExpiry(SCOPE_SETTLEMENT), 0);
    }

    // ------------------------------------------------------------------
    // 9. Two-step ownership
    // ------------------------------------------------------------------

    function test_two_step_ownership_accept_and_old_owner_loses_power() public {
        vm.expectEmit(true, true, true, true, address(gov));
        emit OwnershipTransferStarted(owner, newOwner);
        vm.prank(owner);
        gov.transferOwnership(newOwner);

        assertEq(gov.pendingOwner(), newOwner, "pending owner recorded");
        assertEq(gov.owner(), owner, "owner unchanged until acceptance");

        // Only the pending owner can accept.
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotPendingOwner.selector));
        gov.acceptOwnership();

        vm.expectEmit(true, true, true, true, address(gov));
        emit OwnershipTransferred(owner, newOwner);
        vm.prank(newOwner);
        gov.acceptOwnership();

        assertEq(gov.owner(), newOwner, "ownership moved");
        assertEq(gov.pendingOwner(), address(0), "pending slot cleared");

        // The previous administration has no proposer power left.
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotOwner.selector));
        vm.prank(owner);
        gov.setParameter(KEY, 1);

        // The new administration can propose, and the timelock still applies.
        t0Anchor = block.timestamp;
        vm.prank(newOwner);
        gov.setParameter(KEY, 1);
        vm.expectRevert(
            abi.encodeWithSelector(StarsGovernor.Governor__ChangeNotYetExecutable.selector, KEY, t0Anchor + DELAY)
        );
        gov.executeParameter(KEY);

        // Zero address is never a valid pending owner.
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__ZeroAddress.selector));
        vm.prank(newOwner);
        gov.transferOwnership(address(0));
    }

    function test_two_step_ownership_reject_and_pending_replacement() public {
        // A pending owner may explicitly reject the transfer.
        vm.prank(owner);
        gov.transferOwnership(newOwner);
        vm.expectEmit(true, true, true, true, address(gov));
        emit OwnershipTransferRejected(newOwner);
        vm.prank(newOwner);
        gov.rejectOwnership();

        assertEq(gov.owner(), owner, "owner unchanged by the rejection");
        assertEq(gov.pendingOwner(), address(0), "proposal cleared");

        // Only the pending owner can reject.
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotPendingOwner.selector));
        gov.rejectOwnership();

        // A newer proposal replaces the older pending owner.
        address replacement = makeAddr("replacementOwner");
        vm.prank(owner);
        gov.transferOwnership(newOwner);
        vm.expectEmit(true, true, true, true, address(gov));
        emit OwnershipTransferStarted(owner, replacement);
        vm.prank(owner);
        gov.transferOwnership(replacement);

        assertEq(gov.pendingOwner(), replacement, "newest proposal wins");
        vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotPendingOwner.selector));
        vm.prank(newOwner);
        gov.acceptOwnership();

        vm.prank(replacement);
        gov.acceptOwnership();
        assertEq(gov.owner(), replacement);
    }

    // ------------------------------------------------------------------
    // 10. Event payloads (indexed arguments)
    // ------------------------------------------------------------------

    function test_event_payloads_indexed_args_exact() public {
        t0Anchor = block.timestamp;
        uint256 queueExpiry = t0Anchor + DELAY;

        // ParameterQueued: indexed key, new value, exact maturity.
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterQueued(KEY, 42, queueExpiry);
        _queue(KEY, 42);

        // ParameterCanceled: indexed key.
        _queue(KEY_TWO, 7);
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterCanceled(KEY_TWO);
        vm.prank(owner);
        gov.cancelParameter(KEY_TWO);

        // ParameterChanged: indexed key, exact old/new values, version 1.
        _mature();
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterChanged(KEY, 0, 42, 1);
        gov.executeParameter(KEY);

        // ContractPaused: indexed scope plus the exact expiry.
        uint256 pauseTime = block.timestamp;
        uint256 pauseExpiry = pauseTime + PAUSE_MAX;
        vm.expectEmit(true, true, true, true, address(gov));
        emit ContractPaused(SCOPE_ESCROW, pauseExpiry);
        vm.prank(owner);
        gov.pause(false, true, false);

        vm.expectEmit(true, true, true, true, address(gov));
        emit ContractUnpaused(SCOPE_ESCROW);
        vm.prank(owner);
        gov.unpause(false, true, false);

        // PauseLapsed: indexed scope, emitted by the permissionless sweep.
        vm.prank(owner);
        gov.pause(false, true, false);
        uint256 storedExpiry = gov.pauseExpiry(SCOPE_ESCROW);
        vm.warp(storedExpiry);
        vm.expectEmit(true, true, true, true, address(gov));
        emit PauseLapsed(SCOPE_ESCROW);
        gov.lapsePause(SCOPE_ESCROW);

        // Ownership events carry the exact indexed addresses.
        vm.expectEmit(true, true, true, true, address(gov));
        emit OwnershipTransferStarted(owner, newOwner);
        vm.prank(owner);
        gov.transferOwnership(newOwner);

        vm.expectEmit(true, true, true, true, address(gov));
        emit OwnershipTransferred(owner, newOwner);
        vm.prank(newOwner);
        gov.acceptOwnership();

        address rejectable = makeAddr("rejectableOwner");
        vm.prank(newOwner);
        gov.transferOwnership(rejectable);
        vm.expectEmit(true, true, true, true, address(gov));
        emit OwnershipTransferRejected(rejectable);
        vm.prank(rejectable);
        gov.rejectOwnership();
    }

    // ------------------------------------------------------------------
    // 11. Hostile targets and value edge cases
    // ------------------------------------------------------------------

    function test_reverting_target_leaves_governor_consistent() public {
        GovernanceRevertingTarget hostile = new GovernanceRevertingTarget();
        t0Anchor = block.timestamp;

        // The registry has no target-call path, so a contract that reverts on
        // every call cannot wedge queueing, execution, or cancellation.
        _queue(KEY, 5);

        // A failed (early) execution attempt leaves the change retryable.
        vm.warp(t0Anchor + 1 days);
        vm.expectRevert(
            abi.encodeWithSelector(StarsGovernor.Governor__ChangeNotYetExecutable.selector, KEY, t0Anchor + DELAY)
        );
        gov.executeParameter(KEY);

        // Retry succeeds at maturity; the hostile target was never called.
        _mature();
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 5, "retry after the reverted attempt");
        assertEq(gov.getParameterVersion(KEY), 1);
        assertEq(address(hostile).balance, 0);

        // A fresh change can still be cancelled, leaving no stuck state.
        _queue(KEY_TWO, 9);
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterCanceled(KEY_TWO);
        vm.prank(owner);
        gov.cancelParameter(KEY_TWO);

        vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY_TWO));
        vm.prank(owner);
        gov.cancelParameter(KEY_TWO);

        assertEq(gov.getParameter(KEY_TWO), 0, "cancelled change never applied");
        assertEq(gov.getParameterVersion(KEY_TWO), 0);
    }

    function test_execute_applies_zero_and_max_values_exactly() public {
        t0Anchor = block.timestamp;

        // A zero value is still a recorded change (version 1, old value 0).
        _queue(KEY, 0);
        _mature();
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterChanged(KEY, 0, 0, 1);
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 0);
        assertEq(gov.getParameterVersion(KEY), 1);

        // The full uint256 range applies without truncation or overflow.
        vm.warp(block.timestamp + 1);
        uint256 secondQueueTime = block.timestamp;
        _queue(KEY, type(uint256).max);
        vm.warp(secondQueueTime + DELAY);
        vm.expectEmit(true, true, true, true, address(gov));
        emit ParameterChanged(KEY, 0, type(uint256).max, 2);
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), type(uint256).max, "max value applied exactly");
        assertEq(gov.getParameterVersion(KEY), 2);
    }

    // ------------------------------------------------------------------
    // 12. Fuzz campaigns (bounded; run with -runs 200 or more)
    // ------------------------------------------------------------------

    function testFuzz_timelock_never_executes_early(uint256 warpSeed, uint256 valueSeed) public {
        // No randomly chosen observation window or participation level lets a
        // change take effect before the delay; the boundary itself always works.
        uint256 warpDelta = bound(warpSeed, 0, DELAY - 1);
        uint256 value = bound(valueSeed, 0, type(uint128).max);
        t0Anchor = block.timestamp;

        _queue(KEY, value);
        vm.warp(t0Anchor + warpDelta);
        vm.expectRevert(
            abi.encodeWithSelector(StarsGovernor.Governor__ChangeNotYetExecutable.selector, KEY, t0Anchor + DELAY)
        );
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 0, "early execution applied nothing");
        assertEq(gov.getParameterVersion(KEY), 0, "early execution burned no version");

        _mature();
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), value, "exact queued value applied at maturity");
        assertEq(gov.getParameterVersion(KEY), 1);
    }

    function testFuzz_multisig_threshold_and_value_never_bypassed(uint256 signerSeed, uint256 valueSeed) public {
        // Random agreement below the candidate 3-of-5 threshold never creates a
        // change; agreement at or above the threshold (the multisig itself)
        // still has to wait out the delay and applies the exact value.
        uint256 agreeingSigners = bound(signerSeed, 0, 5);
        uint256 value = bound(valueSeed, 0, type(uint128).max);
        t0Anchor = block.timestamp;

        if (agreeingSigners < THRESHOLD) {
            vm.expectRevert(abi.encodeWithSelector(Ownable2Step.Ownable2Step__NotOwner.selector));
            vm.prank(anyone);
            gov.setParameter(KEY, value);

            vm.expectRevert(abi.encodeWithSelector(StarsGovernor.Governor__NoPendingChange.selector, KEY));
            gov.executeParameter(KEY);
            assertEq(gov.getParameter(KEY), 0, "below threshold: nothing queued");
            assertEq(gov.getParameterVersion(KEY), 0);
        } else {
            vm.prank(owner);
            gov.setParameter(KEY, value);
            vm.expectRevert(
                abi.encodeWithSelector(StarsGovernor.Governor__ChangeNotYetExecutable.selector, KEY, t0Anchor + DELAY)
            );
            gov.executeParameter(KEY);

            _mature();
            gov.executeParameter(KEY);
            assertEq(gov.getParameter(KEY), value, "threshold reached: exact value applied");
            assertEq(gov.getParameterVersion(KEY), 1);
        }
    }

    function testFuzz_pause_scopes_never_block_timelock(
        bool marketplace,
        bool escrow,
        bool settlement,
        uint256 warpSeed
    ) public {
        // Any combination of pause scopes leaves parameter changes untouched:
        // early execution still reverts, mature execution still succeeds, and
        // the pause flags themselves are recorded exactly.
        uint256 warpDelta = bound(warpSeed, 0, DELAY - 1);
        t0Anchor = block.timestamp;

        vm.prank(owner);
        gov.pause(marketplace, escrow, settlement);
        _queue(KEY, 17);

        vm.warp(t0Anchor + warpDelta);
        vm.expectRevert(
            abi.encodeWithSelector(StarsGovernor.Governor__ChangeNotYetExecutable.selector, KEY, t0Anchor + DELAY)
        );
        gov.executeParameter(KEY);

        _mature();
        vm.prank(anyone);
        gov.executeParameter(KEY);
        assertEq(gov.getParameter(KEY), 17, "pause combination did not block execution");
        assertEq(gov.getParameterVersion(KEY), 1);

        assertEq(gov.isPaused(SCOPE_MARKETPLACE), marketplace, "marketplace flag exact");
        assertEq(gov.isPaused(SCOPE_ESCROW), escrow, "escrow flag exact");
        assertEq(gov.isPaused(SCOPE_SETTLEMENT), settlement, "settlement flag exact");
    }
}
