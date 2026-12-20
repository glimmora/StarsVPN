# Error Registry — Shared Stable Error Codes Across Client Protocol, SDKs, and Node

**Status:** PROPOSED (canonical registry — numbering frozen per §4.1) · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §9

## 1. Purpose

Define the one error-code registry shared by the VPN client protocol, the node's responses
(control-plane and operator API), and the SDKs — with stable names and numbers, so a failure means
the same thing on Android, Windows, Linux, iOS, the node, and in TypeScript/Rust code. Names
already fixed as candidates by [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)
§4.5 are included verbatim; this document is the canonical registry, and §4.2 below is the only
numeric source.

## 2. Scope

Off-chain wire and library error codes only. Solidity custom errors (on-chain reverts) are a
separate, selector-based namespace; their SDK mappings are listed in §4.2. Node message flow:
[node-api.md](node-api.md); operator responses: [provider-api.md](provider-api.md).

## 3. Background & research

The one-protocol rule (SPEC-CANON §9, ADR-0020) requires one error-code vocabulary for all four
clients and the node; protocol versioning (§4.5 there) fixed fail-closed mismatch semantics and
named candidate codes. Precedent: Tor's close-reason registry and HTTP/JSON-RPC error semantics
show that registries survive only when numbers are never reused and names never renamed.

## 4. Design

### 4.1 Wire representation and registry rules

Error responses carry an envelope: numeric `code`, authoritative `name`, human `message`, optional
`detail`. The name is the parseable key; the number is the compact wire form. Unknown codes must
be passed through unchanged — consumers never collapse them to a generic failure.

Registry rules (frozen):

- Codes are unsigned 16-bit **decimal** numbers. Hexadecimal notation is forbidden in this
  registry: the retired `0x0NNN` scheme collided with the `stars-crypto` suite identifiers
  (`0x0101`, `0x0201`, `0x0301`), so hex error codes must never return.
- `0` = `OK`: success or user-initiated teardown — never an error.
- Ranges: 1000–1999 client protocol & control plane (wire; node-signed `ERROR`/`TEARDOWN` reason);
  2000–2999 node operator API + public-RPC envelope (HTTP-mapped); 3000–3999 SDK mapping of known
  on-chain reverts (revert decoding, no HTTP); 4000–4999 client platform states (local, never on
  the wire); 5000–5999 wallet & account (local); 9000–9999 generic surface-agnostic.
- Numbers are never reused, names are never renamed; additions append within a range.
- §4.2 below is the **only numeric source** — every other document reproduces names only; where
  a document shows numbers for convenience (the wire-relevant subset in
  [../clients/client-protocol.md](../clients/client-protocol.md) §4.7), they are a mirror of §4.2,
  which wins on any conflict.

### 4.2 Registry (canonical)

The single numeric source. `Surface` states where a code can appear: `wire` (node-signed `ERROR`
or `TEARDOWN` reason), an HTTP status (operator API and public-RPC envelope), `revert decode`
(SDK decoding of on-chain revert data — never an HTTP mapping), or `client local` (never on the
wire). Meanings and Solidity-error mappings are normative here and referenced by name elsewhere.

