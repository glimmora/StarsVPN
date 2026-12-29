# Capacity Advertisement and Measurement

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §6

## 1. Purpose

Define what providers declare as capacity, how those declarations relate to what the network
can actually measure over time, the honesty policy for over-advertising, and how congestion is
signaled to route selection.

## 2. Scope

Capacity declaration and its consequences. Registration mechanics are
[provider-registration.md](provider-registration.md); stake tiers gating advertisement headroom
are [provider-staking.md](provider-staking.md); route selection consuming capacity is
[../routing/route-selection.md](../routing/route-selection.md) (design corpus).

## 3. Background & research

Master spec §11 lists capacity advertisement, bandwidth measurement, health monitoring, and
reputation as provider-facing requirements, and §36 forbids fabricated performance figures.
Tor's experience with relay bandwidth authorities motivates caution: self-reported bandwidth is
gamed unless measured. StarsVPN v1 deliberately does **not** run a bandwidth-verification oracle;
it earns confidence the slow way — from settlement history of actually served circuits — and
labels declared capacity as declared.

## 4. Design

### 4.1 What providers declare

Signed announcements carry: **bandwidth** (declared up/down), **concurrent-session headroom**
relative to the node's resource profile (`LIGHT` / `STANDARD` / `HIGH-CAPACITY`,
[operations.md](operations.md) §4.2), and the stake-tier headroom that gates the advertisement.
The directory aggregates and rate-limits updates (candidate cadence; updates are signed with the
ML-DSA-65 identity key).

### 4.2 How capacity is verified over time

- **No instant verification:** a new provider's numbers are accepted as *declarations*, and
  clients treat them accordingly (fresh providers get limited routing exposure until history
  accrues).
- **Reputation accrues from settlement history:** each served circuit ends in signed receipts
  and a settled batch ([settlement-plane.md](../architecture/settlement-plane.md)); sustained
  delivery of declared service at declared volume is the only thing that turns a number into a
  reputation. **No fabricated numbers**: nothing in this design certifies a provider's peak
  bandwidth; the network measures *service quality*, not lab capacity.
- **Health aggregates:** heartbeats carry load figures; client-side probes at circuit setup
  measure setup latency and loss; both feed a health score that route selection uses
  ([../architecture/control-plane.md](../architecture/control-plane.md) §4.4). Health scoring
  influences routing only — it never slashes on its own ([provider-staking.md](provider-staking.md) §4.4).

### 4.3 Honesty policy (over-advertising)

Over-advertising is punished by the market mechanics it breaks, not by trust:

1. **Congestion shows up fast:** clients routed to a node that cannot deliver experience loss
   and latency; circuits rebuild away from it ([recovery.md](recovery.md) §4.2).
2. **Health scores degrade:** sustained delivery failure lowers routing weight, cutting
   selection frequency and therefore revenue.
3. **Escalation is evidence-based:** persistent, provable misadvertisement (capacity far
   beyond delivered service) enters the dispute process with objective evidence — signed
   receipts and protocol-level failure records — never with allegations
   ([ADR-0006](../adr/0006-provider-staking.md)).
4. **Tier gating bounds the lie:** advertisement headroom is capped by stake tier, so loudly
  over-advertising requires expensively staking up first.

### 4.4 Congestion signaling

- Providers heartbeat signed **load aggregates** (utilization vs. declared headroom) to the
  directory; snapshots expose them for route selection.
- Route selection **consumes capacity**: circuits are not routed onto nodes with exhausted
  headroom; near-capacity nodes get reduced selection weight.
- In-circuit degradation (persistent loss after selection) tears the circuit down; the client
  rebuilds on a fresh route — there is no onion-level retransmission
  ([data-plane.md](../architecture/data-plane.md) §4.5).
- Congestion signals are network-health data, not client or session data; they carry no
  endpoints, destinations, or per-circuit telemetry ([monitoring.md](monitoring.md) §4.4).

## 5. Dependencies

Signed announcements ([node-identity.md](node-identity.md)); the directory's rate-limiting;
receipts and batch settlement; stake-tier gating from the registry.

## 6. Security assumptions

Announcements are provider-signed and registry-gated; health aggregates cannot identify clients
(they are aggregate by construction); settlement history is tamper-evident through signed
receipts and idempotent settlement.

## 7. Limitations

Declared capacity is self-reported; v1 measures delivered service, not available headroom, so
short-term over-advertising is detected by congestion, not prevented. Load signals could be
under-reported to shed load or over-reported to attract selection — bounded by probes and by the
fact that revenue follows actual service. All update cadences are candidates.

## 8. Test requirements

Advertisement rate-limiting; over-advertised-node scenario (congestion → health degradation →
reduced selection); heartbeat tampering; capacity-exhausted routing exclusion; dispute-path test
for persistent misadvertisement with valid evidence
([../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/payment-testing.md](../testing/payment-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — no measurement
infrastructure exists; no performance figures have been claimed or benchmarked anywhere in this
corpus.

## 10. Related documents

- [overview.md](overview.md) · [discovery.md](discovery.md) · [provider-staking.md](provider-staking.md) ·
  [monitoring.md](monitoring.md) · [pricing.md](pricing.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Tor specifications (relay bandwidth measurement lessons) — https://spec.torproject.org/
- Loopix (provider capacity and load balancing context) — https://arxiv.org/abs/1703.00536
- VPN0 paper (service verification context) — https://arxiv.org/abs/1910.00159
- Avalanche L1s (registry gating context) — https://build.avax.network/docs/avalanche-l1s
