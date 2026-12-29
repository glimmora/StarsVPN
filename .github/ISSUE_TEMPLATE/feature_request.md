# Feature request

## Problem

What user, provider, validator, or protocol need is unmet today? State the
concrete problem, not the solution.

## Proposed solution

What should be built or changed? Keep it concrete and engineering-grade; label
any numbers as candidate values (see `SPEC-CANON.md` §0 on honest labels).

## Master-spec reference

Which master-spec section covers this feature? Cite `docs/SPEC.md`
part/section or `SPEC-CANON.md` §. Every feature must trace to the master
spec; if it is not covered there yet, say so explicitly — that is itself a
finding to resolve in this issue.

## ADR

Does this change an architectural decision (consensus, cryptography suite,
routing, payments, client architecture, chain topology)? If yes, name the ADR
that must be written first (template: `docs/adr/0000-adr-template.md`). If no,
state "Not architectural".

## Status vocabulary

Assign one status from `SPEC-CANON.md` §0 to the requested feature
(`PROPOSED` unless it already exists in this repository). Never label
something `IMPLEMENTED` unless the code is present and tested; never label
SNARK-based features post-quantum (see `SPEC-CANON.md` §8).
