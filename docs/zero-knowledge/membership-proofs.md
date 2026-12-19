# Membership Proofs — Provider Registry Merkle Commitment, Roots, Proof Flow

**Status:** PROPOSED (proof-system selection RESEARCH REQUIRED) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §8 · **Decisions:** [ADR-0015](../adr/0015-zk-proof-system.md), [ADR-0006](../adr/0006-provider-staking.md)

## 1. Purpose

Specify the Merkle-tree commitment over the provider registry that membership proofs rely on: leaf
construction, on-chain root management, proof generation/verification flow, gas considerations, and
the update cadence (candidate) — and how this primitive composes with anonymous credentials.

## 2. Scope

The set-membership foundation only. Credential predicates (stake tier ≥ T, status, role) are
sketched in [anonymous-credentials.md](anonymous-credentials.md); the on-chain verification seam is
[proof-verification.md](proof-verification.md); the registry data model itself is
[../contracts/provider-registry.md](../contracts/provider-registry.md).

## 3. Background & research

Merkle-tree membership is the standard ZK building block for proving "my hidden element belongs to
a committed set" ([research/zero-knowledge.md](../research/zero-knowledge.md)): a public root commits
the set; the prover reveals nothing but a proof that a known witness hashes into that root. The
`ProviderRegistry` is the settlement-plane source of eligibility — identity, roles, stake tier,
status ([../contracts/provider-registry.md](../contracts/provider-registry.md) §4) — so it is the
natural set to commit.

## 4. Design

### 4.1 Tree and leaf construction (candidate)

- **Leaf = hash of the provider entry**, over a canonical, unambiguous serialization of:
  identity address, role flags, stake tier band, lifecycle status, endpoint-commitment version.
  Serialization and hashing discipline: domain separation between leaf hashing and inner-node
  hashing (standard Merkle practice, prevents leaf/node confusion attacks).
- **Hash function:** selected through the cryptographic suite registry (ADR-0018); requirements:
  collision resistance and ZK-circuit friendliness. A hash that is convenient in-circuit but weak
  out-of-circuit (or vice versa) disqualifies itself.
- **Tree shape (candidate):** binary, append-friendly; a depth bound is required because circuit
  size grows with path length (depth ≈ log2 of provider count; candidate maximum depth must be
  fixed before any circuit is built).
- The leaf **index** is public data in a plain membership proof; hiding *which* leaf the witness
  corresponds to is exactly what the ZK layer adds ([anonymous-credentials.md](anonymous-credentials.md)).

### 4.2 On-chain root management (candidate)

- Option A — **registry-native root:** the registry maintains the eligibility-set root as chain
  state, updated from the registry events that change eligibility
  (`ProviderRegistered`, `RolesUpdated`, `ProviderSuspended`, `ProviderReinstated`,
  `ProviderDeregistered`, stake-tier changes per
  [../contracts/provider-registry.md](../contracts/provider-registry.md) §4.9).
- Option B — **epoch-batched root refresh:** a governance-owned root updater republishes the root
  per epoch. Fewer writes, weaker freshness.
- Neither option is selected; both are candidates with an explicit trade-off (freshness vs root-write
  gas vs proof-reissue churn).

### 4.3 Update cadence (candidate)

Root updates must define a proof-validity window: proofs bind to the current root (or a root no
older than N blocks — candidate). Faster cadence gives stronger revocation freshness but forces
more proof regeneration and more on-chain writes; slower cadence leaves suspended providers
provable-eligible for longer. The final cadence is a governance parameter, to be set — with values —
before any consumer activates. No cadence value is claimed here.

### 4.4 Proof generation and verification flow

```mermaid
flowchart LR
  P["Provider witness - leaf data plus Merkle path"] --> PR["Proof generation - off-chain, provider infrastructure"]
  RT["On-chain root and epoch - public"] --> PR
  PR --> PF["Proof plus public inputs - root, epoch, optional tier and role"]
  PF --> V["IZKVerifier registry - MEMBERSHIP statement type"]
  V --> B["bool - consumer binds meaning, unverified means reject"]
```

