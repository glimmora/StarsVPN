# Roadmap

## Purpose

This roadmap maps the sixteen mandatory development phases of the master specification
([SPEC.md](SPEC.md), Part XXII) into six milestones, M0–M5, with explicit exit criteria. It
exists to keep progress reporting honest: a milestone is complete only when its exit criteria are
met — **never merely because skeletons, interfaces, or documents exist** (master-spec §52).

## Scope

All StarsVPN work: chain, token, contracts, VPN network, payments, clients, testing,
documentation, and launch preparation. Milestone status below (delivered / next) describes
process progress; component status always uses the eight-label vocabulary of
[SPEC-CANON.md §0](../SPEC-CANON.md).

## Background

The master specification defines 16 mandatory phases (Part XXII) and forbids marking features
complete on the basis of interface skeletons (Part XXII, §52; Part XXV). The v0.1.0 repository
state covers Phases 1–3 as a design corpus (see [CHANGELOG.md](CHANGELOG.md)). Most components
are `PROPOSED`; the Quill ML-DSA precompile is an `UPSTREAM DEPENDENCY`.

> **Current status**
>
> - **M0 — Foundation: delivered** in v0.1.0 (2026-12-19), as a design corpus plus skeleton code.
>   No network is deployed; no audit has occurred; no benchmark has been run.
> - **Next: M1 — Chain & STV** (Phases 4–5). Candidate target window: **2027-H1** (an estimate,
>   not a commitment).

```mermaid
flowchart LR
  M0["M0 Foundation<br/>Phases 1-3 · delivered v0.1.0"] --> M1["M1 Chain &amp; STV<br/>Phases 4-5 · next"]
  M1 --> M2["M2 PQ accounts &amp; contracts<br/>Phases 6-7"]
  M2 --> M3["M3 VPN network<br/>Phases 8-11"]
  M3 --> M4["M4 Clients &amp; testing<br/>Phases 12-13"]
  M4 --> M5["M5 Hardening &amp; launch prep<br/>Phases 14-16"]
```

## M0 — Foundation (Phases 1–3) — DELIVERED in v0.1.0

- **Phase 1 — repository audit.** Baseline inventory of the pre-existing repository produced; the
  master spec preserved verbatim; prior content classified; no deployed components found.
- **Phase 2 — research.** Study corpus across Avalanche L1/ACP-77/ACP-99, Quill, VPN0, Sphinx,
  Loopix, Outfox, Tor, WireGuard, NIST PQC (FIPS 203/204/205), and ZK systems, synthesized in
  [research/comparative-analysis.md](research/comparative-analysis.md) with open questions
  recorded in [research/research-gaps.md](research/research-gaps.md).
- **Phase 3 — architecture.** Canonical three-plane architecture, security boundaries, threat
  models, and the twenty mandatory ADRs ([adr/README.md](adr/README.md)); documentation corpus
  across 19 directories ([README.md](README.md)); Foundry and Rust skeletons under CI.

**Exit criteria (met):** design corpus complete (verbatim master spec, canonical parameters,
ADR-0000–0020, 19-directory docs tree); CI green on skeleton code; honest status labels in force
everywhere.

**Honesty note:** M0 delivery means the *design work* of Phases 1–3 exists. It does not make any
feature `IMPLEMENTED`; the skeletons remain `PROPOSED` scaffolding with no protocol logic.

## M1 — Chain & STV (Phases 4–5) — NEXT

**Scope:** implement and validate the sovereign L1, Subnet-EVM, genesis, RPC, and validator
management (Phase 4); native coin configuration, supply rules, gas, staking integration, and
tokenomics (Phase 5). Candidate target window: **2027-H1** (estimate).

**Exit criteria — all of:**

- A reproducible, validated genesis: candidate chain ID (42661) finalized before any public
  deployment; allocations sum to **21,000,000 STV exactly** (supply invariant test enforced in
  CI); no minting precompile enabled; STV-denominated gas configuration per
  [blockchain/gas-and-fees.md](blockchain/gas-and-fees.md).
- The L1 runs on a local development network (AvalancheGo + Subnet-EVM) with standard JSON-RPC.
- The ACP-99 `ValidatorManager` deploys and two-phase registration/removal round-trips with the
  P-Chain via Warp on the development network; the validator-set manager is selected against the
  actual upstream interface — per the [ADR-0005](adr/0005-native-staking-manager.md) conflict
  resolution (2026-12-25), v0.1.0 ships the upstream `PoAValidatorManager` with the transfer-based
  `ValidatorRewardsDistributor`; `NativeTokenStakingManager` stays the mainnet candidate, blocked
  on a non-minting reward path.
- Tokenomics parameters finalized through the required simulation work (SPEC-CANON §7) and
  recorded via accepted ADR updates.
- CI includes genesis and blockchain tests ([testing/blockchain-testing.md](testing/blockchain-testing.md));
  `docs/blockchain/` and `docs/validators/` move from `PROPOSED` to dev-network status labels
  honestly.

**Explicitly not required for exit:** any public deployment, any Fuji deployment, any audit.

## M2 — PQ accounts & contracts (Phases 6–7)

**Scope:** Quill and PQ wallet according to **actual upstream support** (Phase 6); the full
contract system (Phase 7).

