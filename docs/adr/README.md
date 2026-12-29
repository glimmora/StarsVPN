# StarsVPN — Architecture Decision Record (ADR) Index

**Status:** Accepted, canonical for v0.1.0 · **Date:** 2026-12-19

## Purpose

This file indexes the StarsVPN ADR series and defines the process by which an ADR becomes
canonical. ADRs are the only documents that can supersede parameters in
[`../../SPEC-CANON.md`](../../SPEC-CANON.md). They record *why* each architectural choice was
made, which alternatives were rejected, and what the consequences are.

## Scope

ADR series 0000–0020, the 20 mandatory decisions required by the master specification
([`../SPEC.md`](../SPEC.md), Part XVIII §44). ADRs 0000–0020 are all written and accepted.
Nothing in this directory describes deployed, audited, or benchmarked software; see
`SPEC-CANON.md` §0 for the honest stage status.

## ADR index

| ADR | Title | Status |
|-----|-------|--------|
| [0000](0000-adr-template.md) | ADR template and authoring rules | Accepted (process, canonical for v0.1.0) |
| [0001](0001-avalanche-l1-selection.md) | Sovereign Avalanche L1 selection | Accepted, canonical for v0.1.0 · PROPOSED |
| [0002](0002-subnet-evm-selection.md) | Subnet-EVM as the only execution VM | Accepted, canonical for v0.1.0 · PROPOSED |
| [0003](0003-native-stv-architecture.md) | Native STV coin architecture | Accepted, canonical for v0.1.0 · PROPOSED |
| [0004](0004-validator-management.md) | Validator management (ACP-99, two-phase, Warp) | Accepted, canonical for v0.1.0 · PROPOSED |
| [0005](0005-native-staking-manager.md) | Native STV validator staking manager | Accepted, canonical for v0.1.0 · PROPOSED / UPSTREAM DEPENDENCY |
| [0006](0006-provider-staking.md) | VPN provider stake tiers and penalties | Accepted, canonical for v0.1.0 · PROPOSED (candidate parameters) |
| [0007](0007-quill-integration.md) | Quill post-quantum smart-account integration | Accepted, canonical for v0.1.0 · UPSTREAM DEPENDENCY |
| [0008](0008-evm-wallet-compatibility.md) | EVM wallet compatibility and security tiers | Accepted, canonical for v0.1.0 · PROPOSED |
| [0009](0009-pq-wallet-migration.md) | Post-quantum wallet migration | Accepted, canonical for v0.1.0 · PROPOSED |
| [0010](0010-vpn-transport.md) | VPN transport: onion-encrypted tunnels | Accepted, canonical for v0.1.0 · PROPOSED |
| [0011](0011-onion-routing.md) | Onion routing (circuit-setup KEM, symmetric per-packet layers) | Accepted, canonical for v0.1.0 · PROPOSED |
| [0012](0012-sphinx-vs-outfox.md) | Sphinx versus Outfox packet design | Accepted, canonical for v0.1.0 · PROPOSED |
| [0013](0013-loopix-high-anonymity-mode.md) | Loopix-inspired HIGH_ANONYMITY mode | Accepted, canonical for v0.1.0 · PROPOSED |
| [0014](0014-vpn0-zk-authorization.md) | VPN0-inspired ZK access authorization (optional, deferred) | Accepted, canonical for v0.1.0 · PROPOSED |
| [0015](0015-zk-proof-system.md) | ZK proof-system direction (STARK-family preferred) | Accepted, canonical for v0.1.0 · RESEARCH REQUIRED |
| [0016](0016-micropayments.md) | Micropayments: signed vouchers + batch settlement | Accepted, canonical for v0.1.0 · PROPOSED |
| [0017](0017-escrow-and-settlement.md) | Escrow, off-chain accounting, batch settlement | Accepted, canonical for v0.1.0 · PROPOSED |
| [0018](0018-cryptographic-agility.md) | Cryptographic agility (suite registry, downgrade policy) | Accepted, canonical for v0.1.0 · PROPOSED |
| [0019](0019-blockchain-vpn-separation.md) | Blockchain/VPN plane separation | Accepted, canonical for v0.1.0 · PROPOSED |
| [0020](0020-client-architecture.md) | Client architecture (native stacks, one shared protocol) | Accepted, canonical for v0.1.0 · PROPOSED |

