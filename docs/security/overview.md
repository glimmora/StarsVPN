# Security Program Overview — Assurance Goals, Control Inventory, Directory Index

**Status:** PROPOSED (entire program; nothing deployed or audited) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §0, §6, §10 · **Spec:** [../SPEC.md](../SPEC.md) §37–§42

## 1. Purpose

Present the StarsVPN security program at a glance: what the system tries to assure, against whom,
which controls exist per layer (and in what honest state), how this directory is organized, and
what the program explicitly does **not** promise. This file is the index into the security corpus;
the canonical threat catalog is [threat-model.md](threat-model.md).

## 2. Scope

All StarsVPN layers: clients, VPN data/control planes, the settlement contracts, the sovereign L1,
the Quill-era account stack, and economics/governance. Reporting policy lives in
[../../SECURITY.md](../../SECURITY.md); incident handling in [incident-response.md](incident-response.md).

## 3. Background & research

The program inherits the master spec's threat list (§37) and privacy rules (§41–§42), the ADR
decisions ([ADR-0004](../adr/0004-validator-management.md)…[ADR-0019](../adr/0019-blockchain-vpn-separation.md)),
and the boundary analysis of
[../architecture/security-boundaries.md](../architecture/security-boundaries.md). Anonymity-literature
honesty rules (Tor, Loopix, Outfox lessons) are summarized in
[../research/traffic-analysis.md](../research/traffic-analysis.md).

## 4. Design

### 4.1 Assurance goals

1. **Payload confidentiality per hop** — onion layers under hybrid X25519 + ML-KEM-768 keys,
   epoch-based forward secrecy via rekeying ([ADR-0011](../adr/0011-onion-routing.md)).
2. **Authenticity and integrity** — ML-DSA-65 node identity at circuit setup; per-hop AEAD;
   replay windows and circuit nonces.
3. **Bounded financial exposure** — escrow caps every session; refunds are permissionless after
   expiry; settlement is idempotent ([ADR-0016](../adr/0016-micropayments.md),
   [ADR-0017](../adr/0017-escrow-and-settlement.md)).
4. **Evidence-based accountability** — penalties only on objective evidence plus appeal; never
   allegations or raw uptime ([ADR-0006](../adr/0006-provider-staking.md)).
5. **Chain integrity** — 21,000,000 STV hard cap, no minting precompile, supply invariant tests.
6. **Knowledge minimization per role** — entry/middle/exit see only their slice; no client-identifying
   data on-chain ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)).
7. **Degraded-but-honest availability** — forwarding survives L1 outage only within the
   authorization TTL; this is bounded continuity, not an offline guarantee.
8. **Cryptographic agility** — versioned suite registry; PQ-required clients refuse classical-only
   fallback ([ADR-0018](../adr/0018-cryptographic-agility.md)).

These are design goals, not achieved guarantees: the goal set itself excludes absolute anonymity
(§4.4) and full blockchain post-quantum status (Quill is upstream, not active).

### 4.2 Adversary model summary

The full capability matrix (conditions × impact × detection × mitigation × residual risk) is
[threat-model.md](threat-model.md) §4.1. In one line each: global passive observers correlate but
cannot decrypt; global active adversaries face authenticated layers and replay windows; a CRQC
breaks recorded classical material and CLASSICAL wallets but not v1 transport; single honest relays
see only their hop; colluding entry+exit defeat path privacy for affected circuits; Sybil clusters
face stake costs; eclipse is possible by directory omission in v1; endpoint compromise defeats
everything; small-validator-set collusion can censor settlement; compromised RPC providers profile
queries; governance capture is bounded by timelocks and immutable invariants.

### 4.3 Control inventory by layer

| Layer | Primary controls | Status |
|---|---|---|
| Client | Kill switch, DNS/IPv6 leak protection, PQ-required downgrade refusal, signed releases | PROPOSED |
| Data plane | Hybrid KEM handshake, nested AEAD, replay windows, rekeying, optional padding/covers | PROPOSED |
| Control plane | ML-DSA-65 identity, provider-signed announcements, signed directory anchored on-chain, authorization TTL | PROPOSED |
| Settlement | Escrow, idempotent batch settlement, dispute window with challenger bonds (candidate), multisig + timelock, scoped emergency pause | PROPOSED |
| Blockchain (L1) | ACP-99 two-phase validator lifecycle via Warp, pinned upstream releases, churn limits, no mint path | PROPOSED |
| Account stack (Quill-era) | Upgrade-ready ERC-1271 adapters, wallet tier labels, activation checklist | UPSTREAM DEPENDENCY |
| Economics | Stake tiers, evidence-based penalties, simulation-gated parameters | PROPOSED |
| Process | Vulnerability reporting policy, incident response framework, audit pipeline (static → fuzz → invariant → external audit) | PROPOSED |

