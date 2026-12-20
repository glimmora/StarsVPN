# StarsVPN — Documentation Index

## Purpose and scope

This index is the entry point to the StarsVPN documentation tree. It covers every document in
`docs/` — the top-level documents, all 19 subject subdirectories, and the ADR series — and lists
the complete canonical file set defined by the master specification (Part XVII). New contributors
start here and follow the recommended reading order below.

## Background and corpus status

StarsVPN is a pre-alpha project (v0.1.0): the documentation corpus, the ADR series, and skeleton
code (Foundry contracts, Rust node workspace) were produced by the foundation effort covering
master-spec Phases 1–3. Most documents describe designs that are **PROPOSED**; the Quill
smart-account stack is an **UPSTREAM DEPENDENCY** (the ML-DSA precompile has not shipped in an
official Subnet-EVM/libevm release). Nothing is deployed, audited, or benchmarked. The canonical
coordination artifact is [../SPEC-CANON.md](../SPEC-CANON.md); the verbatim master specification
is [SPEC.md](SPEC.md). Every document carries its own implementation-status label — **the labels
inside each document are authoritative**.

## Status legend (SPEC-CANON §0)

Every feature carries exactly one status:

| Status | Meaning |
|---|---|
| `IMPLEMENTED` | Working code exists and required tests pass. |
| `PARTIALLY IMPLEMENTED` | Some functionality works; missing components are documented. |
| `PROPOSED` | Architecture is designed but not implemented. |
| `EXPERIMENTAL` | Implementation exists but is not production-validated. |
| `UPSTREAM DEPENDENCY` | Requires an official Avalanche or third-party release. |
| `RESEARCH REQUIRED` | Security or architecture remains unresolved. |
| `BLOCKED` | Cannot proceed due to an explicit technical dependency. |
| `DEPRECATED` | Replaced by an approved architecture. |

## Recommended reading order for a new engineer

Work through the corpus in this order; start each directory with its `overview.md` where one
exists:

1. **Orientation** — [../SPEC-CANON.md](../SPEC-CANON.md) (canonical parameters, §12
   documentation standard, §0 status vocabulary), then this index and
   [GLOSSARY.md](GLOSSARY.md).
2. **Research** — [research/comparative-analysis.md](research/comparative-analysis.md),
   [research/research-gaps.md](research/research-gaps.md),
   [research/post-quantum.md](research/post-quantum.md).
3. **Architecture** — [architecture/system-overview.md](architecture/system-overview.md),
   [architecture/security-boundaries.md](architecture/security-boundaries.md),
   [architecture/cryptographic-architecture.md](architecture/cryptographic-architecture.md).
4. **Blockchain** — [blockchain/overview.md](blockchain/overview.md),
   [blockchain/genesis.md](blockchain/genesis.md),
   [blockchain/validator-manager.md](blockchain/validator-manager.md),
   [validators/overview.md](validators/overview.md).
5. **Quill** — [quill/overview.md](quill/overview.md),
   [quill/quill-verifier.md](quill/quill-verifier.md),
   [quill/upstream-compatibility.md](quill/upstream-compatibility.md).
6. **Routing & cryptography** — [routing/overview.md](routing/overview.md),
   [routing/packet-format.md](routing/packet-format.md),
   [cryptography/overview.md](cryptography/overview.md),
   [cryptography/hybrid-key-exchange.md](cryptography/hybrid-key-exchange.md).
7. **Payments** — [payments/overview.md](payments/overview.md),
   [payments/escrow.md](payments/escrow.md),
   [payments/micropayments.md](payments/micropayments.md).
8. **Contracts** — [contracts/overview.md](contracts/overview.md),
   [contracts/settlement.md](contracts/settlement.md),
   [contracts/quill-integration.md](contracts/quill-integration.md).
9. **Security** — [security/overview.md](security/overview.md),
   [security/threat-model.md](security/threat-model.md).

```mermaid
flowchart LR
  O[Orientation] --> R[research] --> A[architecture] --> B[blockchain / validators]
  B --> Q[quill] --> RC[routing / cryptography] --> P[payments] --> C[contracts] --> S[security]
```

## Top-level documents

