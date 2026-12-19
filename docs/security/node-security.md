# Node Security — Hardening, Isolation, Release Integrity, Logging Discipline

**Status:** PROPOSED (no node is deployed) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §10 · **Spec:** [../SPEC.md](../SPEC.md) §42

## 1. Purpose

Define the hardening baseline for StarsVPN node software (VPN provider relays, combined
validator+provider hosts, directory infrastructure): process isolation, key/RPC separation, attack
surface minimization, sandboxing, dependency and release integrity, secure defaults, and logging
discipline.

## 2. Scope

Host and process security. Key inventory and rotation policy live in
[../nodes/node-identity.md](../nodes/node-identity.md) and
[../validators/key-management.md](../validators/key-management.md); the strict plane separation
(why the data plane never touches chain RPC) is [ADR-0019](../adr/0019-blockchain-vpn-separation.md).

## 3. Background & research

VPN relays are hot, internet-facing, operated by third parties of varying skill — the classic
hardening problem of onion networks (Tor relay guidance, https://spec.torproject.org/, is the
deployed precedent). StarsVPN adds two constraints of its own: combined validator+provider
operators must isolate the two roles completely ([SPEC-CANON.md](../../SPEC-CANON.md) §4), and keys
are never exposed to public RPC or application databases ([SPEC-CANON.md](../../SPEC-CANON.md) §10).

## 4. Design — hardening baseline

### 4.1 Process isolation (validator vs provider)

Combined operators run two populations with **no automatic cross-privileges**: validator processes
(AvalancheGo staking directories) and provider relay processes (StarsVPN node software) never share
service users, file permissions, interfaces, or records. Separation is testable: validator keys
unreadable by relay processes and vice versa, and no path grants marketplace privileges from
validation or the reverse ([ADR-0004](../adr/0004-validator-management.md),
[../nodes/node-identity.md](../nodes/node-identity.md) §4.5). Blast-radius rationale: a compromised
relay host yields a relay-impersonation key, not consensus or fund authority.

### 4.2 No private keys via public RPC

- Node identity keys (ML-DSA-65) live on the relay host, in an encrypted store with strict file
  permissions under a dedicated service user — never in application databases, never loaded by any
  RPC-serving process.
- Chain-facing operations use a separate operator wallet; signing is separated from RPC endpoints
  (self-hosted RPC or documented remote-endpoint choice, [threat-model.md](threat-model.md) row 13).
- CI secret scanning (gitleaks) enforces the no-secrets rule repository-side
  ([SPEC-CANON.md](../../SPEC-CANON.md) §10).

### 4.3 Minimal attack surface — bound interfaces

Each listener binds to the interface it serves: the data-plane forwarding listener, the control-plane
listener, and any management/RPC listener are separate sockets with separate addresses and firewall
rules; management surfaces are never exposed publicly by default. No per-packet chain RPC exists by
design, so relays need no high-availability chain client on the forwarding path at all
([ADR-0019](../adr/0019-blockchain-vpn-separation.md)).

### 4.4 Sandboxing candidates

Candidate hardening stack for the relay binary (each item verified per platform before adoption):
dedicated service user and group; filesystem and syscall restrictions via systemd sandboxing
directives or equivalent; seccomp profiles for the forwarding path; optional container isolation for
the control-plane component. These are **candidates** — the v1 deliverable must state which are
required minimums per OS, not best-effort options.

### 4.5 Dependency security

Pinned dependencies with lockfile integrity; dependency review gates in CI; vulnerability scanning
of the dependency graph; the PQC library policy of [pqc-security.md](pqc-security.md) §4 (maintained,
reviewed implementations only); no vendored unreviewed crypto.

### 4.6 Signed release manifests

Node binaries and configuration manifests are signed under a dedicated release/config signer
(ML-DSA-65, with optional SLH-DSA long-lived anchors where hash-based defense-in-depth is justified
— FIPS 205) distinct from all other key populations ([../nodes/node-identity.md](../nodes/node-identity.md)
§4.1). Operators verify manifests before deployment; clients verify signed releases; configuration
distribution is authenticated. A compromised release signer is an incident with a published
revocation path ([incident-response.md](incident-response.md) §4.3).

### 4.7 Secure defaults

Deny-by-default configuration: relays refuse to run with management surfaces exposed, unencrypted
key stores, or missing endpoint bindings; client kill switch and DNS/IPv6 leak protection default
to on ([SPEC-CANON.md](../../SPEC-CANON.md) §9). Defaults ship secure; unsafe options are explicit
opt-ins with warnings.

### 4.8 Logging discipline

Node logs exist to operate, not to surveil: what/why/retention/redaction/access/deletion follow the
policy of [privacy-audit.md](privacy-audit.md) §4.4. **Never logged**: browsing destinations, DNS
queries, complete routes, client-identifying correlation records. Logged: operational counters,
health telemetry, and dispute evidence (signed receipts) per master spec §42. Any log that could
reconstruct a browsing-history database is a design defect.

## 5. Dependencies

Platform sandboxing facilities (systemd/seccomp/containers); the release-signing key population;
CI scanning; the backup and monitoring stacks ([../nodes/operations.md](../nodes/operations.md)).

## 6. Security assumptions

Host compromise is possible and bounded by isolation (a relay yields relay keys only); operators
follow the baseline (enforced by install-time checks and monitoring, assumed otherwise); the
release-signing key population stays private.

## 7. Limitations

No node is deployed, so the baseline is unexercised; sandboxing support varies by platform and
kernel; operator skill varies — installers must enforce what documentation recommends. Nothing here
protects against endpoint compromise ([threat-model.md](threat-model.md) row 10).

## 8. Test requirements

Isolation tests (validator ↔ provider ↔ RPC cross-read attempts all fail); interface-binding audits
(unexpected listeners fail deployment checks); sandbox escape review of the forwarding path;
release-manifest verification and tamper rejection; log-content review gates (a log emitting
destination data fails CI); hardened-default conformance per platform
([../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** — the hardening baseline is design-stage; no node binary, installer, or release
signing has been implemented or exercised (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [threat-model.md](threat-model.md) · [validator-security.md](validator-security.md) ·
  [pqc-security.md](pqc-security.md) · [routing-security.md](routing-security.md) ·
  [privacy-audit.md](privacy-audit.md) · [incident-response.md](incident-response.md)
- [../nodes/node-identity.md](../nodes/node-identity.md) · [../nodes/operations.md](../nodes/operations.md) ·
  [../nodes/recovery.md](../nodes/recovery.md)
- [../validators/key-management.md](../validators/key-management.md)
- [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md) ·
  [../adr/0004-validator-management.md](../adr/0004-validator-management.md)
- [../cryptography/key-management.md](../cryptography/key-management.md)

## 11. References

- Tor specifications (relay hardening precedent) — https://spec.torproject.org/
- WireGuard (minimal forwarding surface) — https://www.wireguard.com/
- FIPS 204 (ML-DSA release signing) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA anchors) — https://csrc.nist.gov/pubs/fips/205/final
- AvalancheGo (validator-side isolation counterpart) — https://github.com/ava-labs/avalanchego
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
