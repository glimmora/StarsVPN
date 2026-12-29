# L1 Deployment Runbook (Design-Level)

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §13 ·
**Environment policy:** [../SPEC.md](../SPEC.md) Part XXIII

## 1. Purpose

Define the design-level runbook for deploying the StarsVPN L1: the order of operations, the
official tooling used, the artifacts that must exist first, and the hard safety rules (especially
key isolation and environment separation). Exact command names and flags are **not** fixed here —
they follow the pinned tooling version at deployment.

## 2. Scope

The chain-deployment procedure only: tooling, genesis preparation, validator bootstrap, P-Chain
registration, sovereignty posture, and environment progression. Contract deployment is owned by
[../contracts/overview.md](../contracts/overview.md); genesis content by [genesis.md](genesis.md);
validator operations by [../validators/overview.md](../validators/overview.md).

## 3. Background & research

The official L1 documentation and the `avalanche-deploy` tooling page define the supported way to
create and manage Avalanche L1s: prepare the chain's genesis configuration, register the chain with
the P-Chain, deploy the ACP-99 validator-manager contracts on the L1, and register validators
through P-Chain transactions. Under ACP-77, L1s are sovereign from the outset when created with
current tooling; the ACP-77 "conversion" transaction set exists for migrating legacy subnets into
L1s. StarsVPN never migrates a legacy subnet — it only ever creates new sovereign L1s — so the
conversion path is noted here only so operators recognize it in upstream material; it is not part
of the StarsVPN path.

## 4. Design

### 4.1 Preconditions (all environments)

1. **Release pin:** the AvalancheGo release, Subnet-EVM release (tag + commit), and
   `icm-contracts` release are pinned and recorded in the deployment artifacts
   ([subnet-evm.md](subnet-evm.md), [upgrades.md](upgrades.md)).
2. **Reproducible genesis:** final, checksummed genesis artifact — chain ID finalized (candidate
   `42661`), STV allocation exact ([genesis.md](genesis.md)), fee configuration final
   ([gas-and-fees.md](gas-and-fees.md)), no minting precompile enabled.
3. **Validator-manager wiring:** ACP-99 `ValidatorManager` and staking-manager contracts selected
   per [ADR-0005](../adr/0005-native-staking-manager.md), interface-verified against the pinned
   upstream release.
4. **Key inventory:** environment-specific keys generated and stored per
   [recovery.md](recovery.md) — P-Chain operational wallets, node identity keys, STV pool
   wallets. **Production keys are never generated in, imported into, or reused from any
   non-production environment** (master spec Part XXIII).

### 4.2 Deployment steps (design level)

| Step | Action | Notes |
|---|---|---|
| 1 | Build and verify the reproducible genesis locally | checksum + alloc-sum test = 21,000,000 × 10^18 wei exactly |
| 2 | Launch the L1 on a local multi-validator network with the official tooling | P-Chain behavior exercised via the local simulation |
| 3 | Deploy / pre-wire the ValidatorManager and staking manager on the L1 | lifecycle state machine exercised before any external registration |
| 4 | Register the initial validator set through the P-Chain transactions of the pinned tooling | each registration is an explicit, authorized action — never scripted against production without sign-off |
| 5 | Fund each validator's P-Chain operational wallet with AVAX for continuous fees | amounts from live parameters ([p-chain.md](p-chain.md)); runway monitoring enabled **before** the first validator is live |
| 6 | Repeat the full sequence on the next environment only after the exit checklist passes | see 4.3 |

### 4.3 Environment progression (master spec Part XXIII)

| Environment | Purpose | Keys | Exit gate |
|---|---|---|---|
| Local development | genesis validation, contract tests, lifecycle drills | throwaway keys | reproducible genesis + supply invariant + lifecycle tests green |
| Automated CI test network | regression suite, upgrade rehearsals | ephemeral CI keys, hard-reset cadence | full suite green on the pinned release triplet |
| Fuji testnet | real P-Chain interaction, Warp flows, wallet onboarding | Fuji-only keys; Fuji AVAX | two-phase registration/removal proven against the public P-Chain |
| StarsVPN staging network | production-like configuration, monitoring, load drills | staging keys, distinct ceremony | runbook executed end-to-end by the operations role |
| Production mainnet | the one sovereign L1 | production keys, secure-generation ceremony | governance sign-off, audits complete, explicit authorization for every registration |

Promotion is one-directional: an environment is rebuilt, never "fixed in place" after a failed gate.
A genesis or contract artifact that fails a gate is discarded and rebuilt from the source of truth.

### 4.4 P-Chain registration and sovereignty

- The L1 and its validators are registered on the P-Chain using the transactions defined by the
  pinned AvalancheGo release and the official tooling; exact transaction names and fields are read
  from that release, not from this document.
- Registration is an **authorization-gated** action: master spec Part XXIII forbids registering
  real validators or moving funds without explicit authorization.
- The P-Chain records the validator's node identity and public signing key material; this is what
  later enables Warp signature aggregation ([warp-messaging.md](warp-messaging.md),
  [validator-manager.md](validator-manager.md)).

## 5. Dependencies

Official `avalanche-deploy` tooling; pinned AvalancheGo + Subnet-EVM + icm-contracts releases;
P-Chain access (Fuji then mainnet); monitoring stack enabled from the first validator.

## 6. Security assumptions

- Upstream tooling performs the registration transactions correctly; StarsVPN adds no consensus
  forks or local consensus-affecting patches.
- Key ceremonies are audited; production keys exist only within production infrastructure.

## 7. Limitations

- No deployment has occurred; this runbook is unvalidated until executed on local + Fuji + staging.
- Continuous P-Chain AVAX fee amounts are runtime-dependent and must never be hardcoded.
- The staking-manager interface remains contingent on the pinned icm-contracts release
  ([ADR-0005](../adr/0005-native-staking-manager.md)).

## 8. Test requirements

Reproducible-genesis checksum test; alloc-sum test; local multi-validator boot; two-phase
registration/removal against the local P-Chain simulation and then Fuji; environment-separation
audit (verify no key material is shared across environments — CI secret scanning, gitleaks);
runway-alerting test with a deliberately drained operational wallet on staging.

## 9. Implementation status

**PROPOSED** — the runbook is designed; no StarsVPN L1 has been deployed to any network, and no
environment beyond local exists. Tooling-specific commands will be added by the operations documents
when a release triplet is pinned.

## 10. Related documents

- [overview.md](overview.md) · [genesis.md](genesis.md) · [subnet-evm.md](subnet-evm.md) ·
  [validator-manager.md](validator-manager.md) · [p-chain.md](p-chain.md) ·
  [upgrades.md](upgrades.md) · [recovery.md](recovery.md)
- [../operations/l1-deployment.md](../operations/l1-deployment.md) — operator-level installation
  runbook · [../operations/validator-installation.md](../operations/validator-installation.md)
- [ADR-0001 — Sovereign Avalanche L1 selection](../adr/0001-avalanche-l1-selection.md) ·
  [ADR-0004 — Validator management](../adr/0004-validator-management.md)
- [../../SPEC-CANON.md](../../SPEC-CANON.md) §2, §10 · [../SPEC.md](../SPEC.md) Part XXIII

## 11. References

- L1 deployment (avalanche-deploy) — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
