# STARSVPN — COMPLETE SOVEREIGN AVALANCHE L1, QUILL POST-QUANTUM SECURITY, NATIVE STV, ZERO-KNOWLEDGE, DECENTRALIZED VPN AND PRIVACY NETWORK

## MASTER ENGINEERING, RESEARCH, IMPLEMENTATION, SECURITY AND DOCUMENTATION SPECIFICATION

Act as a coordinated team of 10 senior researchers, architects, blockchain engineers, cryptographers, networking engineers, smart-contract developers, security auditors, and cross-platform application engineers.

Your mission is to transform and build StarsVPN into a complete sovereign decentralized networking ecosystem.

StarsVPN must combine:

1. One sovereign Avalanche Layer 1 blockchain.
2. Avalanche Subnet-EVM as its primary and only execution environment.
3. Native STV coin with a maximum supply of 21,000,000 STV.
4. Official Avalanche-compatible validator management.
5. EVM-compatible Solidity smart contracts.
6. Avalanche Quill-compatible post-quantum smart-account authorization.
7. Post-quantum VPN transport and node authentication.
8. Privacy-preserving multi-hop decentralized VPN routing.
9. Zero-knowledge authorization and accounting.
10. Decentralized node staking, marketplace, escrow, payments, and settlement.
11. Android, Windows, Linux, and iOS clients.
12. Complete operational infrastructure and extensive technical documentation.

This is a complete ecosystem engineering project.

Do not merely create a frontend, prototype, conceptual demo, or collection of disconnected services.

Inspect the existing repository and preserve useful functionality, but redesign incompatible architecture when necessary.

Every feature must have a technically defensible implementation, clear security assumptions, tests, and documentation.

Do not claim implementation without actual working code and verification.

---

# PART I — RESEARCH AND TECHNICAL FOUNDATION

## 1. Mandatory Research Before Implementation

Read and study the original papers, official specifications, implementation repositories, and technical documentation.

Do not rely only on summaries or secondary articles.

### 1.1 Avalanche L1 and EVM

Official Avalanche L1 documentation:

https://build.avax.network/docs/avalanche-l1s

L1 deployment:

https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1

AvalancheGo:

https://github.com/ava-labs/avalanchego

Subnet-EVM:

https://github.com/ava-labs/subnet-evm

ACP-77:

https://build.avax.network/docs/acps/77-reinventing-subnets

ACP-99:

https://github.com/avalanche-foundation/ACPs/tree/main/ACPs/99-validatorsetmanager-contract

Validator Manager:

https://build.avax.network/docs/avalanche-l1s/validator-manager/contract

Validator management research:

https://build.avax.network/blog/staking-and-validator-management

Warp Messaging:

https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger

ICM:

https://build.avax.network/docs/cross-chain/icm-contracts/overview

Study the current Avalanche L1 lifecycle, consensus configuration, P-Chain coordination, validator registration, native token support, staking manager mechanisms, Warp messaging, and network upgrades.

### 1.2 Avalanche Quill and Post-Quantum Blockchain Security

Official Quill:

https://www.avalanche.com/quill

Quill announcement:

https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche

Avalanche post-quantum proof of concept:

https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification

Official implementation research:

https://github.com/ava-labs/libevm/pull/329

Research and understand:

- Quill Keys.
- ML-DSA signatures.
- ML-DSA EVM precompile.
- Quill Verifier.
- ERC-1271.
- Safe smart-account integration.
- Cryptographic key binding.
- Signature verification.
- Account authorization.
- Immutable verifier contracts.
- Gas optimization.
- Smart-account recovery.
- Future SLH-DSA compatibility.

Do not assume Quill is automatically included in every Subnet-EVM release.

### 1.3 Decentralized VPN Research

VPN0:

https://arxiv.org/abs/1910.00159

Sphinx packet format:

https://arxiv.org/abs/2312.08028

Loopix:

https://arxiv.org/abs/1703.00536

Outfox:

https://arxiv.org/abs/2412.19937

Tor specifications:

https://spec.torproject.org/

WireGuard:

https://www.wireguard.com/

Study:
- Distributed VPN trust models.
- Privacy-preserving authorization.
- Dynamic VPN tunnel chains.
- Onion encryption.
- Layered packet construction.
- Mix networks.
- Cover traffic.
- Traffic analysis.
- Route diversity.
- Anonymous communication.
- Low-latency versus high-anonymity trade-offs.
- Secure packet processing.
- Replay protection.
- Reply-block construction where applicable.

Do not assume the research protocols can simply be combined without addressing incompatible cryptographic assumptions and packet formats.

Produce an architecture comparison before selecting components.

### 1.4 Zero-Knowledge Research

https://zkproof.org/

Research:
- zk-SNARKs.
- zk-STARKs.
- Transparent proof systems.
- Anonymous credentials.
- Membership proofs.
- Range proofs.
- Private accounting.
- Private payments.
- Commitment schemes.
- Proof aggregation.
- Verification cost.
- Prover resource requirements.
- Trusted setup.
- Quantum-resistance assumptions.

Do not automatically classify conventional SNARK systems as post-quantum secure.

### 1.5 NIST Post-Quantum Standards

FIPS 203 — ML-KEM:

https://csrc.nist.gov/pubs/fips/203/final

FIPS 204 — ML-DSA:

https://csrc.nist.gov/pubs/fips/204/final

FIPS 205 — SLH-DSA:

https://csrc.nist.gov/pubs/fips/205/final

NIST PQC project:

https://csrc.nist.gov/Projects/Post-Quantum-Cryptography

Study official parameter sets, security assumptions, implementation guidance, known errata, interoperability, and performance.

Do not implement cryptographic algorithms from scratch.

Use maintained, reviewed, and audited cryptographic libraries.

---

# PART II — FINAL BLOCKCHAIN ARCHITECTURE

## 2. One Sovereign StarsVPN Avalanche L1

Build exactly one StarsVPN application blockchain.

The architecture must use:

- Avalanche L1.
- AvalancheGo.
- Avalanche Subnet-EVM.
- Solidity.
- EVM-compatible RPC.
- Native STV.
- Official Avalanche validator management.
- P-Chain integration.
- Official Avalanche interoperability mechanisms where required.

The StarsVPN L1 must maintain its own:

- Validator set.
- Consensus participation.
- Blockchain state.
- Transaction execution.
- Native gas economy.
- Native coin supply.
- Staking rules.
- Governance.
- Rewards.
- RPC infrastructure.
- Network upgrade configuration.

Use exactly one canonical StarsVPN blockchain for:

- Native STV.
- Staking.
- Provider registry.
- Marketplace.
- Escrow.
- Payments.
- Settlement.
- Rewards.
- Treasury.
- Governance.
- ZK verification.

Do not create separate StarsVPN chains for these features.

Do not create a second StarsVPN settlement chain or application sidechain.

The Avalanche Primary Network and P-Chain remain external Avalanche infrastructure required for L1 registration, validator coordination, and relevant interoperability.

