# Exit Node Role

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §4–§7

## 1. Purpose

Specify the exit node role: forwarding decrypted-at-the-last-layer traffic to the public
internet, the DNS handling policy, the abuse-handling framework an operator must run, why the
exit role carries the **highest** stake tier, and why exits face the strictest operational
requirements of the three roles.

## 2. Scope

Exit role behavior and obligations. Relay mechanics shared with other roles are in
[middle.md](middle.md) and [../architecture/data-plane.md](../architecture/data-plane.md);
stake economics are in [provider-staking.md](provider-staking.md).

## 3. Background & research

The exit is the last relay: it removes the final onion layer and talks to real destinations, so
its IP is the one the internet sees. Per [ADR-0006](../adr/0006-provider-staking.md), the exit
role carries the highest role-based stake minimum (candidate: at or above the Professional tier)
because its harm potential — destination visibility, abuse and legal exposure — is the greatest.
Tor's exit-operator experience is the operative precedent: exits attract complaints, and an exit
operator's honest answer is that the design does not let them attribute traffic to individuals.

## 4. Design

### 4.1 Forwarding to the public internet

The exit authenticates and removes its own layer, learns the destination, and originates
traffic from its own public IP. Client packets appear to destinations as exit traffic; return
traffic is re-layered through the circuit in reverse. The exit performs **zero blockchain RPC on
the packet path** and keeps per-circuit state identical in shape to the middle role (hop key,
replay window, counters).

### 4.2 Knowledge boundary

| The exit node sees | The exit node never sees |
|---|---|
| Destinations, and plaintext of traffic the client does not itself protect end-to-end | The client's IP or any client endpoint |
| Timing and volume per circuit | The full route or other circuits |

Design goals, not guarantees: an exit colluding with an entry can correlate client to
destination; end-to-end encryption (for example HTTPS) remains the client's real content
protection — the network never claims otherwise.

### 4.3 DNS handling policy

1. Client DNS is carried **inside the tunnel**; the exit answers from a local resolver it
   operates. Client platforms additionally enforce their own DNS leak protection (mandatory
   per [SPEC-CANON.md](../../SPEC-CANON.md) §9; client details in
   [../clients/dns-protection.md](../clients/dns-protection.md)).
2. The exit **must not log DNS activity** — DNS activity is never retained as routine
   operational telemetry (master spec §42).
3. Resolver hardening: the resolver forwards to privacy-respecting upstreams, and answers only
   the tunnel's queries on its internal interface.
4. No per-client DNS records are created anywhere in the exit's defaults — the same
   no-logging rule as for traffic.

### 4.4 Abuse handling framework

- **Published abuse contact:** registration metadata includes an abuse-contact endpoint
  ([provider-registration.md](provider-registration.md)); complaints arrive referencing the
  exit's IP.
- **Honest response set:** the operator can verify design compliance (no per-user logs exist to
  hand over), apply egress-side rate limits to a specific abused destination, or cease
  servicing a destination — but StarsVPN does **not** implement a universal domain whitelist;
  VPN0-inspired access authorization remains optional and selective
  ([SPEC-CANON.md](../../SPEC-CANON.md) §8, [ADR-0014](../adr/0014-vpn0-zk-authorization.md)).
- **Escalation discipline:** abuse reports are operational signals, not penalty evidence.
  Penalties require **objective evidence plus an appeal process — never allegations and never
  raw uptime alone** ([ADR-0006](../adr/0006-provider-staking.md)).
- **Jurisdiction honesty:** exits choose where they operate; operators must understand local
  law, because the design goal (no retained user data) limits what they can produce in response
  to legal process. This is documented as an operator obligation, not solved by the protocol.

### 4.5 Why the highest stake tier

The exit sees destinations; a malicious exit can tamper with unprotected traffic, inject
responses, or misroute. The highest collateral (candidate: at or above Professional tier,
[ADR-0006](../adr/0006-provider-staking.md)) prices that risk into admission and raises Sybil
cost for the most sensitive role. The candidate role revenue sub-split (entry 20% / middle 25% /
exit 55% of the provider share) compensates exit operators for the greater exposure — a
candidate parameter, not a promise.

### 4.6 Strictest operational requirements

Exits are held to the hardest baseline: dedicated egress IP addresses distinct from operator
infrastructure; hardened hosts with the most restrictive firewall profile
([operations.md](operations.md) §4.3); no traffic or DNS logging under any default; fastest key
rotation and incident response expectations ([recovery.md](recovery.md) §4.5); and monitoring
that publishes aggregates only ([monitoring.md](monitoring.md)). Directory announcements label
the exit role and jurisdiction so clients can apply exit-selection policy (country / city /
exact IP / rotating / session-pinned — master spec §15).

## 5. Dependencies

Final-layer keys from setup; a local resolver; public egress capacity; the registry's exit-role
eligibility (tier, not suspended) cached at setup.

## 6. Security assumptions

AEAD integrity on the final layer; destination knowledge cannot be hidden from the exit (by
construction) and is instead neutralized by policy: no logs, highest stake, evidence-based
penalties, client-side end-to-end encryption for content protection.

## 7. Limitations

Exits cannot fix protocol-level abuse originating from them; complaint volume is a business
risk the candidate revenue split is meant to price. Plaintext visibility on non-end-to-end
protected traffic is inherent to being an exit — clients are warned in user-facing docs.

## 8. Test requirements

Egress path with zero RPC assertions; DNS answer correctness with logging disabled by default
(and a test asserting no DNS records are written); abuse-runbook drill; tamper/misroute
detection feeding health scores; exit-selection policies exercised end-to-end
([../testing/vpn-testing.md](../testing/vpn-testing.md), [../testing/anonymity-testing.md](../testing/anonymity-testing.md)).

## 9. Implementation status

**PROPOSED** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — role design complete;
no exit code exists in the `stars-node` scaffold.

## 10. Related documents

- [overview.md](overview.md) · [entry.md](entry.md) · [middle.md](middle.md)
- [provider-staking.md](provider-staking.md) · [provider-registration.md](provider-registration.md)
- [../architecture/data-plane.md](../architecture/data-plane.md) ·
  [../architecture/security-boundaries.md](../architecture/security-boundaries.md)
- [../adr/0006-provider-staking.md](../adr/0006-provider-staking.md) ·
  [../adr/0014-vpn0-zk-authorization.md](../adr/0014-vpn0-zk-authorization.md)

## 11. References

- Tor specifications (exit policies and abuse practice) — https://spec.torproject.org/
- VPN0 paper (selective access authorization) — https://arxiv.org/abs/1910.00159
- Loopix (relay adversary analysis) — https://arxiv.org/abs/1703.00536
- Avalanche L1s (registry context) — https://build.avax.network/docs/avalanche-l1s
