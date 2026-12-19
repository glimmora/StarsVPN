# Architecture Decisions — ADR Digest and Decision Process

**Status:** PROPOSED (digest of the ADR corpus) · **ADR directory:** [../adr/](../adr/)

## 1. Purpose

Serve as the architecture-level digest of all Architecture Decision Records (ADRs): a table of every
decision with a one-line summary and status, the process by which decisions are made and changed, and
the register of candidate parameters that require simulation and governance ratification before
mainnet.

## 2. Scope

Decision-level content only. The ADRs themselves — with full problem statements, requirements,
research, alternatives, consequences, and rejected options — live in the [../adr/](../adr/) directory.
Implementation detail lives in the other nine architecture documents.

## 3. Background

The master spec (Part XVIII) mandates 20 ADRs covering the fundamental choices. Per ADR conventions,
each record carries a lifecycle status: **PROPOSED** → **ACCEPTED** → (**SUPERSEDED** by a later ADR, or
**DEPRECATED**). "ACCEPTED" here means *accepted as a design decision for the Foundation stage* — it
never implies the decided thing is implemented, audited, or deployed. Implementation statuses are
tracked separately per document using the §0 vocabulary of [SPEC-CANON.md](../../SPEC-CANON.md).

## 4. Design

### 4.1 ADR digest (all 20)

| ADR | Title | One-line decision | Status |
|---|---|---|---|
| [ADR-0001](../adr/0001-avalanche-l1-selection.md) | Avalanche L1 selection | One sovereign Avalanche L1 (ACP-77 architecture); no second StarsVPN chain | ACCEPTED |
| [ADR-0002](../adr/0002-subnet-evm-selection.md) | Subnet-EVM selection | Subnet-EVM is the only VM; no custom VM | ACCEPTED |
| [ADR-0003](../adr/0003-native-stv-architecture.md) | Native STV architecture | STV is the native (non-ERC-20) coin, 21,000,000 cap, all at genesis, no minting precompile | ACCEPTED |
| [ADR-0004](../adr/0004-validator-management.md) | Validator management | Use the official ACP-99 `ValidatorManager` pattern with two-phase Warp-coordinated registration/removal | ACCEPTED |
| [ADR-0005](../adr/0005-native-staking-manager.md) | Native staking manager | Prefer `NativeTokenStakingManager` for native STV staking, subject to the actual upstream interface | PROPOSED (upstream-gated) |
| [ADR-0006](../adr/0006-provider-staking.md) | Provider staking | Tiered provider stakes (candidate values; exit highest role minimum), evidence-gated penalties with appeal | ACCEPTED (values candidate) |
| [ADR-0007](../adr/0007-quill-integration.md) | Quill integration | Adopt Quill as the preferred PQ smart-account architecture; build upgrade-ready ERC-1271 adapters; activation only on official precompile release | ACCEPTED (direction) — UPSTREAM DEPENDENCY |
| [ADR-0008](../adr/0008-evm-wallet-compatibility.md) | EVM wallet compatibility | Support standard EVM wallets (MetaMask-class) with honest tier labeling and compatibility-test-gated claims | ACCEPTED |
| [ADR-0009](../adr/0009-pq-wallet-migration.md) | PQ wallet migration | Tiered migration path (CLASSICAL → HYBRID → PQ smart account) preserving balances; requires explicit user authorization | PROPOSED |
| [ADR-0010](../adr/0010-vpn-transport.md) | VPN transport | Independent PQ transport: hybrid X25519 + ML-KEM-768 per hop, ChaCha20-Poly1305 layers, HKDF-SHA-256 | ACCEPTED |
| [ADR-0011](../adr/0011-onion-routing.md) | Onion routing | Per-hop keys established at circuit setup; symmetric onion layers per packet; per-hop replay windows; periodic rekeying | ACCEPTED |
| [ADR-0012](../adr/0012-sphinx-vs-outfox.md) | Sphinx versus Outfox | Reject per-packet DH designs (economically incompatible with KEMs); adopt KEM-compatible layered construction | ACCEPTED |
| [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) | Loopix-inspired high-anonymity mode | Optional cover traffic and mixing in `HIGH_ANONYMITY` profile only; off by default | ACCEPTED |
| [ADR-0014](../adr/0014-vpn0-zk-authorization.md) | VPN0-inspired ZK authorization | Optional selective ZK access authorization; never a universal domain whitelist | PROPOSED |
| [ADR-0015](../adr/0015-zk-proof-system.md) | ZK proof system | STARK-family direction (hash-based, transparent) where PQ plausibility matters; elliptic-curve SNARKs never labeled PQ | PROPOSED — selection partly RESEARCH REQUIRED |
| [ADR-0016](../adr/0016-micropayments.md) | Micropayment architecture | Incrementally signed client vouchers + escrow; never one on-chain transaction per packet | ACCEPTED |
| [ADR-0017](../adr/0017-escrow-and-settlement.md) | Escrow and settlement | Escrow-backed payments with off-chain accounting, idempotent on-chain batch settlement, refunds, evidence-based disputes | ACCEPTED |
| [ADR-0018](../adr/0018-cryptographic-agility.md) | Cryptographic agility | Versioned handshake + algorithm registries + independently versioned crypto domains; no silent downgrades | ACCEPTED |
| [ADR-0019](../adr/0019-blockchain-vpn-separation.md) | Blockchain/VPN separation | Three planes: VPN traffic never on-chain; forwarding never requires per-packet RPC | ACCEPTED |
| [ADR-0020](../adr/0020-client-architecture.md) | Client architecture | Four native clients (Kotlin/Rust/Rust/Swift) sharing one protocol, one negotiation format, one ABI set | ACCEPTED |