They are not additional StarsVPN application chains.

## 3. Subnet-EVM Is Mandatory

Use Avalanche Subnet-EVM as the primary and only execution environment.

Do not introduce a custom VM.

Maintain:
- Solidity compatibility.
- EVM account compatibility.
- Standard JSON-RPC.
- Transaction receipts.
- Event logs.
- Contract calls.
- Contract deployment.
- Standard ABIs.
- EVM developer tools.
- Configurable chain ID.
- Configurable gas parameters.
- Reproducible genesis.

Support:
- Foundry.
- Hardhat.
- ethers.js.
- viem.
- MetaMask.
- Other standard EVM wallets.

Maintain versioned network configuration and deployment artifacts.

Do not claim full Ethereum equivalence without actual compatibility testing.

## 4. Avalanche L1 Validator Management

Follow the current official Avalanche L1 architecture.

Research and use compatible implementations of:

- ACP-77.
- ACP-99.
- ValidatorManager.
- ACP99Manager.
- NativeTokenStakingManager.
- Warp Messaging.
- P-Chain validator registration.
- L1 validator lifecycle.

Evaluate NativeTokenStakingManager as the preferred approach for native STV validator staking, provided the actual implementation supports the intended token configuration, security policy, and reward model.

Do not invent unsupported contract interfaces.

Implement:
- Validator registration.
- Validator activation.
- Stake locking.
- Validator weight.
- Delegation where supported.
- Reward calculation.
- Validator uptime.
- Validator removal.
- Unbonding.
- Withdrawal.
- Key rotation.
- Recovery.
- Validator-set updates.
- Churn limits.
- Monitoring.

Use the appropriate official P-Chain transactions and ICM/Warp messages.

Clearly document every validator lifecycle state and the two-phase registration/removal process.

### 4.1 Operational AVAX Fees

Distinguish:
- STV validator staking.
- AVAX P-Chain operational fees.
- VPN provider STV collateral.

Avalanche L1 validators must maintain sufficient AVAX for continuous P-Chain operational fees.

Implement:
- Dynamic fee monitoring.
- AVAX balance monitoring.
- Remaining operational runway.
- Alerts.
- Top-up procedures.
- Safe validator removal.
- Low-balance monitoring.

Read actual current fee parameters.

Never hardcode an assumed permanent monthly fee.

Do not confuse L1 validators with Primary Network validators or incorrectly impose the 2,000 AVAX Primary Network validator stake requirement.

---

# PART III — NATIVE STV ECONOMY

## 5. Native STV

Define:

Name: StarsVPN

Symbol: STV

Type: Native coin of StarsVPN L1.

Maximum supply: 21,000,000 STV.

STV must be the native gas-paying asset of Subnet-EVM.

STV is also the primary ecosystem asset for:
- Validator staking.
- VPN provider collateral.
- Client VPN payments.
- Escrow.
- Marketplace purchases.
- Provider settlement.
- Rewards.
- Governance.
- Treasury operations.

Do not implement STV merely as an ERC-20 token.

Use the correct supported Subnet-EVM native asset configuration and relevant native staking/precompile mechanisms.

Implement:
- Genesis allocation.
- Supply invariants.
- Minting policy.
- Burning policy.
- Fee handling.
- Vesting.
- Emissions.
- Treasury.
- Rewards.
- Supply monitoring.
- Governance-controlled changes where justified.

No unrestricted minting.

No hidden inflation.

No unverified supply changes.

## 6. Tokenomics Research

Evaluate this proposed allocation as an initial research candidate:

- VPN provider rewards: 40%.
- Ecosystem and community: 15%.
- Treasury: 15%.
- Team and contributors: 12%.
- Early community: 10%.
- Liquidity: 5%.
- Security and research: 3%.

These are proposed allocations, not automatically approved final values.

Analyze:
- Circulating supply.
- Maximum supply.
- Initial distribution.
- Unlock schedules.
- Emission schedule.
- Inflation.
- Provider incentives.
- Validator rewards.
- Treasury reserves.
- Service demand.
- Token velocity.
- Economic sustainability.
- Governance risks.

Produce supply simulations and stress tests.

Document every allocation and release condition.

---

# PART IV — QUILL AND BLOCKCHAIN POST-QUANTUM SECURITY

## 7. Quill Must Be the Preferred PQ Smart-Account Architecture

Adopt the official Avalanche Quill architecture whenever it is available and compatible with the StarsVPN L1.

Quill is intended to provide post-quantum signing for EVM smart accounts through ML-DSA verification and Quill Verifiers.

Do not create a competing custom smart-account signature scheme unnecessarily.

Understand and implement the architecture around:

1. Quill Key.
2. ML-DSA signature generation.
3. ML-DSA EVM precompile.
4. Quill Verifier.
5. ERC-1271.
6. Safe smart-account integration.

### 7.1 Quill Key

Implement a secure post-quantum key lifecycle.

Requirements:
- Secure ML-DSA key generation.
- Secure entropy.
- Secure private-key storage.
- Hardware-backed storage where supported.
- Key backup.
- Key recovery.
- Key rotation through account authorization.
- Key revocation strategy.
- Device migration.
- Multisig recovery.

Never store private keys in plaintext application databases or logs.

### 7.2 Quill Verifier

Use the official Quill Verifier implementation and compatible interfaces.

The verifier must cryptographically bind a blockchain address to its corresponding Quill Key.

Preserve the design principles:
- Immutable key binding.
- No unauthorized key replacement.
- No unnecessary administrative privileges.
- Minimal mutable state.
- Small audit surface.
- Correct signature validation.

Do not silently modify official verifier semantics.

### 7.3 EVM Precompile

Investigate the exact official ML-DSA precompile implementation and its status.

Before integration, verify:
- Subnet-EVM compatibility.
- Exact precompile address.
- Activation requirements.
- Supported ML-DSA parameter sets.
- Input format.
- Signature format.
- Public-key format.
- Gas requirements.
- Error handling.
- Consensus determinism.
- Compatibility with Quill Verifiers.

If the official precompile is unavailable in the selected Subnet-EVM version:

- Do not claim Quill is active.
- Do not assume a normal Solidity implementation is equivalent.
- Do not deploy an unaudited experimental fork.
- Build compatibility adapters and upgrade-ready contracts.
- Test on an isolated development or staging network.
- Document the missing upstream dependency.

### 7.4 Safe and ERC-1271

Support Safe-compatible smart accounts and ERC-1271 contract signature validation.

Design account authorization for:

- STV treasury.
- Governance.
- Validator administration.
- Provider reward management.
- Escrow administration.
- Emergency controls.
- User smart accounts.
- Optional institutional accounts.

Where supported, allow Quill Verifiers to act as Safe owners.

Do not require all users to use a Safe wallet.

Support ordinary EVM wallets during migration and compatibility periods.

### 7.5 Wallet Security Tiers

Design three explicit wallet modes.

