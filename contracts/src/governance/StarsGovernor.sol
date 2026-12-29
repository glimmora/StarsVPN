// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable2Step} from "../common/Ownable2Step.sol";

/**
 * @title StarsGovernor (v1) — parameter registry, timelock-lite, scoped pause.
 * @notice Implements docs/contracts/governance.md at skeleton depth: a typed
 *         parameter registry with delay-gated changes, multisig administration
 *         at launch, and scoped emergency pause controls with auto-lapse.
 * @dev OWNER = LAUNCH MULTISIG (CANDIDATE 3-of-5: threshold and signer set are
 *      candidate parameters to be published at launch — SPEC-CANON.md §10,
 *      docs/contracts/governance.md §4.3). v1 is deliberately minimal and
 *      centralized by design: no token voting exists at launch and none is claimed.
 *      Progressive decentralization (wider multisig, then optional on-chain
 *      parameter governance) is a governed plan, not a scheduled feature.
 * @dev CONSUMPTION NOTE (honest scope): in this skeleton the economic numbers
 *      live as CANDIDATE constants in StarsConfig (immutable-first) and
 *      consumers read them at compile time. Migrating live parameter reads to
 *      this registry (with version recording on every consumer action —
 *      docs §4.1) is a governance milestone; the registry mechanics below are
 *      the mechanism that milestone plugs into.
 * @dev Status: PROPOSED skeleton (SPEC-CANON.md §0). Not audited. Not deployed.
 */
