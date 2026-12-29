# Provider Operator API — Local Node Management Endpoints (Design)

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §10

## 1. Purpose

Specify the local management API that the `stars-node` binary exposes to its operator: status and
health views, aggregate session counters, the on-chain stake view, identity-key rotation
initiation, and configuration reload — with the authentication model and the strict scope limits
that keep this API from ever becoming a traffic-data or key-material leak.

## 2. Scope

The operator-facing local API only. The wire protocol the node speaks to clients and the directory
is [node-api.md](node-api.md); service lifecycle, config file, and upgrade procedure are
[../nodes/operations.md](../nodes/operations.md); identity-key policy is
[../nodes/node-identity.md](../nodes/node-identity.md). This API is not the upstream
admin/debug RPC surface of the L1 node — that is infrastructure-internal
([../blockchain/rpc.md](../blockchain/rpc.md) §4.1).

## 3. Background & research

Master spec §35 requires node manageability (status, monitoring, key rotation, upgrades) and
forbids exposing private keys or signing operations through public RPC. The logging/data policy
([../nodes/operations.md](../nodes/operations.md) §4.5) forbids per-circuit records and traffic
data, so every read endpoint below is aggregate-only by construction. The design follows the
operational minimalism discipline of WireGuard: few endpoints, local trust, no remote management
unless explicitly configured.

## 4. Design

### 4.1 Endpoint set (versioned, candidate shapes)

All endpoints are JSON over the local management listener; paths are versioned (`/v1`) so future
changes are additive. Responses carry a shared error envelope with codes from [errors.md](errors.md).

| Endpoint | Method | Returns | Notes |
|---|---|---|---|
| `/v1/status` | GET | software + protocol versions, negotiated suites, role(s), resource profile, uptime, listener bindings, directory connectivity, last snapshot epoch | never returns key material |
| `/v1/sessions/aggregate` | GET | active-circuit count, aggregate throughput counters, setup success/failure counts | **no per-circuit, per-client, or destination data exists to serve** |
| `/v1/stake` | GET | provider identity address, stake balance + tier (as last seen), role floors status, unbond request state | read-only view over a configured RPC endpoint; labeled with the observed block — stale-by-design |
| `/v1/keys/rotate/init` | POST | generates the successor identity key in the local key store; returns its **public** key + rotation plan | operator then re-binds via the wallet in `ProviderRegistry` ([../nodes/node-identity.md](../nodes/node-identity.md) §4.3); live circuits run to teardown |
| `/v1/config/reload` | POST | reloads the signed configuration manifest; reports which settings require a restart to take effect | refuses unsigned or malformed manifests ([../architecture/control-plane.md](../architecture/control-plane.md) §4.6) |
| `/v1/health` | GET | liveness plus load aggregates (same shape the node heartbeats to the directory) | mirrors [../nodes/capacity.md](../nodes/capacity.md) §4.4 |

### 4.2 Authentication and binding

- **Default: local Unix-domain socket** (candidate), permissioned to the operator group — no
  network exposure at all.
- **Optional mTLS listener** (candidate) for remote management on operator networks: dedicated
  client certificates, no shared credentials, separate from the data/control-plane listeners.
- The management interface is never bound to a public address; combined-role deployments run one
  isolated service unit — and one management socket — per role
  ([../nodes/operations.md](../nodes/operations.md) §4.1).

### 4.3 Strict scope (what this API can never do)

1. **No private-key operations.** The identity key signs node-authenticated control-plane messages
   (setup acks, heartbeats, receipts) inside the process; the API never exports, backs up, or
   signs arbitrary payloads with it. Rotation exposes public keys only.
2. **No traffic data.** No client endpoints, destinations, DNS, or per-circuit records exist in
   the node's telemetry; any endpoint that could return them is a bug
   ([../nodes/operations.md](../nodes/operations.md) §4.5).
3. **No funds movement.** Stake or registry changes happen through the operator's wallet and the
   contract ABI ([contracts.md](contracts.md)); this API is read-only toward the chain.

### 4.4 Rate limits and abuse posture

Local trust is bounded anyway: `/v1/config/reload` and `/v1/keys/rotate/init` are rate-limited
(candidate cooldowns) because rapid loops would churn service state; `/v1/status` and health reads
are cheap and unthrottled locally. Management authentication failures and scope-violation
attempts (for example, requests for per-session data) are logged as aggregate counters and
answered with the registry error envelope, not with silent drops.

## 5. Dependencies

`stars-node` binary (planned, [../nodes/operations.md](../nodes/operations.md)); local encrypted
key store; a configured read-only L1 RPC endpoint for the stake view; signed configuration
manifests ([../architecture/control-plane.md](../architecture/control-plane.md) §4.6).

## 6. Security assumptions

The operator host is honest (local trust); the key store is file-permission protected under a
dedicated service user; remote management, when enabled, is certificate-authenticated on an
operator network only. The API surface is deny-by-default: every endpoint must justify itself
against the privacy and key-isolation rules above.

## 7. Limitations

No binary or API exists; endpoint shapes, rate-limit values, and the mTLS option are candidates
pending the node implementation ([../nodes/operations.md](../nodes/operations.md) §9). The stake
view inherits RPC availability and shows chain state only as of the last observed block.

## 8. Test requirements

Management-interface isolation (unreachable from public interfaces); authentication failure and
scope-violation logging; key-rotation drill (init → re-bind → announce → old key retires);
config-reload accept/reject of unsigned manifests; log-content tests asserting no endpoints,
destinations, or key material in any response or log line
([../nodes/operations.md](../nodes/operations.md) §8).

## 9. Implementation status

**PROPOSED** — design only; the `node/` Rust workspace is a scaffold with no binary, no config
file, and no management listener ([SPEC-CANON.md](../../SPEC-CANON.md) §0).

## 10. Related documents

- [overview.md](overview.md) · [node-api.md](node-api.md) · [contracts.md](contracts.md) · [errors.md](errors.md)
- [../nodes/operations.md](../nodes/operations.md) · [../nodes/node-identity.md](../nodes/node-identity.md) ·
  [../nodes/monitoring.md](../nodes/monitoring.md) · [../nodes/capacity.md](../nodes/capacity.md) ·
  [../nodes/provider-registration.md](../nodes/provider-registration.md)
- [../architecture/control-plane.md](../architecture/control-plane.md)
- [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- WireGuard (operational-minimalism precedent) — https://www.wireguard.com/
- Tor specifications (relay hardening and management context) — https://spec.torproject.org/
- FIPS 204 (ML-DSA identity keys the API never exports) — https://csrc.nist.gov/pubs/fips/204/final
- Avalanche L1s (read-only stake-view context) — https://build.avax.network/docs/avalanche-l1s
