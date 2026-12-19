# Recovery Diagram — Node Crash, Circuit Rebuild, Escrow Refund, Key Recovery

**Status:** PROPOSED (diagram pack, design corpus) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §4, §7

## 1. Purpose and scope

The four recovery paths of StarsVPN: VPN node crash recovery, client-side circuit rebuild, escrow
refund on failure, and node/validator key recovery — all designed client-protection-first, with the
kill switch as the mandatory backstop.

## 2. Recovery paths

```mermaid
flowchart TB
    CR["VPN node crash, restart, or eviction"]
    TE["Circuits through the failed node tear down"]
    KS["Client kill switch blocks traffic immediately"]
    RB["Client selects a fresh route - diversity rules reapplied"]
    EB["Escrow budget reused up to the cap, or session renegotiated"]
    UP["Traffic resumes on the new circuit"]

    UF["Provider withholds receipts or session fails early"]
    DW["Dispute window runs, candidate duration"]
    RF["Unused escrow refunded to the client - permissionless after expiry"]

    LK["Node or validator key loss or compromise suspected"]
    IR["Isolate the affected role - combined operators keep mandates separate"]
    RR["Rotate keys - provider via re-registration, validator via documented procedure"]
    AC["Account recovery follows wallet-tier paths - Quill recovery is upstream gated"]

    CR --> TE
    TE --> KS
    KS --> RB
    RB --> EB
    EB --> UP
    UF --> DW
    DW --> RF
    LK --> IR
    IR --> RR
    IR --> AC
```

## 3. Escrow states across recovery

```mermaid
stateDiagram-v2
    [*] --> Locked : client locks STV session budget
    Locked --> InUse : circuit starts, vouchers accrue
    InUse --> Settled : batch settlement verified and executed
    InUse --> Failed : circuit failure or provider fault
    Settled --> Refunded : unused remainder claimable after the dispute window
    Failed --> Refunded : permissionless refund after window expiry
    Settled --> Disputed : challenge filed with objective evidence
    Disputed --> Resolved : appeal concludes, payouts adjusted or penalties applied
    Resolved --> [*]
    Refunded --> [*]
```

## 4. What the diagrams show

**Node crash recovery:** circuit state on a relay is short-lived; when a node dies or restarts, the
circuits through it tear down, the client kill switch blocks all traffic immediately (mandatory on every
client platform), and the client rebuilds a fresh circuit from the signed directory with the diversity
rules reapplied. The existing escrow budget is reused up to the cap or the session is renegotiated
gracefully — forwarding beyond escrow exhaustion must never create unpaid debt, and a crashed node
retains no unnecessary session state. **Escrow refund on failure:** refunds are permissionless after the
dispute window (candidate duration), so a hostile or absent provider cannot strand client funds;
challenges need objective evidence plus an appeal process, never allegations. **Key recovery:**
provider identity keys (ML-DSA-65) rotate via re-registration under the on-chain registry; validator
key procedures follow the documented key-management runbook. Because provider identities are separate
from validator identities and combined operators isolate processes, keys, permissions, interfaces, and
records, one role's compromise does not cascade into the other. Account-level recovery follows the
wallet-tier paths — Quill-compatible account recovery is upstream-gated. **Client crash:** nodes tear
down on circuit-expiry timeout and the kill switch prevents leaks on restart. Honest limits: recovery
is detection-driven — a silently misbehaving node is caught only to the extent receipts, health scoring,
and evidence-gated penalties allow; refund timing is bounded by the dispute-window duration; nothing
depicted is implemented.

## 5. Related documents

- [../nodes/recovery.md](../nodes/recovery.md) · [../nodes/operations.md](../nodes/operations.md) · [../nodes/monitoring.md](../nodes/monitoring.md)
- [../routing/failure-recovery.md](../routing/failure-recovery.md)
- [../payments/refunds.md](../payments/refunds.md) · [../payments/disputes.md](../payments/disputes.md)
- [../blockchain/recovery.md](../blockchain/recovery.md) · [../validators/key-management.md](../validators/key-management.md)
- [../operations/recovery.md](../operations/recovery.md) · [../operations/backup.md](../operations/backup.md)
- [../quill/recovery.md](../quill/recovery.md) · [../clients/kill-switch.md](../clients/kill-switch.md)
- [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- Companion packs: [payment-flow.md](payment-flow.md) · [validator-lifecycle.md](validator-lifecycle.md) · [upgrade-process.md](upgrade-process.md) · [onion-routing.md](onion-routing.md)

## 6. Test requirements

Every failure class in the data-plane failure table drives a recovery test: relay death, excess loss,
authentication failure, client crash, escrow exhaustion; a hostile-provider refund drill after window
expiry; kill-switch verification on crash and restart ([../testing/recovery.md](../testing/recovery.md),
[../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/payment-testing.md](../testing/payment-testing.md)).

## 7. Implementation status

**PROPOSED** — all recovery flows are design artifacts; no node, contract, or client exists to recover.
The dispute-window duration is a candidate parameter ([SPEC-CANON.md](../../SPEC-CANON.md) §7).

## 8. References

- Tor specifications (circuit failure handling precedent) — https://spec.torproject.org/
- WireGuard (tunnel teardown baseline) — https://www.wireguard.com/
- Avalanche L1s (validator operations context) — https://build.avax.network/docs/avalanche-l1s
- ACP-99 (validator lifecycle context) — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Quill (account recovery dependency) — https://www.avalanche.com/quill