| Document | Purpose |
|---|---|
| [SPEC.md](SPEC.md) | Verbatim master engineering specification — source of truth for scope and required structure |
| [README.md](../README.md) | Project front page (status, architecture summary, quickstart) |
| [CHANGELOG.md](CHANGELOG.md) | Notable changes per version, Keep a Changelog format |
| [ROADMAP.md](ROADMAP.md) | Milestones M0–M5 mapping the 16 master-spec phases, with exit criteria |
| [GLOSSARY.md](GLOSSARY.md) | Shared vocabulary, alphabetical, with cross-references |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Canonical contributing guide (workflow, standards, review policy) |
| [../SPEC-CANON.md](../SPEC-CANON.md) | Canonical parameters, status vocabulary, documentation standard, agent rules |
| [../SECURITY.md](../SECURITY.md) | Security policy and vulnerability reporting |
| [../CONTRIBUTING.md](../CONTRIBUTING.md) | Root pointer to the contributing guide |
| [../LICENSE](../LICENSE) | MIT license |

## Directory index

### research/ — research summaries and literature positions

- [Directory index](research/README.md) — guide to the research directory
- [Avalanche L1](research/avalanche-l1.md) · [Subnet-EVM](research/subnet-evm.md) ·
  [Quill](research/quill.md) — platform foundations
- [VPN0](research/vpn0.md) · [Sphinx](research/sphinx.md) · [Loopix](research/loopix.md) ·
  [Outfox](research/outfox.md) — privacy-system literature
- [Onion routing](research/onion-routing.md) · [Mixnets](research/mixnet.md) ·
  [Traffic analysis](research/traffic-analysis.md) — anonymity research
- [Post-quantum](research/post-quantum.md) · [Zero-knowledge](research/zero-knowledge.md) —
  cryptography research
- [Comparative analysis](research/comparative-analysis.md) ·
  [Research gaps](research/research-gaps.md) — synthesis across sources

### architecture/ — canonical system architecture

- [System overview](architecture/system-overview.md) ·
  [Avalanche L1 architecture](architecture/avalanche-l1.md) · [EVM](architecture/evm.md)
- [Data plane](architecture/data-plane.md) · [Control plane](architecture/control-plane.md) ·
  [Settlement plane](architecture/settlement-plane.md)
- [Network topology](architecture/network-topology.md) ·
  [Security boundaries](architecture/security-boundaries.md)
- [Cryptographic architecture](architecture/cryptographic-architecture.md) ·
  [Architecture decisions](architecture/architecture-decisions.md)

### blockchain/ — L1 chain configuration and mechanics

- [Overview](blockchain/overview.md) · [L1 deployment](blockchain/l1-deployment.md) ·
  [Genesis](blockchain/genesis.md) · [Genesis configuration](blockchain/genesis-config.md) ·
  [Subnet-EVM](blockchain/subnet-evm.md)
- [Native STV](blockchain/native-stv.md) · [Gas and fees](blockchain/gas-and-fees.md) ·
  [Consensus](blockchain/consensus.md)
- [Validator manager](blockchain/validator-manager.md) · [P-Chain](blockchain/p-chain.md) ·
  [Warp messaging](blockchain/warp-messaging.md)
- [RPC](blockchain/rpc.md) · [Upgrades](blockchain/upgrades.md) ·
  [Recovery](blockchain/recovery.md)

### validators/ — L1 validator lifecycle and operations

- [Overview](validators/overview.md) · [Lifecycle](validators/lifecycle.md) ·
  [Registration](validators/registration.md) · [Staking](validators/staking.md)
- [Delegation](validators/delegation.md) · [Rewards](validators/rewards.md) ·
  [Uptime](validators/uptime.md) · [AVAX fees](validators/avax-fees.md)
- [Key management](validators/key-management.md) · [Monitoring](validators/monitoring.md)
- [ACP-99 integration](validators/acp-99-integration.md)

### quill/ — post-quantum smart-account integration (UPSTREAM DEPENDENCY)

- [Overview](quill/overview.md) · [Architecture](quill/architecture.md)
- [Quill keys](quill/quill-keys.md) · [Quill Verifier](quill/quill-verifier.md) ·
  [ML-DSA precompile](quill/mldsa-precompile.md)
- [ERC-1271](quill/erc1271.md) · [Safe integration](quill/safe-integration.md) ·
  [Smart account](quill/smart-account.md)