**Public inputs:** root, epoch, optional predicate parameters (role, tier threshold).
**Private witness:** leaf preimage, Merkle path. **Proof system:** candidate STARK-family,
transparent (ADR-0015); prover/verifier cost, memory, proof size — **RESEARCH REQUIRED**. Verification
is on-chain through the `MEMBERSHIP` statement type
([../contracts/zk-verification.md](../contracts/zk-verification.md) §4.3) or off-chain at
exits/clients, in which case trust still anchors to the on-chain root value.

### 4.5 Gas considerations

Proof verification — not Merkle arithmetic — dominates: FRI-based STARK verification on Subnet-EVM
has no dedicated precompile today, so the verification gas of the chosen backend is the activation
gate (ADR-0015). Secondary factors: tree depth (circuit size grows with path length), proof size
against statement-type calldata caps ([proof-verification.md](proof-verification.md) §4.5), and
root-update write gas under Option A. No gas numbers exist; all are RESEARCH REQUIRED until
measured on the pinned Subnet-EVM release.

### 4.6 Composition with anonymous credentials

Membership proofs are the primitive: "a witness hashes into the current eligibility root."
[anonymous-credentials.md](anonymous-credentials.md) layers the predicates on top (stake ≥ tier,
not suspended, role held) inside the same proof, and optionally issuer signatures. The same
primitive, over a different tree, underlies the protected-domain sets of
[payment-authorization.md](payment-authorization.md).

## 5. Dependencies

[../contracts/provider-registry.md](../contracts/provider-registry.md) (events, lifecycle);
[proof-verification.md](proof-verification.md) (`MEMBERSHIP` type); ADR-0018 (suite registry);
[../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md) (gas model).

## 6. Security assumptions

Canonical leaf serialization (no ambiguity attacks); hash collision resistance; on-chain root
authenticity (chain state is the source of truth); freshness discipline (proofs bound to the
current epoch/root); proof-system soundness per the chosen backend.

## 7. Limitations

No implementation, no tree, no root contract, no circuit, no measured gas exist; root-management
and cadence designs are candidates; deep trees grow circuits and proof cost. A plain membership
proof leaks set membership itself (which the statement already implies) and nothing more only if
the circuit is reviewed against witness leakage.

## 8. Test requirements

Root correctness against registry event sequences; stale-root proof rejection; inclusion and
exclusion proof vectors; suspension removal from the eligible set; depth-growth behavior at the
candidate depth bound; verification-gas measurement before any registration
([../testing/contract-testing.md](../testing/contract-testing.md)).

## 9. Implementation status

**PROPOSED** — tree, root management, and proof flow are designs; backend selection and all costs
are **RESEARCH REQUIRED** (ADR-0015). Nothing is implemented, benchmarked, or audited.

## 10. Related documents

- [overview.md](overview.md) · [anonymous-credentials.md](anonymous-credentials.md) ·
  [proof-systems.md](proof-systems.md) · [proof-verification.md](proof-verification.md) ·
  [payment-authorization.md](payment-authorization.md) · [quantum-resistance.md](quantum-resistance.md)
- [../contracts/provider-registry.md](../contracts/provider-registry.md) ·
  [../contracts/provider-staking.md](../contracts/provider-staking.md) ·
  [../contracts/zk-verification.md](../contracts/zk-verification.md)
- [../research/zero-knowledge.md](../research/zero-knowledge.md)
- [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md) ·
  [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)
- [../SPEC.md](../SPEC.md) Part IX §19 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §7, §8

## 11. References

- ZK reference — https://zkproof.org/
- Tor specifications — https://spec.torproject.org/ (comparative relay-directory commitment model)
- VPN0 paper — https://arxiv.org/abs/1910.00159
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
