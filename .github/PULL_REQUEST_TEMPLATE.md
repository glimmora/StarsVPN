# Pull request

## Summary

What does this change do, and why? Two to six sentences, engineering-grade
tone, no marketing claims (see `SPEC-CANON.md` §1).

## Type of change

- [ ] New feature (non-breaking change that adds functionality)
- [ ] Documentation change (`docs/` corpus or root Markdown)
- [ ] Bug fix (non-breaking change that fixes a defect)
- [ ] Other (refactor, tooling, CI, chore) — explain in Summary

## Master-spec references

Cite the sections that govern this change:

- `SPEC-CANON.md` section(s): for example §2, §5, §10, §12, §13
- `docs/SPEC.md` part(s)/section(s): for example Part XXI §47
- ADR: `docs/adr/` — required for any architectural change; list the relevant
  ADR number, or state that this change is not architectural

## Breaking changes

Does this change break an interface, on-chain behavior, wire format, or
documented API? If yes: describe the impact and the migration path. If no:
write "None".

## Checklist

- [ ] Documentation follows the `SPEC-CANON.md` §12 standard (mandatory for every `docs/` change: purpose, scope, background, design, dependencies, security assumptions, limitations, test requirements, status, related documents, references).
- [ ] An ADR exists in `docs/adr/` for any architectural decision introduced or revised by this change.
- [ ] Tests added or updated (contracts: Foundry tests under `contracts/test/`; node: Rust tests in `node/crates/`; documentation-only changes: not applicable — say so explicitly).
- [ ] No secrets, API tokens, private keys, or credential-like strings anywhere in this change.
- [ ] No placeholder junk: no `TODO`, `FIXME`, `TBD`, `lorem` or stub markers; unknowns are written as explicit open questions with candidate values.
- [ ] Honest status labels used per `SPEC-CANON.md` §0 (`IMPLEMENTED`, `PARTIALLY IMPLEMENTED`, `PROPOSED`, `EXPERIMENTAL`, `UPSTREAM DEPENDENCY`, `RESEARCH REQUIRED`, `BLOCKED`, `DEPRECATED`); never implying code is audited or deployed when it is not.
- [ ] Cross-references use relative Markdown links; Mermaid for diagrams where it adds value; English only; UTF-8.
- [ ] CI is green (contracts, node, docs, security) or every failure is explained in this PR.
