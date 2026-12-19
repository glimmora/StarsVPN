# Node Monitoring

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §10

## 1. Purpose

Define what a StarsVPN node measures and exports, the alerting rules an operator should run,
how to watch on-chain stake and escrow state, and the privacy-preserving telemetry defaults that
keep monitoring from becoming a surveillance system.

## 2. Scope

Node-side monitoring for operators. Network-side health scoring and directory heartbeats are
covered in [capacity.md](capacity.md) and
[../architecture/control-plane.md](../architecture/control-plane.md) §4.4; validator monitoring
is [../validators/monitoring.md](../validators/monitoring.md).

## 3. Background & research

Master spec §42 draws the line this document must hold: security and service accounting must
work **without creating a browsing-history database**. Monitoring therefore exports health
*aggregates* — throughput, sessions, latency, errors — and never payload data, endpoints, or
destinations. The design follows the standard metrics/exposition model with two StarsVPN-specific
rules: local-first export defaults, and heartbeats that carry only load aggregates.

## 4. Design

### 4.1 Exported health metrics

| Metric family | Contents | Never contains |
|---|---|---|
| Throughput | Aggregate bytes/packets per interval, in/out per role | Per-circuit, per-client, per-destination rows |
| Sessions | Active circuit count, setup attempts vs. successes (aggregate) | Client endpoints, circuit routes |
| Latency | Setup handshake duration percentiles, forwarding queue depth | Destination-specific timing |
| Errors | Auth failures, replay-window rejections, parse errors (counts) | Offending packet bytes, endpoints |
| Crypto | Rekey events, epoch number, nonce-counter usage | Key material of any kind |
| Host | CPU, memory, descriptors, disk | Key-store contents |

The metrics endpoint binds to **localhost by default**; remote scraping requires an explicit
operator opt-in (authenticated, private network), because metrics distinguish a relay's shape
even in aggregate.

### 4.2 Alerting rules

- **Service:** process down/restart loop; config-load failure (node must fail closed, not
  degrade, [recovery.md](recovery.md) §4.4).
- **Protocol:** auth-failure or replay-violation rate spikes (possible attack or broken
  peer); setup-success ratio collapse; handshake latency degradation.
- **Capacity:** concurrent sessions approaching the profile ceiling; queue depth growth;
  packet loss beyond policy ([capacity.md](capacity.md) §4.4).
- **Host:** disk pressure (logs must stay bounded), CPU saturation, descriptor exhaustion.
- **Operational:** heartbeat-delivery failure to the directory; announcement expiry
  approaching.

### 4.3 On-chain stake and escrow monitoring

- **Registry watch (own entries):** stake credited/tier changes, suspension events, unbonding
  started/completed — suspension pages the operator immediately
  ([provider-staking.md](provider-staking.md) §4.5).
- **Settlement watch:** batch settlements crediting the payout address; escrow locks are only
  visible in aggregate (privacy limit, [settlement-plane.md](../architecture/settlement-plane.md) §4.3).
- **Wallet health:** gas balance for registration, price updates, and dispute responses.
- This watcher is a **separate process** from the relay: it holds no identity keys and talks to
  an RPC endpoint; the forwarding path never needs it
  ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)).

### 4.4 Privacy-preserving telemetry defaults

1. **Heartbeats to the directory carry load aggregates only** (utilization vs. declared
   headroom, liveness) — signed with the identity key, never containing client or circuit data.
2. **Local metrics never leave the host by default**; nothing is published that a directory,
   peer, or third party could join with session observations.
3. **Logs and metrics share the no-payload rule** ([operations.md](operations.md) §4.5): no
   browsing data, no DNS activity, no private keys — if a metric would require payload data to
   be useful, it is not built.
4. Health scores derived from probes and aggregates influence **routing only** — penalties
   always require objective evidence plus an appeal process
   ([provider-staking.md](provider-staking.md) §4.4).

## 5. Dependencies

Metrics exposition in `stars-node`; the registry event watcher; the directory heartbeat
channel; operator alerting infrastructure.

## 6. Security assumptions

The localhost-only export default is enforced in code, not left to operators; heartbeat
aggregation is aggregate by construction (there is no per-session metric to leak); the
monitoring process cannot read key stores.

## 7. Limitations

Aggregates still reveal load shape over time — an honest residual for a public relay; remote
scraping opt-in must use authenticated channels. No alert thresholds are claimed from
production experience — none exists; initial thresholds are candidates set during benchmarking.

## 8. Test requirements

Assert-by-default tests: no endpoint/destination/payload in any exported metric or default log
line under synthetic traffic; heartbeat contents verified aggregate-only; registry watcher
fires on suspension and unbond events; alert rules exercised against injected failure modes
([../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/recovery.md](../testing/recovery.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — no metrics, watchers,
or heartbeats exist; `stars-node` is an empty scaffold crate.

## 10. Related documents

- [overview.md](overview.md) · [operations.md](operations.md) · [recovery.md](recovery.md) ·
  [capacity.md](capacity.md) · [provider-staking.md](provider-staking.md)
- [../validators/monitoring.md](../validators/monitoring.md) — the separate validator watch
- [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md)

## 11. References

- Tor specifications (relay health metrics practice) — https://spec.torproject.org/
- Avalanche L1s (registry event context) — https://build.avax.network/docs/avalanche-l1s
- WireGuard (minimal telemetry precedent) — https://www.wireguard.com/
- FIPS 204 (ML-DSA heartbeat signatures) — https://csrc.nist.gov/pubs/fips/204/final
