# Privacy Audit Framework — Leakage Surfaces, Adversarial Methodology, Data Minimization, Retention

**Status:** PROPOSED (no audit has been performed) · **Spec:** [../SPEC.md](../SPEC.md) §40–§42 · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §9

## 1. Purpose

Define the framework for auditing StarsVPN's privacy properties: every leakage surface, the
audit methodology (leak tests under adversarial vantage points), the data-minimization compliance
checklist mandated by master-spec §41, and the retention policy of master-spec §42.

## 2. Scope

Client-side, node-side, and settlement-side privacy. Anonymity against network observers
(correlation, collusion) is analyzed in [threat-model.md](threat-model.md) and
[routing-security.md](routing-security.md); this file owns the *audit* discipline that verifies
the design's data-handling claims.

## 3. Background & research

The master spec's rules are absolute here: never log browsing activity or user-linked destinations;
never place IP addresses, DNS queries, browsing history, or complete VPN routes on-chain (§40);
collect only what operation requires and separate public provider metadata from private client
identity (§41); define logging policy fields explicitly (§42). Blockchain payments are not
anonymous by default (§41) — an honest baseline, not a marketing problem to spin.

## 4. Design

### 4.1 Leakage surfaces (the audit checklist targets)

| Surface | What leaks | Where audited |
|---|---|---|
| **DNS** | OS/app resolvers bypassing the tunnel expose browsing destinations directly | Client leak tests per platform; kill-switch verification |
| **IPv6** | Un-tunneled IPv6 paths expose the client endpoint | Client leak tests; mandatory IPv4/IPv6 protection ([SPEC-CANON.md](../../SPEC-CANON.md) §9) |
| **WebRTC (where applicable)** | Browser peer connections reveal the true endpoint despite the tunnel | Browser-context audits on platforms where WebRTC coexists with the VPN client |
| **Logs** | Over-logging reconstructs a browsing-history database by accident | Node/client log-content review gates ([node-security.md](node-security.md) §4.8) |
| **Payment graph** | Escrow-lock timing/amount links a wallet to a session time; settlement links wallets to providers; repeat client↔provider flows persist in aggregate ([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.3) | Settlement-plane privacy audit; batching-effectiveness review |
| **Receipt correlation** | Voucher/receipt metadata (session IDs, intervals) could join client identity to usage patterns if mishandled | Receipt-format review; off-chain accounting access audit |
| **Timing** | Transaction timing correlates with observed traffic timing/volume; circuit setup timing is observable | Adversarial vantage experiments ([../testing/anonymity-testing.md](../testing/anonymity-testing.md)) |
| **RPC usage** | Wallet RPC queries profile client activity ([threat-model.md](threat-model.md) row 13) | Operational-choice verification |

### 4.2 Audit methodology — leak tests under adversarial vantage points

Audits are run as adversarial experiments, not self-checks:

1. **Client leak suites (per platform, mandatory):** DNS, IPv4, IPv6, kill switch, crash recovery,
   WebRTC where applicable — executed on every release, with results published honestly (master
   spec §40 list).
2. **Adversarial vantage experiments:** a simulated ISP-side observer (client↔entry) and a
   destination-side observer (exit↔internet) attempt correlation of timing/volume under each
   privacy profile (`LOW_LATENCY`, `BALANCED_PRIVACY`, `HIGH_ANONYMITY`); measured effectiveness is
   reported as found, never as marketing ([../research/traffic-analysis.md](../research/traffic-analysis.md)).
3. **Log audits:** sample node and client logs against a forbidden-content list (destinations, DNS
   queries, complete routes, client-identifying joins); any hit is a release-blocking defect.
4. **On-chain audits:** scan all settlement-plane artifacts for per-session rows, destinations, or
   client-identifying data — only escrow existence and aggregate batch flows are permitted
   ([ADR-0017](../adr/0017-escrow-and-settlement.md)).
5. **Data-flow audits:** trace every stored record to its operational purpose; records without a
   purpose are deleted, not retained.

### 4.3 Data-minimization compliance checklist (master spec §41)

- [ ] The six data classes are stored separately: public provider metadata; private client identity;
      payment authorization; VPN session metadata; cryptographic credentials; operational telemetry.
- [ ] No unnecessary relationship is exposed between: user wallet ↔ user IP; user IP ↔ exit IP;
      browsing destinations; payment history; session identifiers.
- [ ] Browsing history and DNS activity are never retained as routine telemetry (§42).
- [ ] Nothing client-identifying (IP, DNS, destinations, complete routes) is written on-chain.
- [ ] Wallet correlation and transaction-graph privacy are evaluated, not assumed
      (commitments/relayers/batching/ZK used where appropriate, [SPEC-CANON.md](../../SPEC-CANON.md) §8).
- [ ] No surface claims blockchain payments are anonymous by default.

### 4.4 Retention policy (master spec §42 fields)

| Record class | Retention (candidate) | Redaction / access | Deletion |
|---|---|---|---|
| Dispute evidence (signed receipts, vouchers) | Dispute window + appeal window (candidate durations, governance-set) | Access limited to dispute parties and governance process | Deleted after window expiry |
| Operational telemetry (counters, health) | Short rolling window (candidate: days) | Operators only; no client-identifying joins | Rolling deletion |
| Escrow/settlement records | On-chain (immutable by nature) — aggregate only | Public chain data | N/A (chain state) |
| Client logs | Local to the device; minimal by default | User-controlled | User deletion |
| Node identity/registry data | Chain lifetime | Public (public-key material only) | Registry deregistration |

Every candidate duration is governed (multisig + timelock); none is final. **No browsing-history
database may exist anywhere in the system** — security and accounting are designed without one.

## 5. Dependencies

Per-platform clients; the testing corpus ([../testing/anonymity-testing.md](../testing/anonymity-testing.md),
[../testing/vpn-testing.md](../testing/vpn-testing.md)); settlement contracts; governance for
retention parameters.

## 6. Security assumptions

Leak tests run on every supported OS/browser combination; audit results are published even when
unfavorable; retention is enforced by deletion jobs, not by policy text alone.

## 7. Limitations

No audit has been performed; no client exists to test. Correlation experiments measure against
simulated vantage points — real adversaries improvise. This framework audits data handling; it does
not and cannot certify anonymity (see [threat-model.md](threat-model.md) §4.4 — never claim
absolute anonymity).

## 8. Test requirements

The §4.2 suites define the test plan; platform leak tests gate every client release; settlement
artifacts are scanned per §4.2.4; log-content gates run in CI; retention-deletion jobs are
themselves tested (deleted data stays deleted across backups is an explicit open question with
candidate answer "expiry-aware backups").

## 9. Implementation status

**PROPOSED** — the framework is defined; zero audits have been run and zero clients/nodes exist
to audit (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)). Retention durations: candidate.
Anonymity-effectiveness questions: RESEARCH REQUIRED.

## 10. Related documents

- [threat-model.md](threat-model.md) · [routing-security.md](routing-security.md) ·
  [node-security.md](node-security.md) · [incident-response.md](incident-response.md)
- [../architecture/security-boundaries.md](../architecture/security-boundaries.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [../payments/privacy.md](../payments/privacy.md) · [../payments/disputes.md](../payments/disputes.md)
- [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)
- [../testing/anonymity-testing.md](../testing/anonymity-testing.md)

## 11. References

- Tor specifications (leak-audit precedent) — https://spec.torproject.org/
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- VPN0 — https://arxiv.org/abs/1910.00159
- zkproof.org (commitment/ZK minimization tools) — https://zkproof.org/
- WireGuard — https://www.wireguard.com/
