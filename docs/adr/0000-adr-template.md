# ADR-NNNN: <short, imperative title>

**Status:** <Accepted, canonical for v0.1.0 · Proposed · Superseded by ADR-NNNN>
**Date:** <YYYY-MM-DD>
**Supersedes:** <ADR-NNNN, or "none">

## Problem

One paragraph: the decision this ADR must make, why it must be made now, and what breaks if it
is deferred. State the scope this ADR covers (it may later supersede `SPEC-CANON.md` only within
this scope).

## Requirements

Bullet list: hard constraints the solution must satisfy (from `SPEC-CANON.md` and the master
spec), plus measurable acceptance criteria. Distinguish mandatory constraints from preferences.

## Research

Summarize the investigation behind the decision. Every ADR must cite real sources from
`SPEC-CANON.md` §14 with their real URLs; estimates must be labeled as estimates; never invent
papers, results, or statistics. End this section with a references list.

### References

- <Source name> — <URL>

## Alternatives considered

Each serious alternative with its honest evaluation: strengths, weaknesses, and why it was not
chosen. Alternatives that are plausible enough to revisit later belong here with the conditions
that would reopen them.

## Decision

The decision, stated precisely and unambiguously, including exact parameter values (label
candidate parameters as *candidate*). If parts of the decision are contingent on upstream
interfaces or future research, say so explicitly and list the open questions with candidate
values.

## Security consequences

How the decision changes the security posture, attack surface, trust assumptions, and residual
risks. Be honest about what it does not fix.

## Privacy consequences

Effects on user privacy, on-chain data exposure, metadata, and anonymity claims. Never claim
absolute anonymity; multi-hop VPN does not guarantee anonymity against a global passive
adversary.

## Performance consequences

Effects on throughput, latency, gas cost, bandwidth, and client/node resource use. Do not
fabricate performance figures; label all numbers as estimates until benchmarked.

## Economic consequences

Effects on STV supply, staking, incentives, fee flows, and capital requirements. Candidate
economic parameters must be flagged for simulation and governance ratification before mainnet.

## Migration requirements

What must be true to move from the current state to the decided state: genesis-level fixes,
network upgrades, data or asset migration, authorization requirements. Include the testing
requirements that gate deployment.

### Test requirements

Bullet list: the concrete tests that must pass before the decision's subject is considered
implemented (unit, invariant, integration, staging-network, cross-platform interop as
applicable). Tests must reference real, runnable artifacts — not aspirations.

## Rejected alternatives

The final rejection list: each alternative, the decisive reason, and whether it is rejected
outright or only deferred. Keep distinct from "Alternatives considered" by recording the
*decision-level* rationale here.

## Related ADRs / documents

Relative Markdown links to related ADRs, `../../SPEC-CANON.md`, `../SPEC.md`, and supporting
documents under `docs/`.

## Implementation status

Exactly one label from `SPEC-CANON.md` §0 — `IMPLEMENTED`, `PARTIALLY IMPLEMENTED`, `PROPOSED`,
`EXPERIMENTAL`, `UPSTREAM DEPENDENCY`, `RESEARCH REQUIRED`, `BLOCKED`, or `DEPRECATED` — followed
by one honest sentence. Never imply code exists, is audited, or is deployed when it is not.

---

*Authoring rules (coordinator-enforced): follow this template exactly; keep the required sections
in order; cite only real sources from `SPEC-CANON.md` §14; no placeholder junk — unknowns become
explicit "Open questions" with candidate values; English only; UTF-8 Markdown.*
