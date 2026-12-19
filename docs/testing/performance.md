# Performance — Benchmark Plan, Candidate Targets, Load Tests, Reporting Standards

**Status:** PROPOSED (no benchmark has been run; no number below is a measurement) · **Spec:** [../SPEC.md](../SPEC.md) §51 (never fabricate benchmarks) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §0

## 1. Purpose

Define the performance-testing methodology: what will be measured (crypto primitives, handshake
latency, per-packet overhead), how load tests are designed, which throughput targets are
**candidates**, how storage growth and RPC performance are assessed, and the reporting standards
every benchmark publication must follow. No performance figure in the StarsVPN corpus is measured;
per spec §51, fabricating results or benchmarks is forbidden.

## 2. Scope

Node software, clients, chain infrastructure, and settlement gas. Functional correctness is the
sibling files' scope; anonymity effects of padding are
[anonymity-testing.md](anonymity-testing.md); capacity policy context is
[../nodes/capacity.md](../nodes/capacity.md).

## 3. Background & research

The v1 suite's cost profile is shaped by KEM economics: ML-KEM-768 encapsulations are
kilobyte-scale, which drove the circuit-setup-once, symmetric-onion-layers-per-packet design
(ADR-0011/0012). Candidate parameters (rekey interval, replay-window size) directly affect
measured overhead, so benchmark results are reported **per parameter version**
([../cryptography/cryptographic-agility.md](../cryptography/cryptographic-agility.md)). Gas costs
are measured on the pinned Subnet-EVM release only ([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)).

## 4. Design

### 4.1 Benchmark plan (to be measured — nothing exists yet)

| Area | Measurement |
|---|---|
| Crypto primitives | ML-KEM-768 keygen/encaps/decaps; ML-DSA-65 sign/verify; hybrid X25519+ML-KEM-768 transcript combination; ChaCha20-Poly1305 and AES-256-GCM per-packet cost; HKDF-SHA-256 rekey chains (library-level and wrapper-level) |
| Handshake latency | per-hop setup time and full 3-hop circuit establishment, cold and warm, with and without escrow funding |
| Per-packet overhead | onion layer encode/decode per hop, replay-window update, and end-to-end goodput vs raw relay capacity |
| Client costs | voucher sign interval cost; PQ-required handshake on low-power devices per platform |
| Settlement gas | escrow lock/refund; maximal settlement batch submit/execute/finalize; pause/unpause paths — recorded per [../contracts/security.md](../contracts/security.md) §4.6 |

### 4.2 Throughput targets (candidates — targets, never claims)

| Metric | Candidate target |
|---|---|
| Aggregate node forwarding throughput | ≥ 1 Gbps per node on reference hardware (candidate) |
| Per-circuit goodput | ≥ 500 Mbps through a 3-hop circuit on reference hardware (candidate) |
| Full 3-hop PQ circuit setup | ≤ 1 s (candidate) |
| Rekey visibility | no user-observable stall (candidate) |

Candidate targets are ratified or revised only **after** first baseline measurements; until then
they are engineering goals with zero evidentiary weight ([../GLOSSARY.md](../GLOSSARY.md)).

### 4.3 Load test design

- **Concurrent circuits:** ramp tests to the per-node circuit limit with live escrow funding on the
  devnet; record setup success, memory, and CPU curves; the failure mode at the limit must be
  refuse-new-circuits, never degrade existing circuits.
- **Provider capacity claims:** declared capacity in the registry
  ([../nodes/capacity.md](../nodes/capacity.md)) is load-tested per node before the claim is
  trusted by route selection; over-claiming that fails the load test suspends eligibility.
- **Soak:** sustained multi-hour runs at candidate 70% of measured peak, watching for leaks
  (memory, replay-window state, fd), rekey chains, and settlement batches under load.

### 4.4 Storage growth and RPC performance

- **Chain state:** measure state growth per settled batch and per event pattern across the
  candidate vesting schedule; compare against archival/pruning configurations of the pinned
  release ([../blockchain/subnet-evm.md](../blockchain/subnet-evm.md)).
- **Node storage:** disk growth per node role under soak ([../nodes/operations.md](../nodes/operations.md)).
- **RPC:** query latency and throughput on archival nodes under concurrent client load
  ([../api/rpc.md](../api/rpc.md)); Foundry fork endpoints re-measured for CI stability.

### 4.5 Reporting standards (mandatory for every published number)

1. Environment: hardware, OS, versions, pinned release triplet, candidate parameters in force.
2. Method: repetitions, warm-up policy, and percentile reporting — p50/p95/p99, never averages
   alone; variance shown.
3. Raw data published alongside summaries; no cherry-picking, no post-hoc metric substitution.
4. Comparisons label both sides and their hardware — figures are never marketing-name
   comparisons.
5. Regression tracking: performance-impacting PRs cite prior baselines; target violations file
   issues, they are never silently re-baselined.
6. Estimates are labeled estimates; measurements cite their run artifacts (spec §51 rule).

## 5. Dependencies

Implementations under test (skeletons today); the [vpn-testing.md](vpn-testing.md) lab; the
[blockchain-testing.md](blockchain-testing.md) devnet; pinned releases for all gas measurements;
ML-DSA verification gas recorded as estimates until the official release exists
([quill-testing.md](quill-testing.md) §4.2).

## 6. Security assumptions

Benchmark fixtures use test-only keys; load-test networks are isolated; results from any
non-isolated environment are never published as project benchmarks.

## 7. Limitations

Lab hardware ≠ production diversity; crypto costs vary strongly by CPU and platform, so
cross-platform figures must be measured per platform rather than extrapolated; economic candidates
may change workload shapes. **No benchmark exists** — any performance number attributed to
StarsVPN today would be fabricated.

## 8. Test requirements

Self-referential: §4.1–§4.5 define the mandatory measurements and the reporting gate; M4/M5 exit
reviews consume the recorded results ([../ROADMAP.md](../ROADMAP.md)).

## 9. Implementation status

**PROPOSED** — methodology and candidate targets defined; zero benchmarks have been run.

## 10. Related documents

- [vpn-testing.md](vpn-testing.md) · [anonymity-testing.md](anonymity-testing.md) · [blockchain-testing.md](blockchain-testing.md) · [validator-testing.md](validator-testing.md) · [quill-testing.md](quill-testing.md) · [recovery.md](recovery.md)
- [../cryptography/overview.md](../cryptography/overview.md) · [../cryptography/hybrid-key-exchange.md](../cryptography/hybrid-key-exchange.md) · [../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md) · [../nodes/capacity.md](../nodes/capacity.md) · [../api/rpc.md](../api/rpc.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) · [../adr/0012-sphinx-vs-outfox.md](../adr/0012-sphinx-vs-outfox.md)

## 11. References

- WireGuard (performance reference context) — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Sphinx packet format — https://arxiv.org/abs/2312.08028
