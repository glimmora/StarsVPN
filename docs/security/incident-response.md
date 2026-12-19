# Incident Response — Severity, Communication, Key Revocation, Emergency Pause, Post-Mortems

**Status:** PROPOSED (framework for a network that does not exist) · **Policy:** [../../SECURITY.md](../../SECURITY.md) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §10

## 1. Purpose

Define how StarsVPN would respond to security incidents: the severity ladder, who communicates
what and when, how the three critical key populations are revoked, how the governance-gated
emergency pause is invoked and scoped, what every post-mortem must contain, and how disclosure
aligns with the reporting policy in [../../SECURITY.md](../../SECURITY.md).

## 2. Scope

Security incidents affecting the L1, contracts, node software, clients, the directory, or
operational keys. Ordinary bugs without security impact follow
[../CONTRIBUTING.md](../CONTRIBUTING.md); privacy data-handling failures additionally follow
[privacy-audit.md](privacy-audit.md) §4.

## 3. Background & research

Nothing is deployed today, so this framework governs future operations and current repository
practice (design-level findings with a concrete attack path are already treated as security
reports per [../../SECURITY.md](../../SECURITY.md)). The emergency pause exists in the governance
design ([../tokenomics/governance.md](../tokenomics/governance.md) §4.3) with a deliberately
narrow scope; [../contracts/security.md](../contracts/security.md) §4.5 fixes what a pause halts
and what it never touches.

## 4. Design

### 4.1 Severity ladder (candidate — ratified before any network goes live)

| Severity | Definition (examples) | Candidate response |
|---|---|---|
| **S1 Critical** | Active exploitation of a fund-moving contract path; validator-set quorum compromise; release-signing or directory-signing key compromise; supply-invariant breach | Immediate containment (pause path if in scope, §4.4); all-hands; coordinated disclosure ASAP after containment |
| **S2 High** | Exploitable vulnerability in escrow/settlement/identity logic without active exploitation; wallet-standard flaw affecting custody; credible deanonymization of users via a design flaw | Containment plan within 24 h; fix prioritized; advisory drafted; upstream notification if dependency-owned |
| **S3 Medium** | Griefing vectors (dispute spam, eclipse-by-omission); leak-protection bypass on one platform; monitoring gaps that blind detection | Fix scheduled in the next release; regression test added |
| **S4 Low** | Hardening gaps, surface reductions, documentation-level security defects | Tracked as normal engineering work with security review |

Durations are **candidate commitments**, not promises — the project has no operations team yet
([../../SECURITY.md](../../SECURITY.md)).

### 4.2 Communication policy

- **Internal:** severity assigned by the security leads; one incident owner; a single written
  channel per incident; all evidence preserved out-of-band.
- **External:** coordinated disclosure — no detail published before a fix or an explicit
  no-fix decision; affected users notified with concrete actions when client action is required;
  credits to reporters unless anonymity is requested.
- **Never:** public issues/PRs describing live vulnerabilities (forbidden by
  [../../SECURITY.md](../../SECURITY.md)); speculative blame; unfixed-exploit bravado.
- **Upstream:** dependency vulnerabilities are reported upstream through their channels and
  tracked via the private advisory ([../../SECURITY.md](../../SECURITY.md) out-of-scope rules).

### 4.3 Key revocation paths

| Key population | Revocation path | Worst-case exposure |
|---|---|---|
| **Node identity (ML-DSA-65)** | Provider wallet updates the registry binding to the successor key, announces under it, withdraws the old entry; emergency path: registry suspension — the next directory snapshot drops the node, cached eligibility expires within one authorization TTL ([../nodes/node-identity.md](../nodes/node-identity.md) §4.3–§4.4) | Impersonation of one relay until revocation propagates; no fund movement |
| **Wallets (client/provider/owner; Quill-era smart accounts)** | Standard wallet controls per tier; Quill-era: Safe owner-set/recovery-module rotation through the audited recovery path ([../quill/recovery.md](../quill/recovery.md)); validator owner keys: hardware-wallet procedures per [../validators/key-management.md](../validators/key-management.md) §4.5 | Fund movement — strongest storage assumed already compromised-possible; this path is damage control |
| **Directory signing keys** | Rotate the pinned directory key via **authenticated configuration distribution** (release/config signing population, [node-security.md](node-security.md) §4.6); anchor continuity preserved because on-chain registry remains the eligibility root; multi-endpoint fetch tolerates rotation windows | Stale/incomplete directories (freshness/completeness trust point) — never fake providers (registry anchoring rejects them) |

