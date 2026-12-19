# SDK Plan — TypeScript and Rust Candidates, Wrapping, Versioning, Publishing

**Status:** PROPOSED · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §9

## 1. Purpose

Plan the first-party SDKs: which languages, what each SDK wraps (contract ABIs, the control-plane
client, receipt-verification helpers, the error registry), how SDK versions track client-protocol
versions, and how artifacts are published. The SDK is the compliance boundary: all four platform
clients build on the same SDK surface instead of forking the protocol.

## 2. Scope

SDK architecture and release policy only. The surfaces wrapped here are specified in
[contracts.md](contracts.md), [client-api.md](client-api.md), [node-api.md](node-api.md), and
[errors.md](errors.md).

## 3. Background & research

SPEC-CANON §9 and ADR-0020 fix the one-protocol rule: Android (Kotlin), Windows/Linux (Rust), and
iOS (Swift) share one protocol, one negotiation format, one ABI set, and one error-code
vocabulary. Two SDK languages cover the corpus today: TypeScript for wallets, explorers, dapps,
and tooling against the EVM surface; Rust for the two Rust clients and for sharing crates with
the `node/` workspace itself. EVM contract interaction is a solved problem in both ecosystems
(ethers/viem for TS, alloy-style bindings for Rust); PQC primitives must come from maintained
libraries, never be reimplemented ([SPEC-CANON.md](../../SPEC-CANON.md) §5).

## 4. Design

### 4.1 SDK candidates

| SDK | Language | Audience | Contract binding approach (candidate) |
|---|---|---|---|
| `starsvpn-ts` | TypeScript | wallets, explorers, dapps, CI tooling | generated typed bindings over **ethers or viem** (decision at implementation review) |
| `starsvpn-rs` | Rust | Windows/Linux clients, node workspace reuse, CLI | **alloy-style** generated bindings from Foundry artifacts |

Kotlin and Swift clients consume the shared surface through platform bindings over the same
wire/ABI semantics (candidate: thin wrappers around the documented protocol, or FFI to the Rust
core — decided by ADR-level review, not per-platform forks).

### 4.2 What the SDKs wrap

1. **Contract bindings** — typed functions and events generated from the published Foundry
   artifacts ([contracts.md](contracts.md) §4.4), including the event catalog ([events.md](events.md))
   and wallet-tier-aware signing (EOA ECDSA today; ERC-1271 via the adapter for smart accounts).
2. **Control-plane client** — snapshot fetch/verify (signature + on-chain anchor), the versioned
   circuit handshake, voucher signing, health-probe helpers ([node-api.md](node-api.md)); the Rust
   implementation is shared with `node/` so client and node cannot drift apart on wire semantics.
3. **Receipt-verification helpers** — ML-DSA-65 receipt verification against registry-bound keys,
   voucher-chain validation (monotonicity, cap checks), and **batch recomputation**: any client can
   re-verify a settled batch against its own final vouchers
   ([../contracts/settlement.md](../contracts/settlement.md) §4.1).
4. **Error registry** — the stable codes of [errors.md](errors.md) as typed enums with the numeric
   code and name both carried; unknown codes pass through untouched (forward compatibility).

### 4.3 Versioning policy

- SDKs follow semantic versioning; the **protocol compatibility matrix** (client versions × node
  versions × suites) is published per release and test-enforced
  ([../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) §4.3) — an
  SDK release declares the protocol versions and suite floor it supports.
- A protocol v2 (or a suite change per ADR-0018) is a coordinated SDK **major** bump; during
  SOFT-DEPRECATED overlap both SDK lines ship dual-stack support.
- ABI pinning: SDKs pin deployment artifacts (addresses, chain ID, ABI hash) per environment via
  published deployment manifests; immutable-first contracts mean ABI drift within a deployment is
  impossible, so an SDK minor release never breaks an event signature
  ([events.md](events.md) §4.11).
- Chain ID `42661` remains **candidate** until finalized in genesis; SDKs read it from the
  deployment manifest, never hardcode it as final.

### 4.4 Artifact publishing policy

- Channels: npm (`starsvpn-ts`) and crates.io (`starsvpn-rs`) — candidates until first release.
- Releases are cut from tagged commits in CI (GitHub Actions, [../SPEC.md](../SPEC.md) §47) with
  reproducible builds; release manifests are **signed** (ML-DSA-65, optional SLH-DSA long-lived
  anchor) and consumers verify signatures — the same discipline as node binaries
  ([../nodes/operations.md](../nodes/operations.md) §4.4).
- No artifact is published for an environment that does not exist: testnet/mainnet deployment
  manifests accompany releases; no SDK ships with hardcoded production endpoints guessed in
  advance ([../blockchain/rpc.md](../blockchain/rpc.md) §4.2).
- Secrets policy: CI publishing credentials are protected per [SPEC-CANON.md](../../SPEC-CANON.md)
  §10; signing keys never appear in CI logs or artifacts.

## 5. Dependencies

Published Foundry ABI artifacts; maintained TS/Rust EVM libraries (ethers/viem, alloy-style);
maintained PQC libraries for ML-DSA-65/ML-KEM-768; the CI pipeline; signed-release
infrastructure shared with the node binary.

## 6. Security assumptions

Generated bindings inherit the audited ABIs; the SDK adds no cryptography of its own; supply-chain
integrity rests on signed release manifests and dependency pinning; the error registry keeps
codes stable so SDK error handling cannot silently diverge across platforms.

## 7. Limitations

No SDK exists in any language; library choices (ethers vs viem; binding generator) are candidates
for implementation review; wallet-explorer ecosystems are external dependencies with their own
release cadences. PQ smart-account flows in SDKs remain gated on Quill (**UPSTREAM DEPENDENCY**).

## 8. Test requirements

Generated-binding conformance against artifacts in CI; SDK-level replay of the event catalog
(subscribe/reconstruct); receipt-verification vectors (valid, wrong-key, replayed); protocol
matrix tests (each SDK version × node version × suite); published-artifact signature verification
in a clean environment; dependency-scanning gates
([../SPEC.md](../SPEC.md) §47, §50).

## 9. Implementation status

**PROPOSED** — plan only: no package exists, no artifact has been published, and no binding has
been generated ([SPEC-CANON.md](../../SPEC-CANON.md) §0).

## 10. Related documents

- [overview.md](overview.md) · [contracts.md](contracts.md) · [client-api.md](client-api.md) ·
  [node-api.md](node-api.md) · [events.md](events.md) · [errors.md](errors.md)
- [../cryptography/protocol-versioning.md](../cryptography/protocol-versioning.md) ·
  [../cryptography/cryptographic-agility.md](../cryptography/cryptographic-agility.md)
- [../nodes/operations.md](../nodes/operations.md) · [../blockchain/rpc.md](../blockchain/rpc.md)
- `../clients/client-protocol.md` (planned)
- [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md) ·
  [../adr/0020-client-architecture.md](../adr/0020-client-architecture.md)

## 11. References

- ethers.js — https://docs.ethers.org
- viem — https://viem.sh
- alloy (Rust Ethereum bindings) — https://github.com/alloy-rs/core
- Foundry (artifact generation) — https://github.com/foundry-rs/foundry
- FIPS 204 (ML-DSA, receipt verification helpers) — https://csrc.nist.gov/pubs/fips/204/final
- FIPS 205 (SLH-DSA, release anchors) — https://csrc.nist.gov/pubs/fips/205/final
