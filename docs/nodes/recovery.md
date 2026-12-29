# Node Recovery

**Status:** PARTIALLY IMPLEMENTED (teardown, key erasure, and in-memory exactly-once receipts
are implemented in `circuit.rs`, unwired; crash, drain, and incident procedures are design) ·
**Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4

## 1. Purpose

Recovery procedure for a StarsVPN node: what each failure class loses, what the operator does,
what the teardown code guarantees and does not, and what must never be done during recovery.

## 2. Scope

Node-side failure semantics. Chain recovery is [../blockchain/recovery.md](../blockchain/recovery.md);
the client kill switch is [../clients/kill-switch.md](../clients/kill-switch.md).

## 3. Background & research

The onion data plane is stateless across restarts: clients rebuild circuits on failure
([ADR-0011](../adr/0011-onion-routing.md)), and persistence would create a surveillance artifact
(master spec §42). Precedents: Tor's circuit teardown and WireGuard's crash-and-resume. The
teardown path in §4.2 is implemented, unaudited code in `circuit.rs`.

## 4. Design

### 4.1 Restart semantics — what a crash loses

A circuit lives only in memory. When the process dies — crash, OOM kill, `kill -9`, host reboot —
every circuit's per-hop keys, replay windows, usage counters, and unemitted receipts are gone;
the identity seed files and the configuration file survive on disk. Nothing is journaled, so
the restarted node is empty. The operator restarts the process and confirms the banner.

Circuits cannot be resumed: the per-hop keys no longer exist on this node, the replay-window
state is lost, and old packets cannot be authenticated. The client's kill switch blocks traffic
until a fresh setup handshake over a fresh route — the intended outcome of erasure, not data loss.

### 4.2 Teardown, key erasure, and exactly-once receipts

`Circuit::teardown` is legal from every live state (`Setup`, `Establishing`, `Established`,
`TearingDown`). In order it: overwrites every hop's forward and return key bytes with zeros in
place, observable through `keys_erased()` before the record is dropped, then zeroizes them again
on drop (overwrite, then zeroize, per [data-plane.md](../architecture/data-plane.md) §4.1);
builds one unsigned `HopReceipt { hop_index, bytes_relayed }` per hop in route order; transitions
to `Closed`; sets `receipts_issued`; returns `TeardownReport { circuit_id, receipts,
receipt_issued: true }`. A second `teardown` returns `CircuitError::AlreadyClosed` and emits
nothing. Pinned by
`teardown_erases_every_hop_key_in_place`, `teardown_emits_receipts_exactly_once`,
`receipts_carry_per_hop_bytes_in_route_order`, `teardown_during_establishing_erases_partial_keys`,
`teardown_before_any_hop_closes_cleanly`, and `begin_teardown_is_idempotent`.

`receipt_issued` guarantees that the report came from the one call that erased the keys and
closed the circuit, and that the same `Circuit` object can never emit a second report: a
duplicate teardown cannot double-count usage within one process. It does not guarantee
durability. No persistence layer, checkpoint, or settlement flush exists, so a crash after
`teardown` returns loses the receipt and its accounting entirely. Receipts are unsigned until
Phase 11, and `keys_erased()` observes only this object's buffers, not swap or core dumps.
Exactly-once signed receipts need flush-before-ack and restart idempotency (M3).

### 4.3 Safe shutdown and drain (design, not implemented)

A clean stop today is Enter or EOF on stdin (exit 0); signals terminate the process at once. The
M3 sequence behind `systemctl stop`: drain (refuse new setups, announce to the directory); let
live circuits wind down within a candidate grace window; tear each down through §4.2 and flush
the final signed receipts; close listeners, exit 0.

### 4.4 Failure taxonomy

Circuit-level events (relay unreachable, client vanished, escrow exhausted, persistent replay
violations) end in teardown (§4.2) once the M3 listener exists; they need no operator action.

