# Consensus — Snowman on the StarsVPN L1

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2

## 1. Purpose

Describe the consensus of the StarsVPN L1 at the design level: the Avalanche Snowman consensus as
run by the pinned AvalancheGo release, its finality model (described honestly and generally), the
block-interval and gas-target configuration, the implications of operating a small validator set,
and the explicit non-inheritance of Primary Network security.

## 2. Scope

Consensus behavior and its operational consequences. Validator admission is
[validator-manager.md](validator-manager.md); fee mechanics that interact with block building are
[gas-and-fees.md](gas-and-fees.md); uptime and monitoring are [../validators/uptime.md](../validators/uptime.md).

## 3. Background & research

The StarsVPN L1 is an Avalanche L1 run by AvalancheGo with Subnet-EVM; its linear blockchain is
consensused by **Snowman**, the linear-chain instantiation of the Avalanche consensus family.
The Avalanche L1 documentation describes L1s as chains with their own validator sets securing
their own networks; nothing in the L1 model lends a sovereign chain the Primary Network's security
or its validator set. Because StarsVPN runs the upstream node implementation unmodified
([ADR-0002](../adr/0002-subnet-evm-selection.md)), the authoritative description of consensus
behavior is always the pinned AvalancheGo release and the official L1 documentation — this document
records the engineering understanding and its consequences, not a substitute specification.

## 4. Design

### 4.1 Snowman in brief

- Snowman is a **leaderless, proof-of-stake-weighted voting consensus**: validators repeatedly
  sample small subsets of the (stake-weighted) validator set and vote on competing blocks; when
  a decision accumulates an overwhelming majority, it becomes final for the node and, as the
  decision propagates, for the network.
- **High-throughput finality:** blocks finalize in the course of normal voting, on the order of
  network round-trips, rather than through long competing chains; the chain does not organize
  into probabilistic forks like proof-of-work. Once a block is finalized, successors are built on
  it; finalized history is not reorganized under normal operation.
- **Honest framing:** finality is the product of repeated quorum sampling driving the reversal
  probability to negligible levels, plus the honest-supermajority assumption below. StarsVPN
  documents finality as "fast and final in practice" and never as an unconditionally proven
  absolute. No specific finality-time figure is claimed until benchmarked on the pinned release
  (no benchmarks have been run, `SPEC-CANON.md` §0).
- If the honest-supermajority assumption fails (a large colluding weight), a consensus failure is
  possible in principle; that residual risk is governed by validator admission policy, stake
  weights, and churn limits ([validator-manager.md](validator-manager.md)).

### 4.2 Block interval and gas target

- The block production cadence and per-block execution capacity are **genesis-time configuration**
  on the pinned release, recorded in the reproducible artifacts. Candidate initial values
  (pending simulation, clearly not decisions): target block rate around 2 seconds, target block
  gas 8,000,000, block gas limit 15,000,000 ([gas-and-fees.md](gas-and-fees.md)). Exact
  configuration keys are read from the pinned Subnet-EVM release.
- Interval and gas-target choices trade settlement latency against per-block overhead; both are
  benchmarked on the pinned release before mainnet and may be adjusted through the genesis freeze
  or, later, only through coordinated network upgrades ([upgrades.md](upgrades.md)).

### 4.3 Implications of a small validator set

The L1 launches with a small validator set. Honest consequences:

1. **Byzantine tolerance is a supermajority assumption, not a count guarantee:** safety holds when
   an overwhelming majority of consensus weight is honest; a small set concentrates weight and
   makes collusion cheaper per adversary.
2. **Liveness depends on connected honest weight:** offline or partitioned validators reduce the
   reachable quorum; monitoring and uptime tracking ([../validators/uptime.md](../validators/uptime.md))
   are first-class operations, and penalties for validators never rest on raw uptime alone
   (`SPEC-CANON.md` §7: objective evidence plus an appeal process).
3. **Churn limits keep stability:** membership changes are bounded so consensus weight cannot be
   rewritten abruptly through the ValidatorManager ([validator-manager.md](validator-manager.md)).
4. **Admission is gated by stake:** the native-STV staking manager candidate backs validator
   admission with economic stake ([ADR-0005](../adr/0005-native-staking-manager.md)); the minimum
   stake is a candidate parameter set by governance after simulation.
5. **Mitigation direction:** grow and diversify the validator set over time (geography,
   ownership, infrastructure) — a progressive-decentralization goal, not a day-one property.

### 4.4 No inherited Primary Network security

The StarsVPN L1's consensus is run **only** by its own validator set. The Primary Network's
validators do not validate the L1, and the L1 does not inherit the Primary Network's stake
distribution, censorship resistance, or finality. Documentation and marketing claims must never
state or imply otherwise. The P-Chain's role is external coordination of validator registration
([p-chain.md](p-chain.md)) — it is not a security donor.

## 5. Dependencies

Pinned AvalancheGo release (consensus implementation); pinned Subnet-EVM release (block/execution
configuration); validator-set composition ([validator-manager.md](validator-manager.md)).

## 6. Security assumptions

- An overwhelming majority of the L1's consensus weight is honest and connected; this assumption
  is the load-bearing one and is weakest at genesis.
- The upstream Snowman implementation in the pinned AvalancheGo release is correct.
- Validator admission policy plus stake-backed registration keeps the weight distribution from
  being trivially captured.

## 7. Limitations

- No benchmark exists; no finality-time, throughput, or latency figure is claimed.
- Exact consensus parameters (sampling sizes, thresholds) are internal to the pinned upstream
  release and are not enumerated here — inventing them would violate the honesty rules.
- The small-set risk is real and only improves as the validator set grows.

## 8. Test requirements

Local multi-validator network boot on the pinned release; block-interval and gas-target
validation against the genesis configuration; node-offline drills (liveness behavior with a
reduced quorum); membership-churn drills under the ValidatorManager's churn limits; finality
observation harness on staging recording observed finalization depth/times (benchmarks, not
claims).

## 9. Implementation status

**PROPOSED** — the L1 and its consensus are designed, not deployed; no network exists, no
consensus parameters have been exercised on any StarsVPN chain, and no benchmarks have been run.

## 10. Related documents

- [overview.md](overview.md) · [gas-and-fees.md](gas-and-fees.md) · [validator-manager.md](validator-manager.md) ·
  [subnet-evm.md](subnet-evm.md) · [upgrades.md](upgrades.md)
- [../validators/overview.md](../validators/overview.md) · [../validators/uptime.md](../validators/uptime.md) ·
  [../validators/monitoring.md](../validators/monitoring.md)
- [../security/blockchain-security.md](../security/blockchain-security.md)
- [ADR-0001 — Sovereign Avalanche L1 selection](../adr/0001-avalanche-l1-selection.md) ·
  [ADR-0002 — Subnet-EVM selection](../adr/0002-subnet-evm-selection.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2 · [../SPEC.md](../SPEC.md) Part II

## 11. References

- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
