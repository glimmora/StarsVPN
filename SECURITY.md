# Security Policy

**Status: PROPOSED** — this policy governs a pre-alpha repository (v0.1.0). No StarsVPN code is
deployed to any network, no audit has occurred, and all code is experimental. See
[SPEC-CANON.md](SPEC-CANON.md) §0 for the project-wide status vocabulary.

## Purpose and scope

This document defines how to report security issues for the StarsVPN repository
(`github.com/glimmora/StarsVPN`), what is in scope, and how reports are handled. It covers all
repository content: Solidity contracts (`contracts/`), Rust node software (`node/`), the designs
described anywhere under `docs/`, CI configuration (`.github/`), and the future platform clients
(`clients/`).

Because nothing is deployed, most reports will concern design weaknesses or defects in skeleton
code. Design-level findings that describe a concrete attack path are treated as security reports,
not as ordinary feature issues.

## Supported versions

None. There are no released, deployed versions. All code is pre-alpha and experimental; fixes
land on `main` only.

## Reporting a vulnerability

Report privately via GitHub security advisories:

**https://github.com/glimmora/StarsVPN/security/advisories/new**

Please include:

- the affected component and file path(s) (for example `contracts/src/` or `node/` crate paths);
- a description of the issue and the concrete attack path or impact;
- reproduction steps, a proof of concept, or test inputs — shared only through the private
  advisory, never in public;
- your assessment of severity and any remediation ideas;
- how you would like to be credited (optional).

Candidate response targets — the project has no operations team yet, so these are candidate
commitments, not promises:

| Step | Candidate target |
|---|---|
| Acknowledgment of the report | within 7 days |
| Initial triage and severity assignment | within 14 days |
| Status updates while a report is open | every 14 days |
| Fix or documented mitigation for critical/high findings in maintained components | within 90 days |

## Rules — read before reporting

- Never open a public issue, pull request, or discussion describing a vulnerability, exploit, or
  proof of concept. Use the private advisory.
- Never post API tokens, private keys, mnemonics, signed messages, or credential-like strings
  anywhere in this repository, including inside reports. If you find a secret that was committed
  by mistake, report it immediately through the advisory.
- Do not test against third-party infrastructure, and do not look for a StarsVPN network to
  probe — none is deployed. Analysis of published code and designs is the only research surface
  that exists today.
- Do not attempt to social-engineer maintainers or users; such activity is out of scope and is
  not treated as good-faith research.

## Out of scope

- Volumetric denial of service, spam, or resource exhaustion against any host.
- Social engineering, phishing, or physical attacks.
- Missing "best-practice" hygiene items (naming, comments, style) with no demonstrable security
  impact.
- Issues that require already-compromised credentials or full control of a machine.
- Generic quantum-era claims (for example, "a future quantum computer breaks ECDSA") without a
  concrete attack path against a specific StarsVPN component. Quantum-relevant design discussion
  belongs in regular issues and ADRs ([docs/adr/README.md](docs/adr/README.md)) — and note that
  the project already treats classical ECDSA as quantum-vulnerable by design
  ([docs/quill/overview.md](docs/quill/overview.md)).
- Vulnerabilities in upstream dependencies (AvalancheGo, Subnet-EVM, libevm, Foundry, Rust
  crates, Safe). Report those upstream through their own channels, and notify us via the private
  advisory so we can track exposure.
- Defects in the verbatim master specification ([docs/SPEC.md](docs/SPEC.md)), which is preserved
  as-is; the interpretive design documents under `docs/` are in scope instead.

## Safe-harbor statement for security research

Good-faith security research is a service to this project. We will not support legal action
against a researcher who:

- works only with their own local environment and the published repository content;
- avoids privacy violations, destruction of data, and degradation of any service (none is
  deployed today);
- stops and reports immediately if they encounter real user data or live secrets — none should
  exist, and none is ever authorized to be committed;
- gives us a reasonable opportunity to remediate before any public disclosure.

We prefer coordinated disclosure: advisories are published after a fix or an explicit decision not
to fix, with credit to the reporter unless anonymity is requested.

## Secret-handling policy

Secrets are never committed (see `.gitignore` and SPEC-CANON §10). CI runs secret scanning
(gitleaks). Any committed secret must be treated as compromised, reported through the advisory,
and rotated — removal in a later commit does not undo exposure.

## Implementation status

- Security policy: PROPOSED (in force from v0.1.0; response targets are candidate).
- Secret scanning in CI: configured under `.github/`.
- Deployed attack surface: none — nothing is deployed, audited, or benchmarked.

## Related documents

- [SPEC-CANON.md](SPEC-CANON.md) — status vocabulary (§0), security controls (§10)
- [docs/security/overview.md](docs/security/overview.md) — security documentation index
- [docs/security/threat-model.md](docs/security/threat-model.md) — canonical threat model
- [docs/security/incident-response.md](docs/security/incident-response.md) — incident process
- [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md) — contribution rules, including the no-secrets rule

## References

- Subnet-EVM (upstream repository where the ML-DSA precompile dependency is tracked):
  https://github.com/ava-labs/subnet-evm
- ML-DSA EVM precompile research (ava-labs/libevm PR #329):
  https://github.com/ava-labs/libevm/pull/329
- NIST Post-Quantum Cryptography project:
  https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