### 4.2 How decisions change

1. **New decision:** write an ADR (problem, requirements, research, alternatives, decision,
   security/privacy/performance/economic consequences, migration, rejected alternatives) in
   [../adr/](../adr/); status starts PROPOSED.
2. **Acceptance:** acceptance happens through the project's governance at the current stage — today,
   the maintainers' review coordinated against [SPEC-CANON.md](../../SPEC-CANON.md); after launch,
   on-chain governance (multisig + timelock) for anything parameterizable.
3. **Superseding:** a later ADR may supersede an earlier one; the superseded record stays in the
   directory marked SUPERSEDED. Conflicts with SPEC-CANON are resolved in SPEC-CANON's favor until
   an ADR is accepted (canon rule, top of that file).
4. **Implementation truth:** an accepted ADR never changes a document's implementation status;
   statuses come only from §0 vocabulary and actual verification evidence.
5. **Consensus-affecting changes** (chain upgrades, suite changes) additionally require the staged
   upgrade process in [../blockchain/upgrades.md](../blockchain/upgrades.md).

### 4.3 Candidate parameters requiring simulation and/or ratification before mainnet

| Parameter | Current candidate | Required before mainnet |
|---|---|---|
| Chain ID | `42661` | Finalize in genesis before any public deployment (ratified in the genesis artifact) |
| Genesis allocation percentages | 40/15/15/12/10/5/3 (sums to 21,000,000 STV) | Simulation (circulating supply, unlocks) + governance ratification |
| Service-fee revenue split | providers 85% (20/25/55 role sub-split), treasury 7%, validators 3%, security 3%, ecosystem 2% | Simulation + governance ratification |
| Provider stake tiers | Starter 100 / Verified 500 / Professional 2,500 / Enterprise 10,000 STV; role-based minimums (exit highest) | Simulation (sybil resistance, expected revenue) + governance ratification |
| Validator reward emission tranche | 3% of service fees plus governance-defined tranche | Open tokenomics question — must be resolved by simulation before mainnet |
| Gas/fee parameters | Subnet-EVM STV-denominated genesis values | Calibration on staging network benchmarks + ratification |
| Protocol runtime constants | Replay window size, rekey interval, padding sizes, tunnel MTU overhead | Benchmarks + interop freeze; then ratification into the client protocol |
| Dispute/settlement windows | Challenge and refund window durations | Simulation + ratification |
| 2-hop circuit policy | Permitted by policy | Privacy-impact review before enabling |

Ratification authority at Foundation stage: maintainers; at launch posture: multisig + timelock with
documented authorization (see [SPEC-CANON.md](../../SPEC-CANON.md) §10). No candidate value may be
presented as final anywhere in the corpus.

## 5. Dependencies

- The ADR corpus in the [../adr/](../adr/) directory (one file per decision, numbered ADR-0001…ADR-0020).
- [SPEC-CANON.md](../../SPEC-CANON.md) as the coordination artifact this digest defers to.
- Governance design ([../contracts/governance.md](../contracts/governance.md)) for post-launch ratification paths.

## 6. Security assumptions

- Every ADR records its security consequences explicitly; decisions with security regressions are
  not accepted without mitigations (see [security-boundaries.md](security-boundaries.md)).
- Ratification-before-mainnet is treated as a security control, not paperwork: unaudited or
  unsimulated candidate values must not reach production parameters.

## 7. Limitations

- This digest is a navigation artifact; the ADR files are authoritative for decision content. If a
  summary here conflicts with an ADR, the ADR wins.
- ADR file names follow the repository convention; the authoritative listing is the
  [../adr/](../adr/) directory itself.
- Statuses in the table mix ADR lifecycle status with §0 implementation-vocabulary gates where
  decisions depend on upstream (Quill) or research (ZK); the mixed labels are marked inline.

## 8. Test requirements

ADR-linked verification: each ACCEPTED ADR must trace to at least one requirement in the testing
suites ([../testing/contract-testing.md](../testing/contract-testing.md), [../testing/vpn-testing.md](../testing/vpn-testing.md),
[../testing/blockchain-testing.md](../testing/blockchain-testing.md)) before its subject is labeled beyond
PROPOSED; parameter candidates carry their simulation requirements in §4.3 into the tokenomics
simulations ([../tokenomics/overview.md](../tokenomics/overview.md)).

## 9. Implementation status

**PROPOSED** — the ADR corpus exists as design records for the Foundation stage; nothing decided is
implemented, audited, or deployed. ADR-0007 subject (Quill): UPSTREAM DEPENDENCY. ADR-0015 subject
(ZK proof system): selection partly RESEARCH REQUIRED. ADR-0009 subject (PQ wallet migration):
PROPOSED pending the Quill upstream release.

## 10. Related documents

- All nine other architecture documents (start at [system-overview.md](system-overview.md))
- The [../adr/](../adr/) directory — all 20 ADR records
- [../tokenomics/overview.md](../tokenomics/overview.md) — candidate-parameter simulations
- [../contracts/governance.md](../contracts/governance.md) — ratification mechanics
- [../blockchain/upgrades.md](../blockchain/upgrades.md) — consensus-affecting change process

## 11. References

- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Quill — https://www.avalanche.com/quill
- FIPS 203/204/205 — https://csrc.nist.gov/pubs/fips/203/final · https://csrc.nist.gov/pubs/fips/204/final · https://csrc.nist.gov/pubs/fips/205/final
- Sphinx — https://arxiv.org/abs/2312.08028 · Loopix — https://arxiv.org/abs/1703.00536 ·
  Outfox — https://arxiv.org/abs/2412.19937 · VPN0 — https://arxiv.org/abs/1910.00159
