# Anonymous Provider Eligibility Credentials — Design Sketch

**Status:** PROPOSED (mechanism RESEARCH REQUIRED) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §8 · **Decision:** [ADR-0015](../adr/0015-zk-proof-system.md) · Master spec Part IX §19

## 1. Purpose

Sketch how a StarsVPN provider could prove "registered in the ProviderRegistry, staked at or above
a tier, not suspended" without revealing which registry account it is — the anonymous-credentials
layer over [membership-proofs.md](membership-proofs.md).

## 2. Scope

Design sketch and semantics only: issuance, revocation, protection goals, and the deferral
rationale. No construction is selected and no circuit exists. Master spec Part IX §19 lists
"anonymous provider eligibility" and "stake threshold proofs" among the use cases to evaluate; this
document is the design side of that evaluation.

## 3. Background & research

Classical anonymous credentials bind issuer-signed attributes to a holder secret and let the holder
prove predicates (membership, thresholds, non-revocation) without revealing the credential. In
StarsVPN the authority already exists on-chain: the `ProviderRegistry` and its eligibility-set
Merkle root ([membership-proofs.md](membership-proofs.md) §4). That yields two candidate shapes —
a registry-direct construction with no issuer, and an issuer-signed credential construction —
compared in §4.2. zkproof.org provides the evaluation framing (assumptions, setup, costs).

## 4. Design sketch

### 4.1 Statement

For a published registry root `R`, epoch `E`, role `r`, and tier threshold `T`, a provider proves:

- it knows a leaf `L` in the eligibility tree whose root is `R` (witness: leaf data, Merkle path);
- `L`'s status is `Active` and `L`'s role set contains `r` (lifecycle per
  [../contracts/provider-registry.md](../contracts/provider-registry.md) §4.8);
- `L`'s stake tier ≥ `T` (candidate tiers: Starter 100 / Verified 500 / Professional 2,500 /
  Enterprise 10,000 STV, SPEC-CANON §7);
- the proof is bound to a session or challenge nonce.

**Public inputs:** `R`, `E`, `r`, `T`, nonce. **Private witness:** leaf preimage (identity address,
tier, status, endpoint-commitment version), Merkle path, and a holder secret in the issuer-signed
variant. **Proof system / trusted setup:** candidate STARK-family per ADR-0015, transparent setup;
selection and all costs (prover, verifier, memory, proof size) are **RESEARCH REQUIRED**.

### 4.2 Two candidate constructions

- **(a) Registry-direct (no issuer).** The credential *is* the provider's registry witness; the
  on-chain root is the authority. Least machinery; revocation falls out of root updates. Limit:
  predicates are confined to what the leaf encodes.
- **(b) Issuer-signed credentials.** A governance-designated issuer signs registry-derived
  attributes at registration; proofs reveal only predicate outcomes. Supports richer attributes and
  selective disclosure; adds issuer-key management and revocation machinery. Candidate for later
  phases, not needed for v1 statements.

### 4.3 Issuance and revocation semantics

- **Issuance:** at registration and at every tier/role change — implicit in construction (a) (any
  current witness against the current root is valid) or explicit in construction (b) (a signed
  credential whose attributes match registry state at issuance time).
- **Revocation:** suspension is a public registry state change; the suspended provider leaves the
  eligibility tree (or is marked) at the next root update, so proofs against the new root fail
  automatically. Freshness is enforced by binding proofs to the current root/epoch; stale-root
  proofs are rejected (candidate: validity window aligned to the root-update cadence,
  [membership-proofs.md](membership-proofs.md) §4.3).
- **Disclosure discipline:** the proof reveals only predicate outcomes — never the identity
  address, the exact tier beyond the threshold predicate, or the leaf position.

### 4.4 What it protects against — and what it does not

**Protects:** verifiers and chain observers linking an eligibility proof to the underlying account;
enumeration of which eligible provider produced a given proof. **Does not protect:** parties who
correlate the provider's node behavior independently (endpoint fingerprints, network
characteristics, uptime patterns); traffic-timing analysis; and multi-hop VPN does not guarantee
anonymity against a global passive adversary (SPEC-CANON §6). Anonymity-set size is a first-order
parameter: a proof says only "some Active provider with tier ≥ T exists and proved it" — small
eligible sets weaken the guarantee and must be disclosed.

### 4.5 Why v1 defers it

1. No v1 consumer: discovery and the marketplace read registry state directly
   ([../contracts/provider-registry.md](../contracts/provider-registry.md) §4.2).
2. No circuit, no cost table, no measured verification gas (ADR-0015 activation precondition).
3. It depends on the membership-proof foundation — tree, root management, cadence — none of which
   exists.
4. Witness-leakage and small-set deanonymization review is unresearched here.

## 5. Dependencies

[membership-proofs.md](membership-proofs.md) (tree and roots); [proof-verification.md](proof-verification.md)
(`MEMBERSHIP` statement type); ADR-0018 (suite identifiers);
[../contracts/provider-registry.md](../contracts/provider-registry.md) (lifecycle events).

## 6. Security assumptions

Merkle-commitment collision resistance; soundness of the chosen proof system; unguessability of
holder secrets (issuer-signed variant); root freshness discipline (proofs bound to current epoch).

## 7. Limitations

Design sketch only; construction selection, anonymity-set analysis, and all costs are RESEARCH
REQUIRED; issuer-based machinery (construction (b)) is unreviewed.

## 8. Test requirements

Forged tier/suspension claims rejected; stale-root proofs rejected; nonce-bound replay rejection;
public inputs contain no account-identifying material (leak tests); anonymity-set measurement
across eligible-set sizes.

## 9. Implementation status

**PROPOSED** — design sketch; construction selection, circuit, and all costs are **RESEARCH
REQUIRED** (SPEC-CANON §0, ADR-0015). Nothing is implemented.

## 10. Related documents

- [overview.md](overview.md) · [membership-proofs.md](membership-proofs.md) ·
  [proof-systems.md](proof-systems.md) · [proof-verification.md](proof-verification.md) ·
  [quantum-resistance.md](quantum-resistance.md)
- [../contracts/provider-registry.md](../contracts/provider-registry.md) ·
  [../contracts/zk-verification.md](../contracts/zk-verification.md)
- [../research/zero-knowledge.md](../research/zero-knowledge.md)
- [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md) ·
  [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)
- [../SPEC.md](../SPEC.md) Part IX §19 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §7, §8

## 11. References

- ZK reference — https://zkproof.org/
- VPN0 paper — https://arxiv.org/abs/1910.00159 (eligibility and authorization context)
- Tor specifications — https://spec.torproject.org/ (comparative relay-flag eligibility model)
- Loopix — https://arxiv.org/abs/1703.00536 (Sybil pressure on anonymity sets)
