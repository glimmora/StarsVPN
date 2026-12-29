# VPN0 Analysis — Optional ZK Access Authorization, Deferred to Phase 9

**Status:** PROPOSED (stance) · RESEARCH REQUIRED (mechanism) · **Decision record:** [ADR-0014](../adr/0014-vpn0-zk-authorization.md)

## 1. Purpose

Analyze VPN0 (arXiv:1910.00159) — dynamic tunnel chains and zero-knowledge authorization that hides
protected domains — and record StarsVPN's stance: an **optional**, opt-in authorization feature,
**never a universal domain whitelist**, deferred to Phase 9.

## 2. Scope

VPN0's relevance to routing and access policy. Proof-system direction:
[ADR-0015](../adr/0015-zk-proof-system.md); research summary: [../research/vpn0.md](../research/vpn0.md).

## 3. Background & research

VPN0 is decentralized VPN research whose mechanisms of interest are: **dynamic VPN tunnel chains**
(client-composed chains of VPN servers); **TLS-based domain-visit attestation** (verifying from
observable TLS properties that a client's visit to a domain is authorized); **zero-knowledge
proofs** that demonstrate authorization **without revealing the protected domain** to the verifier;
plus service continuity. StarsVPN engaged it through
[ADR-0014](../adr/0014-vpn0-zk-authorization.md).

## 4. Analysis

### 4.1 Dynamic tunnel chains vs StarsVPN circuits

VPN0's client-composed server chains are conceptually aligned with StarsVPN's model — the **client,
not a central broker, composes the path** (client-side selection,
[route-selection.md](route-selection.md); custom route constraints). But VPN0's chain, tunneling,
and payment machinery is **not adopted wholesale**: StarsVPN circuits, accounting, and economics
are defined by [ADR-0011](../adr/0011-onion-routing.md) and ADR-0016/0017. What survives is the
pattern: user control over route composition.

### 4.2 ZK authorization — StarsVPN's stance

- **Optional and opt-in per deployment/policy; off by default** — unrestricted forwarding remains
  the default product behavior.
- **Never a universal domain whitelist.** A network-wide whitelist would turn StarsVPN into a
  centralized censorship point and contradicts [SPEC-CANON.md §8](../../SPEC-CANON.md); this is a
  hard rule, not a preference (ADR-0014).
- **Candidate mechanism and privacy boundary, stated honestly:** an authorization authority issues
  credentials over a **protected-domain set**; at session establishment the client proves in zero
  knowledge that its intended access falls inside the authorized set, revealing only the binary
  decision — not the domain, not the set contents. The authority learns who holds credentials, not
  which authorized domains are visited. **Structural limit:** the exit necessarily learns the
  destinations it carries; the privacy gain is against the authorization authority and on-chain
  observers, and on-chain state records nothing about domains or visits.
- **Deferred to Phase 9** (Privacy and ZK, master spec Part XXII): the feature must not block VPN
  core, payment, or client phases, and nothing ships until a proof-of-concept, measured costs
  (ADR-0015 cost tables), and a security review exist.

### 4.3 What adoption would look like

1. The authorization authority issues **short-lived credentials** for a protected-domain set
   (candidate revocation semantics: expiry plus re-issuance).
2. At circuit setup the client generates a **session-bound ZK proof** — bound to the ADR-0011
   circuit nonce, preventing credential sharing and replay across sessions — that the intended
   access falls within the authorized set.
3. The **exit verifies** the proof at session establishment and enforces the binary decision.
4. Proof-system direction: **STARK-family preferred where post-quantum plausibility is claimed**;
   SNARKs on elliptic curves are not post-quantum and are never labeled so (SPEC-CANON §8).
5. Feature-flagged in clients as a **deployment policy, not a client default**; verifier logs must
   contain no domain data (leak testing).

## 5. Dependencies

[ADR-0015](../adr/0015-zk-proof-system.md) (proof system and cost tables);
[ADR-0011](../adr/0011-onion-routing.md) (circuit nonce for session binding); zkproof.org
evaluation criteria for proof-system assessment; [ADR-0019](../adr/0019-blockchain-vpn-separation.md)
(keeps authorization off the data-plane critical path).

## 6. Security assumptions

Proof soundness (no forged authorization claims); session binding (no replay or credential
sharing); revocation via short-lived credentials. Disclosed inheritance: a malicious authority can
still *withhold* authorization — the feature cannot fix that, and deploying users are told so.

## 7. Limitations

Adaptation of VPN0's TLS-attestation machinery to StarsVPN's exit design is unresolved (candidate:
exit-side attestation with client-held credentials); per-session versus per-destination proof
granularity and client-hardware cost are unmeasured — no numbers claimed. The mandatory claim
applies unchanged: **multi-hop VPN does not guarantee anonymity against a global passive
adversary** ([SPEC-CANON.md §6](../../SPEC-CANON.md)).

## 8. Test requirements

Forged-proof rejection; session-binding replay rejection; revoked-credential rejection; verifier
cost measurement; leak testing (verifier logs contain no domain data); cross-platform proof
interoperability once implemented.

## 9. Implementation status

**PROPOSED** for the stance (optional, never universal, deferred to Phase 9 — canonical via
[ADR-0014](../adr/0014-vpn0-zk-authorization.md)); the mechanism itself is **RESEARCH REQUIRED**.
Nothing is implemented; no whitelist contract exists.

## 10. Related documents

- [route-selection.md](route-selection.md) · [exit-selection.md](exit-selection.md)
- [../research/vpn0.md](../research/vpn0.md) · [../research/zero-knowledge.md](../research/zero-knowledge.md)
- [ADR-0014](../adr/0014-vpn0-zk-authorization.md) · [ADR-0015](../adr/0015-zk-proof-system.md) ·
  [ADR-0019](../adr/0019-blockchain-vpn-separation.md)

## 11. References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- zkproof.org — https://zkproof.org/
- Tor specifications — https://spec.torproject.org/ (comparative exit-trust model)