CLASSICAL COMPATIBILITY:
- Standard EVM EOA.
- Conventional ECDSA.
- Existing wallet compatibility.
- Clearly labeled as quantum-vulnerable.

HYBRID TRANSITION:
- Classical and post-quantum authorization.
- Explicit policy requiring both where appropriate.
- Secure migration.
- Replay protection.

POST-QUANTUM SMART ACCOUNT:
- Quill-compatible account.
- ML-DSA authorization.
- ERC-1271 validation.
- Secure multisig.
- Recovery.
- Explicit PQ security status.

Do not describe classical EVM EOA transactions as post-quantum secure.

### 7.6 Protecting Existing STV Balances

Design a safe account migration process.

Preserve:
- STV balances.
- Provider stakes.
- Escrow.
- Rewards.
- Governance eligibility.
- Existing application permissions.

Use compatible smart-account authorization or controlled migration mechanisms.

Do not move user assets without explicit authorization.

Clearly explain any requirement to deploy a new Safe or transfer funds.

Do not promise migration without testing the actual contract architecture.

---

# PART V — AVALANCHE UPSTREAM PQC EVOLUTION

## 8. Follow Official Avalanche Post-Quantum Development

StarsVPN must remain compatible with future official Avalanche post-quantum improvements.

Track:

- AvalancheGo.
- Subnet-EVM.
- libevm.
- Quill.
- ML-DSA precompile.
- SLH-DSA support.
- P-Chain transaction signing.
- X-Chain transaction signing.
- Validator authentication.
- ML-DSA TLS certificates.
- Hybrid signatures.
- Warp Messaging.
- ICM.
- Future EVM transaction formats.

Build an upstream compatibility and upgrade monitoring system.

It must:
- Monitor official repositories.
- Detect new releases.
- Inspect release notes.
- Track ACPs.
- Detect security advisories.
- Compare supported cryptographic algorithms.
- Identify breaking changes.
- Run compatibility tests.
- Produce upgrade recommendations.

Do not automatically activate a consensus-changing upgrade.

### 8.1 Upstream Update Pipeline

For every relevant Avalanche release:

1. Detect the upstream update.
2. Download source from official repositories.
3. Verify release provenance.
4. Inspect code and dependency changes.
5. Review security advisories.
6. Identify consensus and cryptographic changes.
7. Build reproducible artifacts.
8. Run automated tests.
9. Run local development network tests.
10. Run Fuji tests where applicable.
11. Run StarsVPN staging tests.
12. Compare performance.
13. Generate migration plans.
14. Generate rollback plans.
15. Notify validators.
16. Obtain required approval.
17. Coordinate network upgrade.
18. Verify all validators upgraded.
19. Verify consensus.
20. Verify wallets, contracts, RPC, and VPN settlement.

No unverified automatic production deployment.

### 8.2 Cryptographic Agility

Create a versioned cryptographic abstraction layer.

Separate:
- VPN transport.
- VPN node identity.
- Wallet signing.
- Smart-account authorization.
- Validator authentication.
- Control-plane authentication.
- Payment receipts.
- Software release signing.
- Cross-chain communication.

Support secure algorithm migration without requiring a complete application redesign.

Maintain compatibility policies and deprecation schedules.

---

# PART VI — VPN POST-QUANTUM CRYPTOGRAPHY

## 9. Independent PQC Protection for the VPN

Quill is for blockchain smart-account authorization.

It does not replace VPN transport cryptography.

Implement an independent post-quantum VPN cryptographic architecture.

### 9.1 Key Establishment

Use:
- ML-KEM-768.
- Hybrid X25519 + ML-KEM-768 where appropriate.
- Reviewed protocol composition.
- Independent per-hop key establishment.
- Secure HKDF key derivation.
- Session binding.
- Authenticated handshakes.
- Replay protection.
- Downgrade protection.
- Rekeying.
- Forward secrecy.

Do not assume combining two algorithms automatically creates a secure hybrid protocol.

Use a reviewed construction and document the security proof or rationale.

### 9.2 Digital Signatures

Use:
- ML-DSA-65 for primary post-quantum authentication where appropriate.
- SLH-DSA where a hash-based alternative is justified.
- Hybrid authentication during transition where required.

Apply to:
- VPN node identity.
- Provider registration evidence.
- Node-to-node control messages.
- Service receipts.
- Software release manifests.
- Configuration signing.
- Administrative authentication.

### 9.3 Symmetric Encryption

Use:
- ChaCha20-Poly1305.
- AES-256-GCM where appropriate.
- Correct nonce management.
- Independent per-hop keys.
- Authenticated associated data.
- Secure rekeying.

### 9.4 Cryptographic Agility

Support future changes to:
- KEM algorithms.
- Signature algorithms.
- Hash functions.
- AEAD algorithms.
- Key derivation.
- Certificate formats.

Use versioned protocol negotiation.

Prevent silent downgrade to classical-only cryptography when the policy requires PQ protection.

### 9.5 Security Tests

Test:
- ML-KEM interoperability.
- Hybrid handshake.
- ML-DSA verification.
- SLH-DSA verification where implemented.
- Invalid ciphertext.
- Invalid signatures.
- Replay.
- Downgrade.
- Key substitution.
- Session hijacking.
- Key rotation.
- Cross-platform interoperability.
- Long-lived session rekeying.

---

# PART VII — VPN NETWORK AND NODE ARCHITECTURE

## 10. Three Independent Network Planes

Separate the system into:

DATA PLANE:
Actual encrypted VPN traffic.

CONTROL PLANE:
Node discovery, authentication, route construction, session management, health checks, and configuration.

SETTLEMENT PLANE:
STV payment authorization, escrow, accounting, rewards, disputes, and blockchain settlement.

Do not send normal VPN packet traffic through smart contracts.

Do not store VPN activity on-chain.

Do not make blockchain RPC availability a prerequisite for forwarding every packet.

Implement secure short-lived authorization and cached, verifiable provider eligibility where appropriate.

## 11. Node Roles

ENTRY NODE:
- Receives client connections.
- Knows the immediate client network endpoint.
- Forwards traffic to the next relay.
- Must not learn final destinations or browsing content.

MIDDLE NODE:
- Relays encrypted packets.
- Knows only adjacent relay information.
- Must not learn the original client IP or final destination.

EXIT NODE:
- Forwards traffic to the public internet.
- Knows the destination needed for forwarding.
- Must not receive the original client IP or full route information.

These are intended privacy boundaries, not unconditional guarantees.

Design:
- Node identity.
- Node registration.
- Role registration.
- Provider eligibility.
- Node discovery.
- Capacity advertisement.
- Bandwidth measurement.
- Health monitoring.
- Pricing.
- Geographic metadata.
- Reputation.
- Node diversity.
- Route isolation.
- Failure detection.
- Recovery.
- Malicious-node handling.

## 12. Node Provider Requirements

Support:
- Entry providers.
- Middle providers.
- Exit providers.
- Combined operators where permitted.

