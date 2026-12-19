# ADR-0014: VPN0-Inspired Privacy-Preserving Access Authorization (Optional, Deferred to Phase 9)

- **Status:** Accepted, canonical for v0.1.0 (as a decision to keep this optional and deferred)
- **Date:** 2026-12-19
- **Purpose / Scope:** Positions VPN0-inspired zero-knowledge access authorization inside
  StarsVPN: an **optional** opt-in feature, never a universal domain whitelist, deferred to
  Phase 9 (Privacy and ZK) per master spec Part XXII. Per SPEC-CANON §8 and master spec Part IX §18.

## Problem

Some access contexts (enterprise gateways, compliance-scoped deployments, parental controls,
restricted networks of all kinds) require proof that a user is *authorized* to reach a
destination — without the authorizing party learning which protected destinations the user
actually visits. Ordinary unrestricted VPN forwarding must remain the default product behavior;
any authorization feature must not become a built-in censorship layer or leak browsing data to a
central authority.

## Requirements

- Authorization must be **optional**, opt-in per deployment/policy, and off by default.
- **Never** a universal domain whitelist: no StarsVPN-wide restriction of reachable domains.
- When enabled, a user must prove authorization for a protected destination **without revealing
  protected domain information** to the verifier or to on-chain state.
- No browsing history, DNS records, destination IPs, or session correlation identifiers may be
  published on-chain or logged by the authorization authority (master spec Part IX §20).
- Deferred to Phase 9; it must not block VPN core, payment, or client phases.

## Research

- **VPN0** (https://arxiv.org/abs/1910.00159): decentralized VPN research whose relevant
  mechanisms are TLS-based domain-visit attestation — the exit (or an attestation service) can
  verify a client is allowed to visit a domain — and zero-knowledge proofs that demonstrate
  authorization while hiding the protected domain; plus dynamic VPN tunnel chains and service
  continuity. VPN0 demonstrates the *pattern*: authorization decisions can be moved out of
  plaintext whitelists and into proofs.
- **zkproof.org** (https://zkproof.org/): community reference for proof-system evaluation
  criteria, security assumptions, and trusted-setup questions — the lens for ADR-0015's
  system choice.
- **Honest scope note:** VPN0's TLS-attestation machinery presumes observable TLS handshakes at
  the exit; how much of that transfers to StarsVPN's exit design is unresolved (open question below).

## Alternatives considered

1. Universal domain whitelist attestation for all users — **explicitly rejected**: turns the
   network into a centralized censorship point, contradicts the unrestricted-forwarding mission
   and SPEC-CANON §8.
2. Plaintext per-destination ACLs at the exit — rejected: exits (or ACL operators) would learn
   and log full browsing histories.
3. No authorization feature at all — rejected: legitimate opt-in use cases exist, and without a
   designed pattern, deployments would improvise worse mechanisms.
4. Authorization via on-chain whitelist contract — rejected: publishes protected-domain sets and
   user accesses on-chain (master spec Part VII §10: no VPN activity on-chain).

## Decision

- **Optional feature, deferred to Phase 9.** Until then the feature is design-only: nothing ships
  in the default product, and no whitelist contract is deployed.
- Candidate mechanism (to be validated in Phase 9): the authorization authority issues
  credentials for a **protected-domain set** (e.g., membership in a company's allowed category
  list); at session setup, the client proves in zero knowledge that its intended access falls
  inside the authorized set, revealing only the binary decision — not the domain, not the set
  contents. The proof binds to the session (circuit nonce from ADR-0011) to prevent sharing or
  replay across sessions.
- Enforcement point: the **exit** verifies the proof at session establishment. This is honest
  about a structural limit: the exit must ultimately forward to the destination, so the exit
  necessarily learns destinations it carries; the privacy gain is against the **authorization
  authority**, which no longer learns which authorized domains were visited, and against
  on-chain state, which records nothing.
- The proof system follows ADR-0015 (STARK-family preferred where PQ plausibility is claimed).
- **Open questions (explicit):** adaptation of TLS-based attestation to StarsVPN exits (candidate:
  exit-side attestation with client-held credentials); proof freshness/revocation semantics;
  whether per-session or per-destination proof granularity is affordable on client hardware.

## Security consequences

Proof soundness must prevent unauthorized access claims; session binding prevents credential
sharing and replay; revocation of authorization credentials needs an explicit mechanism
(candidate: short-lived credentials with re-issuance). A malicious authority can still
*withhold* authorization — the feature inherits the authority's honesty by design, which must be
disclosed to deploying users.

## Privacy consequences

The authorization authority learns who holds credentials but not which protected domains are
visited or when; the exit learns destinations it serves (structural, disclosed); on-chain state
learns nothing. No universal whitelist exists, so no network-wide observation point is created.

## Performance consequences

Proof generation lands on the client at session setup; verification at the exit adds setup
latency. Magnitudes are unknown until the ADR-0015 cost tables are filled — no numbers claimed.

## Economic consequences

Prover/verifier costs are borne by sessions that opt in; the default network bears none.
Optional uptake means provider revenue is unaffected unless a deployment pays for attestation
capacity (pricing: open question, candidate: setup-time surcharge).

## Migration requirements

Feature-flagged off by default in clients; enabling is a deployment policy, not a client default.
Phase 9 must deliver a proof-of-concept, measured cost tables (ADR-0015), and a security review
before any activation. Protocol versioning via ADR-0018 keeps the authorization proof
negotiable as proof systems evolve.

## Rejected alternatives

- Universal domain whitelist attestation (censorship point; SPEC-CANON §8 forbids it).
- Exit-side plaintext ACLs (browsing-history database).
- On-chain whitelists (on-chain VPN activity).
- Shipping the feature in v0.1.0 without cost data, collusion analysis, or an audited proof
  system (contradicts honest-status rules).

## Test requirements

Proof soundness against forged authorization; session-binding replay; revoked-credential
rejection; verifier cost measurement; leak testing (verifier logs must contain no domain data);
cross-platform proof interoperability once implemented.

## Related ADRs/documents

- [ADR-0015 — ZK proof system](0015-zk-proof-system.md) — proof-system selection and cost tables.
- [ADR-0011 — Onion routing](0011-onion-routing.md) — circuit nonce used for session binding.
- [ADR-0019 — Blockchain/VPN separation](0019-blockchain-vpn-separation.md) — why authorization
  stays off the data-plane critical path.
- [../SPEC.md](../SPEC.md) Part IX §18, Part XXII Phase 9; [../../SPEC-CANON.md](../../SPEC-CANON.md) §8.

## Implementation status

**PROPOSED** — the decision (optional, never universal, deferred to Phase 9) is canonical for
v0.1.0; the mechanism itself is **RESEARCH REQUIRED** (proof design, attestation adaptation,
costs unmeasured). Nothing is implemented.

## References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- zkproof.org — https://zkproof.org/
- Tor specifications — https://spec.torproject.org/ (comparative exit-trust model)
