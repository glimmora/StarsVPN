# Error Registry — Shared Stable Error Codes Across Client Protocol, SDKs, and Node

**Status:** PROPOSED (all codes and numbers candidate) · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §9

## 1. Purpose

Define the one error-code registry shared by the VPN client protocol, the node's responses
(control-plane and operator API), and the SDKs — with stable names and numbers, so a failure means
the same thing on Android, Windows, Linux, iOS, the node, and in TypeScript/Rust code. Names
already fixed as candidates by [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)
§4.5 are included verbatim; this document is that registry's candidate form.

## 2. Scope

Off-chain wire and library error codes only. Solidity custom errors (on-chain reverts) are a
separate, selector-based namespace; their SDK mappings are listed in §4.4. Node message flow:
[node-api.md](node-api.md); operator responses: [provider-api.md](provider-api.md).

## 3. Background & research

The one-protocol rule (SPEC-CANON §9, ADR-0020) requires one error-code vocabulary for all four
clients and the node; protocol versioning (§4.5 there) fixed fail-closed mismatch semantics and
named candidate codes. Precedent: Tor's close-reason registry and HTTP/JSON-RPC error semantics
show that registries survive only when numbers are never reused and names never renamed.

## 4. Design

### 4.1 Wire representation (candidate)

Error responses carry an envelope: numeric `code`, authoritative `name`, human `message`, optional
`detail`. The name is the parseable key; the number is the compact wire form. Unknown codes must
be passed through unchanged — consumers never collapse them to a generic failure.

### 4.2 Registry (candidate numbers)

**1000–1999 — client protocol / control plane (client ↔ node, directory):**

| Code | Name | Meaning |
|---|---|---|
| 1001 | `HANDSHAKE_VERSION_UNSUPPORTED` | peer protocol version unknown — fail closed |
| 1002 | `SUITE_UNSUPPORTED` | suite identifier unknown |
| 1003 | `POLICY_FLOOR_REFUSED` | peer offered only below-floor suites; PQ-required clients refuse silently |
| 1004 | `ARTIFACT_VERSION_UNSUPPORTED` | manifest/config/release version unknown |
| 1005 | `DOWNGRADE_REFUSED` | transcript-bound downgrade attempt (incl. mixed hop versions) |
| 1010 | `REPLAY_DETECTED` | replay-window, nonce, batch, or session-id replay |
| 1011 | `CAPACITY_EXCEEDED` | no advertised headroom at the selected node — reselect |
| 1012 | `PROVIDER_SUSPENDED` | registry eligibility failed (stake/registry suspension) |
| 1013 | `STAKE_FLOOR_UNSATISFIED` | role stake floor not met |
| 1014 | `QUOTE_EXPIRED` | quote TTL elapsed — recompute from current registry state |
| 1015 | `SNAPSHOT_STALE` | directory snapshot beyond the staleness bound |
| 1016 | `ANCHOR_MISMATCH` | snapshot hash ≠ on-chain registry anchor |
| 1017 | `SIGNATURE_INVALID` | signature verification failed (any surface) |
| 1018 | `SESSION_NOT_FOUND` | unknown circuit nonce |
| 1019 | `ESCROW_INSUFFICIENT` | claim or budget exceeds the session escrow cap |

**2000–2999 — node responses, incl. provider operator API ([provider-api.md](provider-api.md)):**

| Code | Name | Meaning |
|---|---|---|
| 2001 | `AUTH_FAILED` | management/authentication failure |
| 2002 | `RATE_LIMITED` | throttled (also the candidate public-RPC throttle envelope, [rpc.md](rpc.md) §4.2) |
| 2003 | `CONFIG_INVALID` | unsigned or malformed configuration manifest |
| 2004 | `KEY_OPERATION_REFUSED` | scope violation: private-key or traffic-data operation attempted |
| 2005 | `ROTATION_COOLDOWN` | key-rotation initiation inside the candidate cooldown |
| 2006 | `OPERATION_REFUSED` | valid request, denied by node policy (scope discipline) |

**3000–3999 — SDK-side mapping of known on-chain reverts ([contracts.md](contracts.md)):**

| Code | Name | Maps (Solidity custom error, candidate) |
|---|---|---|
| 3001 | `ESCROW_ALREADY_FUNDED` | `Escrow__SessionAlreadyFunded` |
| 3002 | `VOUCHER_OVER_CAP` | `Settlement__VoucherOverCap` |
| 3003 | `VOUCHER_STALE_NONCE` | `Vouchers__StaleNonce` |
| 3004 | `NOT_EVIDENCE_BASED` | `Staking__NotEvidenceBased` |
| 3005 | `PRICE_RATE_LIMITED` | `Pricing__RateLimited` |
| 3999 | `UNKNOWN_REVERT` | unmapped revert data — passed through raw |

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
the planned `../clients/client-protocol.md` wire specification that will freeze the envelope.

## 6. Security assumptions

Codes carry no secrets by construction (§4.3); fail-closed semantics mean an unknown code results
in rejection of the associated message, artifact, or operation, never a silent retry.

## 7. Limitations

All numbers and several names are candidates pending the client protocol document; the envelope
encoding (JSON vs compact binary) is a wire-format decision that lives there, not here. No
implementation emits any of these codes today.

## 8. Test requirements

Registry-generation consistency across platforms (one source, five consumers); unknown-code
pass-through; deprecated-code continued parsing; mismatch-code emission in every fail-closed
context ([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §8);
negative tests asserting no `detail` field ever carries client-identifying data.

## 9. Implementation status

**PROPOSED** — registry designed; names from
[../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §4.5 included
verbatim; no client, node, or SDK emits any code yet ([SPEC-CANON.md](../../SPEC-CANON.md) §0).

## 10. Related documents

- [overview.md](overview.md) · [node-api.md](node-api.md) · [client-api.md](client-api.md) ·
  [provider-api.md](provider-api.md) · [rpc.md](rpc.md) · [sdk.md](sdk.md)
- [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md)
- [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/escrow.md](../contracts/escrow.md) ·
  [../contracts/micropayments.md](../contracts/micropayments.md)
- `../clients/client-protocol.md` (planned — wire envelope)
- [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 11. References

- Tor specifications (close-reason registry precedent) — https://spec.torproject.org/
- JSON-RPC 2.0 (error-object semantics) — https://www.jsonrpc.org/specification
- FIPS 204 (ML-DSA verification failures behind `SIGNATURE_INVALID`) — https://csrc.nist.gov/pubs/fips/204/final
- WireGuard (minimal protocol surface context) — https://www.wireguard.com/
