# Glossary

## Purpose

Precise, shared vocabulary for StarsVPN documents, code, and reviews. Definitions are deliberately
conservative: where a concept is a design goal rather than a guarantee (for example anonymity),
the definition says so.

## Scope

Terms used across the StarsVPN corpus. Blockchain terms follow Avalanche documentation;
cryptographic terms follow NIST FIPS 203/204/205; anonymity terms follow the Tor, Sphinx, Loopix,
Outfox, and VPN0 literature. Related documents are linked inline where useful.

## Status note

Unless a definition says otherwise, the concept is `PROPOSED` in StarsVPN: nothing is deployed,
audited, or benchmarked (v0.1.0, foundation stage). Quill-related entries are
`UPSTREAM DEPENDENCY`. Numbers labeled *candidate* are candidate parameters, not decided values.

## Definitions

**ACP-77** — The Avalanche proposal that redefined subnets as sovereign L1s: each L1 owns its
validator set, staking rules, and fees, and pays continuous P-Chain operational fees. StarsVPN is
built on the post-ACP-77 L1 model. See [blockchain/l1-deployment.md](blockchain/l1-deployment.md).

**ACP-99** — The Avalanche proposal standardizing on-chain validator management: a
`ValidatorManager` contract on the L1 coordinates validator-set changes with the P-Chain via
Warp messages. StarsVPN uses the official ACP-99 pattern with two-phase registration and removal.
See [blockchain/validator-manager.md](blockchain/validator-manager.md).

**AEAD** — Authenticated Encryption with Associated Data: a symmetric-cipher mode that provides
confidentiality and integrity in one primitive while binding non-encrypted metadata into the
authentication. StarsVPN's v1 suite uses ChaCha20-Poly1305 (primary) and AES-256-GCM only where
hardware AES is justified. See [cryptography/encryption.md](cryptography/encryption.md).

**Avalanche L1** — A sovereign Avalanche blockchain (formerly "subnet") with its own validator
set, gas asset, and fees, registered on the P-Chain under ACP-77. StarsVPN runs exactly one L1
(candidate chain ID 42661); the Primary Network and P-Chain are external infrastructure, not
StarsVPN chains. See [architecture/avalanche-l1.md](architecture/avalanche-l1.md).

**AvalancheGo** — Avalanche's official Go node implementation, providing consensus and networking
for an L1 and connecting it to its execution VM. StarsVPN uses unmodified upstream AvalancheGo
with Subnet-EVM as its only VM. See [blockchain/overview.md](blockchain/overview.md).

**Batching** — Aggregating many off-chain payment records into a single verified on-chain
settlement call. Batch settlement in StarsVPN is idempotent and verified on-chain, so payment
costs never scale at one transaction per packet. See
[payments/provider-settlement.md](payments/provider-settlement.md).

**Churn** — The rate at which validator-set membership changes over time. The upstream validator
manager enforces churn limits so membership and weight changes stay bounded; StarsVPN follows the
upstream limits rather than inventing its own. See [validators/lifecycle.md](validators/lifecycle.md).

**Control plane** — The StarsVPN plane responsible for node discovery, identity, circuit setup,
health checks, and configuration. Control-plane messages are authenticated with ML-DSA-65 and
never carry VPN payload data. See [architecture/control-plane.md](architecture/control-plane.md).

**Cover traffic** — Dummy traffic injected to hide real communication patterns from traffic
analysis. StarsVPN borrows the idea from Loopix; it is optional, off by default, and part of the
`HIGH_ANONYMITY` privacy profile. See [routing/cover-traffic.md](routing/cover-traffic.md).

**Cryptographic agility** — The ability to replace algorithms (KEMs, signatures, AEAD, hashes)
through versioned negotiation without redesigning the system. StarsVPN isolates VPN transport,
node identity, wallet signing, and settlement cryptography behind versioned selections
(ADR-0018). See
[cryptography/cryptographic-agility.md](cryptography/cryptographic-agility.md).

