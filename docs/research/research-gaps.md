# Research Gaps — Honest Open Problems for StarsVPN

**Status:** RESEARCH REQUIRED · **Owners:** master-spec Phases (Part XXII) and the ADR series · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md)

## Purpose and scope

The research corpus supports canonical v0.1.0 *decisions*, but a project that markets post-quantum
privacy must publish its open problems, not only its choices. Each gap below states the problem,
why it matters, and which Phase / ADR owns resolution. Candidate values are labeled; nothing here
is implemented, measured, or audited.

### 1. PQ-efficient onion packet format

Per-packet ephemeral DH (Sphinx, Loopix) collapses under ML-KEM-768 sizes; v1 therefore uses
setup-time hop keys and symmetric per-packet layers, accepting **epoch-based** rather than
per-packet forward secrecy.
**Why it matters:** per-packet forward secrecy is a real Sphinx advantage v1 cannot afford; a
KEM-native or hybrid header could restore it, and the wire format must reserve version space now.
**Owner:** Phase 10 / [ADR-0011](../adr/0011-onion-routing.md),
[ADR-0012](../adr/0012-sphinx-vs-outfox.md).

### 2. Cover-traffic cost and effectiveness

Loopix-style covers and delays are planned for `HIGH_ANONYMITY`, but no measured
anonymity-per-byte curve exists for StarsVPN's topology, and cover-byte billing is undecided
(candidate directions in ADR-0013).
**Why it matters:** an unpriced, unmeasured defense is a marketing label, and its cost creates
abuse incentives whichever party pays.
**Owner:** Phase 9 / [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md) with
[ADR-0016](../adr/0016-micropayments.md)/[ADR-0017](../adr/0017-escrow-and-settlement.md);
benchmarks in Phase 13.

### 3. PQ ZK maturity for on-chain verification

STARK-family verification cost on Subnet-EVM (no ZK precompile exists today), proof sizes, and
mobile prover cost are unmeasured; lattice-based ZK is not mature enough to select.
**Why it matters:** every SPEC-CANON §8 feature is gated on measured cost tables; activating
without them contradicts ADR-0015.
**Owner:** Phase 9 / [ADR-0015](../adr/0015-zk-proof-system.md),
[ADR-0014](../adr/0014-vpn0-zk-authorization.md); a verifier precompile would need its own ADR.

### 4. Small-validator-set risks

A young sovereign L1 may run with a modest validator set; upstream churn limits bound how fast
membership changes, and staking-weight concentration enables collusion, censorship, or eclipse
dynamics.
**Why it matters:** chain security underwrites escrow, settlement, and slashing; a captured
validator set undermines the entire economy.
**Owner:** Phase 4 / [ADR-0004](../adr/0004-validator-management.md),
[ADR-0005](../adr/0005-native-staking-manager.md); launch posture per SPEC-CANON §10.

### 5. Traffic-analysis residual risks

Website fingerprinting and entry/exit correlation remain feasible for well-placed observers and
trivial for a global passive adversary; padding and covers cost bandwidth and are unproven at
StarsVPN's scale.
**Why it matters:** user-facing claims must stay within SPEC-CANON §6, and defenses must be
measured before being advertised.
**Owner:** Phases 9 and 13 / [ADR-0013](../adr/0013-loopix-high-anonymity-mode.md);
[traffic-analysis.md](traffic-analysis.md).

### 6. Quill upstream timing

The ML-DSA EVM precompile is not in an official Subnet-EVM/libevm release (research: PR #329);
PQ smart accounts remain **UPSTREAM DEPENDENCY**.
**Why it matters:** the M2 wallet roadmap depends on it; the rule is upgrade-ready adapters,
never an unaudited fork.
**Owner:** Phase 6 / [ADR-0007](../adr/0007-quill-integration.md),
[ADR-0018](../adr/0018-cryptographic-agility.md).

### 7. Directory decentralization

Node discovery, identity, and health data need an authority model: who admits providers to the
directory, how listings resist Sybil manipulation, and how the directory itself decentralizes
over time. Tor's directory-authority experience shows both the value and the difficulty.
**Why it matters:** circuit security begins with an honest node list; a manipulated directory
selects routes for the attacker.
**Owner:** Phase 8 / control-plane design with
[ADR-0019](../adr/0019-blockchain-vpn-separation.md).

### 8. Provider Sybil economics

Stake tiers (candidate: 100–10,000 STV) must price out Sybil providers, especially entry+exit
pairs under common control; whether they do depends on reward rates versus stake cost, which only
the required economic simulation can answer.
**Why it matters:** economic defense is the primary barrier to route capture; underpriced stakes
make the anonymity model hollow.
**Owner:** Phases 5 and 7 / [ADR-0006](../adr/0006-provider-staking.md); simulation per
SPEC-CANON §7 before mainnet.

## Implementation status

**RESEARCH REQUIRED** — every item above; gap 6 is additionally tracked as
**UPSTREAM DEPENDENCY**. Resolution evidence must be benchmarks, simulations, or accepted ADR
updates, never assertions.

## Related documents

- [comparative-analysis.md](comparative-analysis.md) · [onion-routing.md](onion-routing.md) ·
  [mixnet.md](mixnet.md) · [traffic-analysis.md](traffic-analysis.md) ·
  [post-quantum.md](post-quantum.md) · [zero-knowledge.md](zero-knowledge.md)
- [vpn0.md](vpn0.md) · [sphinx.md](sphinx.md) · [loopix.md](loopix.md) ·
  [outfox.md](outfox.md) · [quill.md](quill.md) · [README.md](README.md) (this directory)
- [ADR index](../adr/README.md) · [ROADMAP.md](../ROADMAP.md) (M1–M5 exit criteria)
- [SPEC-CANON.md](../../SPEC-CANON.md) §5–§8, §10

## References

- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- VPN0 paper — https://arxiv.org/abs/1910.00159
- Tor specifications — https://spec.torproject.org/
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- zkproof.org — https://zkproof.org/
- Quill — https://www.avalanche.com/quill
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- Validator Manager docs — https://build.avax.network/docs/avalanche-l1s/validator-manager/contract
