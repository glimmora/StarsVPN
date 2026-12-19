# Payment Authorization — VPN0-Inspired Optional ZK Authorization (Phase 9 Candidate)

**Status:** PROPOSED (decision canonical; mechanism RESEARCH REQUIRED) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §8 · **Decision:** [ADR-0014](../adr/0014-vpn0-zk-authorization.md) · Master spec Part IX §18

## 1. Purpose

Sketch the optional VPN0-inspired authorization feature: a client proves it is **authorized** to
access a protected service **without revealing which domain** it intends to reach — and record why
this feature is optional, off by default, and can never become a universal domain whitelist.

## 2. Scope

The authorization feature only, as a Phase 9 candidate
([../ROADMAP.md](../ROADMAP.md)). Ordinary unrestricted VPN forwarding — the default product
behavior — is out of scope and is untouched by this design. Proof-system direction:
[proof-systems.md](proof-systems.md); the domain-set membership primitive:
[membership-proofs.md](membership-proofs.md).

## 3. Background & research

VPN0 (https://arxiv.org/abs/1910.00159) contributes the pattern: TLS-based domain-visit attestation
and zero-knowledge proofs that demonstrate authorization while hiding the protected domain.
[research/vpn0.md](../research/vpn0.md) summarizes what StarsVPN adopts: the **optional, opt-in
ZK-authorization pattern only**. ADR-0014 fixes the decision — deferred to Phase 9, exit-side
verification, session-bound proofs — and records the rejected alternatives, including the explicitly
forbidden universal domain whitelist (a network-wide censorship point).

## 4. Design — integration sketch

### 4.1 Statement

At session setup, for a deployment that has enabled authorization, the client proves: "the
destination I intend to reach is inside the authorized set S issued by authority A for my credential,
and this proof is bound to circuit nonce N." The verifier learns only the binary allow/deny outcome —
never the domain, never the contents of S.

### 4.2 Flow (candidate)

```mermaid
flowchart LR
  AUTH["Authorization authority - issues credentials over a protected-domain set"]
  SET["Domain-set commitment - Merkle root, off-chain or deployment-scoped, never a StarsVPN-wide on-chain list"]
  CL["Client - holds credential, generates proof at session setup"]
  EX["Exit - verifies proof at session establishment, then forwards"]
  AUTH --> CL
  SET --> CL
  CL -->|"proof plus public inputs - allow or deny, nonce-bound"| EX
```

- **Credential issuance:** the authority (enterprise gateway, compliance deployment, parental
  control) issues credentials binding a holder to a protected-domain set; the set is committed as a
  Merkle root — the same membership primitive as [membership-proofs.md](membership-proofs.md) over
  a deployment-scoped tree.
- **Proof generation:** client-side, at session setup, bound to the circuit nonce (ADR-0011) so
  credentials cannot be shared or replayed across sessions.
- **Verification point:** the **exit** at session establishment. On-chain state records nothing —
  no domains, no visits, no correlation identifiers (ADR-0019; master spec Part IX §20).
- **Proof system:** candidate STARK-family where PQ plausibility matters (ADR-0015, ADR-0014).
  Prover cost, verifier cost, memory, proof size — **RESEARCH REQUIRED**; the ADR-0015 cost table
  is an activation precondition.

### 4.3 Why optional — and never a universal whitelist

- **Opt-in per deployment, off by default**, feature-flagged in clients; enabling is a deployment
  policy, never a client default (ADR-0014).
- A network-wide whitelist would make StarsVPN a centralized censorship point and a browsing
  observation machine; SPEC-CANON §8 forbids it, and no StarsVPN-wide whitelist contract exists in
  any design.
- Costs are borne only by sessions that opt in; the default network bears none.

### 4.4 Structural limit (disclosed)

The exit must ultimately forward to the destination, so the exit necessarily learns the
destinations it carries. The privacy gain is against the **authorization authority** (who no
longer learns which authorized domains were visited, or when) and against on-chain observers (who
learn nothing). A malicious authority can still *withhold* authorization — the feature inherits the
authority's honesty by design, which must be disclosed to deploying users (ADR-0014).

## 5. Open research questions (explicit)

1. How much of VPN0's TLS-attestation machinery transfers to StarsVPN's exit design (candidate:
   exit-side attestation with client-held credentials)?
2. Proof freshness and revocation semantics (candidate: short-lived credentials with re-issuance).
3. Per-session versus per-destination proof granularity, and affordability on low-end client
   hardware — unmeasured; no numbers claimed.
4. Proof-system selection for this circuit (STARK-family direction per ADR-0015) and whether any
   on-chain anchoring is needed at all (candidate: none).
5. Collusion analysis: a hostile authority-plus-exit coalition collapses the privacy claim entirely.

## 6. Dependencies

ADR-0011 (circuit nonce, session binding); ADR-0014 (decision); ADR-0015 (proof-system direction);
ADR-0019 (nothing on-chain); [membership-proofs.md](membership-proofs.md) (set-commitment
primitive); [proof-systems.md](proof-systems.md) (backend criteria).

## 7. Security assumptions

Credential soundness (no forged authorization); session binding (no sharing/replay); exit verifier
integrity for what it enforces (ZK does not stop a malicious exit from dropping sessions — a
denial-of-service the feature does not defend against); authority availability for issuance.

## 8. Limitations

Everything in §5 is unresolved; all costs are unmeasured; the feature is design-only until Phase 9
delivers a proof-of-concept, measured cost tables (ADR-0015), and a security review
([../adr/0014-vpn0-zk-authorization.md](../adr/0014-vpn0-zk-authorization.md)). Multi-hop VPN does
not guarantee anonymity against a global passive adversary (SPEC-CANON §6).

## 9. Test requirements

Forged-authorization rejection; session-binding replay rejection; revoked-credential rejection;
verifier-cost measurement; leak testing — verifier logs must contain no domain data; cross-platform
proof interoperability once implemented
([../testing/anonymity-testing.md](../testing/anonymity-testing.md)).

## 10. Implementation status

**PROPOSED** — the decision (optional, never universal, deferred to Phase 9) is canonical for
v0.1.0; the mechanism itself is **RESEARCH REQUIRED** (proof design, attestation adaptation, costs
unmeasured). Nothing is implemented (SPEC-CANON §0).

## 11. Related documents

- [overview.md](overview.md) · [proof-systems.md](proof-systems.md) ·
  [membership-proofs.md](membership-proofs.md) · [quantum-resistance.md](quantum-resistance.md)
- [../research/vpn0.md](../research/vpn0.md) · [../routing/vpn0-analysis.md](../routing/vpn0-analysis.md) ·
  [../research/zero-knowledge.md](../research/zero-knowledge.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0014-vpn0-zk-authorization.md](../adr/0014-vpn0-zk-authorization.md) ·
  [../adr/0015-zk-proof-system.md](../adr/0015-zk-proof-system.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)
- [../SPEC.md](../SPEC.md) Part IX §18, §20 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §6, §8

## 12. References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- ZK reference — https://zkproof.org/
- Tor specifications — https://spec.torproject.org/ (comparative exit-trust model)
