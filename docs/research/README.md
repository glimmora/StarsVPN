# StarsVPN — Research Directory Index

**Purpose.** This file indexes `docs/research/` — summaries of the real external systems and
papers that inform StarsVPN's design, plus the sibling synthesis documents. Research files mark
uncertainty explicitly and carry no decision authority: architecture decisions live in the
[ADR series](../adr/README.md), canonical parameters in
[`../../SPEC-CANON.md`](../../SPEC-CANON.md), whose §12 sets the documentation standard every
file here follows.

## Platform foundations

- **[Avalanche L1](avalanche-l1.md)** — the ACP-77 sovereign-L1 model: validator sets defined by
  the chain itself, P-Chain coordination, continuous AVAX validator fees (read at runtime, never
  hardcoded), Warp/ICM interoperability, and the L1 lifecycle. Feeds
  [ADR-0001](../adr/0001-avalanche-l1-selection.md), [ADR-0004](../adr/0004-validator-management.md).
- **[Subnet-EVM](subnet-evm.md)** — Ava Labs' maintained EVM execution VM for L1s: EVM
  compatibility, genesis-configured gas/fees, the precompile families (functional descriptions
  only; exact addresses pinned against the chosen release in CI), and the version-pinning policy.
  Feeds [ADR-0002](../adr/0002-subnet-evm-selection.md).
- **[Quill](quill.md)** — Avalanche's ML-DSA post-quantum smart-account architecture: Quill Keys,
  Quill Verifiers, ERC-1271 validation, Safe integration, the published proof of concept, and the
  libevm PR #329 upstream line — an UPSTREAM DEPENDENCY that must not be assumed shipped in any
  Subnet-EVM release. Feeds [ADR-0007](../adr/0007-quill-integration.md).

## Privacy-system literature

- **[VPN0](vpn0.md)** — decentralized-VPN research (arXiv:1910.00159): TLS-based domain-visit
  attestation, authorization without revealing protected domains, zero-knowledge proofs, dynamic
  tunnel chains. StarsVPN borrows the optional ZK-authorization pattern only
  ([ADR-0014](../adr/0014-vpn0-zk-authorization.md)); no universal domain whitelist.
- **[Sphinx](sphinx.md)** — the compact mix packet format (arXiv:2312.08028): per-hop header
  processing with per-hop MACs, single-use reply blocks, replay protection; analysis of why its
  per-packet DH does not map economically to KEM-based post-quantum handshakes. StarsVPN adapts
  its header discipline and replaces its key establishment
  ([ADR-0011](../adr/0011-onion-routing.md), [ADR-0012](../adr/0012-sphinx-vs-outfox.md)).
- **[Loopix](loopix.md)** — an account-based mix network (arXiv:1703.00536): provider
  infrastructure, loop/drop cover traffic, padding, tunable latency. Borrowed only for the opt-in
  HIGH_ANONYMITY profile ([ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)).
- **[Outfox](outfox.md)** — hybrid unicast/mix routing (arXiv:2412.19937) balancing latency and
  anonymity with adaptive anti-traffic-analysis defenses. Kept as research for future route
  policies; not adopted for v1 ([ADR-0012](../adr/0012-sphinx-vs-outfox.md)).

## Anonymity and cryptography research (sibling files)

- **[Onion routing](onion-routing.md)** — layered-encryption research lineage (Tor and its
  predecessors): circuit construction, layer peeling, hop trust positions; how StarsVPN adapts
  onion routing to post-quantum circuit-setup KEMs with symmetric per-packet layers.
- **[Mixnets](mixnet.md)** — Chaum-style mix network research: batching, reordering, delays and
  padding; the anonymity/latency trade-offs that inform the HIGH_ANONYMITY profile and the mixnet
  side of the Sphinx/Outfox comparison.
- **[Traffic analysis](traffic-analysis.md)** — timing, volume and size correlation, website
  fingerprinting, intersection attacks; defines the adversaries StarsVPN's defenses address and
  the mandatory honesty limit (no protection claim against a global passive adversary).
- **[Post-quantum](post-quantum.md)** — the NIST standards landscape (FIPS 203 ML-KEM, FIPS 204
  ML-DSA, FIPS 205 SLH-DSA), hybrid constructions, harvest-now-decrypt-later, and the
  cryptographic-agility policy.
