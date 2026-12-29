# ADR-0019: Strict Blockchain/VPN Separation — Data, Control, and Settlement Planes

- **Status:** Accepted, canonical for v0.1.0
- **Date:** 2026-12-19
- **Purpose / Scope:** Defines the three-plane separation (DATA / CONTROL / SETTLEMENT) and the
  rule that VPN forwarding never requires a per-packet blockchain RPC call. Per SPEC-CANON §4 and
  master spec Part VII §10.

## Problem

If every forwarded packet depended on a blockchain RPC call, then chain latency would add to
every hop, an L1 outage would black-hole all VPN traffic, chain throughput would cap network
throughput, and on-chain records would accumulate session metadata that threatens privacy. The
architecture must make the VPN usable while the chain is slow, down, or adversarial — and settle
payments later.

## Requirements

- **DATA plane:** onion-encrypted VPN traffic; **never on-chain**; packet forwarding must never
  require a per-packet blockchain RPC call.
- **CONTROL plane:** node discovery, identity, circuit setup, health checks, configuration.
- **SETTLEMENT plane:** STV escrow, voucher accounting, batch settlement, rewards, disputes.
- No VPN activity on-chain. Implement secure, **short-lived verifiable authorizations** and
  cached, verifiable provider eligibility where appropriate (master spec Part VII §10).
- Node roles (ENTRY / MIDDLE / EXIT) are privacy design goals, not guarantees; provider
  identities stay separate from L1 validator identities (SPEC-CANON §4).

## Research

