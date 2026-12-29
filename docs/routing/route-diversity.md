# Route Diversity — Rules, Rotation, and Honest Correlation Limits

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §6

## 1. Purpose

Specify StarsVPN's diversity engineering: geographic, autonomous-system, and ownership rules; the
repeated-session pattern risk; route rotation cadence (candidate); combined-operator avoidance —
and state plainly what diversity does and does not buy against traffic correlation.

## 2. Scope

Diversity policy for circuit selection. Selection mechanics: [route-selection.md](route-selection.md);
exit behavior: [exit-selection.md](exit-selection.md); collusion threat context:
[../research/traffic-analysis.md](../research/traffic-analysis.md).

## 3. Background & research

The canonical onion-routing threat is the **colluding pair** — especially an entry+exit pair under
common control — which links client to destination for affected circuits. SPEC-CANON §6 requires
diversity along geography, autonomous system, and ownership. Tor's experience (guard relays, a
diverse operator base) is the deployed reference; StarsVPN adds **declared ownership** because its
providers are registered, staked businesses rather than pseudonymous volunteers
([ADR-0006](../adr/0006-provider-staking.md)).

## 4. Design

### 4.1 Geographic diversity (candidate rule)

Entry and exit should be in **different countries** whenever the eligible set and the user's exit
policy allow; a middle in a third jurisdiction is preferred. Exact-IP, fixed-exit and country-
filtered policies deliberately narrow this — surfaced to the user as a trade-off, never silently
accepted.

### 4.2 Autonomous-system diversity

Hard candidate rule: **adjacent hops must not be in the same AS** (registry-declared). Soft
candidate rule: avoid routes whose links concentrate in one transit AS where routing data is
available; the soft rule yields whenever the eligible set is too small (honestly, not silently).

### 4.3 Ownership diversity and combined-operator avoidance

- Providers declare **beneficial ownership** in the registry. Selection avoids placing two
  co-controlled nodes on one circuit **when ownership information is available** (SPEC-CANON §6
  wording — the guard is conditional on disclosure).
- Combined operators — an entity running both a validator and providers, or multiple providers —
  must declare the relationship; process, key, interface and record isolation is mandatory
  (SPEC-CANON §4), and selection treats declared co-control as a diversity violation.
- Undeclared common control discovered later goes through the evidence-based penalty process.
  Diversity rules are only as strong as ownership honesty — stated as a limit, not hidden.

### 4.4 Repeated-session pattern risk

A client that deterministically picks the same route every session creates a **longitudinal
correlation** target: an observer of one session learns the route pattern and can watch for it
later. Mitigations: fresh entropy per selection (never a cached route); weighted-random rather
than top-k selection ([route-selection.md](route-selection.md) §4.5); rotation cadences (§4.5); and
profile-appropriate circuit churn. The Tor-style **guard-analog** question — whether long-term
entry pinning beats random re-selection under paid-provider churn — is an explicit open question
([../research/onion-routing.md](../research/onion-routing.md)); v1 uses random eligible entry
selection per SPEC-CANON §6.

### 4.5 Route rotation cadence (candidate)

| Profile | Rotation behavior |
|---|---|
| `LOW_LATENCY` | session-stable route; rotation only on failure |
| `BALANCED_PRIVACY` | standard rotation on a candidate cadence (per session or multi-hour window; final value from policy plus measurement) |
| `HIGH_ANONYMITY` | strongest rotation cadence (candidate), plus diversity-maximized selection |

No cadence number is claimed until policy sets it and measurement validates it.

### 4.6 Correlation-resistance limits (mandatory honesty)

Diversity rules **reduce the probability** of placing a colluding pair on a circuit; they **do not
eliminate the possibility**, and they do nothing against a **global passive adversary**, for whom
live timing/volume correlation ignores route composition entirely. Rotation shortens observation
windows; it does not break a correlation made within one window. **Multi-hop VPN does not
guarantee anonymity against a global passive adversary**
([SPEC-CANON.md §6](../../SPEC-CANON.md)). Any stronger claim anywhere in this corpus is a bug.

## 5. Dependencies

Registry ownership/AS/geolocation declarations (provider-signed); control-plane directory
([../architecture/control-plane.md](../architecture/control-plane.md)); selection weighting
([route-selection.md](route-selection.md)).

## 6. Security assumptions

Declarations are signed and penalizable if false; directory snapshots are recent within the
refresh window; selection entropy is sound.

## 7. Limitations

Ownership data is self-reported, so the guard is conditional on it; small eligible sets force
soft-rule yields; diversity gives no protection against global-passive correlation (§4.6); cadences
are unmeasured.

## 8. Test requirements

Diversity-guard enforcement across all policies; repeated-selection entropy (a reconnecting client
must not deterministically repeat routes); rotation-cadence compliance per profile;
combined-operator exclusion; guard behavior under artificially small pools.

## 9. Implementation status

**PROPOSED** — rules designed per SPEC-CANON §6; nothing is implemented; all thresholds and
cadences are candidates pending measurement and governance.

## 10. Related documents

- [route-selection.md](route-selection.md) · [exit-selection.md](exit-selection.md) ·
  [failure-recovery.md](failure-recovery.md) · [cover-traffic.md](cover-traffic.md)
- [../research/traffic-analysis.md](../research/traffic-analysis.md) ·
  [../research/onion-routing.md](../research/onion-routing.md) ·
  [../architecture/security-boundaries.md](../architecture/security-boundaries.md)
- [ADR-0006](../adr/0006-provider-staking.md)

## 11. References

- Tor specifications — https://spec.torproject.org/
- Loopix — https://arxiv.org/abs/1703.00536
- Sphinx packet format — https://arxiv.org/abs/2312.08028