- **[Zero-knowledge](zero-knowledge.md)** — proof-system families, trusted setup, transparency,
  and quantum-resistance status (elliptic-curve SNARKs are not post-quantum and are never labeled
  so); feeds ADR-0015's STARK-family direction.

## Synthesis (sibling files)

- **[Comparative analysis](comparative-analysis.md)** — cross-system comparison of the researched
  designs (Avalanche stack, Quill, VPN0, Sphinx, Loopix, Outfox, Tor, WireGuard) across security
  model, latency, post-quantum compatibility and maturity — the architecture comparison the master
  spec mandates before component selection.
- **[Research gaps](research-gaps.md)** — catalog of unresolved questions (cover-traffic rates,
  fixed-size packets, Outfox validation, ZK cost tables, tokenomics simulation inputs), each with
  candidate directions, feeding the roadmap and future ADRs.

## How research feeds the ADRs

The ADR process ([../adr/README.md](../adr/README.md)) makes research mandatory: an ADR without
verifiable, real sources is rejected at review. Each research file here states what StarsVPN
adopts, adapts, or rejects; each ADR's Research section cites the primary sources and these
summaries. Conflicts are resolved at coordinator review — when a research file and an Accepted
ADR disagree, the ADR wins.

```mermaid
flowchart LR
  E[External systems and papers] --> R[docs/research/ summaries] --> A[ADR research sections] --> D[Accepted ADRs]
```

| Research file | Feeds |
|---|---|
| avalanche-l1.md | [ADR-0001](../adr/0001-avalanche-l1-selection.md), [ADR-0004](../adr/0004-validator-management.md), [ADR-0005](../adr/0005-native-staking-manager.md) |
| subnet-evm.md | [ADR-0002](../adr/0002-subnet-evm-selection.md), [ADR-0003](../adr/0003-native-stv-architecture.md) |
| quill.md | [ADR-0007](../adr/0007-quill-integration.md), [ADR-0008](../adr/0008-evm-wallet-compatibility.md), [ADR-0009](../adr/0009-pq-wallet-migration.md) |
| vpn0.md | [ADR-0014](../adr/0014-vpn0-zk-authorization.md), [ADR-0015](../adr/0015-zk-proof-system.md) |
| sphinx.md | [ADR-0011](../adr/0011-onion-routing.md), [ADR-0012](../adr/0012-sphinx-vs-outfox.md) |
| loopix.md | [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) |
| outfox.md | [ADR-0012](../adr/0012-sphinx-vs-outfox.md) |
| onion-routing.md, mixnet.md, traffic-analysis.md | [ADR-0011](../adr/0011-onion-routing.md), [ADR-0012](../adr/0012-sphinx-vs-outfox.md), [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) |
| post-quantum.md | [ADR-0007](../adr/0007-quill-integration.md), [ADR-0018](../adr/0018-cryptographic-agility.md) |
| zero-knowledge.md | [ADR-0014](../adr/0014-vpn0-zk-authorization.md), [ADR-0015](../adr/0015-zk-proof-system.md) |
| comparative-analysis.md, research-gaps.md | Coordinator review, [../ROADMAP.md](../ROADMAP.md), future ADRs |

## Dependencies

External upstreams: AvalancheGo, Subnet-EVM, icm-contracts, libevm, and the cited papers.
Internal: the ADR series and the architecture documents.

## Limitations

These are literature summaries, not audits: no StarsVPN code exists for any described mechanism;
external systems are described as their maintainers document them. Uncertain details are marked
at their confidence level, never fabricated.

## Implementation status

PROPOSED — this index and the research corpus are Foundation-stage documentation; the features
they inform are PROPOSED, UPSTREAM DEPENDENCY (Quill precompile), or RESEARCH REQUIRED per
[`../../SPEC-CANON.md`](../../SPEC-CANON.md) §0. Nothing is implemented, audited, or deployed.

## Related documents

- [../adr/README.md](../adr/README.md) — ADR index, process, supersession rules
- [../README.md](../README.md) — documentation tree index
- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) — §12 documentation standard, §14 core references

## References

- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Quill — https://www.avalanche.com/quill
- VPN0 paper — https://arxiv.org/abs/1910.00159
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
