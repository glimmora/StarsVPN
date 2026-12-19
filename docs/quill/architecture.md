# Quill Architecture — Authorization Path, Verification Seam, Gas

**Status:** UPSTREAM DEPENDENCY · **Decision:** [ADR-0007](../adr/0007-quill-integration.md) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §3, §5

## 1. Purpose

Define the end-to-end post-quantum account-authorization architecture for StarsVPN: how a Quill Key produces a signature, how the signature reaches on-chain verification (official precompile when available; a deliberately disabled adapter seam until then), how consumer contracts accept authorizations through ERC-1271, how Safe smart accounts compose the pieces — and the gas discipline that ML-DSA size and cost force.

## 2. Scope

On-chain smart-account authorization design. Key lifecycle: [quill-keys.md](quill-keys.md). Verifier semantics: [quill-verifier.md](quill-verifier.md). Precompile status: [mldsa-precompile.md](mldsa-precompile.md). VPN transport cryptography is out of scope ([../cryptography/overview.md](../cryptography/overview.md)).

## 3. Background & research

ML-DSA signatures and public keys are kilobyte-scale (FIPS 204 parameter tables: an ML-DSA-65 public key is 1,952 bytes and a signature is 3,330 bytes), and verification arithmetic is lattice computation far heavier than ECDSA. Verifying that in Solidity is consensus-risky: gas cost, determinism, and audit history are all unproven — precisely why Ava Labs is building an EVM precompile (upstream: ava-labs/libevm PR #329) instead of a contract library. StarsVPN therefore treats verification as a **replaceable seam** and never as hand-written Solidity.

## 4. Design

### 4.1 Authorization path

```mermaid
flowchart TB
    K["Quill Key - ML-DSA-65 candidate, secure storage"] --> S["ML-DSA signature over a domain-separated hash"]
    S --> A["Consumer contract - admin, session, settlement"]
    A --> E["ERC-1271 adapter - isValidSignature"]
    E --> QV["Quill Verifier - immutable address-to-key binding"]
    QV --> SEAM{"Verification seam"}
    SEAM -->|"official release shipped"| P["Official ML-DSA precompile - address pinned from release notes"]
    SEAM -->|"not shipped"| X["ML-DSA path disabled in production - isolated devnet rehearsal only"]
    P --> R["magic value 0x1626ba7e on success"]
    R --> OK["Consumer accepts the authorization"]
```

Stages:

1. **Quill Key → signature.** The wallet signs a domain-separated 32-byte hash of the intended operation (never a raw user message) with ML-DSA-65 (parameter-set candidate, confirmed at activation).
2. **Verification.** The only acceptable verifier is the official ML-DSA EVM precompile. Until it ships in a compatible Subnet-EVM/libevm release, the ML-DSA branch of the seam is disabled in production and PQ claims are forbidden; conformance rehearsal happens only on isolated devnets built from pinned upstream research code.
3. **Quill Verifier.** An immutable contract binds one address to one ML-DSA public key and answers validity queries ([quill-verifier.md](quill-verifier.md)).
4. **ERC-1271 consumers.** Consumer contracts call `isValidSignature` on the account; StarsVPN's adapter enforces policy (domain checks, fallback rules) and routes to the verifier ([erc1271.md](erc1271.md)).
5. **Safe composition.** Safes treat a Quill Verifier (or the adapter) as an owner; PQ authorization enters through the existing Safe threshold machinery ([safe-integration.md](safe-integration.md)).

### 4.2 The verification seam

Consumer contracts depend only on ERC-1271. The verifier-facing side depends on a narrow internal seam (candidate design):

```solidity
interface IPQSignatureVerifier {
    function verify(bytes32 hash, bytes calldata signature, bytes calldata publicKey)
        external view returns (bool);
}
```

Behind the seam sit two interchangeable implementations: (a) a **disabled stub** that reverts with an explicit "ML-DSA verification not active" error until the precompile ships, and (b) a thin **precompile router** that forwards to the official precompile address in the official input format after activation. Switching (a) → (b) is a governance-approved, timelocked upgrade of the router; consumers, verifiers, and Safe configurations do not change. This is what "upgrade-ready adapters" means concretely: activation is a configuration event, never a redesign.

### 4.3 Gas discipline

ML-DSA verification is expensive, so **where verification happens** is an architectural decision:

- **Size drives cost.** A ≈3.3 KB signature costs on the order of tens of thousands of gas as pure calldata before any computation (16 gas per non-zero byte on modern EVMs); a ≈2 KB public key occupies dozens of 32-byte storage slots. Exact precompile pricing is unknown until an official release ships — treat all figures here as estimates, never as measurements.
- **Never per packet.** VPN packet forwarding never touches the chain ([../../SPEC-CANON.md](../../SPEC-CANON.md) §4); settlement authorizations are batched — one authorization per settlement batch, not per voucher — per [ADR-0016](../adr/0016-micropayments.md).
- **Amortize rare operations.** Admin, treasury, governance, and validator-administration authorizations are rare; their PQ verification cost amortizes over long periods and is acceptable there.
- **Once per session, not per call.** A client's session (escrow) authorization is verified when the session's escrow is established, not on every interaction within the session.
- **Record, do not guess.** Gas is recorded by tests ([testing.md](testing.md) QT-12) on the pinned official release; no number is published as a measurement before it is one.

## 5. Dependencies

Official ML-DSA precompile (upstream); Quill Verifier reference semantics; Safe account contracts; the Subnet-EVM release line that will host the precompile; Foundry test chains for rehearsal.

## 6. Security assumptions

The seam introduces its own risks: signature confusion between authorization domains, malformed re-encoding of precompile inputs, or a router misrouting to a wrong address. Mitigations: a single narrow interface, an immutable router target after activation, integration tests pinning exact addresses and formats, and domain separation enforced at every consumer ([erc1271.md](erc1271.md) §4.4).

## 7. Limitations

Client-side ML-DSA signing is measurably slower than ECDSA; wallet UX must budget for it ([ADR-0007](../adr/0007-quill-integration.md) performance consequences). Until activation, the ML-DSA path exists only on isolated devnets; production authorization remains classical and is labeled as such ([smart-account.md](smart-account.md)).

## 8. Test requirements

Binding immutability; valid/invalid/wrong-key outcomes through the seam; router switch behavior before/after activation; ERC-1271 magic-value exactness; replay and downgrade resistance; gas recording — the full matrix is [testing.md](testing.md).

## 9. Implementation status

**UPSTREAM DEPENDENCY** — the architecture is designed and accepted ([ADR-0007](../adr/0007-quill-integration.md)), but the verification path cannot activate before the official precompile ships in a compatible Subnet-EVM/libevm release. The adapter, seam, and router contracts are **PROPOSED**; no contract is deployed to any network.

## 10. Related documents

- [overview.md](overview.md) · [quill-verifier.md](quill-verifier.md) · [mldsa-precompile.md](mldsa-precompile.md) · [erc1271.md](erc1271.md) · [safe-integration.md](safe-integration.md)
- [../contracts/quill-integration.md](../contracts/quill-integration.md) · [../blockchain/subnet-evm.md](../blockchain/subnet-evm.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0016-micropayments.md](../adr/0016-micropayments.md) · [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 11. References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