**Data plane** — The StarsVPN plane that carries onion-encrypted VPN packets. Hard rules: never
on-chain, never a per-packet blockchain RPC call, and no VPN activity stored on-chain. See
[architecture/data-plane.md](architecture/data-plane.md).

**Dispute window** — The defined period in which a client or provider can challenge a settlement
batch or usage claim before it becomes final. Penalties require objective evidence plus an appeal
process — allegations or raw uptime alone never trigger slashing. See
[payments/disputes.md](payments/disputes.md).

**DNS leak** — A client defect where DNS queries bypass the VPN tunnel and expose browsing
activity to the local network or ISP. DNS protection is mandatory in all four StarsVPN clients.
See [clients/dns-protection.md](clients/dns-protection.md).

**Eclipse attack** — An attack that isolates a node or validator from honest peers by surrounding
it with adversarial connections, feeding it a false view of the network. Mitigations include
upstream Avalanche networking behavior plus monitoring. See
[security/validator-security.md](security/validator-security.md).

**Entry node** — The first hop of a circuit; it sees the client endpoint only. Entry nodes are
selected randomly from eligible providers by policy. See [nodes/entry.md](nodes/entry.md).

**EOA** — Externally Owned Account: a standard EVM account controlled by a single ECDSA key pair.
EOAs are quantum-vulnerable and must always be labeled `CLASSICAL` in StarsVPN interfaces, never
shown with a post-quantum badge. See [quill/smart-account.md](quill/smart-account.md).

**ERC-1271** — The EVM standard for contract signature validation: a smart account returns
whether a signature is valid for a given message hash. StarsVPN's adapter routes verification to
the Quill Verifier once the upstream precompile is active; until then it stays upgrade-ready, not
post-quantum. See [quill/erc1271.md](quill/erc1271.md).

**Escrow** — STV locked on-chain against a client's VPN payment before service starts. Usage draws
the balance down through signed receipts; unused amounts are refundable. See
[payments/escrow.md](payments/escrow.md).

**Exit node** — The last hop of a circuit; it sees the destination only. Exits carry the highest
role-based stake minimums and the largest revenue share (candidate: 55% of the provider share)
because of their abuse-handling role. See [nodes/exit.md](nodes/exit.md).

**Forward secrecy** — The property that compromise of long-term keys does not expose past session
keys. In StarsVPN it follows from per-hop KEM-based key establishment at circuit setup plus
periodic rekeying. See [cryptography/forward-secrecy.md](cryptography/forward-secrecy.md).

**Genesis allocation** — The one-time distribution of all 21,000,000 STV at chain genesis into
on-chain pools (candidate: provider rewards 40%, ecosystem 15%, treasury 15%, team 12%, early
community 10%, liquidity 5%, security & research 3%). No minting precompile is enabled; emissions
are scheduled releases from these pools. See [blockchain/genesis.md](blockchain/genesis.md).

**HKDF** — HMAC-based Key Derivation Function; StarsVPN uses HKDF-SHA-256 to extract and expand
key material from handshake transcripts into per-hop and session keys, binding identities and
transcripts into the derived keys. See [cryptography/key-management.md](cryptography/key-management.md).

**Hybrid key exchange** — Combining a classical key agreement (X25519) with a post-quantum KEM
(ML-KEM-768) so the result is broken only if both are broken. StarsVPN composes the two via
HKDF-SHA-256 over the full handshake transcript (FIPS 203) — not an ad-hoc concatenation. See
[cryptography/hybrid-key-exchange.md](cryptography/hybrid-key-exchange.md).

**ICM** — Interchain Messaging: Avalanche's contracts-and-precompiles framework built on Warp
messaging that lets chains exchange signed messages. StarsVPN uses it only for official
validator-set coordination with the P-Chain. See
[blockchain/warp-messaging.md](blockchain/warp-messaging.md).