| Code | Name | Meaning | Surface | Solidity error |
|---|---|---|---|---|
| 0 | OK | success / user-initiated teardown (not an error) | wire TEARDOWN reason, all APIs | n/a |
| 1001 | HANDSHAKE_VERSION_UNSUPPORTED | peer protocol version unknown — fail closed | wire | n/a |
| 1002 | SUITE_UNSUPPORTED | suite identifier unknown | wire | n/a |
| 1003 | POLICY_FLOOR_REFUSED | only below-floor suites offered; PQ clients refuse silently | wire | n/a |
| 1004 | ARTIFACT_VERSION_UNSUPPORTED | manifest/config/release version unknown | wire | n/a |
| 1005 | DOWNGRADE_REFUSED | transcript-bound downgrade / mixed hop versions | wire | n/a |
| 1010 | REPLAY_DETECTED | replay window/nonce/batch/session-id replay | wire | n/a |
| 1011 | CAPACITY_EXCEEDED | no advertised headroom — reselect node | wire | n/a |
| 1012 | PROVIDER_SUSPENDED | registry eligibility failed | wire | n/a |
| 1013 | STAKE_FLOOR_UNSATISFIED | role stake floor not met | wire | ProviderRegistry__RoleFloorNotMet |
| 1014 | QUOTE_EXPIRED | quote TTL elapsed — recompute | wire | n/a |
| 1015 | SNAPSHOT_STALE | directory snapshot beyond staleness bound | wire | n/a |
| 1016 | ANCHOR_MISMATCH | snapshot hash ≠ on-chain registry anchor | wire | n/a |
| 1017 | SIGNATURE_INVALID | signature verification failed (any surface) | wire | n/a |
| 1018 | SESSION_NOT_FOUND | unknown circuit nonce | wire | n/a |
| 1019 | ESCROW_INSUFFICIENT | claim/budget exceeds session escrow cap | wire | Escrow__InsufficientRemaining |
| 1020 | MESSAGE_MALFORMED | control/setup message cannot be parsed | wire | n/a |
| 1021 | FRAMING_ERROR | envelope/header/length/alignment violation | wire | n/a |
| 1022 | NODE_UNREACHABLE | no path to the selected node | wire | n/a |
| 1023 | CIRCUIT_SETUP_TIMEOUT | setup did not complete in the window | wire | n/a |
| 1024 | CIRCUIT_SETUP_REFUSED | node refused setup for a non-capacity reason | wire | n/a |
| 1025 | AEAD_AUTH_FAILED | packet/tag authentication failure | wire | n/a |
| 1026 | REKEY_FAILED | epoch rekey derivation/confirmation failure | wire | n/a |
| 1027 | HEARTBEAT_TIMEOUT | liveness window exceeded — teardown + rebuild | wire | n/a |
| 1028 | CIRCUIT_EXPIRED | circuit max-age reached | wire | n/a |
| 1029 | NODE_NOT_ELIGIBLE | node not eligible for the requested role | wire | ProviderRegistry__RoleNotHeld |
| 1030 | SESSION_AUTH_REJECTED | quote-hash + escrow-id binding invalid | wire | n/a |
| 1031 | ESCROW_ID_UNKNOWN | escrow id not in cached settlement state | wire | Escrow__UnknownEscrow |
| 1032 | ESCROW_EXHAUSTED | mid-session budget depleted | wire | Escrow__InsufficientRemaining |
| 1033 | ESCROW_LOCK_FAILED | escrow lock tx reverted or not confirmed | client local | Escrow__InvalidState |
| 1034 | QUOTE_MISMATCH | quote hash ≠ recomputed quote | wire | n/a |
| 1035 | VOUCHER_INVALID | voucher signature/format/monotonicity invalid | wire | Settlement__InvalidVoucherSignature |
| 2001 | AUTH_FAILED | operator authentication failure | HTTP 401 | n/a |
| 2002 | RATE_LIMITED | throttled — also public-RPC throttle envelope | HTTP 429 | n/a |
| 2003 | CONFIG_INVALID | unsigned/malformed config manifest | HTTP 400 | n/a |
| 2004 | KEY_OPERATION_REFUSED | private-key/traffic-data operation attempted | HTTP 403 | n/a |
| 2005 | ROTATION_COOLDOWN | rotation inside cooldown | HTTP 409 | n/a |
| 2006 | OPERATION_REFUSED | valid request denied by node policy | HTTP 403 | n/a |
| 3001 | ESCROW_ALREADY_FUNDED | duplicate lock for circuit hash | revert decode | Escrow__SessionAlreadyFunded |
| 3002 | VOUCHER_OVER_CAP | cumulative vouchers exceed session cap | revert decode | Settlement__VoucherOverCap |
| 3003 | VOUCHER_STALE_NONCE | voucher nonce not increasing | revert decode | Vouchers__StaleNonce |
| 3004 | RESERVED | slashing-evidence check — Solidity error NOT implemented (no slashing entry point); number reserved, never reassigned | revert decode | none |
| 3005 | PRICE_RATE_LIMITED | price update inside the rate limit | revert decode | Pricing__RateLimited |
| 3010 | STAKE_INVALID_TIER | unknown stake tier | revert decode | Staking__InvalidTier |
| 3011 | STAKE_WRONG_AMOUNT | stake ≠ tier amount | revert decode | Staking__WrongAmount |
| 3012 | NOT_STAKED | provider has no stake | revert decode | Staking__NotStaked |
| 3013 | UNBOND_PENDING | unbond open on a still-bonded stake (no longer fires after a completed withdrawal) | revert decode | Staking__UnbondPending |
| 3014 | UNBOND_NOT_INITIATED | withdraw without unbond request | revert decode | Staking__UnbondNotInitiated |
| 3015 | UNBOND_TOO_EARLY | unbond delay not elapsed | revert decode | Staking__UnbondTooEarly |
| 3016 | STAKING_PAYOUT_COOLDOWN | stake payout inside cooldown | revert decode | Staking__PayoutCooldown |
| 3020 | ALREADY_REGISTERED | provider already registered | revert decode | ProviderRegistry__AlreadyRegistered |
| 3021 | NOT_REGISTERED | provider unknown to registry | revert decode | ProviderRegistry__NotRegistered |
| 3022 | PROVIDER_DEREGISTERED | provider deregistered | revert decode | ProviderRegistry__Deregistered |
| 3023 | INVALID_ROLES | zero/unknown role bits | revert decode | ProviderRegistry__InvalidRoles |
| 3024 | INVALID_PROVIDER_STATE | illegal state transition | revert decode | ProviderRegistry__InvalidState |
| 3025 | ROLE_NOT_HELD | required role not held | revert decode | ProviderRegistry__RoleNotHeld |
| 3026 | ROLE_FLOOR_NOT_MET | role stake floor not met | revert decode | ProviderRegistry__RoleFloorNotMet |
| 3027 | STAKE_STILL_BONDED | deregistration with bonded stake | revert decode | ProviderRegistry__StakeStillBonded |
| 3028 | REGISTRY_PAYOUT_COOLDOWN | registry payout inside cooldown | revert decode | ProviderRegistry__PayoutCooldown |
| 3029 | PRICE_ABOVE_SANITY_CAP | price above sanity cap | revert decode | Pricing__AboveSanityCap |
| 3030 | PRICE_FREE_SERVICE_FORBIDDEN | zero price forbidden | revert decode | Pricing__FreeServiceForbidden |
| 3031 | ESCROW_UNKNOWN | escrow id does not exist | revert decode | Escrow__UnknownEscrow |
| 3032 | ESCROW_NOT_CLIENT | caller is not the escrow client | revert decode | Escrow__NotClient |
| 3033 | ESCROW_INVALID_STATE | operation illegal in current escrow state | revert decode | Escrow__InvalidState |
| 3034 | REFUND_LOCKED | refund before eligibility | revert decode | Escrow__RefundLocked |
| 3035 | NOTHING_TO_REFUND | no refundable balance | revert decode | Escrow__NothingToRefund |
| 3036 | ESCROW_INSUFFICIENT_REMAINING | claim exceeds remaining escrow | revert decode | Escrow__InsufficientRemaining |
| 3037 | DISPUTE_HOLD_ALREADY_ACTIVE | dispute hold already placed | revert decode | Escrow__HoldAlreadyActive |
| 3038 | DISPUTE_HOLD_MISMATCH | hold reference mismatch | revert decode | Escrow__HoldMismatch |
| 3040 | SETTLEMENT_NOT_SUBMITTER | caller may not submit for provider | revert decode | Settlement__NotSubmitter |
| 3041 | PROVIDER_NOT_ACTIVE | settling for inactive provider | revert decode | Settlement__ProviderNotActive |
| 3042 | MALFORMED_BATCH | batch arrays malformed | revert decode | Settlement__MalformedBatch |
| 3043 | BATCH_TOO_LARGE | batch above max size | revert decode | Settlement__BatchTooLarge |
| 3044 | BATCH_ALREADY_EXECUTED | batch already executed | revert decode | Settlement__BatchAlreadyExecuted |
| 3045 | UNKNOWN_SESSION | session id unknown to settlement | revert decode | Settlement__UnknownSession |
| 3046 | SESSION_ALREADY_SETTLED | duplicate settlement for provider | revert decode | Settlement__SessionAlreadySettled |
| 3047 | PROVIDER_NOT_IN_SESSION | provider not part of the session | revert decode | Settlement__ProviderNotInSession |
| 3048 | INVALID_VOUCHER_SIGNATURE | voucher signature invalid | revert decode | Settlement__InvalidVoucherSignature |
| 3049 | BATCH_ALREADY_FINALIZED | batch already finalized | revert decode | Settlement__BatchAlreadyFinalized |
| 3050 | UNKNOWN_BATCH | batch id unknown | revert decode | Settlement__UnknownBatch |
| 3051 | DISPUTE_WINDOW_OPEN | finalize before window closes | revert decode | Settlement__DisputeWindowOpen |
| 3055 | VOUCHER_AMOUNT_NOT_MONOTONIC | voucher amount not increasing | revert decode | Vouchers__AmountNotMonotonic |
| 3056 | VOUCHER_EXPIRED | voucher past expiry | revert decode | Vouchers__VoucherExpired |
| 3060 | GOVERNANCE_INVALID_SCOPE | unknown pause scope | revert decode | Governor__InvalidScope |
| 3061 | NO_PENDING_CHANGE | no pending change for key | revert decode | Governor__NoPendingChange |
| 3062 | CHANGE_NOT_YET_EXECUTABLE | timelock not elapsed | revert decode | Governor__ChangeNotYetExecutable |
| 3063 | PAUSE_NOT_ACTIVE | unpause of unpaused scope | revert decode | Governor__PauseNotActive |
| 3065 | TREASURY_NOTHING_QUEUED | withdrawal id unknown | revert decode | Treasury__NothingQueued |
| 3066 | TREASURY_ALREADY_RESOLVED | withdrawal already resolved | revert decode | Treasury__AlreadyResolved |
| 3067 | TREASURY_TOO_EARLY | withdrawal delay not elapsed | revert decode | Treasury__TooEarly |
| 3068 | MARKETPLACE_MALFORMED_ROUTE | malformed route descriptor | revert decode | Marketplace__MalformedRoute |
| 3070 | REWARDS_BATCH_ALREADY_CREDITED | rewards batch already credited | revert decode | Rewards__BatchAlreadyCredited |
| 3071 | REWARDS_SESSION_ROLE_ALREADY_CREDITED | session role double-credited | revert decode | Rewards__SessionRoleAlreadyCredited |
| 3072 | REWARDS_BATCH_TOO_LARGE | rewards batch above max | revert decode | Rewards__BatchTooLarge |
| 3073 | REWARDS_LENGTH_MISMATCH | parallel array length mismatch | revert decode | Rewards__LengthMismatch |
| 3074 | NOTHING_TO_CLAIM | no claimable rewards | revert decode | Rewards__NothingToClaim |
| 3075 | REWARDS_INVALID_CATEGORY | unknown rewards category | revert decode | Rewards__InvalidCategory |
| 3080 | TRANSFER_FAILED | native STV transfer reverted | revert decode | Escrow__TransferFailed, Staking__TransferFailed, Treasury__TransferFailed, Rewards__TransferFailed |
| 3085 | WIRING_INVALID | deploy-time wiring error | revert decode | `*__WiringZeroAddress` and the `*AlreadyWired`/`*NotWired` family, `Escrow__RewardsNotWired` |
| 3999 | UNKNOWN_REVERT | unmapped revert data — passed through raw | revert decode | n/a |
| 4001 | KILL_SWITCH_ENGAGED | kill switch blocking all traffic | client local | n/a |
| 4002 | TUNNEL_INTERFACE_ERROR | TUN/Wintun/NetworkExtension failure | client local | n/a |
| 4003 | DNS_ENFORCEMENT_UNAVAILABLE | DNS leak protection unavailable | client local | n/a |
| 5001 | WALLET_DISCONNECTED | no wallet connected | client local | n/a |
| 5002 | CHAIN_ID_MISMATCH | wallet chain ≠ StarsVPN L1 | client local | n/a |
| 5003 | INSUFFICIENT_STV | insufficient native STV balance | client local | n/a |
| 5004 | WALLET_SIGNATURE_REFUSED | user/wallet refused signature | client local | n/a |
| 5005 | ERC1271_UNAVAILABLE | smart-account validation unavailable | client local | n/a |
| 9000 | INVALID_INPUT | malformed/invalid argument | HTTP 400 (wire: use 1020) | Staking__ZeroAddress, Escrow__ZeroAmount, Escrow__ZeroProvider, Treasury__ZeroAmount, Treasury__ZeroAddress, Marketplace__ZeroAddress, Ownable2Step__ZeroAddress, Pausable__ExpectedPause |
| 9001 | UNAUTHORIZED | caller not permitted | HTTP 401 | Ownable2Step__NotOwner, Ownable2Step__NotPendingOwner, Escrow__NotSettlement, Vouchers__NotSettlement, Rewards__NotSettlement |
| 9002 | NOT_FOUND | unknown resource/endpoint/id | HTTP 404 | n/a |
| 9003 | PAUSED | contract or subsystem paused | HTTP 503 | Pausable__EnforcedPause |
| 9004 | REENTRANCY | reentrant call | HTTP 409 | ReentrancyGuard__ReentrantCall |
| 9005 | INTERNAL | unexpected internal error | HTTP 500 | n/a |