- **Avalanche L1 docs** (https://build.avax.network/docs/avalanche-l1s): L1s are sovereign
  networks with their own liveness properties; a StarsVPN L1 outage is possible and must not
  cascade into a VPN outage by construction.
- **Tor specifications** (https://spec.torproject.org/): the deployed proof that a
  high-throughput onion network operates with **zero** per-packet on-chain dependency —
  authorization state lives in the network layer.
- **WireGuard** (https://www.wireguard.com/): forwarding path minimalism — the data plane must
  do nothing but symmetric crypto and forwarding.
- **Subnet-EVM** (https://github.com/ava-labs/subnet-evm): settlement capacity is finite and
  gas-priced; settlement must therefore be batched (ADR-0017), not continuous.

## Alternatives considered

1. Per-packet or per-session on-chain authorization checks — rejected: chain latency in the
   forwarding path, chain outage = VPN outage, and on-chain session metadata (spec §10 forbids).
2. Payment-channels-at-every-hop design — rejected (ADR-0016): couples data plane liveness to
   per-hop payment state.
3. Blockchain-only control plane (discovery, circuit setup fully on-chain) — rejected: circuit
   setup latency and censorship exposure would be unacceptable for a VPN.
4. Full off-chain trust (no settlement chain at all) — rejected: loses escrow-backed payments,
   provider accountability, and dispute recourse.

## Decision

- **Strict three-plane separation** with explicit interfaces and no plane shortcuts:
  - DATA: onion forwarding only (ADR-0011); zero chain RPC on the packet path.
  - CONTROL: node discovery, identity verification (ML-DSA-65), circuit setup, health, config.
  - SETTLEMENT: escrow, accounting accumulation, batch settlement, rewards, disputes
    (ADR-0016/0017).
- **Short-lived verifiable authorizations:** at circuit setup, the control plane verifies and
  caches authorization artifacts — escrow existence for the session and provider eligibility —
  with an explicit expiry (candidate TTL, e.g., hours-scale, set by governance and simulation).
  Forwarding inside a live circuit never consults the chain; when the TTL ends, sessions
  re-authorize. **Honest trade-off:** a long TTL extends forwarding during chain outages but also
  extends exposure to stale escrow or revoked eligibility; a short TTL couples availability to
  chain liveness. The candidate TTL is a governed parameter, labeled as such.
- **Cached eligibility:** provider registry data (eligibility, stake tier per ADR-0006) is
  verified at setup and cached with the authorization; revocation propagates at most one TTL late —
  documented as a bounded, accepted risk.
- **Settlement queuing:** settlement batches queue and retry if the L1 is unavailable; escrow
  refunds are permissionless after expiry (ADR-0017).

```mermaid
flowchart TD
    D["DATA plane: onion packets, zero chain RPC"] --- C["CONTROL plane: discovery, identity, setup, cached authorizations"]
    C --- S["SETTLEMENT plane: escrow, batch settlement, disputes"]
    S -. "session start / expiry only" .-> C
```

## Security consequences

Authorization forgery must be impossible without the chain: artifacts are verifiable against
on-chain state (escrow lock, stake tier) using proofs checked at setup. Cache poisoning becomes
a control-plane attack surface requiring signed, expiring artifacts. Stale-authorization
forwarding is bounded by the TTL. Node keys remain isolated from application databases and
public RPC (SPEC-CANON §10).

## Privacy consequences

Nothing about individual packets, sessions, or destinations is written on-chain; settlement is
aggregate (ADR-0017). Honest limit: escrow/settlement still exposes coarse economic metadata per
wallet and provider aggregate flows. Control-plane metadata (health checks, discovery) must
follow the logging policy (master spec Part XVI §42).

## Performance consequences

Forwarding latency is independent of chain latency and finality; data-plane throughput is not
capped by chain TPS; circuit setup pays one authorization verification per session (candidate
costs to be benchmarked). Chain load is limited to settlement cadence and control events.

## Scalability consequences

The network scales relays and users without scaling chain transactions: the chain's job is
per-session escrow plus per-batch settlement — an O(sessions/batch) load, not O(packets).
Node hardware needs no high-availability chain client on the forwarding path (candidate:
validator-adjacent nodes excepted).

## Availability consequences

An L1 outage degrades **only**: new sessions (authorization), settlement, refunds, and
eligibility changes — active circuits keep forwarding until TTL expiry. This must be stated
honestly in user-facing docs as bounded continuity, not unconditional offline mode.

## Economic consequences

Per-packet chain fees: zero; settlement gas amortized per batch (ADR-0017). Nodes do not pay
chain fees to forward. Control-plane caching reduces RPC infrastructure cost. The TTL parameter
controls the refund/revocation latency trade-off, not cost, but influences dispute exposure
duration — governed with the dispute window.

## Migration requirements

Plane boundaries are enforced in code review templates (a packet-path change touching chain
code is rejected). New features must declare their plane. TTL and cache parameters are
governance-controlled (multisig + timelock, SPEC-CANON §10). If a future feature needs
data-plane chain interaction, it requires a superseding ADR — the default answer is no.

## Rejected alternatives

- Per-packet/per-session on-chain authorization; payment-channel-per-hop coupling;
  fully-on-chain control plane; no-chain settlement (all rejected above).

## Test requirements

Fault injection: chain RPC down mid-session → forwarding continues to TTL, new setup fails
closed; forged/expired authorization rejection; cache-revocation propagation within TTL;
settlement queue-and-retry during outage; refund after outage recovery; plane-boundary lint in
CI (no chain imports in data-plane crates).

## Related ADRs/documents

- [ADR-0011 — Onion routing](0011-onion-routing.md) — the data plane this ADR protects.
- [ADR-0016 — Micropayments](0016-micropayments.md) / [ADR-0017 — Escrow and settlement](0017-escrow-and-settlement.md)
  — the settlement plane.
- [ADR-0004 — Validator management](0004-validator-management.md) — chain-side identity separation from providers.
- [../SPEC.md](../SPEC.md) Part VII §10, Part XIX; [../../SPEC-CANON.md](../../SPEC-CANON.md) §4, §10.

## Implementation status

**PROPOSED** — separation is canonical for v0.1.0 and enforced by design and review; no code,
fault-injection tests, or deployed network exist. Authorization TTL and cache parameters are
candidates pending simulation.

## References

- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