**IPv6 leak** — A client defect where IPv6 traffic bypasses the VPN tunnel. IPv4 and IPv6 leak
protection are both mandatory in every StarsVPN client. See
[clients/tunnel-management.md](clients/tunnel-management.md).

**KEM** — Key Encapsulation Mechanism: a public-key primitive that encapsulates a shared secret
against a public key. StarsVPN uses ML-KEM-768 (FIPS 203) for per-hop circuit key establishment.
See [cryptography/ml-kem.md](cryptography/ml-kem.md).

**Kill switch** — A client control that blocks all traffic if the tunnel drops, so no packet leaks
outside the VPN. Mandatory in all four StarsVPN clients. See [clients/kill-switch.md](clients/kill-switch.md).

**Loopix** — A research mixnet design (arXiv:1703.00536) combining cover traffic, layered
encryption, and asynchronous message delivery to raise anonymity at the cost of latency.
StarsVPN borrows optional cover-traffic ideas for its `HIGH_ANONYMITY` profile (ADR-0013); it does
not implement Loopix wholesale. See [routing/loopix-analysis.md](routing/loopix-analysis.md).

**Middle node** — The middle hop of a circuit; it sees only its adjacent hops. Selected randomly
from eligible providers. See [nodes/middle.md](nodes/middle.md).

**Mixnet** — A network of relays that shuffle and delay messages in batches so the linkage between
sender and receiver becomes hard to observe. StarsVPN uses low-latency onion-routed circuits by
default and draws on mixnet research only for optional high-anonymity behavior. See
[research/mixnet.md](research/mixnet.md).

**ML-DSA** — Module-Lattice Digital Signature Algorithm (FIPS 204): the NIST-standardized
post-quantum signature scheme. StarsVPN uses ML-DSA-65 for node identity and control-plane
signatures; Quill uses ML-DSA for account authorization via its precompile (upstream dependency).
See [cryptography/ml-dsa.md](cryptography/ml-dsa.md).

**ML-KEM** — Module-Lattice Key Encapsulation Mechanism (FIPS 203): the NIST-standardized
post-quantum KEM. StarsVPN uses ML-KEM-768 in hybrid combination with X25519 for circuit key
establishment. See [cryptography/ml-kem.md](cryptography/ml-kem.md).

**Multisig** — An account or operation requiring m-of-n approvals. StarsVPN's launch posture is
multisig plus timelock over parameter changes, with progressive decentralization planned. See
[contracts/governance.md](contracts/governance.md).

**NativeTokenStakingManager** — The upstream staking-manager variant (icm-contracts) that stakes
the L1's native token — here STV — for validators. StarsVPN's preferred candidate **for mainnet,
blocked** until a non-minting reward path exists (the upstream manager mints rewards on every
withdrawal, conflicting with the no-mint rule); the v0.1.0 path is the upstream
`PoAValidatorManager` plus the transfer-only `ValidatorRewardsDistributor`
([ADR-0005](adr/0005-native-staking-manager.md) conflict resolution). See
[blockchain/validator-manager.md](blockchain/validator-manager.md).

**Onion routing** — Layering a packet under successive keys, one per hop, so each hop peels one
layer and learns only its neighbors. StarsVPN establishes hop keys at circuit setup and applies
symmetric onion layers per packet with per-hop replay windows (ADR-0011, ADR-0012). See
[routing/onion-routing.md](routing/onion-routing.md).

**P-Chain** — Avalanche's platform chain, which coordinates validators and L1 registration. It is
external to StarsVPN: L1 validators pay continuous AVAX operational fees there and register via
ACP-99/Warp, but Primary Network stakes (for example the 2,000 AVAX minimum) do not apply to L1
validators. See [blockchain/p-chain.md](blockchain/p-chain.md).

**Primary Network** — Avalanche's base network (X-, P-, and C-Chain) with its own validator set.
It is external infrastructure for StarsVPN; running a StarsVPN L1 does not require becoming a
Primary Network validator. See [blockchain/p-chain.md](blockchain/p-chain.md).