- [Wallet migration](quill/wallet-migration.md) · [Recovery](quill/recovery.md)
- [Upstream readiness](quill/upstream-readiness.md)
- [Upstream compatibility](quill/upstream-compatibility.md) · [Testing](quill/testing.md) ·
  [Security review](quill/security-review.md)

### tokenomics/ — STV supply and economics (candidate parameters)

- [Overview](tokenomics/overview.md) · [Supply](tokenomics/supply.md) ·
  [Allocation](tokenomics/allocation.md) · [Vesting](tokenomics/vesting.md) ·
  [Emissions](tokenomics/emissions.md)
- [Staking economics](tokenomics/staking-economics.md) ·
  [Provider incentives](tokenomics/provider-incentives.md) ·
  [Validator rewards](tokenomics/validator-rewards.md)
- [Treasury](tokenomics/treasury.md) · [Fee distribution](tokenomics/fee-distribution.md) ·
  [Governance](tokenomics/governance.md)

### contracts/ — Solidity system on Subnet-EVM

- [Overview](contracts/overview.md) · [Validator manager](contracts/validator-manager.md) ·
  [Native staking](contracts/native-staking.md)
- [Provider registry](contracts/provider-registry.md) ·
  [Provider staking](contracts/provider-staking.md)
- [Marketplace](contracts/marketplace.md) · [Pricing](contracts/pricing.md)
- [Escrow](contracts/escrow.md) · [Micropayments](contracts/micropayments.md) ·
  [Accounting](contracts/accounting.md) · [Settlement](contracts/settlement.md)
- [Rewards](contracts/rewards.md) · [Disputes](contracts/disputes.md) ·
  [Treasury](contracts/treasury.md) · [Governance](contracts/governance.md)
- [Quill integration](contracts/quill-integration.md) ·
  [ZK verification](contracts/zk-verification.md) · [Security](contracts/security.md)

### nodes/ — VPN node software and provider operations

- [Overview](nodes/overview.md) · [Entry](nodes/entry.md) · [Middle](nodes/middle.md) ·
  [Exit](nodes/exit.md)
- [Provider registration](nodes/provider-registration.md) ·
  [Provider staking](nodes/provider-staking.md)
- [Discovery](nodes/discovery.md) · [Capacity](nodes/capacity.md) ·
  [Pricing](nodes/pricing.md) · [Node identity](nodes/node-identity.md)
- [Operations](nodes/operations.md) · [Monitoring](nodes/monitoring.md) ·
  [Recovery](nodes/recovery.md)

### routing/ — circuit construction and privacy analysis

- [Overview](routing/overview.md) · [Onion routing](routing/onion-routing.md) ·
  [Packet format](routing/packet-format.md)
- [Sphinx analysis](routing/sphinx-analysis.md) · [Outfox analysis](routing/outfox-analysis.md) ·
  [Loopix analysis](routing/loopix-analysis.md) · [VPN0 analysis](routing/vpn0-analysis.md)
- [Route selection](routing/route-selection.md) · [Exit selection](routing/exit-selection.md) ·
  [Route diversity](routing/route-diversity.md)
- [Cover traffic](routing/cover-traffic.md) ·
  [Traffic obfuscation](routing/traffic-obfuscation.md) ·
  [Failure recovery](routing/failure-recovery.md)

### cryptography/ — VPN post-quantum crypto suite

- [Overview](cryptography/overview.md) · [Threat model](cryptography/threat-model.md)
- [ML-KEM](cryptography/ml-kem.md) · [ML-DSA](cryptography/ml-dsa.md) ·
  [SLH-DSA](cryptography/slh-dsa.md)
- [Hybrid key exchange](cryptography/hybrid-key-exchange.md) ·
  [Key management](cryptography/key-management.md)
- [Encryption](cryptography/encryption.md) · [Authentication](cryptography/authentication.md) ·
  [Forward secrecy](cryptography/forward-secrecy.md)
- [Cryptographic agility](cryptography/cryptographic-agility.md) ·
  [Protocol versioning](cryptography/protocol-versioning.md)

### zero-knowledge/ — selective ZK design

- [Overview](zero-knowledge/overview.md) · [Proof systems](zero-knowledge/proof-systems.md)
- [Anonymous credentials](zero-knowledge/anonymous-credentials.md) ·
  [Membership proofs](zero-knowledge/membership-proofs.md) ·
  [Range proofs](zero-knowledge/range-proofs.md)
