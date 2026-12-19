# Blockchain Security — Sovereign L1 Risks and Their Bounded Mitigations

**Status:** PROPOSED (no chain is deployed; no audit exists) · **Spec:** [../SPEC.md](../SPEC.md) §38 · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §2

## 1. Purpose

Analyze the security risks specific to the StarsVPN sovereign Avalanche L1: a small validator set,
Warp-message misvalidation, validator churn abuse, P-Chain fee exhaustion, upgrade coordination,
and the absence of inherited Primary Network security — with the testing hooks that must prove each
mitigation.

## 2. Scope

The L1 as consensus and settlement infrastructure. Validator operational security is
[validator-security.md](validator-security.md); contract-level attacks are
[smart-contract-security.md](smart-contract-security.md); the lifecycle design is
[../blockchain/validator-manager.md](../blockchain/validator-manager.md).

## 3. Background & research

A sovereign L1 under ACP-77 (https://build.avax.network/docs/acps/77-reinventing-subnets) runs its
own validator set coordinated with the P-Chain via ACP-99
(https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract) and
Warp messaging (https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger).
Sovereignty is a double-edged control: StarsVPN governs its own membership but **inherits none** of
the Primary Network's security properties. The master spec (§38) demands the chain be assessed
independently, which this file does at design level.

## 4. Design — risk analysis

### 4.1 Small-validator-set risks (growth phase)

- **Censorship.** A colluding weight share can exclude settlement/refund transactions from blocks.
  Client impact is bounded by [ADR-0019](../adr/0019-blockchain-vpn-separation.md): active circuits
  forward until the authorization TTL expires, and permissionless refunds resume when inclusion
  does — but new sessions and refunds **are** censorable. Mitigations: admission policy, churn
  limits from the pinned icm-contracts release, growth plan, inclusion-delay monitoring, staging
  censorship drills. Residual risk: real while the set is small; honest disclosure is mandatory.
- **Collusion thresholds.** The decisive threshold is consensus-level (a quorum of the L1's weight).
  At quorum compromise, the attacker can finalize arbitrary state and forge L1→P-Chain Warp
  attestations — the same assumption that already underwrites the chain's consensus
  ([../blockchain/warp-messaging.md](../blockchain/warp-messaging.md) §4.4). Sub-quorum collusion
  enables censorship and finality delay only. Mitigation: stake-backed admission
  ([ADR-0005](../adr/0005-native-staking-manager.md)) plus weight-concentration monitoring.
  Residual: sub-quorum abuse is detectable but not preventable; quorum compromise is chain
  compromise.
- **Liveness/finality dependence.** L1 outages degrade only authorization, settlement, refunds, and
  eligibility changes ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)) — bounded continuity,
  never marketed as offline mode. Mass AVAX-fee lapse can stall the chain
  ([validator-security.md](validator-security.md) §4.2).

### 4.2 Warp message misvalidation

Warp is the only P-Chain↔L1 trust channel (validator-set coordination). StarsVPN adds **no custom
verification code** and relies on the pinned releases. Misvalidation risks
([../blockchain/warp-messaging.md](../blockchain/warp-messaging.md) §4.5): stale-message acceptance
(replayed attestations), quorum-threshold misconfiguration, and implementation drift between
upstream releases. An attacker without P-Chain signing power cannot forge a validator registration;
a relayer can only delay/drop (liveness, not integrity). Defenses: upstream freshness checks plus
explicit forgery/replay negative tests in CI; release-pin verification tests
([../blockchain/upgrades.md](../blockchain/upgrades.md)). Residual: P-Chain-side quorum behavior is
an external assumption StarsVPN documents but cannot control.

### 4.3 Validator churn abuse

Two-phase registration/removal (L1 initiation → P-Chain transaction → Warp attestation) makes
membership changes slow and public — an asset. Abuse vectors: (a) rapid join/leave cycling to
reset observable history or dodge consequence windows; (b) churn-timed attacks around
scheduled upgrades; (c) pushing membership churn to its limits to destabilize consensus weight.
Mitigations: upstream churn limits are used verbatim from the pinned icm-contracts release
([ADR-0004](../adr/0004-validator-management.md)); lifecycle events are monitored
([../validators/monitoring.md](../validators/monitoring.md)); weight-concentration alerts. Residual:
upstream churn semantics are unverified until pin time — an explicit open question with candidate
handling "use upstream limits unmodified".

### 4.4 P-Chain fee exhaustion

