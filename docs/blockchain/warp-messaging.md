# Warp Messaging — Cross-Chain Message Verification for the L1

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2

## 1. Purpose

Explain Warp messaging as the coordination channel between the StarsVPN L1 and the P-Chain: what it
is, the message structure and lifecycle (emit → aggregate → relay → verify on destination), where
StarsVPN uses it (validator-set coordination), and the security model including misvalidation
risks.

## 2. Scope

The Warp mechanism itself. The protocol that uses it (two-phase validator lifecycle) is
[validator-manager.md](validator-manager.md); the P-Chain relationship is [p-chain.md](p-chain.md).

## 3. Background & research

Warp is Avalanche's native cross-chain messaging layer: a message emitted on a source chain is
signed by a quorum of that chain's *validator set* (BLS signature aggregation over consensus
weight), and a destination chain verifies the aggregate signature before accepting the message.
The official Warp Messenger precompile documentation in the Subnet-EVM/Avalanche L1 stack defines
the on-chain interface contracts use to send and verify Warp messages. The key property: the
*relayers* moving messages are untrusted — the cryptography, not the transport, carries the
security.

## 4. Design

### 4.1 What a Warp message is (general structure)

A Warp message comprises, conceptually:

1. **Source and destination chain identification** — which chain emitted it, which chain may
   accept it (the L1, the P-Chain, or another chain).
2. **A unique message reference** — assigned at emission, making messages individually
   addressable.
3. **An application payload** — for StarsVPN: validator registration/removal/uptime data consumed
   by the ACP-99 ValidatorManager.
4. **The aggregate BLS signature** — attached after aggregation, attesting that a quorum of the
   source chain's validators signed this exact message.

The exact byte encoding, hashing scheme, and signature layout are defined by the pinned
AvalancheGo/Subnet-EVM releases and must be read from them — never re-specified or invented here.
On the L1, contracts interact with Warp through the official Warp Messenger precompile interface
(documented in the Subnet-EVM precompile set); its address is read from the pinned release.

### 4.2 Lifecycle: emit → aggregate → relay → verify

```mermaid
flowchart LR
    E["Emit: contract calls the Warp Messenger precompile on the source chain"] --> A["Aggregate: a quorum of the source chain's validators BLS-signs the message"]
    A --> R["Relay: an untrusted off-chain relayer carries message plus aggregate signature to the destination"]
    R --> V["Verify: the destination checks the aggregate signature against the registered source validator set"]
    V --> X["Execute: destination-side logic consumes the verified message"]
```

1. **Emit:** an authorized source-chain contract emits a message via the Warp Messenger precompile —
   for StarsVPN, the L1's ValidatorManager (registration/removal initiations).
2. **Aggregate:** the message is signed by a quorum of the *source chain's current* validators —
   L1 validators for L1→P-Chain messages; Primary Network validators for P-Chain→L1 messages. The
   quorum threshold is upstream configuration, read from the pinned release, never assumed.
3. **Relay:** off-chain relayers (untrusted) deliver the message and its aggregate signature. A
   relayer can delay or drop messages (liveness annoyance) but cannot forge them (integrity).
4. **Verify on destination:** the destination verifies the aggregate signature against the source
   chain's *registered* validator set — the P-Chain tracks the L1's set through the ACP-99
   registration flow, and the L1's node tracks the P-Chain; verification happens before any
   destination contract sees the message.
5. **Execute:** only after verification does the destination-side contract act on the payload.

### 4.3 Where StarsVPN uses Warp (and where it does not)

- **Production use at v0.1.0: validator-set coordination only** — the ACP-99 two-phase
  registration/removal flow and the associated P-Chain attestations
  ([validator-manager.md](validator-manager.md), [p-chain.md](p-chain.md)).
- **Not used at genesis:** cross-chain token transfers (ICTT-style), messaging to other L1s, or
  any bridge-like functionality. Any future cross-chain use is a separate design decision with its
  own threat model and governance approval — the single-chain settlement rule
  (`SPEC-CANON.md` §2: no second StarsVPN chain) constrains Warp to external coordination, not
  StarsVPN-internal settlement.

### 4.4 Security model

- **Unforgeability:** producing an accepted message requires a quorum of the *source chain's*
  validator weight. Forging a validator registration against StarsVPN requires P-Chain signing
  power; forging an L1→P-Chain message requires compromising a quorum of the L1's validators —
  the same assumption that already underwrites the L1's consensus ([consensus.md](consensus.md)).
- **Freshness/replay:** a message is bound to its source chain, destination, and unique reference;
  replaying a stale attestation must fail verification against the current registered validator
  set. StarsVPN relies on the upstream implementation for these checks and tests them explicitly
  (negative tests below) rather than assuming them.
- **Relayer independence:** no funds, keys, or authority are given to relayers; a hostile relayer
  can at worst delay a lifecycle operation.

### 4.5 Misvalidation risks (honest list)

| Risk | Exposure | Mitigation |
|---|---|---|
| Compromised L1 validator quorum forges an L1→P-Chain message | attacker-influenced registration data reaches the P-Chain | same stake-backed honesty assumption as consensus; stake weights and admission policy ([validator-manager.md](validator-manager.md)) |
| P-Chain-side quorum issue | attested validator data on the L1 is wrong | external assumption on Primary Network security — documented, not controllable |
| Stale-message acceptance | old registrations/attestations replayed | upstream freshness checks + explicit replay/forgery negative tests |
| Unverified relayer tampering | none beyond delay/drop | cryptography carries integrity; relayer monitoring for liveness only |
| Implementation drift between releases | verification semantics change silently | release-tracking pipeline ([upgrades.md](upgrades.md)); pin verification tests in CI |

## 5. Dependencies

Pinned AvalancheGo + Subnet-EVM releases (message format, precompile interface, verification);
ValidatorManager contracts (the only StarsVPN consumer at v0.1.0); P-Chain accessibility.

## 6. Security assumptions

- Upstream Warp verification is correct for the pinned releases; StarsVPN adds no custom
  verification code.
- The registered-validator-set tracking on both sides (P-Chain of the L1; L1 of the P-Chain) is
  accurate and current.

## 7. Limitations

- No Warp message has ever been sent or verified by StarsVPN in any environment.
- Exact encodings, addresses, and quorum thresholds are pinned-release properties, deliberately not
  restated here.
- Warp usage is intentionally narrow (validator coordination); anything beyond that is out of scope
  until separately designed and approved.

## 8. Test requirements

Emission → aggregation → relay → verify → execute round-trip on a local network with P-Chain
simulation; P-Chain→L1 and L1→P-Chain direction tests; forgery tests (invalid aggregate
signature, wrong source set, tampered payload); replay/staleness tests (resubmitting consumed
messages must fail); quorum-threshold behavior tests; relayer-down drills (liveness degradation
without integrity impact).

## 9. Implementation status

**PROPOSED** — no StarsVPN Warp integration exists on any network; the lifecycle above is design
level, validated only by the planned local/Fuji tests.

## 10. Related documents

- [overview.md](overview.md) · [validator-manager.md](validator-manager.md) · [p-chain.md](p-chain.md) ·
  [subnet-evm.md](subnet-evm.md) · [consensus.md](consensus.md)
- [../validators/registration.md](../validators/registration.md)
- [../architecture/avalanche-l1.md](../architecture/avalanche-l1.md)
- [ADR-0004 — Validator management](../adr/0004-validator-management.md) ·
  [ADR-0001 — Sovereign Avalanche L1 selection](../adr/0001-avalanche-l1-selection.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2

## 11. References

- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- AvalancheGo — https://github.com/ava-labs/avalanchego
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