**Exit criteria:**

- ERC-1271 adapter verified against Safe-compatible accounts; wallet tiers (`CLASSICAL`,
  `HYBRID`, `POST-QUANTUM SMART ACCOUNT`) implemented with honest, always-visible labels
  (SPEC-CANON §3).
- If the official ML-DSA precompile has not shipped in Subnet-EVM/libevm: the PQ smart-account
  mode stays `UPSTREAM DEPENDENCY`/`BLOCKED` with upgrade-ready adapters merged and tested. M2
  may close **without** claiming Quill is active — and never by deploying an unaudited
  experimental fork.
- Contract suite implemented with unit, fuzz, and invariant tests (supply invariant included):
  provider registry, provider staking, marketplace, pricing, escrow, vouchers, accounting,
  settlement, rewards, disputes, treasury, governance; every administrative operation explicitly
  authorized and covered by tests.
- No mainnet deployment occurs in M2.

## M3 — VPN network (Phases 8–11)

**Scope:** VPN nodes (Phase 8); privacy and ZK (Phase 9); PQ VPN transport (Phase 10); payments
(Phase 11).

**Exit criteria:**

- Entry/middle/exit node software runs; default 3-hop circuits established with hybrid
  X25519 + ML-KEM-768 handshake, ML-DSA-65 node identity, per-hop ChaCha20-Poly1305 with replay
  windows and periodic rekeying ([cryptography/overview.md](cryptography/overview.md)).
- Packet forwarding requires **no per-packet blockchain RPC** and stores no VPN activity on-chain
  (verified by test).
- ZK features implemented only per [ADR-0014](adr/0014-vpn0-zk-authorization.md) and
  [ADR-0015](adr/0015-zk-proof-system.md), each documenting system, trusted setup, circuit,
  public inputs, costs, and quantum-resistance status; STARK-family preference respected.
- Payment flow (quote → escrow lock → circuit → measured usage → signed receipts → off-chain
  accounting → idempotent batch settlement → refunds/disputes) implemented and tested end to end
  against the development network, including client-fraud and provider-fraud paths
  ([testing/payment-testing.md](testing/payment-testing.md)).
- Node failure, route recovery, and rekeying tested; all anonymity claims keep the
  global-passive-adversary caveat (SPEC-CANON §6).

## M4 — Clients & testing (Phases 12–13)

**Scope:** Android, Windows, Linux, iOS clients (Phase 12); the full test program (Phase 13).

**Exit criteria:**

- All four clients establish tunnels over the one shared client protocol
  ([clients/client-protocol.md](clients/client-protocol.md)); DNS and IPv4/IPv6 leak protection
  and the kill switch are verified per platform ([testing/vpn-testing.md](testing/vpn-testing.md)).
- The master-spec test matrix (blockchain, Quill, VPN, payments — SPEC Parts XXI §48–51) is
  executed and results published honestly, including failures; PQC interoperability verified
  cross-platform ([testing/pqc-interoperability.md](testing/pqc-interoperability.md)).
- Anonymity evaluation performed under [testing/anonymity-testing.md](testing/anonymity-testing.md)
  without claiming guarantees beyond what is measured.

## M5 — Hardening & launch preparation (Phases 14–16)

**Scope:** complete documentation (Phase 14); Fuji testnet deployment and verification
(Phase 15); mainnet readiness report (Phase 16).

**Exit criteria:**

- Documentation corpus complete, link-validated, and consistent with the implemented system.
- Fuji testnet (or the staging-network posture defined by governance) runs the integrated
  ecosystem end to end: chain, contracts, nodes, payments, clients, and recovery procedures.
- Mainnet readiness report delivered covering security (audit status and remediations),
  economics (simulation-backed tokenomics), infrastructure, and operations, with an explicit
  go/no-go decision under the multisig + timelock launch posture (SPEC-CANON §10).
- **No mainnet launch without an external security review** of contracts and node software.

## Scheduling policy

Only M1 carries a candidate window (**2027-H1**, an estimate). Windows for M2–M5 are set at each
milestone's exit review, once actual velocity and upstream Quill timing are known; none is
committed today. Completion claims must cite evidence — passing CI, published test results, or
deployment records — never the mere existence of files, per master-spec §52 and §55.

## Implementation status

- M0: delivered in v0.1.0 as a design corpus (component status remains `PROPOSED`).
- M1: next; candidate window 2027-H1 (estimate).
- M2–M5: `PROPOSED`.
- Upstream dependency affecting M2: the Quill ML-DSA precompile
  (ava-labs/libevm PR #329) — tracked in
  [quill/upstream-compatibility.md](quill/upstream-compatibility.md).

## Related documents

- [SPEC.md](SPEC.md) — Part XXII (phases), Part XXIII (deployment safety), Part XXIV
  (acceptance criteria)
- [../SPEC-CANON.md](../SPEC-CANON.md) — §0 (status vocabulary), §7 (economics), §10 (launch
  posture)
- [CHANGELOG.md](CHANGELOG.md) — what has actually landed
- [adr/README.md](adr/README.md) — accepted decisions governing each milestone

## References

- Avalanche L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Validator manager documentation — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- ML-DSA EVM precompile research — https://github.com/ava-labs/libevm/pull/329
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