### 4.4 Emergency pause procedure (governance-gated, scoped)

Invocation: the guardian role (launch: same governance multisig, candidate) — never an individual,
never a client, never a provider.

Scope (fixed by [../contracts/security.md](../contracts/security.md) §4.5): the pause halts **new
quotes, new escrow locks, and new settlement batch submission/finalization only**. Permissionless
refunds after window expiry, claims of already-booked balances, and settled marks keep working.
A pause can **never** move funds or change parameters.

Discipline: the pause is bounded and **auto-lapses** (candidate 24-hour review expiry); every
invocation requires a mandatory post-incident report (§4.5); drills are run on staging before any
live network ([../tokenomics/governance.md](../tokenomics/governance.md) §4.3). A pause that
cannot be justified under this section is itself an S1 governance incident.

### 4.5 Post-mortem requirements (every S1–S3)

1. Timeline: detection → triage → containment → fix → disclosure.
2. Root cause, including why existing tests/audits/monitoring missed it.
3. Evidence preserved; affected parties and scope honestly quantified.
4. Remediation: fix, regression test added to the relevant suite (misuse-case matrix, invariant
   suite, leak suite — the test that would have caught it **must** exist afterwards).
5. Published writeup after coordinated disclosure; lessons folded back into
   [threat-model.md](threat-model.md) and the affected sibling document.

### 4.6 Disclosure policy

Aligned with [../../SECURITY.md](../../SECURITY.md): private reports via GitHub security advisories
(https://github.com/glimmora/StarsVPN/security/advisories/new); acknowledgment within a candidate
7 days; triage within 14; updates every 14 while open; coordinated publication after fix or
explicit decision; safe-harbor for good-faith research; committed secrets are treated as
compromised and rotated immediately. When the project has a bounty program, its rules will be a
governance document — none exists today and none may be implied.

## 5. Dependencies

The governance guardian/timelock contracts; registry suspension mechanics; authenticated config
distribution; monitoring; the testing corpus for regression-test routing
([../testing/](../README.md)).

## 6. Security assumptions

The multisig guardian threshold is not fully compromised (a compromised guardian is itself S1);
timelock and pause contracts behave as audited; at least one honest monitoring path exists to
detect the incident in the first place.

## 7. Limitations

No incident-response team, infrastructure, or deployed network exists; all timings are candidates.
Until a network launches, the only live procedure is repository-level: reports arrive through the
private advisory and are triaged as design findings. This framework must be rehearsed (staging
drills) before any production launch — an explicit mainnet precondition.

## 8. Test requirements

Pause-scope enforcement (paused system still refunds/claims; pause can never move funds); pause
auto-lapse and mandatory-report gating; key-rotation drills (node identity, directory key);
suspension propagation within TTL; severity-triage tabletop exercise results documented; advisory
publication rehearsal ([../testing/contract-testing.md](../testing/contract-testing.md),
[../testing/recovery.md](../testing/recovery.md)).

## 9. Implementation status

**PROPOSED** — an incident framework for a system with no users, no network, and no operations
team; candidate timings and thresholds require ratification before any launch (vocabulary per
[SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [overview.md](overview.md) · [threat-model.md](threat-model.md) ·
  [privacy-audit.md](privacy-audit.md) · [node-security.md](node-security.md) ·
  [validator-security.md](validator-security.md) · [quill-security.md](quill-security.md)
- [../contracts/security.md](../contracts/security.md) · [../tokenomics/governance.md](../tokenomics/governance.md) ·
  [../quill/recovery.md](../quill/recovery.md) · [../nodes/recovery.md](../nodes/recovery.md) ·
  [../operations/recovery.md](../operations/recovery.md)
- [../../SECURITY.md](../../SECURITY.md) · [../../SPEC-CANON.md](../../SPEC-CANON.md) §10

## 11. References

- GitHub security advisories (private reporting channel) —
  https://github.com/glimmora/StarsVPN/security/advisories/new
- GitHub security advisories documentation — https://docs.github.com/en/code-security/security-advisories
- Tor specifications (incident precedent in onion networks) — https://spec.torproject.org/
- FIPS 204 (identity-key revocation context) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (long-lived anchor signing) — https://csrc.nist.gov/pubs/fips/205/final
- ICM contracts (guardian/pause-related upstream patterns) — https://build.avax.network/docs/cross-chain/icm-contracts/overview