**Quill** — Avalanche's post-quantum smart-account architecture: ML-DSA keys, an EVM precompile
for verification, Quill Verifier contracts, ERC-1271 validation, and Safe integration. Status in
StarsVPN: `UPSTREAM DEPENDENCY` — inactive until an official Subnet-EVM/libevm release ships the
precompile. See [quill/overview.md](quill/overview.md).

**Quill Key** — The ML-DSA key pair bound to a smart account, with a designed lifecycle: secure
generation, hardware-backed storage where supported, backup, rotation, revocation, and multisig
recovery. Never stored in plaintext application databases or logs. See
[quill/quill-keys.md](quill/quill-keys.md).

**Quill Verifier** — A minimal, immutable contract that cryptographically binds an address to
its Quill Key and validates signatures through the precompile. No unauthorized key replacement,
minimal mutable state, and a small audit surface; StarsVPN uses official verifier semantics
without modification. See [quill/quill-verifier.md](quill/quill-verifier.md).

**Replay window** — A bounded, per-hop record of recently seen packet nonces used to reject
replayed packets. Each hop maintains its own window, and circuit setup additionally uses nonces.
See [routing/packet-format.md](routing/packet-format.md).

**Safe smart account** — A widely deployed modular smart-account standard that verifies
signatures via ERC-1271 and supports multiple owners. StarsVPN supports Safe-compatible accounts
and Quill Verifiers as Safe owners where supported, without requiring every user to run a Safe.
See [quill/safe-integration.md](quill/safe-integration.md).

**Settlement** — The on-chain finalization of payment obligations: verified batch settlement of
usage records, distribution to providers and pools, refunds of unused escrow, and dispute
handling. Idempotent by design. See [payments/provider-settlement.md](payments/provider-settlement.md).

**Settlement plane** — The StarsVPN plane for STV escrow, voucher accounting, batch settlement,
rewards, and disputes — the only plane where VPN economics touch the chain. See
[architecture/settlement-plane.md](architecture/settlement-plane.md).

**SLH-DSA** — Stateful Hash-Based Digital Signature Algorithm (FIPS 205): conservative,
hash-based post-quantum signatures. StarsVPN allows SLH-DSA for long-lived anchor signatures where
hash-based defense-in-depth is justified. See [cryptography/slh-dsa.md](cryptography/slh-dsa.md).

**SNARK** — Succinct Non-interactive ARgument of Knowledge: short proofs with cheap verification;
common SNARK constructions rely on elliptic-curve assumptions and require a trusted setup, and
are **not** post-quantum. StarsVPN never labels SNARKs post-quantum. See
[zero-knowledge/proof-systems.md](zero-knowledge/proof-systems.md).

**Sphinx** — A cryptographic packet format for mix networks (current specification: arXiv
2312.08028) producing compact, structurally protected onion packets. Its per-packet Diffie-Hellman
trick is economically incompatible with KEMs, so StarsVPN adapts the layered-packet idea with keys
fixed at circuit setup instead (ADR-0012). See [routing/sphinx-analysis.md](routing/sphinx-analysis.md).

**STARK** — Scalable Transparent ARgument of Knowledge: hash-based, transparent proofs with no
trusted setup and plausible post-quantum security. StarsVPN's ZK direction prefers STARK-family
systems where post-quantum plausibility matters (ADR-0015). See
[zero-knowledge/quantum-resistance.md](zero-knowledge/quantum-resistance.md).

**STV** — StarsVPN's native coin: 18 decimals, maximum supply 21,000,000, created fully at
genesis into on-chain pools, the L1's gas asset, and not an ERC-20. All STV economics numbers
(allocation, splits, stake tiers) are candidate parameters. See
[blockchain/native-stv.md](blockchain/native-stv.md).

**Subnet-EVM** — Avalanche's official EVM execution VM for L1s, and StarsVPN's only VM: no custom
VM, no second chain. Configured with STV as native gas and the candidate chain ID. See
[blockchain/subnet-evm.md](blockchain/subnet-evm.md).

