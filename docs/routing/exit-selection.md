# Exit Selection — Eligibility, Metadata Accuracy, Exact-IP, Rotation, Churn

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §6–§7

## 1. Purpose

Specify what makes a provider eligible to act as **exit**, how country/city metadata accuracy is
policed, how exact-IP selection works mechanically, how rotating exits behave under session policy
control, and what happens when exits churn.

## 2. Scope

Exit-role eligibility and behavior. Policy-selection semantics: [route-selection.md](route-selection.md);
failure handling: [failure-recovery.md](failure-recovery.md).

## 3. Background & research

The exit is the only role that talks to destinations, so it is the highest-trust position in the
circuit and carries the strictest economics: role-based stake minimums differ, **exit highest**
(SPEC-CANON §7). Tor's exit ecosystem is the comparative precedent for exit trust; StarsVPN replaces
volunteer exit policy with staked, paid, accountable providers
([ADR-0006](../adr/0006-provider-staking.md)). Exit knowledge boundaries (design goals, not
guarantees) are tabulated in [../architecture/data-plane.md](../architecture/data-plane.md) §4.6.

## 4. Design

### 4.1 Exit eligibility

An exit candidate must: be registered for the exit role; stake **at or above the exit-specific
minimum — the highest of the role minimums** (exact value candidate, set with ADR-0006 and the
pre-mainnet economic simulation; candidate tier set: Starter 100 / Verified 500 / Professional
2,500 / Enterprise 10,000 STV); not be suspended or under active penalty (objective evidence plus
appeal, always); advertise spare capacity; be healthy per control-plane checks; and run a
compatible handshake version. Default forwarding behavior is unrestricted; abuse handling runs
through the evidence-based penalty process, never through ad-hoc exit blocking.

### 4.2 Country/city metadata accuracy policy

- Exits self-attest **country and city** plus **egress IP ranges** in the provider registry;
  metadata updates are signed by the provider's ML-DSA-65 identity.
- **Accuracy rule (candidate, to be finalized):** the advertised country/city must correspond to
  the geolocation of the advertised egress IPs. Advertised location is a **product claim** —
  selecting "country: X" must yield an egress IP that geolocates to X.
- Enforcement is evidence-based: mismatched advertisements (spot-check probes are the candidate
  verification mechanism) go through the same objective-evidence-plus-appeal penalty process as any
  provider misbehavior (SPEC-CANON §7) — never on allegations alone.
- Honest limit: public IP geolocation is itself imperfect; the policy anchors to egress IP
  geolocation, not to ground truth, and says so in user-facing material.

### 4.3 Exact exit IP mechanics

- Each exit advertises its egress IPs in the registry; the mapping **IP → provider identity** is
  signed and distributed with the directory.
- A client requesting an exact IP selects the provider currently advertising that IP; the request
  **fails closed** (surfaced error) if the IP is unadvertised, suspended, or out of capacity —
  never a silent substitution, because the user asked for that IP specifically.
- Providers must keep advertised IPs current (staleness window candidate); an exit whose egress IP
  changes without a registry update breaks exact-IP sessions and is scored accordingly.

### 4.4 Rotating exits under session policy control

- Rotation is **never automatic and never hidden**: it happens only when the session policy selects
  the rotating policy, with a **candidate cadence** set by that policy.
- Rotation changes the client's apparent source IP — this is application-visible and disclosed to
  the user; rotation and session-pinning are mutually exclusive policy choices.
- Each rotation re-runs selection (eligibility, diversity guards, weighting) as a fresh decision
  ([route-selection.md](route-selection.md)).

### 4.5 Exit churn consequences

- Pinned, exact-IP and session-pinned sessions **break** when their exit disappears: circuit
  teardown, kill-switch blocking, rebuild per [failure-recovery.md](failure-recovery.md) §4.2–§4.3.
- The client keeps a local cooldown list of recently failed nodes (candidate duration) and does not
  immediately re-select them.
- Churny exits lose health-score reputation, and persistent churn feeds the evidence-based penalty
  process. Usage receipts of the partial circuit settle normally through signed receipts and batch
  settlement ([../architecture/settlement-plane.md](../architecture/settlement-plane.md)).

## 5. Dependencies

Provider registry (on-chain state, cached reads only at selection); ML-DSA-65 identity; control-
plane health checks and spot-check probes; settlement receipts.

## 6. Security assumptions

Registry advertisements are provider-signed; verification probes are honest infrastructure; the
client trusts signed metadata, not marketing claims.

## 7. Limitations

Exit minimum, staleness windows, rotation cadence and cooldown durations are candidates; geodata
fidelity is inherited from third-party databases; exits necessarily learn the destinations they
carry — a design boundary, honestly tabulated in
[../architecture/data-plane.md](../architecture/data-plane.md) §4.6. Multi-hop VPN does not
guarantee anonymity against a global passive adversary ([SPEC-CANON.md §6](../../SPEC-CANON.md)).

## 8. Test requirements

Exit-eligibility gating (stake, suspension, capacity); metadata-mismatch detection; exact-IP
fail-closed behavior; rotation policy compliance; churn teardown/rebuild; receipt settlement of
partial sessions.

## 9. Implementation status

**PROPOSED** — designed per SPEC-CANON §6–§7; no registry, penalty, or rotation logic is
implemented; all numeric values are candidates pending simulation and governance.

## 10. Related documents

- [route-selection.md](route-selection.md) · [route-diversity.md](route-diversity.md) ·
  [failure-recovery.md](failure-recovery.md) · [overview.md](overview.md)
- [../architecture/control-plane.md](../architecture/control-plane.md) ·
  [../architecture/settlement-plane.md](../architecture/settlement-plane.md)
- [ADR-0006](../adr/0006-provider-staking.md)

## 11. References

- Tor specifications — https://spec.torproject.org/ (comparative exit-trust model)
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
