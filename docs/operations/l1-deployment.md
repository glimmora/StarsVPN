# L1 Deployment Runbook — Operations

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §10 ·
**Chain-level design:** [../blockchain/l1-deployment.md](../blockchain/l1-deployment.md) ·
**Environment policy:** [../SPEC.md](../SPEC.md) Part XXIII

## 1. Purpose

Define the operator-level runbook for deploying the StarsVPN L1 from a validated genesis to
production mainnet: pre-flight checks, environment-separation enforcement, the deployment steps
through official Avalanche tooling, post-deployment verification, and rollback criteria. Exact
commands follow the tooling version pinned **when M1 ships**; this file fixes the procedure that
those commands will execute.

## 2. Scope

Chain deployment operations only. Genesis content is
[../blockchain/genesis.md](../blockchain/genesis.md); contract deployment is
[../contracts/overview.md](../contracts/overview.md); validator onboarding is
[validator-installation.md](validator-installation.md); the chain-level design rationale is
[../blockchain/l1-deployment.md](../blockchain/l1-deployment.md) — this runbook must never
contradict it.

## 3. Background & research

The official Avalanche L1 documentation and the `avalanche-deploy` tooling define the supported
path: prepare the chain's genesis configuration, register the chain with the P-Chain, deploy the
ACP-99 validator-manager contracts on the L1, and register validators through P-Chain
transactions coordinated by Warp messaging. The earlier `avalanche-cli` is recognized upstream
material; StarsVPN pins one official tool at M1 and records it in the deployment artifacts.
Under ACP-77 a new L1 is sovereign from creation — StarsVPN never migrates a legacy subnet.

## 4. Design

### 4.1 Pre-flight checks (every environment)

| # | Check | Pass criterion |
|---|---|---|
| 1 | Release pin | AvalancheGo, Subnet-EVM, icm-contracts release triplet pinned and recorded |
| 2 | Genesis reproducible | checksummed artifact rebuilt from source of truth matches |
| 3 | Allocation sum | exactly **21,000,000 STV** (21,000,000 × 10^18 wei) across all pools; supply invariant test green |
| 4 | Chain ID | candidate **42661** confirmed final in the artifact — finalized before any public deployment |
| 5 | No minting precompile | disabled in the genesis configuration |
| 6 | Fee configuration | final, STV-denominated ([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)) |
| 7 | Manager wiring | ACP-99 `ValidatorManager` + staking manager interface-verified against the pinned release ([ADR-0005](../adr/0005-native-staking-manager.md)) |
| 8 | Key inventory | environment-specific keys generated per [../validators/key-management.md](../validators/key-management.md); **no production key in or from any non-production environment** |
| 9 | Monitoring | runway and health monitoring enabled **before** the first validator goes live ([monitoring.md](monitoring.md)) |

### 4.2 Environment separation enforcement

Master spec Part XXIII fixes five environments: local development → automated CI test network →
Fuji testnet → StarsVPN staging → production mainnet. Gates per
[../blockchain/l1-deployment.md](../blockchain/l1-deployment.md) §4.3; promotion is
one-directional and a failed gate means **rebuild, never fix in place**. Four hard rules apply at
every step, with no exception process:

- never reuse production private keys outside production;
- never deploy unreviewed contracts to mainnet;
- never mint real tokens without explicit authorization;
- never register real validators or move funds without explicit authorization.

### 4.3 Deployment steps (design; executable when M1 ships)

1. **Local:** build the genesis locally; run the checksum and alloc-sum verification; launch a
   multi-validator local L1 with the official tooling; deploy/pre-wire the ValidatorManager and
   staking manager; exercise the full registration/removal lifecycle against the local P-Chain
   simulation.
2. **CI network:** replay the sequence per commit with ephemeral keys and a hard-reset cadence;
   the full suite must be green on the pinned release triplet.
3. **Fuji:** repeat against the public P-Chain with Fuji-only keys and Fuji AVAX; prove two-phase
   registration/removal with real Warp messages and wallet onboarding.
4. **Staging:** production-like configuration, distinct key ceremony, monitoring and load drills;
   the operations role executes this runbook end-to-end as its exit gate.
5. **Mainnet:** governance sign-off and audits complete; every P-Chain registration is an
   explicitly authorized, individually signed-off action — never scripted.

### 4.4 Post-deployment verification

- L1 JSON-RPC responds and reports the finalized chain ID (candidate 42661).
- Blocks are produced and finalized consistently across the bootstrap validator set.
- The on-chain validator set matches the planned bootstrap set on **both** the manager and the
  P-Chain view.
- Genesis balances reconcile to the 21,000,000 STV allocation.
- Each validator's AVAX fee balance and runway read back correctly
  ([../validators/avax-fees.md](../validators/avax-fees.md) §4.2).

### 4.5 Rollback criteria

- Any failed pre-flight check: abort; discard the artifact; rebuild from the source of truth.
- Environment gate failure: discard the environment; do not patch it.
- Partial registration (deadline expiry pending): let the pending record lapse and re-initialize
  — never force-complete without a valid Warp message
  ([../validators/registration.md](../validators/registration.md) §4.3).
- Post-mainnet failure: no chain-history rollback — forward fix through the emergency upgrade
  path ([upgrades.md](upgrades.md) §4.3) and incident response
  ([../security/incident-response.md](../security/incident-response.md)).

```mermaid
flowchart LR
    L["Local devnet"] --> C["CI network"]
    C --> F["Fuji testnet"]
    F --> S["StarsVPN staging"]
    S --> P["Production mainnet"]
```

## 5. Dependencies

Official `avalanche-deploy` tooling; pinned upstream release triplet; P-Chain access (Fuji, then
mainnet); monitoring enabled from the first validator; governance sign-off for mainnet.

## 6. Security assumptions

Upstream tooling executes registration transactions correctly; key ceremonies are audited;
production keys exist only inside production infrastructure.

## 7. Limitations

No StarsVPN L1 has been deployed to any network; this runbook is unvalidated until executed on
local, Fuji, and staging. P-Chain fee amounts are runtime reads and never hardcoded
([SPEC-CANON.md](../../SPEC-CANON.md) §2). The staking-manager interface remains contingent on
the pinned icm-contracts release.

## 8. Test requirements

Reproducible-genesis checksum and alloc-sum tests; local multi-validator boot; two-phase
registration/removal against the local simulation then Fuji; environment-separation audit (CI
secret scanning verifies no key material crosses environments); drained-wallet runway alert drill
on staging ([../testing/blockchain-testing.md](../testing/blockchain-testing.md),
[../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)), with an
**UPSTREAM DEPENDENCY** element — the executing tooling is official Avalanche software pinned
when M1 ships; no deployment has occurred.

## 10. Related documents

- [installation.md](installation.md) · [validator-installation.md](validator-installation.md) ·
  [monitoring.md](monitoring.md) · [upgrades.md](upgrades.md) · [recovery.md](recovery.md)
- [../blockchain/l1-deployment.md](../blockchain/l1-deployment.md) ·
  [../blockchain/genesis.md](../blockchain/genesis.md) ·
  [../blockchain/validator-manager.md](../blockchain/validator-manager.md)
- [../validators/registration.md](../validators/registration.md) ·
  [../validators/avax-fees.md](../validators/avax-fees.md)
- [ADR-0001](../adr/0001-avalanche-l1-selection.md) ·
  [ADR-0004](../adr/0004-validator-management.md) ·
  [ADR-0005](../adr/0005-native-staking-manager.md)

## 11. References

- L1 deployment (avalanche-deploy) — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Staking & validator management — https://build.avax.network/blog/staking-and-validator-management