**Sybil attack** — Creating many pseudo-independent identities to game selection, reputation, or
governance. StarsVPN mitigations include provider stake tiers, role-based minimums, and diversity
requirements; Sybil resistance is a design goal, not a solved problem. See
[security/economic-attacks.md](security/economic-attacks.md).

**Timelock** — A delayed-execution control that gives users time to react before privileged
changes take effect. Parameter changes at launch are guarded by multisig plus timelock, with a
documented emergency-pause procedure. See [contracts/governance.md](contracts/governance.md).

**Traffic analysis** — Inferring who talks to whom from timing, volume, and packet metadata rather
than content. Multi-hop raises the cost of traffic analysis but does not defeat a global passive
adversary — a mandatory honesty clause in StarsVPN documentation. See
[research/traffic-analysis.md](research/traffic-analysis.md).

**Trusted setup** — A ceremony that generates proving and verification keys whose "toxic waste",
if retained, breaks soundness. STARK-family proofs are transparent (no trusted setup), a key
reason StarsVPN prefers them. See [zero-knowledge/proof-systems.md](zero-knowledge/proof-systems.md).

**Uptime** — The measured availability of a validator or provider node. Used as an
eligibility-and-reputation signal, but never as sole evidence for penalties, which require
objective evidence and an appeal process. See [validators/uptime.md](validators/uptime.md).

**ValidatorManager** — The on-chain ACP-99 contract that tracks the L1 validator set and
coordinates two-phase registration and removal with the P-Chain via Warp. StarsVPN uses the
official icm-contracts pattern rather than inventing an interface. See
[blockchain/validator-manager.md](blockchain/validator-manager.md).

**Vesting** — Contract-enforced scheduled release of genesis STV from pools (team, early
community, and similar) over time, preventing immediate circulation. Schedules are candidate
parameters. See [tokenomics/vesting.md](tokenomics/vesting.md).

**Voucher** — An incrementally signed payment record authorizing escrow draw-down for usage: the
client signs each increment, and settlement consumes the final signature. Vouchers keep payments
off-chain per packet; one on-chain transaction per packet is forbidden. See
[contracts/micropayments.md](contracts/micropayments.md).

**VPN0** — A decentralized VPN design (arXiv:1910.00159) that uses zero-knowledge proofs for
privacy-preserving authorization and payment without revealing membership lists. StarsVPN adopts
VPN0-inspired authorization selectively (provider eligibility and membership proofs), never a
universal domain whitelist (ADR-0014). See
[zero-knowledge/payment-authorization.md](zero-knowledge/payment-authorization.md).

**Warp messaging** — Avalanche's signed cross-chain messaging system, the transport underlying
ICM. StarsVPN uses Warp only for official validator-manager coordination with the P-Chain. See
[blockchain/warp-messaging.md](blockchain/warp-messaging.md).

## Related documents

- [README.md](README.md) — full documentation index
- [../SPEC-CANON.md](../SPEC-CANON.md) — canonical parameters behind these definitions
- [architecture/system-overview.md](architecture/system-overview.md) —
  [cryptography/overview.md](cryptography/overview.md) ·
  [blockchain/overview.md](blockchain/overview.md) ·
  [routing/overview.md](routing/overview.md) ·
  [zero-knowledge/overview.md](zero-knowledge/overview.md) — overviews that use this vocabulary

## References

- Avalanche L1 documentation — https://build.avax.network/docs/avalanche-l1s
- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- ACP-99 — https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- Quill — https://www.avalanche.com/quill
- Tor specifications — https://spec.torproject.org/
- Sphinx packet format — https://arxiv.org/abs/2312.08028
- Loopix — https://arxiv.org/abs/1703.00536
- Outfox — https://arxiv.org/abs/2412.19937
- VPN0 — https://arxiv.org/abs/1910.00159
- FIPS 203 (ML-KEM) — https://csrc.nist.gov/pubs/fips/203/final
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
