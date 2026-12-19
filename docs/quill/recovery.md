# Account Recovery — Multisig, Timelocked Rotation, Lost-Key Scenarios

**Status:** UPSTREAM DEPENDENCY · **Decisions:** [ADR-0007](../adr/0007-quill-integration.md), [ADR-0009](../adr/0009-pq-wallet-migration.md) · **Spec:** [../SPEC.md](../SPEC.md) §7.1, §7.5

## 1. Purpose

Define account recovery across the three wallet tiers: social and multisig recovery, timelocked key rotation, revocation, lost-key scenarios, and emergency procedures — under the binding constraint that recovery never weakens the immutable verifier binding outside governance-approved paths.

## 2. Scope

Account-level recovery design. Key lifecycle: [quill-keys.md](quill-keys.md); the verifier that must not be weakened: [quill-verifier.md](quill-verifier.md); protocol-level emergency controls: [../security/incident-response.md](../security/incident-response.md).

## 3. Background & research

Smart accounts exist precisely so that authorization can be **recovered without a seed phrase**: a Safe's owner set and modules can authorize replacing a lost owner, while an EOA's security collapses entirely with its key. Quill Verifiers are immutable by design ([quill-verifier.md](quill-verifier.md)) — so recovery operates at the **account layer** (owner swaps, module actions, verifier redeployment), never by editing a deployed verifier. That asymmetry is the entire recovery design: strong guarantees survive because recovery changes *who can authorize*, never *what an existing verifier accepts*.

## 4. Design

### 4.1 The invariant

> Recovery changes **who can authorize**; it never changes **what a deployed verifier accepts**. Any path that would mutate a deployed verifier's address-to-key binding is forbidden. The only exception process is a governance-approved, timelocked, audited action at the account layer — and no such process exists today.

### 4.2 Recovery mechanisms

| Mechanism | Design | Tier |
|---|---|---|
| **Multisig recovery** | A recovery owner set (Safe owners/modules, candidate thresholds) authorizes owner replacement after a timelock (candidate duration) | POST-QUANTUM SMART ACCOUNT, HYBRID |
| **Social recovery** | User-chosen guardians (candidate count and threshold) co-sign owner replacement; module from audited, maintained sources only | POST-QUANTUM SMART ACCOUNT |
| **Timelocked key rotation** | New verifier deployed → account authorizes the owner swap → old key revoked after a notice window ([quill-keys.md](quill-keys.md) §4.5–4.6) | all smart-account tiers |
| **Seed-phrase recovery** | Standard wallet recovery — the only classical mechanism | CLASSICAL |
| **Emergency procedures** | Documented pause + timelock path for protocol contracts; account-level freeze via Safe modules (candidate) | protocol and accounts |

```mermaid
flowchart LR
    L["Key lost or suspected compromise"] --> Q{"Account tier"}
    Q -->|"CLASSICAL"| C["Seed-phrase recovery only - otherwise unrecoverable"]
    Q -->|"HYBRID or PQ SMART ACCOUNT"| R["Surviving quorum or guardians authorize owner replacement"]
    R --> T["Timelock elapses - candidate duration"]
    T --> N["New verifier deployed, owner swapped"]
    N --> V["Old key revoked - its verifier retired"]
```

### 4.3 Lost-key scenarios per tier

- **CLASSICAL (EOA):** only the wallet seed can restore; a lost key with no seed means **permanently unrecoverable assets** — stated plainly in user documentation. Migrating to a smart account before loss is the preventive measure ([wallet-migration.md](wallet-migration.md)).
- **HYBRID:** recovery proceeds through whichever authorization paths survive (classical owner or PQ owner, per policy); a both-required policy needs both paths restored before high-sensitivity operations resume.
- **POST-QUANTUM SMART ACCOUNT:** the surviving owner quorum (or social guardians) replaces the lost PQ owner after the timelock; the lost key is revoked and its verifier retired. No recovery step ever needs the lost key.

### 4.4 Emergency procedures

1. Suspected compromise → the account owner(s) trigger rotation or recovery immediately; protocol-level pause authority is separate, documented, and timelocked ([../../SPEC-CANON.md](../../SPEC-CANON.md) §10).
2. Recovery actions are announced and observable on-chain; support channels can never authorize or co-sign anything — an explicit anti-phishing stance.
3. Every emergency action is auditable on-chain after the fact.

## 5. Dependencies

Safe recovery modules (audited options only); timelock contracts; the governance process for any account-layer exception path; the upstream precompile for PQ owners being recovered.

## 6. Security assumptions

The recovery quorum is not fully compromised; timelocks delay attacker-initiated recoveries long enough for owners and observers to respond; guardian sets are chosen by users with honest guidance about betrayal risk.

## 7. Limitations

Recovery parameters (quorum sizes, timelock durations, guardian counts) are candidates fixed at implementation time. Social recovery depends on module choices that do not exist yet. Until the precompile ships, PQ-owner recovery cannot be exercised on any network.

## 8. Test requirements

Recovery quorum paths ([testing.md](testing.md) QT-10); timelock enforcement; revocation acceptance windows; guardian-threshold edge cases; unauthorized recovery attempts rejected; the immutable-verifier invariant (§4.1) held under every recovery scenario, tested via replacement attempts (QT-9).

## 9. Implementation status

**UPSTREAM DEPENDENCY** — recovery design is complete at design level; no recovery module, timelock, or guardian tooling exists (**PROPOSED**), and PQ-owner recovery requires the official ML-DSA precompile. No StarsVPN account exists to recover anywhere.

## 10. Related documents

- [overview.md](overview.md) · [quill-keys.md](quill-keys.md) · [quill-verifier.md](quill-verifier.md) · [smart-account.md](smart-account.md) · [wallet-migration.md](wallet-migration.md) · [security-review.md](security-review.md)
- [../security/incident-response.md](../security/incident-response.md) · [../blockchain/recovery.md](../blockchain/recovery.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)

## 11. References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Safe — https://safe.global