### 4.4 Directory index

| Document | Content |
|---|---|
| [threat-model.md](threat-model.md) | Master threat catalog with residual risks; STRIDE coverage; never-absolute-anonymity clause |
| [blockchain-security.md](blockchain-security.md) | L1 risks: small validator set, Warp misvalidation, churn abuse, P-Chain fee exhaustion, upgrades |
| [validator-security.md](validator-security.md) | Validator opsec: key isolation, fee runway sabotage, monitoring, slashable-offense scope |
| [smart-contract-security.md](smart-contract-security.md) | Contract attack surface and the PROPOSED audit pipeline |
| [quill-security.md](quill-security.md) | Quill-specific account-stack risks; upstream dependency honesty |
| [pqc-security.md](pqc-security.md) | Post-quantum implementation risks: nonces, hedging, KEM pitfalls, combiners, supply chain |
| [node-security.md](node-security.md) | Node hardening: isolation, RPC key exposure, surface minimization, signed releases |
| [routing-security.md](routing-security.md) | Routing attacks: replay, tagging, collusion, Sybil capture economics, eclipse |
| [privacy-audit.md](privacy-audit.md) | Leakage surfaces, adversarial audit methodology, data-minimization checklist, retention |
| [economic-attacks.md](economic-attacks.md) | Fraud, Sybil, griefing, escrow drainage, price manipulation, governance capture |
| [incident-response.md](incident-response.md) | Severity ladder, communication, key revocation, scoped emergency pause, post-mortems |

### 4.5 Honest limitations statement

1. **No absolute anonymity.** Multi-hop VPN does not defeat a global passive observer; timing and
   volume correlation survive all onion layers. Never claim otherwise.
2. **Not a fully post-quantum blockchain.** Quill integration is an upstream dependency; until the
   official ML-DSA precompile ships and activation completes, accounts remain CLASSICAL and
   quantum-vulnerable, honestly labeled.
3. **Nothing is deployed, audited, or benchmarked.** Every control above is design-stage; audits are
   a mainnet precondition, not a completed fact.
4. **Collusion and Sybil are cost-raising, not eliminating.** Wealthy adversaries can operate
   clusters; ownership metadata is self-declared in v1.
5. **v1 directory is a trust point** for freshness/completeness until decentralized discovery ships.
6. **Payment-graph correlation is inherent** to a public ledger; batching reduces but does not
   remove it.
7. **Small early validator set** implies real censorship/finality exposure during the growth phase.

## 5. Dependencies

The whole design corpus; the pinned AvalancheGo/Subnet-EVM/icm-contracts releases; the planned test
suites of the testing corpus (per-area index: [../README.md](../README.md) §testing); the reporting
process in [../../SECURITY.md](../../SECURITY.md).

## 6. Security assumptions

FIPS 203/204 hardness, AEAD integrity, replay-window correctness, client device integrity,
contract behavior as audited (audits pending), upstream release correctness.

## 7. Limitations

This overview carries no analysis of its own — depth lives in the linked files. If any statement
here conflicts with [threat-model.md](threat-model.md) or [SPEC-CANON.md](../../SPEC-CANON.md),
those win.

## 8. Test requirements

Per-domain test requirements live in each file below and in the testing corpus
([../testing/blockchain-testing.md](../testing/blockchain-testing.md),
[../testing/pqc-interoperability.md](../testing/pqc-interoperability.md),
[../testing/anonymity-testing.md](../testing/anonymity-testing.md)).

## 9. Implementation status

**PROPOSED** — the security program is design-stage: no code is deployed, no audit has occurred,
no benchmark exists (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)). Quill-era controls:
UPSTREAM DEPENDENCY. Cover-traffic effectiveness and decentralized discovery: RESEARCH REQUIRED.

## 10. Related documents

- [threat-model.md](threat-model.md) · [privacy-audit.md](privacy-audit.md) ·
  [incident-response.md](incident-response.md)
- [../architecture/security-boundaries.md](../architecture/security-boundaries.md) ·
  [../cryptography/threat-model.md](../cryptography/threat-model.md) ·
  [../contracts/security.md](../contracts/security.md)
- [../../SECURITY.md](../../SECURITY.md) · [../README.md](../README.md) ·
  [../GLOSSARY.md](../GLOSSARY.md)

## 11. References

- Tor specifications — https://spec.torproject.org/
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- FIPS 203 — https://csrc.nist.gov/pubs/fips/203/final · FIPS 204 — https://csrc.nist.gov/pubs/fips/204/final
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
- Quill — https://www.avalanche.com/quill
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