L1 validators pay continuous P-Chain AVAX operational fees read from live parameters at runtime
([SPEC-CANON.md](../../SPEC-CANON.md) §2). Attack paths: compromising the owner wallet to drain the
fee balance; deliberately exhausting many validators' balances; or fee-parameter spikes making
runways collapse network-wide. A lapsed validator drops out of the active set; enough simultaneous
lapses stall the chain. Defenses: runway monitoring with candidate alert thresholds (≤90/30/7 days),
top-up procedures, safe removal while still covered, and lapse drills
([../validators/avax-fees.md](../validators/avax-fees.md) §4.2–§4.6). Residual: a coordinated
drain-and-lapse event remains a griefing vector; recovery requires re-registration, and upstream
lapse mechanics are unverified at pin time.

### 4.5 Upgrade coordination risks

The L1 pins a release triplet (AvalancheGo + Subnet-EVM + icm-contracts); every upgrade is a
coordinated network event ([../blockchain/upgrades.md](../blockchain/upgrades.md)). Risks: consensus
incompatibility (a partial upgrade forks the chain), migration of validator-manager state across
manager contract versions, and future precompile activation (Quill ML-DSA) which is a consensus
change gated behind [ADR-0007](../adr/0007-quill-integration.md). Defenses: release-tracking pipeline,
pin-verification tests in CI, staging-network rehearsals, and the rule that StarsVPN never deploys
an unaudited experimental fork. Residual: upgrade execution is operational risk that no design fully
removes; the chain is young upstream too.

### 4.6 No inherited Primary Network security

StarsVPN's settlement security is exactly as strong as the StarsVPN L1 validator set — its size,
stake backing, distribution, and honesty. The Primary Network/P-Chain contributes only membership
anchoring (ACP-99) and message attestation (Warp); it does **not** validate StarsVPN transactions,
and its large validator set does not transfer any security property. Documents must never imply
otherwise ([overview.md](overview.md) §4.5).

### 4.7 Unauthorized validator registration

Blocked by construction: registration completes only after a P-Chain transaction the P-Chain
actually accepted, attested back via Warp ([ADR-0004](../adr/0004-validator-management.md)).
Forged or replayed registrations fail verification. Wrapper policy contracts add admission
requirements in front of the official manager without modifying it. Residual: an adversary with
P-Chain signing power is inside a different threat (state-level), documented, not solved.

## 5. Dependencies

Pinned upstream releases; ACP-99 ValidatorManager + NativeTokenStakingManager (preferred candidate,
[ADR-0005](../adr/0005-native-staking-manager.md)); P-Chain liveness; monitoring stack.

## 6. Security assumptions

Upstream Warp/manager correctness at the pinned releases; P-Chain availability for lifecycle
operations; honest quorum of L1 validators; fee-parameter reads from standard P-Chain interfaces.

## 7. Limitations

No StarsVPN chain exists on any network; all thresholds and drill designs are candidates.
Upstream-owned semantics (churn limits, lapse behavior, upgrade mechanics) are policy until
verified against the pinned release.

## 8. Test requirements

All hooks live in [../testing/blockchain-testing.md](../testing/blockchain-testing.md): lifecycle
state-machine tests with a P-Chain simulator; Warp forgery/replay/staleness negative tests;
churn-limit and weight tests; censorship and inclusion-delay drills on a staging set; validator
failure/Byzantine-behavior/network-partition/liveness/finality scenarios (master spec §38);
fee-lapse and recovery drills ([../testing/validator-testing.md](../testing/validator-testing.md)).

## 9. Implementation status

**PROPOSED** — analysis of a chain that does not exist; no audit, no deployment, no benchmarks
(vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)). Quill precompile activation path:
UPSTREAM DEPENDENCY.

## 10. Related documents

- [threat-model.md](threat-model.md) · [validator-security.md](validator-security.md) ·
  [smart-contract-security.md](smart-contract-security.md) · [overview.md](overview.md)
- [../blockchain/validator-manager.md](../blockchain/validator-manager.md) ·
  [../blockchain/warp-messaging.md](../blockchain/warp-messaging.md) ·
  [../blockchain/upgrades.md](../blockchain/upgrades.md) · [../blockchain/consensus.md](../blockchain/consensus.md)
- [../adr/0004-validator-management.md](../adr/0004-validator-management.md) ·
  [../adr/0005-native-staking-manager.md](../adr/0005-native-staking-manager.md) ·
  [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- AvalancheGo — https://github.com/ava-labs/avalanchego · Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
