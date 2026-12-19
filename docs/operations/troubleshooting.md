# Troubleshooting Guide — Symptom, Cause, Action

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4 ·
**Log policy:** [../nodes/operations.md](../nodes/operations.md) §4.5

## 1. Purpose

Provide the operator's first-line diagnostic tables: symptom → likely cause → action for L1
validators, VPN providers, and the client-side issues operators are asked about, plus log
locations and the privacy-safe way to collect diagnostics.

## 2. Scope

Operational faults only. Security-relevant findings follow
[../security/incident-response.md](../security/incident-response.md) — never a public issue.
Recovery beyond first-line actions is [recovery.md](recovery.md).

## 3. Background & research

Nothing is deployed, so every row below is a design-level mapping from documented failure modes:
registration deadline/expiry semantics ([../validators/registration.md](../validators/registration.md) §4.3),
fee-lapse behavior ([../validators/avax-fees.md](../validators/avax-fees.md) §4.6), fail-closed
node behavior ([../nodes/recovery.md](../nodes/recovery.md) §4.4), client leak protection
([../clients/dns-protection.md](../clients/dns-protection.md),
[../clients/kill-switch.md](../clients/kill-switch.md)). Exact log formats are pinned when
software ships.

## 4. Design

### 4.1 L1 validators

| Symptom | Likely cause | Action |
|---|---|---|
| Node not syncing | no reachable peers; firewall blocking P2P; clock drift | check peer count band and NTP; verify firewall allows the node's P2P ports; confirm the pinned release version |
| Not syncing, peers healthy | corrupt local database | discard the database; restore from snapshot or re-sync — never hand-edit ([recovery.md](recovery.md) §4.5) |
| RPC errors / unresponsive API | disk full; wrong endpoint config; node behind on version | clear disk pressure (a validator that runs out of disk corrupts its own availability); verify endpoint against the deployment artifacts; confirm version |
| AVAX fee depletion alerts | runway crossed a threshold (≤ 90/30/7 days) | top up from the operator AVAX treasury or initiate **safe removal while fees are still covered** ([../validators/avax-fees.md](../validators/avax-fees.md) §4.3, §4.5) |
| Validation paused unexpectedly | fee balance exhausted — the validator dropped from the active set | fund the balance and re-register via the two-phase flow; file an incident report ([recovery.md](recovery.md) §4.2) |
| Lifecycle call reverts / pending record expired | prerequisites failed or the P-Chain phase missed the deadline | correct the prerequisite and re-initialize phase 1 — expired records are never force-completed; repeated failures raise an alert (tooling problem, not protocol) ([../validators/registration.md](../validators/registration.md) §4.3–4.4) |
| Version non-compliance before an activation | node still on an old release | upgrade **before** the activation timestamp; if any validator cannot comply, the upgrade coordinator delays the activation ([upgrades.md](upgrades.md) §4.1) |

### 4.2 VPN providers

| Symptom | Likely cause | Action |
|---|---|---|
| Handshake failures (spike) | protocol/handshake version mismatch; identity-key mismatch after rotation; peer running incompatible software | compare negotiated versions; verify the registry binding matches the on-node identity key; check replay/auth violation counters ([monitoring.md](monitoring.md)) |
| Handshake failures (steady) | firewall or listener misconfiguration; wrong chain parameters in config | verify only-declared-listeners exposure and candidate chain ID in config ([configuration.md](configuration.md)) |
| Circuit drops | adjacent relay unreachable; escrow budget exhausted; circuit expiry | expected behavior in moderation — nodes tear down locally and clients rebuild; sustained drops on one adjacency suggest a peer outage, escalate to that operator's abuse/contact channel |
| Settlement rejections | receipt/voucher mismatch; duplicate claim submission; live dispute hold | reconcile against the client-signed voucher ceiling; never resubmit a disputed claim — use the dispute procedure ([../payments/disputes.md](../payments/disputes.md)) |
| Registry registration rejected | stake below the role minimum (exit highest); malformed identity key | verify tier vs role floor ([provider-installation.md](provider-installation.md) §4.3); re-register with corrected parameters |
| Announcement expired / dropped from directory | heartbeat delivery failure | check the heartbeat channel and directory endpoints; verify config references the current signed directory snapshot ([configuration.md](configuration.md) §4.3) |
| Node will not start | corrupt config or key store — fail closed by design | fix the config or restore the key store from backup; the error is logged as an event class ([recovery.md](recovery.md) §4.1) |

