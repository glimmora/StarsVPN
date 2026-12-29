# Threat Model — Adversary Capability Matrix, STRIDE Coverage, Residual Risks

**Status:** PROPOSED (canonical threat catalog; nothing deployed or audited) · **Spec:** [../SPEC.md](../SPEC.md) §37 · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §0, §4–§8, §10

## 1. Purpose

This is the master threat model of StarsVPN: who the adversaries are, what each can achieve, under
which conditions, with what impact, how the attack would be detected, what mitigates it, and —
without exception — **what residual risk remains**. Every threat row carries a residual risk; a
threat without one is incomplete. Layer-specific depth lives in the sibling files of this directory.

## 2. Scope

All planes (data / control / settlement), the L1, the account stack, clients, and economics. The
cryptographic-primitive-level view is [../cryptography/threat-model.md](../cryptography/threat-model.md);
the trust-zone view is [../architecture/security-boundaries.md](../architecture/security-boundaries.md).
This file owns the system-level catalog.

## 3. Background & research

The catalog implements master-spec §37 (adversary list and the required per-threat fields:
capability, conditions, impact, detection, mitigation, residual risk). Anonymity-system literature
defines the honest baselines: Tor's documented collusion and correlation limits
(https://spec.torproject.org/), Loopix adversary models (https://arxiv.org/abs/1703.00536), Outfox's
correlation analysis (https://arxiv.org/abs/2412.19937), summarized in
[../research/traffic-analysis.md](../research/traffic-analysis.md).

## 4. Design

### 4.1 Adversary capability matrix

| # | Adversary / capability | Required conditions | Impact | Detection | Mitigation | **Residual risk** |
|---|---|---|---|---|---|---|
| 1 | **Global passive observer (GPA)** — records all links forever | Vantage on client-side and destination-side links (e.g., ISP + hosting AS) | Timing/volume/size correlation links client to destination; website fingerprinting; **contents stay confidential** | None reliable — passive observation leaves no system trace; only measured correlation experiments ([../testing/anonymity-testing.md](../testing/anonymity-testing.md)) bound the risk | Route diversity + rotation; padding/cover traffic **only** in opt-in `HIGH_ANONYMITY` (off by default, [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)); honest labeling | **Not defeated.** Multi-hop VPN does not guarantee anonymity against a GPA — mandatory claim everywhere (§4.4) |
| 2 | **Global active adversary** — injects, drops, reorders, rewrites on all links | On-path positions on all links plus relay-impersonation attempts | Tagging, selective-drop timing, clogging, downgrade attempts, forged handshakes | AEAD authentication failures; replay-window hits; handshake transcript mismatches; route-quality degradation signals | Per-hop AEAD; replay windows + circuit nonces; ML-DSA-65 identity at setup; transcript binding (any alteration changes derived keys); PQ policy floor ([ADR-0011](../adr/0011-onion-routing.md), [ADR-0018](../adr/0018-cryptographic-agility.md)) | Selective-drop timing remains a residual deanonymization channel; DoS (availability) cannot be fully prevented; active probing of exits persists |
| 3 | **Quantum-capable adversary (CRQC)** | A cryptographically relevant quantum computer exists (timing unknown, no claim made) | Breaks X25519/ECDSA outright; decrypts **recorded** classical-only material ("harvest now, decrypt later"); forges CLASSICAL wallet credentials | Not detectable in advance — an assumption change, not an event | Hybrid X25519 + ML-KEM-768 (the ML-KEM component protects recorded traffic); ML-DSA-65 node identity; honest wallet-tier labels; Quill migration path ([ADR-0007](../adr/0007-quill-integration.md), [ADR-0009](../adr/0009-pq-wallet-migration.md)) | Everything recorded under classical-only cryptography before migration is decryptable; **the blockchain is not fully post-quantum merely because Quill is integrated** — Quill is an upstream dependency and inactive until activation completes ([quill-security.md](quill-security.md)) |
| 4 | **Malicious entry relay** | Adversary operates an eligible entry node that a client selects | Sees client endpoint + next hop + client-side volume/timing; can degrade/drop service | Client-side route-quality monitoring; health scoring; receipts ([../nodes/monitoring.md](../nodes/monitoring.md)) | Layer confinement (sees own layer only); stake tiers + diversity-aware selection ([ADR-0006](../adr/0006-provider-staking.md)); evidence-based penalties with appeal | Client-endpoint exposure to the entry persists **by design**; "up but malicious" nodes are only partially detectable |
| 5 | **Malicious middle relay** | Operates an eligible middle node | Sees adjacent hops only; can drop/degrade; contributes to adjacent-pair collusion | Same as #4 | Same as #4 plus per-hop key domain separation | Adjacency knowledge; can collude with an adjacent hop (row 7) |
| 6 | **Malicious exit relay** | Operates an eligible exit node (highest role stake floor, candidate) | Sees destinations and **plaintext of any traffic that is not itself end-to-end encrypted**; can inject/modify cleartext | Destination-side anomalies; client TLS failures; health scoring | Highest stake minimums for exits ([ADR-0006](../adr/0006-provider-staking.md)); user guidance: layer E2E encryption (e.g., TLS) — the design never claims the exit protects plaintext; evidence-based penalties | Exit sees non-E2E plaintext — inherent, not a defect; malicious-exit detection is partial (mostly via destination-side effects) |
| 7 | **Relay collusion** (worst case: entry + exit under common control) | Coordinated operation of the two ends of a circuit; possible with under-declared ownership | **Links client endpoint to destination for every affected circuit** via timing/volume correlation — path privacy is defeated for those circuits | Ownership-clustering heuristics; co-control avoidance in route selection when ownership data exists; correlation experiments | Stake tiers make multi-identity clusters expensive (candidate 100/500/2,500/10,000 STV, [ADR-0006](../adr/0006-provider-staking.md)); diversity requirements (geography, AS, ownership); registry groups co-controlled nodes ([../nodes/node-identity.md](../nodes/node-identity.md) §4.6) | **Stated plainly: entry + exit compromise defeats path privacy for affected circuits.** Mitigations raise cost; they do not prevent. Ownership metadata is self-declared in v1, so hidden co-control is possible |
| 8 | **Sybil provider cluster** | Many identities at tier floors; capital ∝ cluster size | Route capture (being both ends of many circuits), directory flooding, reputation farming | Stake-weighted share analysis of the directory; ownership clustering; diversity anomalies | Tier ladder economics; exit floors highest; diversity-aware routing; randomized entry/middle selection | Cost-raising only — wealthy adversaries can still afford clusters (honest limitation, [ADR-0006](../adr/0006-provider-staking.md)); tier values are candidates pending simulation |
| 9 | **Eclipse** (view manipulation of directory/registry) | Hostile or compromised directory service, or network-level partition of the client's fetch path | **Omission**: withhold providers, serve stale snapshots, shrink achievable diversity — fabricated providers fail registry anchoring | Multi-source fetch comparison; anchor-hash equality checks across sources; route-quality degradation treated as a signal ([../nodes/discovery.md](../nodes/discovery.md) §4.4) | Signed snapshots anchored on-chain; per-entry provider signatures; eligibility cross-check via registry; random selection among eligible | Eclipse by omission remains possible, worst in a small early network; suspension propagation is bounded by the authorization TTL ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)); decentralized discovery is RESEARCH REQUIRED |
| 10 | **Endpoint compromise** (client device; destination-side observation) | Malware, rootkit, or physical access on the client device | **Total defeat**: plaintext, keys, wallets, session state all exposed; no network design survives it | Out of system scope — at best client-side integrity indicators | Signed releases ([node-security.md](node-security.md) §4.6); minimal client permissions; honest documentation that the device is the root of trust ([../architecture/security-boundaries.md](../architecture/security-boundaries.md) §4.3) | **Not defended against** — a compromised endpoint defeats everything; this is an explicit boundary, not a gap to patch later |
| 11 | **Endpoint leakage** (DNS, IPv6, WebRTC where applicable) | OS/browser path escaping the tunnel: DNS resolver bypass, un-tunneled IPv6, browser WebRTC revealing the true endpoint | Direct deanonymization that bypasses every onion layer | Mandatory per-client leak tests (DNS/IPv4/IPv6, kill switch) and adversarial leak audits ([privacy-audit.md](privacy-audit.md) §4.2) | Mandatory DNS + IPv4/IPv6 protection and kill switch on every client ([SPEC-CANON.md](../../SPEC-CANON.md) §9); WebRTC mitigations where the platform applies | The leak surface grows with OS/browser complexity; protection is as good as the tests that verify it |
| 12 | **Validator collusion / small-set censorship** | A colluding weight share of the (initially small) L1 validator set | Censor or exclude settlement/refund transactions; delay finality; at quorum compromise, forge L1→P-Chain Warp messages | Chain monitoring for inclusion delays and lifecycle-event anomalies; staging censorship drills ([blockchain-security.md](blockchain-security.md)) | Admission policy + churn limits from the pinned upstream release; validator growth plan; monitoring; honest disclosure ([ADR-0004](../adr/0004-validator-management.md)) | **Real during the growth phase**: StarsVPN inherits no Primary Network security; quorum compromise equals chain compromise ([blockchain-security.md](blockchain-security.md) §4.1) |
| 13 | **RPC endpoint compromise** | Client or operator uses a hostile RPC provider | Logs requester IPs and queries, profiles wallet activity; can feed false state to non-verifying clients | Cross-endpoint state comparison; divergence alarms | Self-hosted RPC or access routed through the VPN (documented operational choice); clients verify signed/anchored artifacts rather than trusting RPC responses | Convenience-vs-privacy trade-off persists; false-state attacks succeed against clients that skip verification |
| 14 | **Governance takeover** | Multisig threshold compromise; vote-buying or quorum capture; flash-loan-style weight manipulation (open questions, [../tokenomics/governance.md](../tokenomics/governance.md) §4.5) | Parameter changes **within ratified envelopes** (splits, tiers, cadences, pause) — governance can never mint, rewrite genesis, or slash on allegations ([../tokenomics/governance.md](../tokenomics/governance.md) §4.2) | Timelock observation windows; monitoring of queued changes | Multisig + timelock launch posture; immutable-first contracts; narrow parameter scope; staged decentralization with exit criteria | Vote-buying and chronic low participation are unsolved; the timelock gives an observation window, not a veto; launch multisig is itself a trust point |
| 15 | **Smart-contract exploitation** | Bug in escrow/settlement/registry/rewards/distributor; audit gap | Loss or misdirection of custody-held STV; in the worst case a supply-invariant breach | Invariant tests and monitors; event reconstruction; batch verification ([../contracts/security.md](../contracts/security.md) §4.1) | Invariants (escrow conservation, idempotency, 21,000,000 STV cap); audit pipeline static → fuzz → invariant → external audit ([smart-contract-security.md](smart-contract-security.md) §4.3); scoped emergency pause | Audits have not occurred; until then every contract risk is live. Even audited code carries residual bug probability |
| 16 | **Economic fraud** (fake bandwidth, voucher/receipt fraud, dispute spam, escrow drainage, price manipulation) | Marketplace participation; capital at tier floors | Mispriced service, over/under-settlement, griefing cost to honest participants, treasury/governance capture attempts | Settlement invariants; dispute evidence (signed receipts); usage-vs-advertised anomalies | Signature binding + escrow caps + idempotent settlement; challenger bonds (candidate) against dispute spam; evidence-based slashing **with appeal** only ([economic-attacks.md](economic-attacks.md)) | Cost asymmetries are unresolved until economic simulation runs; mispriced bonds either enable spam or deter honest disputes ([ADR-0017](../adr/0017-escrow-and-settlement.md)); all amounts candidate |

### 4.2 Headline adversaries — expanded

- **GPA (row 1).** The honest position is fixed: multi-hop VPN raises an adversary's cost, it does
  not buy certainty. Interactive flows carry end-to-end timing that survives any number of hops;
  cover traffic and padding raise cost for bounded observers only and are opt-in
  ([ADR-0013](../adr/0013-loopix-high-anonymity-mode.md)). Correlation-effectiveness numbers do not
  exist yet; none may be published ([../testing/anonymity-testing.md](../testing/anonymity-testing.md)).
- **Collusion (row 7).** Entry+exit compromise defeats path privacy for the circuits it affects;
  the design response is economic (stake tiers, diversity-aware routing, ownership grouping), not
  cryptographic. Hidden co-control via under-declared ownership metadata is the known blind spot.
- **CRQC (row 3).** The v1 transport is PQ-capable **today in design** (hybrid KEM, ML-DSA
  identity), because node/client software verifies PQ signatures without the precompile
  ([../nodes/node-identity.md](../nodes/node-identity.md)). Account-level PQ (Quill) is
  upstream-gated: until the official ML-DSA precompile ships and activation completes
  ([../quill/security-review.md](../quill/security-review.md) §4.4), accounts remain
  quantum-vulnerable CLASSICAL, and **no StarsVPN surface may claim the chain is post-quantum**.

### 4.3 STRIDE-style coverage by plane

| STRIDE class | DATA plane (onion forwarding) | CONTROL plane (discovery, identity, setup) | SETTLEMENT plane (escrow, batches, disputes) |
|---|---|---|---|
| **S**poofing | Unauthorized relay substitution — fails ML-DSA-65 identity check at setup | Forged announcements/directory — fail snapshot signature + on-chain anchor check | Forged vouchers/receipts — fail signature verification against wallet tiers / node identity |
| **T**ampering | Packet modification/tagging — AEAD authentication fails; replayed packets hit replay windows | Route/config manipulation — pinned keys and signed config distribution | Escrow/batch manipulation — contract invariants and checked arithmetic |
| **R**epudiation | Relays denying forwarding — usage receipts and counters bind sessions to node identities | Nodes denying announcements — every announcement is node-signed | Providers denying usage — counter-signed voucher/receipt pairs; disputes require objective evidence + appeal |
| **I**nformation disclosure | Compromised hop exposes its layer until rekey; exit sees non-E2E plaintext (inherent) | Entry learns client endpoint (by design); directory publishes only public provider metadata | Payment-graph correlation between wallets, escrow timing, and provider flows — reduced by batching, never removed |
| **D**enial of service | Selective drop, clogging, replay flooding — replay windows, resource bounds, health scoring | Directory withholding (eclipse by omission), setup flooding — multi-source fetch, anchor checks | Dispute spam, settlement censorship by a colluding validator set — challenger bonds (candidate), monitoring |
| **E**levation of privilege | (covered under Spoofing: relay substitution is the data-plane privilege boundary) | Registry binding forgery — impossible without the provider wallet; registry is on-chain authority | Mint path — none exists (no minting precompile; 21,000,000 STV cap invariant); admin actions confined to the access-control matrix |

### 4.4 Never-absolute-anonymity clause (binding on every document and user surface)

StarsVPN never claims absolute anonymity. Multi-hop VPN does **not** guarantee anonymity against a
global passive adversary; colluding relays can deanonymize affected circuits; endpoint compromise
defeats everything; payment-graph correlation is inherent to a public ledger. Any marketing,
documentation, or UI text implying otherwise is a defect and must be reported and removed
([SPEC-CANON.md](../../SPEC-CANON.md) §6; [overview.md](overview.md) §4.5).

## 5. Dependencies

The full design corpus: ADRs 0004–0020, the cryptography suite ([../cryptography/overview.md](../cryptography/overview.md)),
contract designs ([../contracts/security.md](../contracts/security.md)), node designs
([../nodes/overview.md](../nodes/overview.md)), and the pinned upstream releases
(AvalancheGo, Subnet-EVM, icm-contracts).

## 6. Security assumptions

FIPS 203/204/205 hardness; AEAD integrity under strict nonce discipline; replay-window correctness
at every hop; signed-release integrity on client devices; contract behavior as audited (audits
pending); upstream Warp/manager correctness for the pinned releases.

## 7. Limitations

This is a design-stage catalog: no adversary simulation, penetration test, or anonymity experiment
has been run. Detection columns describe designed-in signals, not deployed instrumentation. The
matrix will be revised when testing and audits produce evidence — residual risks may grow as well
as shrink, and honesty requires reporting both.

## 8. Test requirements

Per-adversary test hooks: correlation experiments ([../testing/anonymity-testing.md](../testing/anonymity-testing.md));
collusion simulation (co-controlled entry/exit); eclipse/omission drills ([../testing/vpn-testing.md](../testing/vpn-testing.md));
Warp forgery/replay and censorship drills ([../testing/blockchain-testing.md](../testing/blockchain-testing.md));
PQ downgrade and misuse cases ([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md),
[../testing/quill-testing.md](../testing/quill-testing.md)); contract attack classes
([../testing/fuzzing.md](../testing/fuzzing.md), [../testing/invariant-testing.md](../testing/invariant-testing.md)).

## 9. Implementation status

**PROPOSED** — the threat model is the canonical v0.1.0 catalog; nothing it describes is deployed,
audited, or benchmarked (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)). Quill-era
account rows: UPSTREAM DEPENDENCY. Cover-traffic effectiveness: RESEARCH REQUIRED.

## 10. Related documents

- [overview.md](overview.md) · [routing-security.md](routing-security.md) ·
  [blockchain-security.md](blockchain-security.md) · [smart-contract-security.md](smart-contract-security.md) ·
  [quill-security.md](quill-security.md) · [pqc-security.md](pqc-security.md) ·
  [economic-attacks.md](economic-attacks.md) · [privacy-audit.md](privacy-audit.md)
- [../architecture/security-boundaries.md](../architecture/security-boundaries.md) ·
  [../cryptography/threat-model.md](../cryptography/threat-model.md) ·
  [../research/traffic-analysis.md](../research/traffic-analysis.md)
- [../adr/0011-onion-routing.md](../adr/0011-onion-routing.md) ·
  [../adr/0013-loopix-high-anonymity-mode.md](../adr/0013-loopix-high-anonymity-mode.md) ·
  [../adr/0019-blockchain-vpn-separation.md](../adr/0019-blockchain-vpn-separation.md)
- [../SPEC.md](../SPEC.md) §37–§42 · [../../SPEC-CANON.md](../../SPEC-CANON.md) §6

## 11. References

- Tor specifications — https://spec.torproject.org/
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- FIPS 203 — https://csrc.nist.gov/pubs/fips/203/final · FIPS 204 — https://csrc.nist.gov/pubs/fips/204/final
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Quill — https://www.avalanche.com/quill
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