| Failure | Lost / recoverable | Operator steps | Cryptographic consequence |
|---|---|---|---|
| Process crash mid-circuit | All circuits, replay windows, counters, unemitted receipts; node recovers, circuits do not (by design) | Restart; confirm the banner | Hop keys died with the process; old circuits cannot be resumed or decrypted |
| Host reboot or power loss | Same as a crash; recoverable | Check the seed files (§4.5); start the service | Same as a crash; seed files were synced to disk at creation |
| Disk loss (`keys_dir` gone) | Node identity; from the encrypted offline backup only, else rotate | Restore both seeds into a fresh `0700` directory, or generate a new identity and re-bind it in the registry ([node-identity.md](node-identity.md) §4.3) | Same seeds reproduce the same keys and hashes; a new identity is a new node; withdraw the old one |
| Key compromise (suspected) | Trust in the identity; recoverable only by replacement | Isolate the host; request registry suspension; new identity on a fresh host; re-bind, re-announce, retire the old key | Hop keys are presumed exposed; clients rebuild; the old identity must never sign again |
| Configuration corruption | Nothing on disk (the node never writes the file); recoverable | Fails closed at start (exit 1, `configuration parse error` or `configuration invalid`); restore the file; restart | None: no key or circuit is touched before validation succeeds |
| Clock skew | Nothing today; not applicable | Sync the host clock before M3; no node behaviour reads the wall clock yet | Replay protection is counter-based; `Circuit::created_at` is a stored monotonic reading, never interpreted; receipt timestamps will depend on the clock in M3 |

### 4.5 Recovery checklist and prohibitions

1. Read the exit status and stderr; a configuration error needs a file fix only.
2. After a host or disk failure, `stat -c '%a %s %n' /var/lib/starsvpn/keys/identity-*.seed`
   must show `600 64` (ML-KEM seed) and `600 32` (ML-DSA seed).
3. If either is missing or malformed, restore both from the encrypted offline backup into a
   fresh `0700` directory, or rotate; never pair a restored seed with a new one.
4. Start the node and confirm the banner and that it stays up.
5. Do not recover circuits, receipts, or counters; clients rebuild circuits. Record the incident
   as node state only (event class, time, action), never user activity.

Never:

- restore a key from an untrusted backup: an attacker-supplied seed is an identity substitution;
- reuse one `keys_dir` across roles or processes without rotation: one identity signing for two
  roles breaks the role knowledge boundaries ([overview.md](overview.md) §4.2);
- copy seed files through world-readable locations, chat, tickets, or the repository;
- assume a receipt survived a crash: none is persisted today.

## 5. Dependencies

Client kill switch and circuit rebuild; registry suspension; encrypted offline key backups;
the M3 receipt checkpoint cadence (candidate).

## 6. Security assumptions

Teardown erasure is best-effort for the buffers the node owns; a duplicate teardown cannot
double-count usage; the backup is trusted because the operator controls it.

## 7. Limitations

Every crash loses the usage accounting of live circuits — the honest cost of not storing
session state. No listener constructs a circuit, so the teardown path has run only in unit
tests. Grace and checkpoint windows remain candidates.

## 8. Test requirements

Implemented: the `circuit.rs` tests cited in §4.2. Required for M3: `kill -9` under load, then
restart to an empty state; drain sequencing with receipt flush;
corrupt-config startup refusal; receipt idempotency across restart; a suspension containment
drill ([../testing/recovery.md](../testing/recovery.md), [../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PARTIALLY IMPLEMENTED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)): the circuit
state machine, key erasure, and in-memory exactly-once receipts are implemented and unit-tested
in `node/crates/stars-node/src/circuit.rs` (unaudited) but attached to no listener. Persistence,
receipt flush and signing, signal handling, drain, expiry timers, and incident tooling are not
implemented.

## 10. Related documents

- [overview.md](overview.md) · [operations.md](operations.md) · [monitoring.md](monitoring.md) ·
  [node-identity.md](node-identity.md) · [exit.md](exit.md) §4.4
- [../architecture/data-plane.md](../architecture/data-plane.md) §4.5 ·
  [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)

## 11. References

- Tor specifications (circuit teardown semantics) — https://spec.torproject.org/
- WireGuard (stateless-restart precedent) — https://www.wireguard.com/