Keep provider and validator identities separate.

An operator may run both a VPN node and an Avalanche validator, but must isolate:
- Processes.
- Keys.
- Permissions.
- Network interfaces.
- Administrative controls.
- Economic records.
- Monitoring.

No automatic validator privileges for VPN providers.

No automatic provider privileges for validators.

---

# PART VIII — ROUTING AND ANONYMITY RESEARCH

## 13. Research-Driven Routing Design

Study and compare VPN0, Sphinx, Loopix, Outfox, and Tor specifications.

Do not blindly combine them.

Document:
- Security model.
- Packet format.
- Key exchange.
- Relay topology.
- Traffic patterns.
- Cover traffic.
- Latency.
- Bandwidth.
- Attack surface.
- Cryptographic assumptions.
- Quantum-resistance requirements.

Create ADRs explaining the selected architecture.

## 14. Multi-Hop Onion Routing

Implement independent encryption layers.

For a route with entry, middle, and exit:

Client constructs layered authenticated packets.

Each relay:
1. Authenticates its own layer.
2. Removes only its own layer.
3. Learns only the information needed for forwarding.
4. Forwards to the next relay.
5. Does not retain unnecessary session metadata.

Use independent keys for every hop.

Prevent:
- Replay.
- Route manipulation.
- Unauthorized relay substitution.
- Packet tampering.
- Session linking.
- Key reuse.
- Cross-circuit contamination.

## 15. Route Selection

Provide:

RANDOM ENTRY:
Select an eligible entry provider.

RANDOM MIDDLE:
Select an independent middle provider.

FIXED EXIT:
Use a user-selected exit.

EXIT COUNTRY:
Select a country.

EXIT CITY:
Select a city.

EXACT EXIT IP:
Select an available exit provider with the requested public IP.

RANDOM EXIT:
Select an eligible random exit.

ROTATING EXIT:
Rotate exit providers under explicit session policy.

SESSION-SPECIFIC EXIT:
Keep the same exit for the configured session duration.

CUSTOM ROUTE:
Allow advanced users to select compatible providers and route constraints.

Apply:
- Geographic diversity.
- Autonomous-system diversity.
- Ownership diversity.
- Provider independence.
- Capacity.
- Reputation.
- Latency.
- Cost.
- Security policy.

Avoid selecting multiple colluding or commonly controlled providers where ownership information is available.

## 16. Privacy Profiles

LOW LATENCY:
- Optimized multi-hop VPN.
- Minimal additional padding.
- Appropriate for normal browsing and streaming.

BALANCED PRIVACY:
- Multi-hop.
- Strong session isolation.
- Additional traffic protection.
- Reasonable performance.

HIGH ANONYMITY:
- Optional cover traffic.
- Packet padding.
- Mixing.
- Timing obfuscation.
- Stronger route diversity.
- Higher latency accepted.

Do not force high-latency mixnet behavior into normal VPN connections.

Explain that VPN multi-hop alone does not guarantee anonymity against a global passive observer.

## 17. Traffic Analysis Defense

Evaluate:
- Packet-size patterns.
- Timing patterns.
- Flow correlation.
- Entry/exit correlation.
- Global passive observers.
- Active probing.
- Relay collusion.
- Repeated session patterns.
- Cover traffic.
- Packet padding.
- Delays.
- Mixing.
- Route rotation.

Use Loopix-inspired cover traffic and mixing only where justified by a clearly defined threat model.

Use Outfox or Sphinx-inspired packet designs only after validating their cryptographic assumptions and compatibility with the selected PQ KEM.

Do not claim protection against all global traffic correlation.

---

# PART IX — VPN0 AND ZERO-KNOWLEDGE INTEGRATION

## 18. VPN0-Inspired Privacy Architecture

Study VPN0's mechanisms:

- TLS-based domain visit attestation.
- Authorization without revealing protected domain information.
- Zero-knowledge proofs.
- Dynamic VPN tunnel chains.
- Service continuity.

Evaluate whether these mechanisms are appropriate for StarsVPN.

Do not implement domain whitelist attestation as a universal restriction unless the product requirement explicitly needs it.

Separate optional privacy-preserving access authorization from ordinary unrestricted VPN forwarding.

## 19. ZK Use Cases

Evaluate:
- Anonymous provider eligibility.
- Anonymous membership.
- Stake threshold proofs.
- Range proofs.
- Private payment authorization.
- Usage accounting.
- Reward verification.
- Provider service eligibility.
- Private governance eligibility.
- Settlement commitments.

For every ZK feature, document:
- Proof system.
- Trusted setup.
- Circuit.
- Public inputs.
- Private witnesses.
- Prover cost.
- Verifier cost.
- Memory usage.
- Proof size.
- Security assumptions.
- Quantum-resistance status.

Never claim a ZK system is quantum-resistant without evidence.

## 20. Privacy-Preserving Provider Accounting

Providers must prove eligible service delivery without publishing client browsing history.

Design commitments and receipts that prove:
- Valid session.
- Valid provider.
- Authorized service.
- Measured contribution.
- Valid payment entitlement.
- No duplicate claim.

Avoid public records of:
- User IP.
- Destination IP.
- DNS query.
- Browsing history.
- Complete route.
- Packet contents.
- Session correlation identifiers.

Use privacy-preserving commitments and proof verification where practical.

---

# PART X — PROVIDER STAKING AND ECONOMICS

## 21. Separate Staking Systems

Define separate requirements for:

A. Avalanche L1 validators.

B. VPN entry providers.

C. VPN middle providers.

D. VPN exit providers.

E. Combined operators.

Do not use the same minimum stake by default.

## 22. VPN Provider Stake Tiers

Evaluate these initial proposals:

STARTER:
100 STV.

VERIFIED:
500 STV.

PROFESSIONAL:
2,500 STV.

ENTERPRISE:
10,000 STV.

These are candidates, not final values.

Calculate minimum stake based on:
- Bandwidth.
- Hardware.
- Uptime.
- Geography.
- Concurrent sessions.
- Provider role.
- Economic exposure.
- Expected revenue.
- Service demand.
- Sybil resistance.
- Potential customer harm.

Define:
- Registration.
- Stake locking.
- Unbonding.
- Withdrawal.
- Rewards.
- Reputation.
- Penalties.
- Dispute procedures.
- Emergency suspension.

Do not slash collateral based on unverified allegations or simple uptime measurements alone.

Require objective evidence and an appeal process.

## 23. Avalanche Validator Staking

Use the supported Avalanche ValidatorManager and staking manager design.

Evaluate native STV staking through NativeTokenStakingManager.

Clearly separate:
- Validator stake.
- VPN provider collateral.
- P-Chain AVAX operational fees.

Do not assume a VPN provider stake automatically qualifies someone as an Avalanche validator.

---

# PART XI — CLIENT PAYMENT AND SETTLEMENT

## 24. Native STV Payment System

STV is the primary VPN service payment asset.

