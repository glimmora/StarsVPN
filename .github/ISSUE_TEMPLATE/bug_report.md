# Bug report

> [!WARNING]
> Security vulnerabilities must NOT be reported here. Open a private security
> advisory instead: https://github.com/glimmora/StarsVPN/security/advisories/new
> — the full policy is in `SECURITY.md`. Security reports filed as public
> issues will be deleted.

## Description

A clear, specific description of the defect. Include repository paths where
possible (for example `contracts/src/`, a `node/crates/` crate, a `docs/`
file, or a CI workflow).

## Reproduction steps

1. Step one.
2. Step two.
3. Step three.

## Expected behavior

What should happen, citing the master-spec section that governs it
(`docs/SPEC.md` part/section or `SPEC-CANON.md` §).

## Actual behavior

What happens instead. Include exact error output, failing test names, or
mermaid/log excerpts where available.

## Environment

- Component: contracts / node / docs / CI / clients (planned)
- Commit or branch:
- OS / platform:
- Toolchain version (forge / cargo / other):

## Severity candidate

Pick one candidate severity and justify it in one sentence. Final severity is
triaged by maintainers; this is a candidate value, not a claim
(see `SPEC-CANON.md` §0 on honest labels).

- Critical: fund loss, broken STV supply invariant, or violation of a stated
  privacy guarantee
- High: core protocol malfunction, unusable feature
- Medium: incorrect behavior with a workaround
- Low: documentation inaccuracies, tooling friction, polish