- [Private accounting](zero-knowledge/private-accounting.md) ·
  [Payment authorization](zero-knowledge/payment-authorization.md)
- [Proof verification](zero-knowledge/proof-verification.md) ·
  [Quantum resistance](zero-knowledge/quantum-resistance.md)

### payments/ — client payment and provider settlement

- [Overview](payments/overview.md) · [Client payments](payments/client-payments.md) ·
  [Escrow](payments/escrow.md)
- [Micropayments](payments/micropayments.md) ·
  [Bandwidth accounting](payments/bandwidth-accounting.md) ·
  [Provider settlement](payments/provider-settlement.md)
- [Privacy](payments/privacy.md) · [Disputes](payments/disputes.md) ·
  [Refunds](payments/refunds.md)

### clients/ — platform clients

- [Overview](clients/overview.md) · [Android](clients/android.md) ·
  [Windows](clients/windows.md) · [Linux](clients/linux.md) · [iOS](clients/ios.md)
- [Wallet integration](clients/wallet-integration.md) ·
  [Quill wallet](clients/quill-wallet.md) ·
  [Tunnel management](clients/tunnel-management.md)
- [DNS protection](clients/dns-protection.md) · [Kill switch](clients/kill-switch.md) ·
  [Client protocol](clients/client-protocol.md)

### security/ — threat model and security controls

- [Overview](security/overview.md) · [Threat model](security/threat-model.md)
- [Blockchain security](security/blockchain-security.md) ·
  [Validator security](security/validator-security.md) ·
  [Smart contract security](security/smart-contract-security.md)
- [Quill security](security/quill-security.md) · [PQC security](security/pqc-security.md) ·
  [Node security](security/node-security.md) ·
  [Routing security](security/routing-security.md)
- [Privacy audit](security/privacy-audit.md) ·
  [Economic attacks](security/economic-attacks.md) ·
  [Incident response](security/incident-response.md)

### testing/ — test strategy per area

- [Unit testing](testing/unit-testing.md) · [Contract testing](testing/contract-testing.md) ·
  [Fuzzing](testing/fuzzing.md) · [Invariant testing](testing/invariant-testing.md)
- [Blockchain testing](testing/blockchain-testing.md) ·
  [Node testing](testing/node-testing.md) ·
  [Validator testing](testing/validator-testing.md) · [Quill testing](testing/quill-testing.md) ·
  [PQC interoperability](testing/pqc-interoperability.md)
- [Payment testing](testing/payment-testing.md) · [VPN testing](testing/vpn-testing.md) ·
  [Anonymity testing](testing/anonymity-testing.md)
- [Performance](testing/performance.md) · [Recovery](testing/recovery.md)

### operations/ — installation and operations runbooks

- [Installation](operations/installation.md) ·
  [L1 deployment](operations/l1-deployment.md) ·
  [Local L1 devnet](operations/local-l1.md) ·
  [Validator installation](operations/validator-installation.md) ·
  [Provider installation](operations/provider-installation.md)
- [Configuration](operations/configuration.md) ·
  [Monitoring](operations/monitoring.md) · [Backup](operations/backup.md) ·
  [Recovery](operations/recovery.md)
- [Upgrades](operations/upgrades.md) · [Troubleshooting](operations/troubleshooting.md)

### api/ — interfaces

- [Overview](api/overview.md) · [RPC](api/rpc.md) · [Contracts](api/contracts.md)
- [Provider API](api/provider-api.md) · [Node API](api/node-api.md) ·
  [Client API](api/client-api.md)
- [Events](api/events.md) · [SDK](api/sdk.md) · [Errors](api/errors.md)

### diagrams/ — Mermaid diagram packs

- [System architecture](diagrams/system-architecture.md) ·
  [Avalanche L1](diagrams/avalanche-l1.md) · [EVM](diagrams/evm.md) ·
  [Quill](diagrams/quill.md)
- [Wallet authorization](diagrams/wallet-authorization.md) ·
  [Validator lifecycle](diagrams/validator-lifecycle.md) ·
  [Node topology](diagrams/node-topology.md)
- [Onion routing](diagrams/onion-routing.md) ·
  [PQ key exchange](diagrams/pq-key-exchange.md)
- [Payment flow](diagrams/payment-flow.md) · [Settlement](diagrams/settlement.md) ·
  [ZK accounting](diagrams/zk-accounting.md)