Support:
- Pay as you go.
- Per-GB billing.
- Per-MB accounting.
- Duration-based pricing.
- Fixed packages.
- Optional subscriptions.

Provide transparent price quotations before connection.

## 25. Payment Flow

Implement:

1. Client selects route and exit.
2. Marketplace discovers eligible providers.
3. Route planner calculates provider requirements.
4. Providers advertise price and capacity.
5. Client receives a quotation.
6. Client authorizes STV payment.
7. Funds enter escrow.
8. VPN tunnel starts.
9. Nodes forward actual traffic.
10. Usage is measured.
11. Providers generate signed receipts.
12. Accounting is accumulated off-chain.
13. Settlement is submitted in batches.
14. Smart contracts verify claims.
15. Eligible providers receive payment.
16. Unused escrow is refundable.
17. Disputes enter a defined challenge procedure.

## 26. Micropayment Architecture

Do not submit an on-chain transaction for every packet or tiny bandwidth event.

Evaluate:
- Signed vouchers.
- Payment channels.
- Escrow.
- Batch settlement.
- Usage commitments.
- ZK-assisted accounting.

Implement:
- Replay protection.
- Duplicate receipt prevention.
- Session binding.
- Provider authentication.
- Client authorization.
- Settlement idempotency.
- Refund logic.
- Dispute handling.

## 27. Provider Distribution

Calculate provider contribution fairly.

Compensate:
- Entry.
- Middle.
- Exit.

Account for:
- Actual bandwidth.
- Service duration.
- Role.
- Capacity reservation.
- Route policy.
- Availability.
- Verified contribution.

Use this initial proposed revenue allocation for economic evaluation:

- Providers: 85%.
- Treasury: 7%.
- Validator rewards: 3%.
- Security reserve: 3%.
- Ecosystem: 2%.

Do not assume this split is final.

Avoid double-counting rewards from token emissions and service fees.

Do not promise guaranteed yields.

---

# PART XII — SMART CONTRACT SYSTEM

## 28. Solidity Contract Architecture

All StarsVPN application contracts must run on the single StarsVPN Subnet-EVM chain.

Build or integrate:

1. ValidatorManager integration.
2. Native staking manager integration.
3. Delegation where supported.
4. Provider registry.
5. Provider role registry.
6. Provider staking.
7. Provider reputation.
8. Marketplace.
9. Pricing.
10. Escrow.
11. Payment authorization.
12. Micropayment accounting.
13. Usage commitment verification.
14. Settlement.
15. Provider rewards.
16. Disputes.
17. Treasury.
18. Governance.
19. Timelock.
20. Emergency controls.
21. ZK verifier interfaces.
22. Quill-compatible smart-account authorization.

Implement:
- Access control.
- Reentrancy protection.
- Replay protection.
- Safe arithmetic.
- Bounded loops.
- Event emission.
- Explicit invariants.
- Emergency pause.
- Upgrade controls.
- Timelocks.
- Multisig administration.

Avoid unnecessary contract upgradeability.

Use immutable contracts when appropriate.

All critical administrative operations must have documented authorization policies.

---

# PART XIII — WALLET AND CLIENT APPLICATIONS

## 29. EVM Wallet Integration

Support:
- MetaMask.
- WalletConnect-compatible wallets where applicable.
- Standard EVM wallets.
- Quill-compatible smart accounts.
- Safe.
- ERC-1271.

Provide:
- Chain addition.
- Chain ID validation.
- RPC configuration.
- STV balance.
- Gas estimation.
- Transaction signing.
- Contract interaction.
- Transaction status.
- Event monitoring.
- Account migration.
- PQ account status.

Clearly show whether a wallet is:
- Classical.
- Hybrid.
- Post-quantum.

Never display a PQ badge merely because a wallet uses an EVM address.

## 30. Android

Native Kotlin.

Use Android VpnService.

Implement:
- VPN lifecycle.
- Secure tunnel.
- PQ handshake.
- Node selection.
- Wallet integration.
- STV payment.
- Route management.
- DNS protection.
- IPv4/IPv6 leak prevention.
- Kill switch.
- Reconnection.
- Notifications.
- Secure local storage.
- Background reliability.

## 31. Windows

Use supported native Windows networking APIs.

Implement:
- VPN tunnel management.
- Secure service integration.
- Node selection.
- Wallet.
- STV payment.
- Route management.
- Kill switch.
- DNS leak protection.
- Secure updates.
- Service recovery.

## 32. Linux

Implement native Linux networking and secure service integration.

Support:
- systemd.
- CLI.
- Headless operation.
- Automatic startup.
- Secure tunnel management.
- Firewall integration.
- DNS protection.
- Route management.
- Wallet integration.
- Node operation where appropriate.

## 33. iOS

Native Swift.

Use Network Extension and supported Apple networking APIs.

Implement:
- VPN lifecycle.
- Secure key storage.
- Wallet.
- PQ session negotiation.
- Route selection.
- DNS protection.
- Reconnection.
- Notifications where supported.

## 34. Cross-Platform Consistency

All clients must share:
- Protocol specifications.
- Cryptographic negotiation.
- Node identity formats.
- Chain configuration.
- Contract ABIs.
- STV accounting.
- Payment formats.
- Session authorization.
- Error codes.
- Version compatibility.

Do not implement different incompatible VPN protocols per platform.

---

# PART XIV — NODE SOFTWARE AND OPERATIONS

## 35. Standalone Node Software

Provide separate node services for:
- Avalanche L1 validator.
- VPN entry.
- VPN middle.
- VPN exit.

Support combined operation with strict process and key isolation.

Provide:
- Installation.
- Configuration.
- CLI.
- Service lifecycle.
- Health checks.
- Monitoring.
- Secure upgrade.
- Backup.
- Recovery.
- Firewall.
- Resource controls.
- Key rotation.
- Logs with privacy-preserving defaults.

Do not expose private keys or signing operations through public RPC.

## 36. Resource Optimization

Design node profiles.

LIGHT VPN PROVIDER:
- Low resource consumption.
- Limited concurrent sessions.
- Basic bandwidth capacity.

STANDARD PROVIDER:
- Balanced CPU, memory, and bandwidth.

HIGH-CAPACITY PROVIDER:
- Greater concurrency.
- Higher bandwidth.
- Advanced monitoring.

AVALANCHE VALIDATOR:
- Separate resource profile.
- Consensus-specific requirements.
- P-Chain synchronization.
- Independent disk and network planning.

Benchmark real workloads.

Do not fabricate performance figures.

---

# PART XV — SECURITY AND THREAT MODEL

## 37. Threat Model

Explicitly analyze:

- Global passive adversary.
- Global active adversary.
- Traffic correlation.
- Timing analysis.
- Packet-size analysis.
- Malicious entry.
- Malicious middle.
- Malicious exit.
- Relay collusion.
- Sybil providers.
- Eclipse attacks.
- DNS leakage.
- IPv6 leakage.
- Endpoint compromise.
- Client compromise.
- Validator collusion.
- Blockchain censorship.
- RPC compromise.
- Smart-contract exploits.
- Payment fraud.
- Fake bandwidth.
- Governance takeover.
- Quantum-capable adversary.