Retired pre-freeze (never assigned a number): `AUTH_SIGNATURE_INVALID` → use `1017 SIGNATURE_INVALID`.

Note on `3004 RESERVED`: the slashing-evidence check has no Solidity error today —
`Staking__NotEvidenceBased` is not implemented (no slashing entry point exists in
`contracts/src`); the number is reserved and will never be reassigned.

### 4.3 Diagnostics privacy

Mismatch diagnostics must not fingerprint old clients beyond the version fields that are public by
design ([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §4.5);
`detail` payloads never contain client endpoints, destinations, or session metadata.

### 4.4 Stability rules

1. **Numbers are never reused; names are never renamed.** A code may be marked `DEPRECATED` (kept
   in the registry, still parsed, never reassigned) — removal or renumbering is forbidden.
2. Additions append within a range; ranges may be extended by a protocol-versioned change.
3. The registry is generated from one canonical source file consumed by all four clients, the
   node, and both SDKs — per-platform forks are prohibited (SPEC-CANON §9).
4. Registry changes ship with the client-protocol version that introduces them and appear in the
   compatibility matrix ([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §4.3).
5. On-chain custom errors are **not** in the numeric registry; the 3000-series entries are SDK
   conveniences, and unmapped reverts stay raw (`UNKNOWN_REVERT`).

## 5. Dependencies

Client protocol versioning; node response paths; provider operator API envelope; SDK typed errors;
the `../clients/client-protocol.md` wire specification that will freeze the envelope.

## 6. Security assumptions

Codes carry no secrets by construction (§4.3); fail-closed semantics mean an unknown code results
in rejection of the associated message, artifact, or operation, never a silent retry.

## 7. Limitations

The envelope encoding (JSON vs compact binary) is a wire-format decision that lives in
[../clients/client-protocol.md](../clients/client-protocol.md), not here. Registry numbering is
frozen (§4.1): numbers are never reused or renumbered, and only appends within a range are
permitted. No implementation emits any of these codes on a wire today.

## 8. Test requirements

Registry-generation consistency across platforms (one source, five consumers); unknown-code
pass-through; deprecated-code continued parsing; mismatch-code emission in every fail-closed
context ([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §8);
negative tests asserting no `detail` field ever carries client-identifying data.

## 9. Implementation status

**PROPOSED** — registry canonical (§4.1, §4.2); names from
[../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §4.5 included
verbatim. `node/crates/stars-proto/src/lib.rs` implements the 1000-range registry, and its test
`registry_codes_match_errors_md` pins the numbers and names in lockstep with this file; no client,
node, or SDK emits any code on a wire yet ([SPEC-CANON.md](../../SPEC-CANON.md) §0).

## 10. Related documents

- [overview.md](overview.md) · [node-api.md](node-api.md) · [client-api.md](client-api.md) ·
  [provider-api.md](provider-api.md) · [rpc.md](rpc.md) · [sdk.md](sdk.md)
- [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)
- [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/escrow.md](../contracts/escrow.md) ·
  [../contracts/micropayments.md](../contracts/micropayments.md)
- [`../clients/client-protocol.md`](../clients/client-protocol.md) — wire envelope
- [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 11. References

- Tor specifications (close-reason registry precedent) — https://spec.torproject.org/
- JSON-RPC 2.0 (error-object semantics) — https://www.jsonrpc.org/specification
- FIPS 204 (ML-DSA verification failures behind `SIGNATURE_INVALID`) — https://csrc.nist.gov/pubs/fips/204/final
- WireGuard (minimal protocol surface context) — https://www.wireguard.com/