- [Upgrade process](diagrams/upgrade-process.md) · [Recovery](diagrams/recovery.md)

### adr/ — architecture decision records

The ADR series records the mandatory architecture decisions of master-spec Part XVIII. File names
follow `NNNN-slug.md`; the [ADR index](adr/README.md) is authoritative for decision and
implementation status (Accepted ≠ implemented).

- [ADR index](adr/README.md) — index, process, and supersession rules
- [ADR-0000 — ADR template and authoring rules](adr/0000-adr-template.md)
- [ADR-0001 — Sovereign Avalanche L1 selection](adr/0001-avalanche-l1-selection.md)
- [ADR-0002 — Subnet-EVM as the only execution VM](adr/0002-subnet-evm-selection.md)
- [ADR-0003 — Native STV coin architecture](adr/0003-native-stv-architecture.md)
- [ADR-0004 — Validator management (ACP-99, two-phase, Warp)](adr/0004-validator-management.md)
- [ADR-0005 — Native STV validator staking manager](adr/0005-native-staking-manager.md)
- [ADR-0006 — VPN provider stake tiers and penalties](adr/0006-provider-staking.md)
- [ADR-0007 — Quill post-quantum smart-account integration](adr/0007-quill-integration.md)
- [ADR-0008 — EVM wallet compatibility and security tiers](adr/0008-evm-wallet-compatibility.md)
- [ADR-0009 — Post-quantum wallet migration](adr/0009-pq-wallet-migration.md)
- [ADR-0010 — VPN transport: onion-encrypted tunnels](adr/0010-vpn-transport.md)
- [ADR-0011 — Onion routing (circuit-setup KEM, symmetric per-packet layers)](adr/0011-onion-routing.md)
- [ADR-0012 — Sphinx versus Outfox packet design](adr/0012-sphinx-vs-outfox.md)
- [ADR-0013 — Loopix-inspired HIGH_ANONYMITY mode](adr/0013-loopix-high-anonymity-mode.md)
- [ADR-0014 — VPN0-inspired ZK access authorization](adr/0014-vpn0-zk-authorization.md)
- [ADR-0015 — ZK proof-system direction (STARK-family preferred)](adr/0015-zk-proof-system.md)
- [ADR-0016 — Micropayments: signed vouchers + batch settlement](adr/0016-micropayments.md)
- [ADR-0017 — Escrow, off-chain accounting, batch settlement](adr/0017-escrow-and-settlement.md)
- [ADR-0018 — Cryptographic agility (suite registry, downgrade policy)](adr/0018-cryptographic-agility.md)
- [ADR-0019 — Blockchain/VPN plane separation](adr/0019-blockchain-vpn-separation.md)
- [ADR-0020 — Client architecture](adr/0020-client-architecture.md)
- [ADR-0021 — Node runtime model](adr/0021-node-runtime-model.md)

## Documentation standard

Every document in this tree follows the documentation standard of
[SPEC-CANON.md §12](../SPEC-CANON.md): purpose, scope, background & research, design,
dependencies, security assumptions, limitations, test requirements, implementation status,
related documents, and references (short documents may merge related sections). Cross-links are
relative Markdown links; references are real sources with URLs (SPEC-CANON §14). Any document
that makes anonymity claims must repeat the SPEC-CANON §6 honesty clause.

## Implementation status

This index is maintained as part of the v0.1.0 corpus and lists the complete canonical file set of
master-spec Part XVII. The corpus is the foundation deliverable of Phases 1–3; component-level
status labels live inside each document. Overall corpus status: **PROPOSED**, with the Quill
stack `UPSTREAM DEPENDENCY` and ZK proof-system direction `RESEARCH REQUIRED` (ADR-0015).

## Related documents

- [../SPEC-CANON.md](../SPEC-CANON.md) — §0 status vocabulary, §12 documentation standard
- [SPEC.md](SPEC.md) — verbatim master specification (Part XVII defines this file set)
- [CHANGELOG.md](CHANGELOG.md) — what has actually landed
- [ROADMAP.md](ROADMAP.md) — milestone plan and exit criteria
- [GLOSSARY.md](GLOSSARY.md) — shared vocabulary

## References

- Avalanche L1 documentation — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Quill — https://www.avalanche.com/quill
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