For every threat, document:
- Attack capability.
- Required conditions.
- Impact.
- Detection.
- Mitigation.
- Residual risk.

Never claim absolute anonymity.

## 38. Blockchain Security

Test:
- Validator failure.
- Byzantine behavior.
- Network partition.
- Liveness.
- Finality.
- Censorship.
- Validator weight concentration.
- P-Chain disconnection.
- Warp message validation.
- Unauthorized validator registration.
- Consensus upgrade compatibility.

Do not assume StarsVPN inherits all Primary Network security properties.

Its validator set and operational design must be independently assessed.

## 39. Smart-Contract Security

Test:
- Reentrancy.
- Access control.
- Replay.
- Unauthorized minting.
- Supply invariant failure.
- Escrow manipulation.
- Duplicate settlement.
- Oracle manipulation.
- Front-running.
- Governance takeover.
- Upgrade vulnerability.
- Signature validation errors.
- Quill verifier misuse.
- ERC-1271 integration errors.
- ZK verifier errors.

Use static analysis, fuzzing, invariant testing, and independent audits.

## 40. Privacy Security

Test:
- IP leakage.
- DNS leakage.
- WebRTC leakage where applicable.
- IPv6 leakage.
- Route correlation.
- Session correlation.
- Metadata retention.
- Log leakage.
- Client crash recovery.
- Malicious node behavior.
- Provider collusion.
- Traffic analysis.

Do not log browsing activity or store user-linked destinations.

Do not place IP addresses, DNS queries, browsing history, or complete VPN routes on-chain.

---

# PART XVI — PRIVACY AND DATA MANAGEMENT

## 41. Data Minimization

Collect only information required to operate the network.

Separate:
- Public provider metadata.
- Private client identity.
- Payment authorization.
- VPN session metadata.
- Cryptographic credentials.
- Operational telemetry.

Never expose unnecessary relationships between:
- User wallet.
- User IP.
- Exit IP.
- Browsing destinations.
- Payment history.
- Session identifiers.

Evaluate wallet correlation and transaction graph privacy.

Use commitments, relayers, batching, or ZK where appropriate.

Do not claim blockchain payments are anonymous by default.

## 42. Logging Policy

Define:
- What is logged.
- Why it is needed.
- Retention.
- Redaction.
- Access control.
- Deletion.
- Incident response.

Never retain browsing history or DNS activity as routine operational telemetry.

Security and service accounting must be designed without creating a browsing-history database.

---

# PART XVII — DOCUMENTATION

## 43. Build the Complete docs Directory

Create separate, detailed Markdown documents.

Required structure:

docs/
  README.md
  CHANGELOG.md
  ROADMAP.md
  GLOSSARY.md
  CONTRIBUTING.md

  research/
    README.md
    avalanche-l1.md
    subnet-evm.md
    quill.md
    vpn0.md
    sphinx.md
    loopix.md
    outfox.md
    onion-routing.md
    mixnet.md
    traffic-analysis.md
    post-quantum.md
    zero-knowledge.md
    comparative-analysis.md
    research-gaps.md

  architecture/
    system-overview.md
    avalanche-l1.md
    evm.md
    data-plane.md
    control-plane.md
    settlement-plane.md
    network-topology.md
    security-boundaries.md
    cryptographic-architecture.md
    architecture-decisions.md

  blockchain/
    overview.md
    l1-deployment.md
    genesis.md
    subnet-evm.md
    native-stv.md
    gas-and-fees.md
    consensus.md
    validator-manager.md
    p-chain.md
    warp-messaging.md
    rpc.md
    upgrades.md
    recovery.md

  validators/
    overview.md
    lifecycle.md
    registration.md
    staking.md
    delegation.md
    rewards.md
    uptime.md
    avax-fees.md
    key-management.md
    monitoring.md

  quill/
    overview.md
    architecture.md
    quill-keys.md
    quill-verifier.md
    mldsa-precompile.md
    erc1271.md
    safe-integration.md
    smart-account.md
    wallet-migration.md
    recovery.md
    upstream-compatibility.md
    testing.md
    security-review.md

  tokenomics/
    overview.md
    supply.md
    allocation.md
    vesting.md
    emissions.md
    staking-economics.md
    provider-incentives.md
    validator-rewards.md
    treasury.md
    fee-distribution.md
    governance.md

  contracts/
    overview.md
    validator-manager.md
    native-staking.md
    provider-registry.md
    provider-staking.md
    marketplace.md
    pricing.md
    escrow.md
    micropayments.md
    accounting.md
    settlement.md
    rewards.md
    disputes.md
    treasury.md
    governance.md
    quill-integration.md
    zk-verification.md
    security.md

  nodes/
    overview.md
    entry.md
    middle.md
    exit.md
    provider-registration.md
    provider-staking.md
    discovery.md
    capacity.md
    pricing.md
    node-identity.md
    operations.md
    monitoring.md
    recovery.md

  routing/
    overview.md
    onion-routing.md
    packet-format.md
    sphinx-analysis.md
    outfox-analysis.md
    loopix-analysis.md
    vpn0-analysis.md
    route-selection.md
    exit-selection.md
    route-diversity.md
    cover-traffic.md
    traffic-obfuscation.md
    failure-recovery.md

  cryptography/
    overview.md
    threat-model.md
    ml-kem.md
    ml-dsa.md
    slh-dsa.md
    hybrid-key-exchange.md
    key-management.md
    encryption.md
    authentication.md
    forward-secrecy.md
    cryptographic-agility.md
    protocol-versioning.md

  zero-knowledge/
    overview.md
    proof-systems.md
    anonymous-credentials.md
    membership-proofs.md
    range-proofs.md
    private-accounting.md
    payment-authorization.md
    proof-verification.md
    quantum-resistance.md

  payments/
    overview.md
    client-payments.md
    escrow.md
    micropayments.md
    bandwidth-accounting.md
    provider-settlement.md
    privacy.md
    disputes.md
    refunds.md

  clients/
    overview.md
    android.md
    windows.md
    linux.md
    ios.md
    wallet-integration.md
    quill-wallet.md
    tunnel-management.md
    dns-protection.md
    kill-switch.md
    client-protocol.md

  security/
    overview.md
    threat-model.md
    blockchain-security.md
    validator-security.md
    smart-contract-security.md
    quill-security.md
    pqc-security.md
    node-security.md
    routing-security.md
    privacy-audit.md
    economic-attacks.md
    incident-response.md

  testing/
    unit-testing.md
    contract-testing.md
    fuzzing.md
    invariant-testing.md
    blockchain-testing.md
    validator-testing.md
    quill-testing.md
    pqc-interoperability.md
    payment-testing.md
    vpn-testing.md
    anonymity-testing.md
    performance.md
    recovery.md

  operations/
    installation.md
    l1-deployment.md
    validator-installation.md
    provider-installation.md
    configuration.md
    monitoring.md
    backup.md
    recovery.md
    upgrades.md
    troubleshooting.md

  api/
    overview.md
    rpc.md
    contracts.md
    provider-api.md
    node-api.md
    client-api.md
    events.md
    sdk.md
    errors.md

  diagrams/
    system-architecture.md
    avalanche-l1.md
    evm.md
    quill.md
    wallet-authorization.md
    validator-lifecycle.md
    node-topology.md
    onion-routing.md
    pq-key-exchange.md
    payment-flow.md
    settlement.md
    zk-accounting.md
    upgrade-process.md
    recovery.md

