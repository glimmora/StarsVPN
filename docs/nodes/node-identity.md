# Node Identity — ML-DSA-65 Keys

**Status:** PROPOSED · **Canonical rules:** [SPEC-CANON.md](../../SPEC-CANON.md) §3–§5, §10

## 1. Purpose

Define node identity: what the ML-DSA-65 identity key is used for, how it is generated and
stored, the rotation policy, revocation via registry suspension, why identity keys are separate
from wallet and validator keys, and how multi-node operators manage identity populations.

## 2. Scope

VPN provider node identity only. Validator keys are
[../validators/key-management.md](../validators/key-management.md); the broader key hierarchy
is [../cryptography/key-management.md](../cryptography/key-management.md); Quill smart-account
keys are [../quill/quill-keys.md](../quill/quill-keys.md).

## 3. Background & research

Node identity is **ML-DSA-65** (FIPS 204) everywhere in the VPN control plane — the same
algorithm family the chain will use for post-quantum accounts, but held by nodes, not wallets,
and verified without depending on the upstream precompile: signature verification happens in
node and client software, so the VPN's PQ authentication is PQ-capable today
([../architecture/control-plane.md](../architecture/control-plane.md)). Published FIPS 204
parameter sizes: ML-DSA-65 public keys are 1,952 bytes and signatures 3,309 bytes — meaningful
for announcement and heartbeat sizing, and one more reason control-plane signatures are never
per-packet.

## 4. Design

### 4.1 Key inventory (what signs what)

| Key | Signs | Never signs |
|---|---|---|
| Node identity (ML-DSA-65) | Setup acceptances, directory announcements, heartbeats, usage receipts | Fund movements, chain transactions |
| Provider wallet (tiered per [SPEC-CANON.md](../../SPEC-CANON.md) §3) | Registry transactions: registration, stake, prices, deregistration | Relay protocol messages |
| L1 validator keys (separate population) | Consensus and P-Chain lifecycle | Any VPN control message |
| Release/config signer (ML-DSA-65; optional SLH-DSA long-lived anchor) | Software and configuration manifests | Runtime traffic |

### 4.2 Generation and storage

- Generated **on the node** from secure entropy; hardware-backed storage (TPM/HSM) wherever the
  host supports it; otherwise an encrypted key store with strict file permissions and a
  dedicated service user.
- **Never** in application databases, on public RPC, in repositories, or on validator
  infrastructure — CI secret scanning enforces the no-secrets rule repo-side
  ([SPEC-CANON.md](../../SPEC-CANON.md) §10).
- One identity key **per node**; the wallet registers the public key in the registry
  ([provider-registration.md](provider-registration.md) §4.2).

### 4.3 Rotation policy

- Identity keys are long-lived; rotation is **event-driven** (compromise suspicion, hardware
  migration, algorithm agility upgrades per
  [ADR-0018](../adr/0018-cryptographic-agility.md)) plus an optional operator-set periodic
  rotation — v1 sets no mandatory cadence.
- Rotation procedure: generate the successor key on-node → wallet updates the registry binding →
  announce under the new key → withdraw the old entry. Live circuits bound to the old key run
  to teardown (circuits are short-lived; no migration is attempted mid-circuit).
- Circuit-epoch rekeying (data plane) is **independent** of identity rotation — one changes hop
  keys, the other changes who the node is ([middle.md](middle.md) §4.3).

### 4.4 Revocation (registry suspension)

Suspension is the revocation mechanism: the registry entry is marked suspended (emergency
suspension follows the documented authorization procedure, [SPEC-CANON.md](../../SPEC-CANON.md)
§10), the next snapshot drops the node, and cached eligibility elsewhere expires within the
authorization TTL at most ([ADR-0019](../adr/0019-blockchain-vpn-separation.md)). A suspended
node stops passing eligibility checks at circuit setup — new circuits cannot be built through it.

### 4.5 Why identity keys are separate from wallet and validator keys

1. **Blast radius:** a compromised node host yields a relay-impersonation key, not fund
   movement; a compromised wallet moves stake but cannot silently impersonate a well-run node
   (its re-binding attempt is visible on-chain).
2. **Exposure surfaces:** hot relay hosts face the internet; wallets should be cold or
   hardware-backed; validators run in AvalancheGo's own staking directories.
3. **Populations:** provider identities are separate from L1 validator identities by rule — no
   automatic cross-privileges in either direction, and combined operators must isolate
   processes, keys, permissions, interfaces, and records ([overview.md](overview.md) §4.3).
4. **Algorithm independence:** node identity stays PQ (ML-DSA-65) regardless of the operator's
   wallet tier, so a `CLASSICAL` wallet does not weaken the VPN control plane.

### 4.6 Multi-node operators

A provider wallet may register many nodes. Each node keeps its own identity key (compromise of
one does not cascade), and the registry groups them under one provider identity for stake and
**ownership diversity** — co-controlled nodes are treated as one ownership unit by route
selection ([network-topology.md](../architecture/network-topology.md) §4.4).

## 5. Dependencies

ML-DSA-65 from maintained, reviewed libraries (`stars-crypto`); the on-chain registry binding;
hardware-backed key stores where available; authenticated config distribution.

## 6. Security assumptions

ML-DSA-65 unforgeability (FIPS 204); the registry binding is honest; wallet compromise is a
registry-management compromise (mitigated by wallet tier and hardware backing), not a traffic
compromise.

## 7. Limitations

Hardware-backed storage availability varies by host; compensating controls must be documented
per operator. Post-compromise impersonation is bounded by suspension latency (one authorization
TTL worst case). SLH-DSA long-lived anchors are optional and only used where hash-based
defense-in-depth is justified.

## 8. Test requirements

Key-permission isolation (identity keys unreadable by validator/app processes and vice versa);
rotation drill (registry update, announcement swap, live circuits unaffected until teardown);
suspension propagation within TTL; announcement forgery rejection; multi-node grouping in
diversity tests ([../testing/pqc-interoperability.md](../testing/pqc-interoperability.md),
[../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**IMPLEMENTED (unaudited)** (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)) — node
identity keys are generated, stored, and used by the node: ML-KEM-768 (64-byte seed) and ML-DSA-65
(32-byte seed) live in separate owner-only (`0o600`) seed files (`identity-mlkem768.seed` /
`identity-mldsa65.seed`) that are created new and never replaced, and handshake acknowledgments
are signed with hedged ML-DSA-65 under the pinned `starsvpn/identity/setup-ack` context. The
directory commitment is `node_identity_commitment` = SHA-256(ML-DSA-65 verification key),
consistent with `ek_hash` = SHA-256(ML-KEM-768 encapsulation key).

## 10. Related documents

- [overview.md](overview.md) · [provider-registration.md](provider-registration.md) ·
  [operations.md](operations.md) §4.6 · [recovery.md](recovery.md) §4.4
- [../cryptography/key-management.md](../cryptography/key-management.md) ·
  [../cryptography/ml-dsa.md](../cryptography/ml-dsa.md)
- [../validators/key-management.md](../validators/key-management.md) — the separate validator
  key population
- [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 11. References

- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA) — https://csrc.nist.gov/pubs/fips/205/final
- NIST Post-Quantum Cryptography project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Quill (separate on-chain account key context) — https://www.avalanche.com/quill
