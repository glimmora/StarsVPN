# Recovery — Snapshots, Chain Restore, Validator Key Hygiene, Incident Escalation

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §10 ·
**Security policy:** [../../SECURITY.md](../../SECURITY.md)

## 1. Purpose

Define recovery for the blockchain layer: node state snapshots, chain-data restore, key hygiene for
validators (validation keys strictly separated from application keys), the incident recovery
runbook outline, and escalation to governance (timelock + multisig) when state intervention is
needed.

## 2. Scope

Recovery of L1 infrastructure and validator operations. Application-contract recovery
(pause/upgrade paths) is [../contracts/security.md](../contracts/security.md); VPN-node recovery
is [../nodes/recovery.md](../nodes/recovery.md); the general incident-response policy is
[../security/incident-response.md](../security/incident-response.md).

## 3. Background & research

Two facts shape blockchain-layer recovery. First, the chain is the source of truth: a lost node is
an availability problem, not a data-loss problem — state can be rebuilt by syncing from the
network or restoring from a snapshot, so recovery planning focuses on speed of restoration and key
safety, not on rescuing data from one machine. Second, the assets at risk are keys: a validator's
signing material (node identity and registration keys) and its STV/AVAX wallets are the actual
targets, and key compromise is the failure that snapshots cannot undo. `SPEC-CANON.md` §10 fixes
the controls: secrets never in the repository, CI secret scanning enforced, keys always isolated
from public RPC and application databases.

## 4. Design

### 4.1 Node state snapshots

- **What:** full node-state snapshots of validator and archival nodes (chain database and node
  configuration directories), taken only via a snapshot mechanism the pinned AvalancheGo release
  supports — never improvised against a running database.
- **Cadence (candidate parameters):** archival snapshots on a fixed schedule (candidate: daily,
  retained 90 days); pre-upgrade snapshots before every activation window
  ([upgrades.md](upgrades.md)); pre-maintenance snapshots before any storage-level operation.
- **Integrity:** every snapshot is checksummed and restore-tested on cadence (candidate: monthly
  restore drill); an unrestorable backup is treated as no backup.

### 4.2 Chain data restore

| Scenario | Procedure |
|---|---|
| Single validator lost, chain healthy | restore the node from the latest snapshot, then catch up from peers; or re-sync from scratch if snapshots are stale — the chain's finality makes both paths safe ([consensus.md](consensus.md)) |
| Archival node lost | restore from snapshot; verify state integrity against chain checkpoints; resume service ([rpc.md](rpc.md)) |
| Widespread node loss | rebuild from any surviving snapshot plus peer sync; if no quorum of validators survives, the chain halts — a liveness incident handled by the incident runbook and validator re-registration, not by any data-recovery action |
| Corrupt local state | discard the corrupted database entirely, restore from snapshot or re-sync; never attempt to hand-edit chain state |

State intervention beyond restoration (e.g., forcibly moving balances or rewriting history) is
**not** a recovery action — it is impossible within the chain's own rules and is only ever
discussed as the governance escalation below.

### 4.3 Validator key hygiene

Four strictly separated key classes — different storage, different access, different rotation
procedures; no automatic cross-privileges (`SPEC-CANON.md` §4):

| Key class | Purpose | Handling rules |
|---|---|---|
| Node identity / validation keys | the validator's staking identity used in P-Chain registration ([p-chain.md](p-chain.md)) | generated in a secure environment; never on public RPC or application hosts; backup via documented secure procedure; rotation requires re-registration through the standard lifecycle ([validator-manager.md](validator-manager.md)) |
| AVAX operational wallet keys | pays continuous P-Chain operational fees | isolated hot/cold split; top-ups under explicit authorization ([p-chain.md](p-chain.md)) |
| STV staking / pool wallets | validator stake, pool releases | multisig + timelock posture per `SPEC-CANON.md` §10; never co-located with app keys |
| Application / provider keys (VPN control-plane identities) | node identity in the VPN network | **never** usable for validation, fees, or funds; separate processes and records |

