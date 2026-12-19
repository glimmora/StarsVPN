# Backup Policy

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §10 ·
**Key authority:** [../validators/key-management.md](../validators/key-management.md) §4.4

## 1. Purpose

Fix what each operator role backs up, how backups are encrypted and verified, the recovery-drill
requirement, what must **never** be backed up (or only ever encrypted), and retention. One rule
governs the whole file: an unrestorable backup is no backup.

## 2. Scope

Backups for L1 validators and VPN providers. Restore procedures are [recovery.md](recovery.md);
chain-level snapshot mechanics are [../blockchain/recovery.md](../blockchain/recovery.md) §4.1;
client-side data is out of scope (clients hold nothing persistent worth backing up by design).

## 3. Background & research

Two facts shape StarsVPN backups. First, the chain is the source of truth: a lost node is an
availability problem, so snapshots and config restore exist to restore *service speed*, not to
rescue data ([../blockchain/recovery.md](../blockchain/recovery.md) §3). Second, the assets that
actually matter are keys — a lost owner wallet without a backup can permanently block stake
withdrawal ([../validators/key-management.md](../validators/key-management.md) §4.6). Meanwhile
VPN session state is deliberately disposable: persisting it would create a surveillance artifact
([../nodes/recovery.md](../nodes/recovery.md) §3).

## 4. Design

### 4.1 What to back up, per role

| Role | Back up | Do not back up |
|---|---|---|
| L1 validator | P-Chain owner wallet key and L1 owner key (encrypted, offline, mandatory); node config; chain-state snapshots via the pinned release's supported snapshot mechanism only | nothing secret in plaintext; no improvised database copies of a running node |
| L1 validator (validation signing key) | **optional, operator choice**: a lost BLS key is recoverable by re-registration, so some operators deliberately accept the rotation cost instead of backing it up ([../validators/key-management.md](../validators/key-management.md) §4.4) — the decision is recorded per operator | — |
| VPN provider | identity key store (encrypted, offline); deployment config; firewall rules | **session state — never**; it is disposable by design and must not exist on disk to back up |

### 4.2 Encrypted backups

- Created at key generation and refreshed after **every** rotation
  ([../validators/key-management.md](../validators/key-management.md) §4.4;
  [../nodes/node-identity.md](../nodes/node-identity.md) §4.3).
- Offline storage (encrypted media in controlled access); checksummed at creation; restore-tested
  on cadence.
- Backups of key material carry the same confidentiality as the keys themselves; access is
  restricted and logged. Hardware-wallet recovery material follows the wallet vendor's secure
  procedure, stored separately from the device.

### 4.3 Recovery drills

- Candidate cadence: monthly restore drill per operator, quarterly full-fleet drill for
  foundation-operated validators ([../blockchain/recovery.md](../blockchain/recovery.md) §4.1).
- A drill is recorded (date, artifact checksum, restored-into state, verification result); a
  failed drill is treated as **no backup** and is an operational incident, not a note.
- Pre-upgrade snapshots are mandatory before every activation window
  ([upgrades.md](upgrades.md) §4.3).

### 4.4 What must never be backed up insecurely

- **Plaintext keys of any population** — validator owner wallets, validation signing keys, VPN
  identity keys, directory/release signing keys.
- No key material in repositories, tickets, chat, cloud shares, or unencrypted application
  storage; CI secret scanning (gitleaks) enforces the repository side
  ([SPEC-CANON.md](../../SPEC-CANON.md) §10).
- Committed secrets are treated as compromised and rotated immediately
  ([../security/incident-response.md](../security/incident-response.md) §4.6).
- VPN session state and traffic-derived data are not backed up at all — their nonexistence is the
  control ([../nodes/operations.md](../nodes/operations.md) §4.5).

### 4.5 Retention

| Artifact | Retention (candidate) |
|---|---|
| Chain-state snapshots | daily cadence, 90-day retention ([../blockchain/recovery.md](../blockchain/recovery.md) §4.1) |
| Pre-upgrade snapshots | kept until the next successful activation plus one drill |
| Key/config encrypted backups | life of the identity plus the rotation history |
| Logs | short, operator-set, aggregate-only by default ([../nodes/operations.md](../nodes/operations.md) §4.5) |

## 5. Dependencies

Encrypted offline storage; the pinned AvalancheGo release's snapshot mechanism; the rotation and
re-registration procedures; the drill calendar and operations log.

## 6. Security assumptions

Backup media and encryption are trustworthy; restore environments are isolated from production
networks; a drill restores into a disposable environment, never onto live infrastructure.

## 7. Limitations

No fleet exists; cadences are candidate operations parameters until ratified. Chain snapshots are
sensitive infrastructure data and are stored with key-grade confidentiality
([../blockchain/recovery.md](../blockchain/recovery.md) §6).

## 8. Test requirements

Backup-restore drill bringing a node back to serving; encrypted-backup tamper detection
(checksums); refusal tests (no plaintext key ever lands in a backup path); snapshot restore on a
disposable environment ([../testing/recovery.md](../testing/recovery.md),
[../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — the policy is binding
design; no StarsVPN keys, snapshots, or backups exist today.

## 10. Related documents

- [recovery.md](recovery.md) · [monitoring.md](monitoring.md) · [upgrades.md](upgrades.md) ·
  [validator-installation.md](validator-installation.md) · [provider-installation.md](provider-installation.md)
- [../validators/key-management.md](../validators/key-management.md) ·
  [../blockchain/recovery.md](../blockchain/recovery.md) ·
  [../nodes/operations.md](../nodes/operations.md) §4.7 ·
  [../nodes/node-identity.md](../nodes/node-identity.md)
- [../security/incident-response.md](../security/incident-response.md)

## 11. References

- AvalancheGo (snapshot mechanisms of the pinned release) — https://github.com/ava-labs/avalanchego
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- FIPS 204 (identity-key context) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (long-lived anchor signing context) — https://csrc.nist.gov/pubs/fips/205/final
- Tor specifications (relay operator data-minimization precedent) — https://spec.torproject.org/