contract StarsGovernor is Ownable2Step {
    // ------------------------------------------------------------------
    // Pause scopes (exactly three — never funds, refunds, or settled marks)
    // ------------------------------------------------------------------

    /// @notice Pause scopes: MARKETPLACE (new quote acceptance), ESCROW (new
    ///         escrow locks), SETTLEMENT (new batch submission/finalization).
    ///         Explicitly never in scope: moving funds; blocking permissionless
    ///         refunds after window expiry; altering settled marks or claimable
    ///         balances; changing parameters without the delay. A pause is
    ///         BOUNDED and auto-lapses unless re-asserted.
    uint8 public constant SCOPE_MARKETPLACE = 0;
    uint8 public constant SCOPE_ESCROW = 1;
    uint8 public constant SCOPE_SETTLEMENT = 2;

    // ------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------

    event ParameterQueued(bytes32 indexed key, uint256 newValue, uint256 executableAfter);
    event ParameterCanceled(bytes32 indexed key);
    event ParameterChanged(bytes32 indexed key, uint256 oldValue, uint256 newValue, uint256 version);
    event ContractPaused(uint8 indexed scope, uint256 expiry);
    event ContractUnpaused(uint8 indexed scope);
    event PauseLapsed(uint8 indexed scope);

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    error Governor__InvalidScope(uint8 scope);
    error Governor__NoPendingChange(bytes32 key);
    error Governor__ChangeNotYetExecutable(bytes32 key, uint256 executableAfter);
    error Governor__PauseNotActive(uint8 scope);

    // ------------------------------------------------------------------
    // Candidate constants
    // ------------------------------------------------------------------

    /**
     * @notice CANDIDATE PARAMETER: timelock delay for every parameter change
     *         (queue -> delay -> execute; no emergency bypass exists for
     *         parameter changes — only the pause has a faster path and the
     *         pause changes no parameters).
     */
    uint256 public constant PARAM_CHANGE_DELAY = 2 days;
    /// @notice CANDIDATE PARAMETER: maximum pause duration before auto-lapse;
    ///         a stuck pause cannot become a permanent freeze.
    uint256 public constant PAUSE_MAX_DURATION = 3 days;

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------

    struct PendingChange {
        uint256 value;
        uint256 executableAfter;
        bool queued;
    }

    /// @notice Parameter registry: key -> current value.
    mapping(bytes32 => uint256) public parameters;
    /// @notice Parameter registry: key -> monotonically increasing version
    ///         (old versions stay interpretable via events — append-oriented).
    mapping(bytes32 => uint256) public parameterVersions;
    mapping(bytes32 => PendingChange) private _pending;
    /// @notice scope -> pause expiry timestamp (0 = not paused).
    mapping(uint8 => uint256) public pauseExpiry;

    // ------------------------------------------------------------------
    // Construction
    // ------------------------------------------------------------------

    /**
     * @notice Deploys the governor with `initialOwner` as the launch multisig
     *         (CANDIDATE 3-of-5; threshold/signers published at launch).
     */
    constructor(address initialOwner) Ownable2Step(initialOwner) {}

    // ------------------------------------------------------------------
    // Parameter registry (timelock-delayed)
    // ------------------------------------------------------------------

    /**
     * @notice Queues a parameter change (owner only — the multisig). After the
     *         candidate delay anyone executes it via executeParameter(); until
     *         then it can be canceled. A newer queue call replaces an older
     *         pending change for the same key.
     * @param key Parameter key (e.g. keccak256("dispute.window.seconds")).
     * @param value New value.
     */
    function setParameter(bytes32 key, uint256 value) external onlyOwner {
        uint256 executableAfter = block.timestamp + PARAM_CHANGE_DELAY;
        _pending[key] = PendingChange({value: value, executableAfter: executableAfter, queued: true});
        emit ParameterQueued(key, value, executableAfter);
    }

    /**
     * @notice Cancels a pending parameter change (owner only, inside the delay).
     */
    function cancelParameter(bytes32 key) external onlyOwner {
        if (!_pending[key].queued) revert Governor__NoPendingChange(key);
        delete _pending[key];
        emit ParameterCanceled(key);
    }

    /**
     * @notice Executes a matured parameter change. Permissionless and
     *         deterministic once the delay has elapsed — the multisig already
     *         fixed the value; execution cannot be withheld to strand policy.
     *         Emits ParameterChanged with old/new values and the new version.
     */
    function executeParameter(bytes32 key) external {
        PendingChange storage change = _pending[key];
        if (!change.queued) revert Governor__NoPendingChange(key);
        if (block.timestamp < change.executableAfter) {
            revert Governor__ChangeNotYetExecutable(key, change.executableAfter);
        }
        uint256 oldValue = parameters[key];
        uint256 newValue = change.value;
        parameters[key] = newValue;
        uint256 version = parameterVersions[key] + 1;
        parameterVersions[key] = version;
        delete _pending[key];
        emit ParameterChanged(key, oldValue, newValue, version);
    }

    // ------------------------------------------------------------------
    // Scoped emergency pause (bounded, auto-lapsing)
    // ------------------------------------------------------------------

    /**
     * @notice Asserts the scoped pause for up to PAUSE_MAX_DURATION
     *         (owner/guardian only — at launch the same multisig, candidate).
     *         Emits ContractPaused per paused scope with its expiry. Scope
     *         limits are absolute: a pause can never move funds or change
     *         parameters; permissionless refunds and reward claims keep working.
     */
    function pause(bool marketplace, bool escrow, bool settlement) external onlyOwner {
        uint256 expiry = block.timestamp + PAUSE_MAX_DURATION;
        if (marketplace) {
            pauseExpiry[SCOPE_MARKETPLACE] = expiry;
            emit ContractPaused(SCOPE_MARKETPLACE, expiry);
        }
        if (escrow) {
            pauseExpiry[SCOPE_ESCROW] = expiry;
            emit ContractPaused(SCOPE_ESCROW, expiry);
        }
        if (settlement) {
            pauseExpiry[SCOPE_SETTLEMENT] = expiry;
            emit ContractPaused(SCOPE_SETTLEMENT, expiry);
        }
    }

    /**
     * @notice Lifts the pause for the given scopes early (owner/guardian only).
     *         Emits ContractUnpaused per scope.
     */
    function unpause(bool marketplace, bool escrow, bool settlement) external onlyOwner {
        if (marketplace) {
            pauseExpiry[SCOPE_MARKETPLACE] = 0;
            emit ContractUnpaused(SCOPE_MARKETPLACE);
        }
        if (escrow) {
            pauseExpiry[SCOPE_ESCROW] = 0;
            emit ContractUnpaused(SCOPE_ESCROW);
        }
        if (settlement) {
            pauseExpiry[SCOPE_SETTLEMENT] = 0;
            emit ContractUnpaused(SCOPE_SETTLEMENT);
        }
    }

    /**
     * @notice True while the pause for `scope` is active (auto-lapse is
     *         view-level: expiry passed means not paused).
     */
    function isPaused(uint8 scope) public view returns (bool) {
        _requireValidScope(scope);
        uint256 expiry = pauseExpiry[scope];
        return expiry != 0 && block.timestamp < expiry;
    }

    /**
     * @notice Permissionless expiry sweep: after a pause auto-lapses, anyone
     *         can clear the stored expiry and emit PauseLapsed — the honest
     *         on-chain record that the bound ended without re-assertion.
     */
    function lapsePause(uint8 scope) external {
        _requireValidScope(scope);
        uint256 expiry = pauseExpiry[scope];
        if (expiry == 0 || block.timestamp < expiry) revert Governor__PauseNotActive(scope);
        pauseExpiry[scope] = 0;
        emit PauseLapsed(scope);
    }

    // ------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------

    /// @notice Current value of a parameter key.
    function getParameter(bytes32 key) external view returns (uint256) {
        return parameters[key];
    }

    /// @notice Version of a parameter key (0 = never changed).
    function getParameterVersion(bytes32 key) external view returns (uint256) {
        return parameterVersions[key];
    }

    /// @dev Rejects unknown scopes — exactly three exist.
    function _requireValidScope(uint8 scope) private pure {
        if (scope > SCOPE_SETTLEMENT) revert Governor__InvalidScope(scope);
    }
}