Compromise of one class must not grant access to another: combined operators isolate processes,
keys, permissions, interfaces, and records. A compromised validation key is contained by removing
the validator through the lifecycle and re-registering with fresh keys — rotation speed is the
control.

### 4.4 Incident recovery runbook (outline)

1. **Detect** — monitoring alerts (consensus participation, peer health, fee runway, node errors)
   page the on-call role ([../validators/monitoring.md](../validators/monitoring.md)).
2. **Classify** — severity: node-local / validator-liveness / chain-liveness / key-compromise /
   contract-incident; the class determines the path.
3. **Contain** — node-local: isolate the machine; key-compromise: revoke access, initiate
   lifecycle removal, move affected wallets under timelock control; never connect a suspect
   machine to production networks.
4. **Recover** — execute the restore table above; validators re-register through the standard
   two-phase flow; providers and validators never share recovery actions.
5. **Communicate** — validator/operator channels, then public status per the incident-response
   policy ([../security/incident-response.md](../security/incident-response.md)); no
   reassuring-but-unverified claims (§0 honesty rules).
6. **Postmortem** — blameless, written, with corrective actions tracked in the repository.

### 4.5 Escalation to governance (timelock + multisig)

When recovery requires **state intervention** — pausing a contract, freezing a pool release,
changing an operational parameter, or triggering the emergency pause — escalation follows the
governance controls of `SPEC-CANON.md` §10: multisig authorization plus timelock delay, with the
emergency-pause procedure documented in advance
([../contracts/security.md](../contracts/security.md)). Honest limit: timelock + multisig control
StarsVPN contracts and parameters; they **cannot** reverse finalized transactions or rewrite chain
history, and no recovery narrative may imply otherwise.

## 5. Dependencies

Pinned AvalancheGo release (snapshot/sync mechanisms); secure key-management infrastructure;
governance timelock + multisig deployment ([l1-deployment.md](l1-deployment.md)); incident-response
policy and on-call rotation.

## 6. Security assumptions

- Snapshots are stored with the same confidentiality as keys (a chain-state snapshot plus operator
  records can be sensitive infrastructure data).
- The multisig + timelock quorum acts honestly; social-engineering resistance is part of the
  governance design, out of scope here.

## 7. Limitations

- No infrastructure exists; cadences are candidate parameters until operations ratifies them.
- Chain-history rollback and forced fund movement are outside what any recovery action can do —
  by design, not by omission.
- Validator key rotation depends on the standard lifecycle, so its speed is bounded by P-Chain
  coordination latency ([p-chain.md](p-chain.md)).

## 8. Test requirements

Snapshot-and-restore drill (checksum, restore, verify state, rejoin consensus); corrupt-database
discard drill; key-class separation audit (no shared storage, credentials, or hosts across the four
classes); key-compromise tabletop (contain → lifecycle removal → re-registration with fresh keys);
governance escalation drill on staging (timelock + multisig executes the documented emergency-pause
procedure); recovery-time measurement per scenario, recorded — no recovery-time claim without a
drill.

## 9. Implementation status

**PROPOSED** — the recovery framework is designed; no StarsVPN node, snapshot, key ceremony, or
governance control exists yet, and no drill has been performed.

## 10. Related documents

- [overview.md](overview.md) · [upgrades.md](upgrades.md) · [validator-manager.md](validator-manager.md) ·
  [p-chain.md](p-chain.md) · [l1-deployment.md](l1-deployment.md)
- [../operations/recovery.md](../operations/recovery.md) · [../operations/backup.md](../operations/backup.md) ·
  [../validators/key-management.md](../validators/key-management.md) ·
  [../validators/monitoring.md](../validators/monitoring.md)
- [../security/incident-response.md](../security/incident-response.md) ·
  [../security/validator-security.md](../security/validator-security.md) ·
  [../contracts/security.md](../contracts/security.md)
- [ADR-0004 — Validator management](../adr/0004-validator-management.md) ·
  [ADR-0019 — Blockchain/VPN plane separation](../adr/0019-blockchain-vpn-separation.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §4, §10 · [../../SECURITY.md](../../SECURITY.md)

## 11. References

- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