ADR statuses combine a *decision* status (Accepted / Proposed / Superseded / Deprecated) with the
*implementation* status vocabulary of `SPEC-CANON.md` §0 (`IMPLEMENTED`, `PARTIALLY IMPLEMENTED`,
`PROPOSED`, `EXPERIMENTAL`, `UPSTREAM DEPENDENCY`, `RESEARCH REQUIRED`, `BLOCKED`, `DEPRECATED`).
An Accepted ADR fixes the design; it never implies the feature is implemented, audited, or
deployed.

## ADR process

1. **Proposal.** Any contributor or build agent drafts an ADR following
   [0000-adr-template.md](0000-adr-template.md) exactly: Title, Status, Date, Problem,
   Requirements, Research, Alternatives considered, Decision, Security/Privacy/Performance/
   Economic consequences, Migration requirements, Rejected alternatives, Related ADRs/documents,
   Implementation status.
2. **Mandatory research.** The Research section must cite real sources from
   `SPEC-CANON.md` §14 with their real URLs. An ADR without verifiable research is rejected at
   review. Estimates must be labeled as estimates; no invented papers, results, or statistics.
3. **Coordinator review.** The coordinator checks consistency with the canonical architecture,
   other ADRs, shared interfaces, honest status labels, and the documentation standard
   (`SPEC-CANON.md` §12). Parallel agents must not introduce conflicting protocols, contract
   interfaces, or token assumptions.
4. **Decision.** The coordinator accepts the ADR (status `Accepted, canonical for v<N>`), or
   returns it for revision. Accepted ADRs are added to the index above.
5. **Governance ratification for parameter changes.** Any ADR that changes a canonical or
   candidate parameter (supply allocation, stake tiers, revenue split, chain ID, fee parameters,
   reward rates) additionally requires governance ratification under the launch posture defined
   in `SPEC-CANON.md` §10 (multisig + timelock), and economic parameters must be supported by
   simulation results before mainnet (`SPEC-CANON.md` §7).

## Supersession rules

1. `SPEC-CANON.md` wins over every other file until superseded by an Accepted ADR or an explicit
   governance decision.
2. An Accepted ADR supersedes `SPEC-CANON.md` and older documents *within its declared scope
   only*. Scope must be stated explicitly in the ADR.
3. A newer ADR supersedes an older one by adding a `Supersedes: ADR-NNNN` header line. The
   superseded ADR's Status becomes `Superseded by ADR-NNNN (YYYY-MM-DD)`. Superseded ADRs are
   never deleted or renumbered; they remain readable as historical records.
4. ADR numbers are allocated once and never reused.
5. No ADR may silently contradict another ADR, `SPEC-CANON.md`, or the master spec. Conflicts
   detected during coordinator review are resolved before acceptance.
6. `PROPOSED` or `Planned` ADRs have no superseding force; only `Accepted` ADRs do.

## Dependencies

- Source of truth for parameters: [`../../SPEC-CANON.md`](../../SPEC-CANON.md)
- Master specification: [`../SPEC.md`](../SPEC.md) (Part XVIII §44 lists the 20 mandatory ADR
  topics; Part XIX §45 defines agent responsibilities)
- Documentation standard: `SPEC-CANON.md` §12 · Build-agent rules: `SPEC-CANON.md` §13

## Limitations

- ADRs 0001–0010 and 0011–0020 were authored by separate fleet agents during the same Foundation
  stage; this index records their titles and statuses as accepted by the coordinator. All ADR
  topics follow the mandatory list of `../SPEC.md` §44; every entry is now written.
- `SPEC-CANON.md` §5 cites ADR-0011 and ADR-0012 for onion-layer and packet-format decisions;
  both are written and accepted.
- All economic numbers inside ADRs 0001–0010 are candidate parameters pending simulation and
  governance ratification.

## Implementation status

- ADRs 0001–0020: written, Accepted (canonical for v0.1.0); the *features they describe* are
  `PROPOSED`, `RESEARCH REQUIRED`, or `UPSTREAM DEPENDENCY` per `SPEC-CANON.md` §0 — nothing is
  implemented, audited, or deployed.

## Related documents

- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) — canonical parameters
- [`../SPEC.md`](../SPEC.md) — master engineering specification
