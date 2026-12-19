# Research Summary: VPN0 (Decentralized VPN Research)

**Purpose / scope.** Summarizes the VPN0 paper (arXiv:1910.00159) at the level StarsVPN engages
it: privacy-preserving access authorization for decentralized VPNs. Decision record:
[ADR-0014](../adr/0014-vpn0-zk-authorization.md); proof-system direction:
[ADR-0015](../adr/0015-zk-proof-system.md).

## What it is

VPN0 is a decentralized VPN proposal from the research literature. Its mechanisms of interest to
this corpus are: **TLS-based domain-visit attestation** — verifying, from properties of the TLS
interaction observable at the network edge, that a client's visit to a domain is authorized;
**authorization without revealing protected domains** — the authorizing party learns that a visit
is permitted, not which protected domain is involved, via **zero-knowledge proofs**; and
**dynamic tunnel chains** — client-composed chains of VPN servers rather than a single fixed
provider. Confidence note: this summary engages VPN0's authorization pattern; the paper's full
system (its own tunneling, accounting, and payment machinery) is not adopted, and details beyond
these mechanisms are not reproduced here.

## Core mechanisms

- An authorization authority defines a **protected-domain set** and issues authorization
  credentials.
- At access time, the client demonstrates — with a zero-knowledge proof — that its intended visit
  falls inside the authorized set, revealing only the binary allow decision: not the domain, not
  the set contents.
- Attestation of domain visits is anchored in observable TLS properties, so the verification
  point does not need to read plaintext traffic.

## Security model

Soundness: a client cannot forge an authorization claim; malformed or out-of-set accesses fail the
proof. Privacy: the authority learns who holds credentials but not which authorized domains are
visited or when. Structural limit, disclosed honestly: the network edge that ultimately forwards
to a destination necessarily learns the destinations it carries — the privacy gain is against
the authorization authority and any on-chain observer, not against the forwarding exit itself.

## What StarsVPN adopts

The **optional, opt-in ZK-authorization pattern only** (ADR-0014), deferred to Phase 9, off by
default, feature-flagged per deployment: credentials over a protected-domain set; a session-bound
zero-knowledge proof (bound to the ADR-0011 circuit nonce to prevent sharing or replay);
exit-side verification at session establishment; STARK-family proof direction where PQ plausibility
is claimed (ADR-0015). On-chain state records nothing about domains or visits.

## What StarsVPN rejects

- **A universal domain whitelist** — never; it would turn StarsVPN into a network-wide
  censorship point ([`../../SPEC-CANON.md`](../../SPEC-CANON.md) §8).
- Plaintext per-destination ACLs at exits (a browsing-history database).
- On-chain whitelist contracts (puts VPN activity on-chain, ADR-0019).
- Adopting VPN0's dynamic tunnel-chain or payment machinery wholesale; StarsVPN's circuits,
  accounting, and economics are defined by ADR-0011 and ADR-0016/0017.

## Open questions

- How much of VPN0's TLS-attestation machinery transfers to StarsVPN's exit design is unresolved
  (candidate: exit-side attestation with client-held credentials).
- Proof freshness and revocation semantics (candidate: short-lived credentials with
  re-issuance).
- Per-session versus per-destination proof granularity and client-hardware cost — unmeasured;
  no numbers claimed.

## Test requirements

Soundness against forged authorization; session-binding replay rejection; revoked-credential
rejection; leak testing (verifier logs contain no domain data); cost measurement before any
activation.

## Implementation status

PROPOSED for the decision (optional feature, never universal, deferred to Phase 9); the mechanism
itself is RESEARCH REQUIRED (proof design, attestation adaptation, costs unmeasured). Nothing is
implemented. Multi-hop VPN does not guarantee anonymity against a global passive adversary
([`../../SPEC-CANON.md`](../../SPEC-CANON.md) §6).

## Related documents

- [sphinx.md](sphinx.md) · [zero-knowledge.md](zero-knowledge.md) (sibling)
- [ADR-0011](../adr/0011-onion-routing.md) · [ADR-0014](../adr/0014-vpn0-zk-authorization.md) ·
  [ADR-0015](../adr/0015-zk-proof-system.md) · [ADR-0019](../adr/0019-blockchain-vpn-separation.md)
- `../routing/vpn0-analysis.md` (planned) · `../zero-knowledge/overview.md` (planned)

## References

- VPN0 paper — https://arxiv.org/abs/1910.00159
- zkproof.org — https://zkproof.org/
- Tor specifications — https://spec.torproject.org/ (comparative exit-trust model)