### 4.3 Clients (operator-facing answers)

| Symptom | Likely cause | Action |
|---|---|---|
| Leak test failure (DNS) | resolver traffic escaping the tunnel | the client's DNS protection must pin resolvers inside the tunnel — file a client bug; per platform policy, browser DoH to remote resolvers is not a leak ([../clients/dns-protection.md](../clients/dns-protection.md)) |
| Leak test failure (IPv6) | unblocked IPv6 path | IPv6 must be tunneled or firewall-blocked per the platform row — never silently leaked; file a client bug ([../clients/overview.md](../clients/overview.md)) |
| Kill switch engaged "randomly" | circuit rebuild or failure window — the kill switch **should** block all traffic between circuits | expected fail-closed behavior, not a fault; if it never releases, verify tunnel state and report to the client track ([../clients/kill-switch.md](../clients/kill-switch.md)) |
| Escrow/payment errors | lock timeout reached or wallet out of sync | refunds are permissionless after expiry — the wallet reclaims; verify with the client-side recomputation ([recovery.md](recovery.md) §4.4) |

### 4.4 Log locations and privacy-safe diagnostic collection

- **VPN node:** systemd journal for the `stars-node` unit (`journalctl -u stars-node`); aggregate
  event classes only — process lifecycle, config load results, handshake counts/outcomes, replay
  violations, rekey events ([../nodes/operations.md](../nodes/operations.md) §4.5).
- **Validator:** the pinned AvalancheGo release's log directory, read by the service user; plus
  the monitoring stack's snapshots of health and runway.
- **Safe to share in a report:** software versions, config with all secrets redacted (there should
  be none in it), aggregate counters, timestamps, event classes.
- **Never share:** endpoints, destinations, payloads, key material, key-store contents — the
  default logging policy means they were never written; a diagnostic bundle must not become the
  first place they are ([monitoring.md](monitoring.md) §4.4).
- If the symptom suggests an attack or vulnerability: stop — report privately per
  [../../SECURITY.md](../../SECURITY.md) and
  [../security/incident-response.md](../security/incident-response.md); never open a public
  issue describing a live vulnerability.

## 5. Dependencies

The monitoring stack (counts and rates make the tables actionable); the runbooks this guide links
to; the pinned releases' log formats.

## 6. Security assumptions

Diagnostic collection runs on the operator's own hosts; nothing collected crosses trust
boundaries without the redaction rule; aggregate-only defaults are enforced in code.

## 7. Limitations

No deployed software exists; rows are design mappings from documented failure modes and must be
validated (and extended with real-world rows) once M1/M3 deliver. Threshold "spike" definitions
are candidate operations parameters.

## 8. Test requirements

Fault-injection drills that exercise each table row on staging (drained wallet, expired pending
record, corrupt config, heartbeat failure); assert that collected diagnostic bundles contain no
endpoint/destination/payload/key material ([../testing/recovery.md](../testing/recovery.md),
[../testing/validator-testing.md](../testing/validator-testing.md),
[../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — a design-level guide for
software that does not exist yet; no StarsVPN fault has ever been diagnosed in production.

## 10. Related documents

- [recovery.md](recovery.md) · [monitoring.md](monitoring.md) · [configuration.md](configuration.md) ·
  [upgrades.md](upgrades.md) · [validator-installation.md](validator-installation.md) ·
  [provider-installation.md](provider-installation.md)
- [../validators/avax-fees.md](../validators/avax-fees.md) ·
  [../validators/registration.md](../validators/registration.md) ·
  [../nodes/recovery.md](../nodes/recovery.md) · [../nodes/monitoring.md](../nodes/monitoring.md)
- [../clients/dns-protection.md](../clients/dns-protection.md) ·
  [../clients/kill-switch.md](../clients/kill-switch.md) ·
  [../payments/disputes.md](../payments/disputes.md)
- [../security/incident-response.md](../security/incident-response.md) ·
  [../../SECURITY.md](../../SECURITY.md)

## 11. References

- AvalancheGo — https://github.com/ava-labs/avalanchego
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Tor specifications (relay operator diagnostics precedent) — https://spec.torproject.org/
- WireGuard (minimal-diagnostics precedent) — https://www.wireguard.com/
- FIPS 204 (identity-key diagnostics context) — https://csrc.nist.gov/pubs/fips/204/final
