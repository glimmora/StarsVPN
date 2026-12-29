# StarsVPN — Canonical Project Parameters

**Version:** v0.1.0-foundation · **Date:** 2026-12-19 · **Status:** CANONICAL

This file is the single coordination artifact for all human and AI contributors working on
StarsVPN. If any other file conflicts with this file, this file wins until superseded by an
accepted ADR (see `docs/adr/`) or an explicit governance decision.

The verbatim master engineering specification lives at `docs/SPEC.md`.

---

## 0. Honest stage status

- Stage: **Foundation** (master-spec Phases 1–3 delivered as design corpus; Phases 4+ are scaffolded).
- Nothing is deployed to any network. No audit has occurred. No benchmarks have been run.
- Every economic/cryptographic number in this file that is not fixed by the master spec is a
  **candidate parameter** and must be labeled as such everywhere it appears.
- Per master spec Part XXV, every feature must carry one status:
  `IMPLEMENTED` · `PARTIALLY IMPLEMENTED` · `PROPOSED` · `EXPERIMENTAL` ·
  `UPSTREAM DEPENDENCY` · `RESEARCH REQUIRED` · `BLOCKED` · `DEPRECATED`.
- Most of the corpus today is **PROPOSED** or **UPSTREAM DEPENDENCY** (Quill precompile).
  Never claim otherwise.

## 1. Identity & language

- Product: **StarsVPN** — one sovereign Avalanche L1 + post-quantum decentralized VPN and privacy network.
- Repository: `github.com/glimmora/StarsVPN` (public).
- All documentation, code and identifiers: **English**.
- Tone: engineering-grade, precise, no marketing claims, no unverifiable statements.

## 2. Blockchain layer

- Exactly **one** sovereign Avalanche L1 (**StarsVPN L1**), built on **AvalancheGo + Subnet-EVM**.
  Subnet-EVM is the only execution VM. No custom VM. No second StarsVPN chain.
  The Avalanche Primary Network / P-Chain are external infrastructure, not StarsVPN chains.
- **STV**: native coin, 18 decimals, **maximum supply 21,000,000 STV** (hard invariant).
  STV is the native gas asset of the L1. STV is **not** an ERC-20; a wrapped-STV representation
  may only be proposed later through governance.
- **Supply policy:** all 21,000,000 STV exist at genesis, allocated to on-chain pools
  (vesting/treasury/rewards). No minting precompile is enabled. Emissions are scheduled releases
  from those pools. A supply invariant test is mandatory.
- **Genesis allocation (candidate):** provider rewards 40% (8,400,000), ecosystem & community
  15% (3,150,000), treasury 15% (3,150,000), team & contributors 12% (2,520,000),
  early community 10% (2,100,000), liquidity 5% (1,050,000), security & research 3% (630,000).
  Sum = 21,000,000 STV exactly.