Every document must contain:
- Purpose.
- Scope.
- Research background.
- Architecture.
- Implementation details.
- Interfaces.
- Data flow.
- Dependencies.
- Security assumptions.
- Limitations.
- Test requirements.
- Implementation status.
- Related documents.
- Source references.

Use Mermaid diagrams where helpful.

Maintain accurate cross-links.

Do not generate empty documentation files merely to satisfy the folder structure.

---

# PART XVIII — ARCHITECTURE DECISION RECORDS

## 44. Mandatory ADRs

Create ADRs for:

1. Avalanche L1 selection.
2. Subnet-EVM selection.
3. Native STV architecture.
4. Validator management.
5. Native staking manager.
6. Provider staking.
7. Quill integration.
8. EVM wallet compatibility.
9. PQ wallet migration.
10. VPN transport.
11. Onion routing.
12. Sphinx versus Outfox.
13. Loopix-inspired high-anonymity mode.
14. VPN0-inspired ZK authorization.
15. ZK proof system.
16. Micropayment architecture.
17. Escrow and settlement.
18. Cryptographic agility.
19. Blockchain/VPN separation.
20. Client architecture.

Each ADR must include:
- Problem.
- Requirements.
- Research.
- Alternatives.
- Decision.
- Security consequences.
- Privacy consequences.
- Performance consequences.
- Economic consequences.
- Migration requirements.
- Rejected alternatives.

---

# PART XIX — MULTI-AGENT EXECUTION

## 45. Ten Specialist Agents

Use 10 specialist agents where supported.

AGENT 1 — AVALANCHE L1 ARCHITECT:
Avalanche L1, AvalancheGo, Subnet-EVM, genesis, RPC, consensus.

AGENT 2 — VALIDATOR INFRASTRUCTURE:
P-Chain, ACP-77, ACP-99, ValidatorManager, native staking, operations.

AGENT 3 — QUILL AND PQ BLOCKCHAIN:
Quill, ML-DSA precompile, Safe, ERC-1271, smart accounts, wallet migration.

AGENT 4 — STV TOKENOMICS:
Native coin, supply, staking, provider incentives, treasury, rewards.

AGENT 5 — VPN NETWORK:
Node architecture, data plane, tunnel management, routing, performance.

AGENT 6 — ANONYMITY RESEARCH:
VPN0, Sphinx, Loopix, Outfox, mixnets, traffic analysis, privacy evaluation.

AGENT 7 — POST-QUANTUM CRYPTOGRAPHY:
ML-KEM, ML-DSA, SLH-DSA, hybrid protocols, cryptographic agility.

AGENT 8 — ZK AND PAYMENTS:
Anonymous credentials, ZK accounting, escrow, micropayments, settlement.

AGENT 9 — CROSS-PLATFORM CLIENTS:
Android, Windows, Linux, iOS, wallets, user experience.

AGENT 10 — SECURITY, TESTING AND DOCUMENTATION:
Threat modeling, testing, CI/CD, audits, docs, integration.

The coordinator must maintain one canonical architecture specification.

All agents must use shared interfaces and ADRs.

Do not allow parallel agents to introduce conflicting protocol formats, contract interfaces, or token assumptions.

---

# PART XX — MIGRATION AND COMPATIBILITY

## 46. Existing Project Migration

Inspect all existing StarsVPN code.

Inventory:
- Blockchain.
- Token.
- Wallet.
- Staking.
- Nodes.
- Provider registry.
- Payments.
- Contracts.
- RPC.
- VPN transport.
- Clients.
- Documentation.
- Deployment infrastructure.

Classify each component:

PRESERVE:
Already compatible.

REFACTOR:
Partially compatible.

REPLACE:
Architecturally incompatible.

DEPRECATE:
No longer needed.

Create a complete migration plan.

Preserve useful functionality and existing user data where technically possible.

Do not silently discard old STV balances, provider stakes, user identities, or payment records.

If old STV exists as an ERC-20, design a verifiable migration mechanism to native STV.

Do not assume automatic conversion.

Require explicit authorization for any real asset movement.

---

# PART XXI — AUTOMATED TESTING AND CI/CD

## 47. GitHub Actions

Use GitHub Actions as the primary CI/CD system.

Implement workflows for:
- AvalancheGo compatibility.
- Subnet-EVM builds.
- Genesis validation.
- Solidity compilation.
- Contract unit tests.
- Fuzzing.
- Invariant tests.
- Static analysis.
- Quill compatibility.
- ML-DSA interoperability.
- ML-KEM interoperability.
- VPN protocol tests.
- Node builds.
- Client builds.
- Cross-platform interoperability.
- Documentation validation.
- Dependency security scanning.
- Reproducible releases.

Protect all deployment secrets.

Never expose signing keys in CI logs.

## 48. Blockchain Tests

Test:
- Genesis.
- Chain ID.
- Native STV.
- Gas payment.
- Supply invariant.
- Validator registration.
- Validator removal.
- Stake locking.
- Rewards.
- Consensus.
- RPC.
- State recovery.
- Network upgrades.

## 49. Quill Tests

Test:
- Quill key generation.
- Verifier deployment.
- Address-to-key binding.
- ML-DSA signature.
- Invalid signature.
- Wrong key.
- ERC-1271.
- Safe owner integration.
- Unauthorized key replacement.
- Account recovery.
- Replay protection.
- Gas costs.
- Subnet-EVM compatibility.

## 50. VPN Tests

Test:
- Real client-to-node connectivity.
- Multi-hop routing.
- Entry/middle/exit separation.
- Exact exit IP.
- Country selection.
- Route diversity.
- Node failure.
- Route recovery.
- DNS leaks.
- IPv4/IPv6 leaks.
- Kill switch.
- PQ handshake.
- Session rekeying.
- Traffic analysis experiments.
- Cross-platform compatibility.

## 51. Payment Tests

Test:
- STV payment.
- Escrow.
- Signed voucher.
- Usage receipt.
- Duplicate receipt.
- Replay.
- Batch settlement.
- Provider distribution.
- Refund.
- Dispute.
- Provider fraud.
- Client fraud.

Never fabricate test results or performance benchmarks.

---

# PART XXII — STAGED EXECUTION

## 52. Mandatory Development Phases

