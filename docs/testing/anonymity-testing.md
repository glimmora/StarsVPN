# Anonymity Testing — Evaluation Methodology for Traffic-Analysis Resistance

**Status:** PROPOSED (methodology) · RESEARCH REQUIRED (cover rates, classifier baselines) · **Spec:** [../SPEC.md](../SPEC.md) §50 (traffic analysis experiments) · **Decision:** [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)

## 1. Purpose

Define how StarsVPN will **measure** — never prove — its traffic-analysis resistance: controlled
website-fingerprinting experiments, timing and size correlation measurements, cover-traffic
effectiveness evaluation in HIGH_ANONYMITY, and the residual-risk documentation every published
result must carry. Framing is fixed up front: **multi-hop VPN does not guarantee anonymity against
a global passive adversary** ([SPEC-CANON.md](../../SPEC-CANON.md) §6); these tests quantify
residual leakage under stated conditions, nothing more.

## 2. Scope

Adversarial-privacy evaluation of the transport. Functional leak testing (DNS/IPv6/kill switch) is
[vpn-testing.md](vpn-testing.md); leakage-surface audits are
[../security/privacy-audit.md](../security/privacy-audit.md); the cover-traffic design is
[../routing/cover-traffic.md](../routing/cover-traffic.md).

## 3. Background & research

The website-fingerprinting and correlation literature (synthesized in
[../research/traffic-analysis.md](../research/traffic-analysis.md)) establishes that onion
encryption does not hide packet counts, sizes, or timing: a local observer can classify traffic
under favorable conditions, and entry–exit collusion or a global passive observer defeats path
privacy outright ([../security/threat-model.md](../security/threat-model.md)). Loopix's cover
mechanisms ([../research/loopix.md](../research/loopix.md)) reduce but do not eliminate
distinguishability. Honest methodology is the deliverable: results with declared limits.

## 4. Design

### 4.1 Website fingerprinting under controlled conditions

- **Setup:** closed lab; one client visits a fixed list of synthetic websites (reproduced content,
  no real users) over each privacy profile — `LOW_LATENCY`, `BALANCED_PRIVACY`,
  `HIGH_ANONYMITY` (covers off, then on) — while the collector records the adversary view at the
  client–entry link (the realistic local-adversary position).
- **Method:** train standard supervised classifiers (candidate set recorded before the run —
  no post-hoc method shopping) on packet sequence features; report closed-world and open-world
  accuracy with confidence intervals over repeated runs.
- **Comparisons reported:** StarsVPN profiles against each other and against a single-hop
  baseline; padding-bucket effects on classification accuracy
  ([../routing/traffic-obfuscation.md](../routing/traffic-obfuscation.md)).
- **Honesty rule:** the number is a property of the experiment's conditions, not a system-wide
  anonymity claim.

### 4.2 Timing and size correlation measurements

- **Volume/timing correlation:** in a controlled topology, measure correlation of ingress
  (client→entry) and egress (exit→destination) packet timing/size streams for the same circuits;
  report correlation coefficients per profile and per cover configuration.
- **Adversary scaling:** repeat for local observer, entry+exit collusion, and simulated global
  passive observation — the last expected to correlate strongly; the report must say so rather
  than hide it ([../security/threat-model.md](../security/threat-model.md) §4.1).

### 4.3 Cover traffic effectiveness in HIGH_ANONYMITY

Per [../routing/cover-traffic.md](../routing/cover-traffic.md): loop covers and drop covers are
evaluated only in the opt-in HIGH_ANONYMITY profile (off by default; forbidden elsewhere). Tests
A/B the same workloads with covers off vs on at the candidate rate settings, and measure: cover
indistinguishability (forged-cover injection fails closed), classifier degradation, and the
bandwidth cost paid. Rate candidates and billing remain **RESEARCH REQUIRED** open questions
([../routing/cover-traffic.md](../routing/cover-traffic.md) §4.5).

### 4.4 Residual-risk documentation requirements (mandatory for every published result)

1. Adversary model and position; dataset construction; synthetic-traffic disclosure.
2. Classifier/correlation method chosen **before** the run, with all attempted methods reported.
3. Confidence intervals, run counts, and negative results — failed experiments are published, not
   dropped.
4. Explicit residual-risk statement naming what the experiment cannot rule out (global passive
   adversaries, collusion, endpoint compromise).
5. No claim of anonymity, quantified or otherwise, beyond the measured setting; the
   never-absolute-anonymity clause is quoted in every report
   ([../security/overview.md](../security/overview.md) §4.5).

## 5. Dependencies

Lab network from [vpn-testing.md](vpn-testing.md) §4; HIGH_ANONYMITY implementation
(ADR-0013); traffic-capture and analysis tooling (candidate set recorded with the first run);
research review of results by [../research/traffic-analysis.md](../research/traffic-analysis.md)
owners.

## 6. Security assumptions

Lab-only synthetic data — no real user traffic is ever collected or classified; experiment
artifacts carry no user-identifying content.

## 7. Limitations

Closed-world classification accuracy is an upper bound on adversarial success, not a real-world
prediction; correlation results depend on synthetic workload realism; cover-traffic effectiveness
cannot be established without measured rates that do not yet exist (RESEARCH REQUIRED). No
experiment has run; every number in this domain remains unmeasured.

## 8. Test requirements

Self-referential: §4.1–§4.4 define the mandatory experiments and reporting rules; M4 exit requires
evaluation performed under this methodology without claims beyond what is measured
([../ROADMAP.md](../ROADMAP.md) M4).

## 9. Implementation status

**PROPOSED** (methodology defined) with **RESEARCH REQUIRED** elements (cover rates, billing
interaction, classifier baselines) — zero experiments have been conducted.

## 10. Related documents

- [vpn-testing.md](vpn-testing.md) · [performance.md](performance.md) · [pqc-interoperability.md](pqc-interoperability.md)
- [../routing/cover-traffic.md](../routing/cover-traffic.md) · [../routing/traffic-obfuscation.md](../routing/traffic-obfuscation.md) · [../routing/onion-routing.md](../routing/onion-routing.md)
- [../security/privacy-audit.md](../security/privacy-audit.md) · [../security/threat-model.md](../security/threat-model.md) · [../architecture/security-boundaries.md](../architecture/security-boundaries.md)
- [../research/traffic-analysis.md](../research/traffic-analysis.md) · [../research/loopix.md](../research/loopix.md) · [../adr/0013-loopix-high-anonymity-mode.md](../adr/0013-loopix-high-anonymity-mode.md)

## 11. References

- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- Tor specifications — https://spec.torproject.org/
- VPN0 paper — https://arxiv.org/abs/1910.00159
- Sphinx packet format — https://arxiv.org/abs/2312.08028