- **Chain ID (candidate):** 42661. Must be finalized in genesis before any public deployment.
- **Validator management:** official ACP-99 `ValidatorManager` pattern
  (avalanche-foundation/ACPs #99, icm-contracts). Preferred staking-manager candidate for mainnet:
  `NativeTokenStakingManager` (native STV staking) — **blocked** until a non-minting reward path
  exists (upstream or a governed patch), because the upstream manager mints rewards on every
  withdrawal; the v0.1.0 path is the upstream `PoAValidatorManager` plus the transfer-only
  `ValidatorRewardsDistributor` paying from the genesis rewards pool
  (ADR-0005 conflict resolution, `docs/adr/0005-native-staking-manager.md`).
  Two-phase registration/removal coordinated with the P-Chain via Warp messaging.
- **AVAX operational fees:** L1 validators pay continuous P-Chain AVAX fees. Amounts are read from
  live fee parameters at runtime. Never hardcode a monthly fee. Never confuse L1 validators with
  Primary Network validators (no 2,000 AVAX requirement applies to L1 validators).
- **Gas:** Subnet-EVM fee configuration, STV-denominated, defined in genesis (see
  `docs/blockchain/gas-and-fees.md`).

## 3. Quill & post-quantum accounts

- Quill = Avalanche's post-quantum smart-account architecture: ML-DSA (FIPS 204) keys,
  on-chain verification via an official EVM precompile (upstream work: ava-labs/libevm PR #329),
  Quill Verifier contracts that bind an address to its key, ERC-1271 (EIP-1271) signature
  validation, and Safe smart-account integration.
- Status: **UPSTREAM DEPENDENCY**. StarsVPN builds upgrade-ready ERC-1271 adapters and honest
  status labels. Never claim the ML-DSA precompile is active until an official compatible
  Subnet-EVM/libevm release ships. Never deploy an unaudited experimental fork.
- Wallet security tiers (always shown to users):
  `CLASSICAL` (EOA/ECDSA, quantum-vulnerable — must be labeled as such),
  `HYBRID` (classical + PQ authorization policy),
  `POST-QUANTUM SMART ACCOUNT` (Quill-compatible).
  Never display a PQ badge merely because a wallet uses an EVM address.

## 4. Network planes & node roles

- **DATA plane:** onion-encrypted VPN traffic. Never on-chain. Packet forwarding must never
  require a per-packet blockchain RPC call.
- **CONTROL plane:** node discovery, identity, circuit setup, health checks, configuration.
- **SETTLEMENT plane:** STV escrow, voucher accounting, batch settlement, rewards, disputes.
- Node roles: **ENTRY** (sees client endpoint only), **MIDDLE** (sees adjacent hops only),
  **EXIT** (sees destination only). These are design goals, not unconditional guarantees.
- Provider identities are separate from L1 validator identities; combined operators must isolate
  processes, keys, permissions, interfaces and records. No automatic cross-privileges.

## 5. VPN cryptography suite (v1)

| Purpose | v1 selection | Notes |
|---|---|---|
| Circuit key establishment (per hop) | Hybrid **X25519 + ML-KEM-768** | FIPS 203; combined via HKDF-SHA-256 over the full handshake transcript |
| Node identity & control-plane signatures | **ML-DSA-65** | FIPS 204 |
| Long-lived anchor signatures (optional) | **SLH-DSA** | FIPS 205, where hash-based defense-in-depth is justified |
| AEAD | **ChaCha20-Poly1305** (primary), AES-256-GCM only where hardware AES is justified | strict nonce management, per-hop keys |
| KDF | **HKDF-SHA-256** | session binding, rekey derivation |
| Replay protection | per-hop replay windows + circuit nonces | |

- Versioned handshake (v1); downgrade protection: clients configured to require PQ silently
  refuse classical-only fallbacks.
- Sphinx's per-packet DH trick is economically incompatible with KEMs → StarsVPN establishes
  hop keys at **circuit setup** and uses **symmetric onion layers per packet** with per-hop
  replay windows and periodic rekeying (see ADR-0012, ADR-0011).
- All algorithms come from maintained, reviewed libraries. Never implement PQC from scratch.

## 6. Routing & privacy

- Default circuit: **3-hop** (entry → middle → exit); 2-hop permitted by policy.
- Exit selection policies: random / fixed / country / city / exact exit IP / rotating /
  session-pinned / custom. Entry and middle are selected randomly from eligible providers.
- Diversity requirements: geography, autonomous system, ownership (avoid co-controlled nodes
  when ownership info is available), capacity, reputation, latency, cost.
- Privacy profiles: `LOW_LATENCY`, `BALANCED_PRIVACY`, `HIGH_ANONYMITY` (Loopix-inspired cover
  traffic optional and off by default).
- Mandatory honest claim: **multi-hop VPN does not guarantee anonymity against a global passive
  adversary.** Never claim absolute anonymity.

## 7. Payments & economics (all numbers candidate)

- STV is the primary payment asset: escrow-backed, per-GB + per-minute accounting, pay-as-you-go
  packages; optional subscriptions later.
- Flow: quote → client authorizes STV payment → escrow lock → circuit starts → usage measured →
  signed receipts → off-chain accounting → **batch settlement** verified on-chain (idempotent) →
  unused escrow refundable → defined dispute/challenge procedure.
- Vouchers: incrementally signed by the client; never one on-chain transaction per packet.
- Revenue split (candidate): providers 85% (role sub-split candidate: entry 20% / middle 25% /
  exit 55% of the provider share), treasury 7%, validator rewards 3%, security reserve 3%,
  ecosystem 2%.
- Provider stake tiers (candidate): Starter 100 STV, Verified 500 STV, Professional 2,500 STV,
  Enterprise 10,000 STV; role-based minimums differ (exit highest). Slashing/penalties require
  objective evidence plus an appeal process — never allegations or raw uptime alone.
- Validator rewards: 3% of service fees plus a governance-defined emission tranche
  (open tokenomics question — must be resolved by simulation before mainnet).
- No guaranteed yields. No hidden inflation. No double-counting emission + fee rewards.

## 8. Zero-knowledge policy

- ZK is used selectively: provider eligibility/membership proofs, range proofs on usage,
  private accounting commitments, optional VPN0-inspired access authorization (never a
  universal domain whitelist).
- Proof-system direction: STARK-family (hash-based, transparent) preferred where PQ plausibility
  matters. SNARKs based on elliptic curves are **not** post-quantum — never label them so.
- Every ZK feature must document: system, trusted setup, circuit, public inputs, witnesses,
  costs, assumptions, quantum-resistance status. Unimplemented features are `PROPOSED`.

## 9. Clients

- Android (Kotlin, VpnService) · Windows (Rust + WinTun) · Linux (Rust + systemd/nftables) ·
  iOS (Swift, NetworkExtension).
- One shared protocol (`docs/clients/client-protocol.md`), shared negotiation, shared ABIs,
  shared error codes. No per-platform protocol forks.
- Mandatory leak protection: DNS, IPv4/IPv6. Mandatory kill switch.

## 10. Governance & security controls

- Launch posture: multisig + timelock over parameter changes; progressive decentralization.
- Immutable-first contracts; no unnecessary upgradeability; documented authorization policy for
  every administrative operation; emergency pause with documented procedure.
- Secrets never in the repository; CI secret scanning (gitleaks) enforced; keys always isolated
  from public RPC and application databases.

## 11. Repository layout

```
contracts/   Foundry project — Solidity on StarsVPN Subnet-EVM (native STV)
node/        Rust workspace — VPN node software (crypto, wire format, control plane, binary)
clients/     Platform clients (android / windows / linux / ios) — planned
docs/        Full documentation tree (index: docs/README.md) incl. SPEC.md and adr/
.github/     CI workflows, issue/PR templates, hygiene configs
```

## 12. Documentation standard (mandatory for every docs/ file)

Every document must contain (short documents may merge related sections):

1. Purpose
2. Scope
3. Background & research
4. Design — architecture, interfaces, data flow
5. Dependencies
6. Security assumptions
7. Limitations
8. Test requirements
9. **Implementation status** (vocabulary from §0)
10. Related documents (relative Markdown links)
11. References (real sources only, with URLs)

## 13. Build-agent rules (apply to every AI agent writing into this repo)

1. Write **only your assigned files**, with the Write tool, under `/home/z/my-project/StarsVPN`.
2. Never run git. Never push. Never modify files outside your assigned list. No network access.
3. Never write secrets, API tokens, private keys, or any credential-like string.
4. No placeholder junk: no `TODO`, `FIXME`, `XXX`, `TBD`, `lorem`, `[placeholder]`, `【…】`.
   Unknowns become explicit "Open questions" with candidate values.
5. Honest status labels everywhere (§0). Never imply code exists, is audited, or is deployed when
   it is not.
6. Cite only the real sources listed in §14 with their real URLs. Do not invent papers, results,
   or statistics. Estimates must be labeled as estimates.
7. Cross-link documents with relative Markdown links. Use Mermaid (simple, valid syntax) for
   diagrams where they add value.
8. English only. Markdown only. UTF-8.
9. Complete coverage beats verbosity: if pressed for space, write tighter files — but never skip
   an assigned file, and never commit an empty/stub file. Target ~400–800 words per standard doc
   (glossary/diagrams may differ).
10. Final reply: task ID, list of files written (one line each), and any gaps/risks you noticed.
    Never paste full file contents into your reply.

## 14. Core references (real)

- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
- Staking & validator management blog — https://build.avax.network/blog/staking-and-validator-management
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- VPN0 paper — https://arxiv.org/abs/1910.00159
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- Tor specifications — https://spec.torproject.org/
- WireGuard — https://www.wireguard.com/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- ZK reference — https://zkproof.org/