PHASE 1 — Repository Audit

Inspect existing code, architecture, contracts, nodes, and clients.

Deliver a complete baseline report.

PHASE 2 — Research

Study all official Avalanche documents, Quill, VPN0, Sphinx, Loopix, Outfox, NIST standards, and relevant security literature.

PHASE 3 — Architecture

Create the canonical architecture, threat model, interfaces, and ADRs.

PHASE 4 — Avalanche L1 Foundation

Implement and validate the sovereign L1, Subnet-EVM, genesis, RPC, and validator management.

PHASE 5 — Native STV

Implement native coin configuration, supply rules, gas, staking integration, and tokenomics.

PHASE 6 — Quill and PQ Wallet

Implement or prepare official Quill integration according to actual upstream support.

Build classical-compatible and PQ smart-account modes.

PHASE 7 — Smart Contracts

Implement registry, staking, marketplace, escrow, accounting, settlement, rewards, governance, and security controls.

PHASE 8 — VPN Nodes

Implement entry, middle, exit, node discovery, route selection, and encrypted transport.

PHASE 9 — Privacy and ZK

Implement justified VPN0-inspired authorization, privacy commitments, and ZK verification.

PHASE 10 — PQ VPN

Implement ML-KEM hybrid handshakes, ML-DSA node authentication, independent hop keys, and cryptographic agility.

PHASE 11 — Payments

Implement client funding, escrow, off-chain accounting, batch settlement, refunds, and disputes.

PHASE 12 — Clients

Integrate Android, Windows, Linux, and iOS.

PHASE 13 — Testing

Run full security, interoperability, privacy, performance, and recovery tests.

PHASE 14 — Documentation

Complete the entire docs directory and validate links and diagrams.

PHASE 15 — Fuji Testnet

Deploy and test the blockchain and integrated ecosystem.

PHASE 16 — Mainnet Readiness

Produce a complete security, economics, infrastructure, and operational readiness report.

Do not skip critical phases.

Do not mark a feature complete merely because its interface or contract skeleton exists.

---

# PART XXIII — DEPLOYMENT SAFETY

## 53. Environment Separation

Maintain independent:

- Local development.
- Automated CI test network.
- Fuji testnet.
- StarsVPN staging network.
- StarsVPN production mainnet.

Never reuse production private keys in development.

Never deploy unreviewed contracts to mainnet.

Never mint real tokens without explicit authorization.

Never register real validators or move funds without explicit authorization.

Consensus-changing upgrades require controlled coordination.

---

# PART XXIV — FINAL ACCEPTANCE CRITERIA

## 54. Required Deliverables

The final StarsVPN ecosystem must provide:

1. One sovereign Avalanche L1.
2. One Subnet-EVM execution environment.
3. One native STV coin.
4. Maximum STV supply of 21,000,000.
5. Native STV gas configuration.
6. ValidatorManager integration.
7. P-Chain coordination.
8. Separate L1 validator and VPN provider roles.
9. Native staking integration where supported.
10. Provider staking.
11. Provider registry.
12. Marketplace.
13. STV escrow.
14. Micropayment accounting.
15. Verified provider settlement.
16. Refund and dispute procedures.
17. Quill-compatible smart-account architecture.
18. ML-DSA authentication.
19. ERC-1271 support.
20. Safe compatibility where supported.
21. PQ wallet migration strategy.
22. ML-KEM VPN handshakes.
23. ML-DSA node authentication.
24. Independent per-hop encryption.
25. Onion routing.
26. Random entry and middle.
27. Fixed exit IP.
28. Country and city selection.
29. Optional rotating exit.
30. Privacy profiles.
31. Optional high-anonymity mixnet mode.
32. VPN0-inspired ZK authorization where justified.
33. Privacy-preserving accounting.
34. Android client.
35. Windows client.
36. Linux client.
37. iOS client.
38. Standalone Linux node services.
39. Automated Avalanche upgrade compatibility.
40. Comprehensive security tests.
41. GitHub Actions CI/CD.
42. Complete technical documentation.
43. Fuji testnet end-to-end verification.
44. Mainnet readiness report.

---

# PART XXV — FINAL REPORT AND IMPLEMENTATION TRUTH

## 55. Mandatory Status Classification

Every feature must be classified as:

IMPLEMENTED:
Working code exists and required tests pass.

PARTIALLY IMPLEMENTED:
Some functionality works; missing components are documented.

PROPOSED:
Architecture is designed but not implemented.

EXPERIMENTAL:
Implementation exists but is not production-validated.

UPSTREAM DEPENDENCY:
Requires an official Avalanche or third-party release.

RESEARCH REQUIRED:
Security or architecture remains unresolved.

BLOCKED:
Cannot proceed due to an explicit technical dependency.

DEPRECATED:
Replaced by an approved architecture.

Do not classify Quill as active merely because its integration contracts have been written.

Do not classify a PQ precompile as available without verifying the actual Subnet-EVM binary and network configuration.

Do not classify the VPN as anonymous merely because it uses multiple hops.

Do not classify the blockchain as fully post-quantum merely because Quill is integrated.

## 56. Final Engineering Report

Deliver:

- Complete architecture.
- Research report.
- ADR index.
- Avalanche L1 configuration.
- Subnet-EVM configuration.
- Chain ID.
- RPC endpoints.
- Genesis report.
- STV supply and allocation.
- Validator requirements.
- AVAX operational fee requirements.
- Provider staking requirements.
- Smart-contract inventory.
- Contract addresses when deployed.
- Quill integration status.
- PQ cryptographic inventory.
- Wallet migration plan.
- VPN node architecture.
- Routing design.
- Privacy threat model.
- ZK design.
- Payment and settlement flow.
- Client integration status.
- Testing evidence.
- Security findings.
- Documentation index.
- Deployment instructions.
- Migration report.
- Remaining blockers.
- Mainnet readiness assessment.

## 57. Final Mission

Build StarsVPN as a complete, research-driven, secure, maintainable, decentralized networking ecosystem.

The blockchain foundation must remain:

ONE SOVEREIGN AVALANCHE L1.

ONE SUBNET-EVM EXECUTION ENVIRONMENT.

ONE NATIVE STV COIN.

ONE CANONICAL STARSVPN APPLICATION CHAIN.

Use official Avalanche architecture and upstream improvements wherever possible.

Use Quill as the preferred Avalanche-compatible post-quantum smart-account architecture when its required components are officially supported and sufficiently audited.

Use NIST-standardized PQC for VPN transport and node authentication.

Use VPN0, Sphinx, Loopix, and Outfox as research foundations for privacy, onion routing, ZK authorization, and mixnet design.

Keep blockchain, control plane, VPN data plane, and payment settlement properly separated.

Make cryptographic upgrades possible without requiring a complete ecosystem redesign.

Prioritize correctness, security, privacy, reliability, interoperability, and long-term maintainability over superficial feature count.

The result must be a genuinely integrated system, not a collection of mock interfaces or disconnected prototypes.