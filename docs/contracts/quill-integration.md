# Quill Integration in Contracts — ERC-1271 Acceptance, Adapter Shape, Replay Protection

**Status:** PROPOSED (adapter) · precompile: **UPSTREAM DEPENDENCY** · **Decision:** [ADR-0007](../adr/0007-quill-integration.md) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §3

## 1. Purpose

Specify the Quill seam inside the StarsVPN contract system: where ERC-1271 smart-account
signatures are accepted, the adapter contract shape that accepts both classical EOA ECDSA and
ERC-1271 signatures, the replay-protection discipline contracts enforce, and exactly what changes
when the official ML-DSA precompile ships.

## 2. Scope

The consumer-side seam in application contracts. Quill account architecture, verifier semantics,
and the verification seam behind the adapter are the quill directory
([../quill/erc1271.md](../quill/erc1271.md), [../quill/architecture.md](../quill/architecture.md));
VPN transport cryptography is independent (ADR-0010).

## 3. Background & research

EIP-1271 lets a contract account answer `isValidSignature(bytes32 hash, bytes signature)` with the
magic value `0x1626ba7e`; this is how Safe-class smart accounts and Quill Verifiers make contract
accounts first-class signers. ERC-1271 defines no replay protection and no hashing discipline —
consumers must enforce both themselves ([../quill/erc1271.md](../quill/erc1271.md) §4.4). Until
the official ML-DSA precompile ships (ava-labs/libevm PR #329 — UPSTREAM DEPENDENCY), PQ
verification is not active anywhere, and StarsVPN builds only upgrade-ready adapters with honest
labels (ADR-0007).

**Status honesty up front: the `ERC1271Adapter` is IMPLEMENTED at skeleton depth (unaudited,
undeployed) with a dedicated unit suite; the ML-DSA precompile is an UPSTREAM DEPENDENCY and is not
active. Nothing in this document is running on any network, and no experimental fork will be
deployed to make it run "early".**

## 4. Design

### 4.1 Where ERC-1271 signatures are accepted

| Operation class | Acceptance | Amortization |
|---|---|---|
| Settlement voucher claims ([settlement.md](settlement.md) §4.2) | EOA `ecrecover` or ERC-1271 via adapter | one final voucher signature per (session, provider) claim — never per incremental voucher |
| Session authorization (escrow lock, [escrow.md](escrow.md)) | same dual path | verified once per session at escrow establishment |
| Admin operations ([governance.md](governance.md), [treasury.md](treasury.md), [provider-registry.md](provider-registry.md), [provider-staking.md](provider-staking.md)) | same dual path, through Safe owner checks | rare operations; cost amortizes |
| Verifier registration ([zk-verification.md](zk-verification.md)) | same dual path | rare operations |

Every acceptance records which path authorized the action (tier + algorithm) in events, so
authorization provenance is reconstructable after the fact. **NOT IMPLEMENTED:** the adapter is a
pure `view` gate that returns a `bool` and emits nothing; no consumer emits a provenance event
today ([../api/events.md](../api/events.md) §4.10). The implemented acceptance surface is narrower
than the table: Settlement verifies final voucher signatures through `verify()` and EscrowVault
locks without a signature (the lock transaction itself is the client's authorization); the admin
and verifier-registration rows await the multisig and registry contracts.

### 4.2 Adapter contract shape (implemented)

Consumers depend on one narrow function; the adapter routes:

```solidity
interface IERC1271 {
    function isValidSignature(bytes32 _hash, bytes calldata _signature)
        external view returns (bytes4 magicValue); // 0x1626ba7e on acceptance
}

interface ISignatureGate {
    /// @dev hash is a structured EIP-712 typed digest of the intended operation — never raw user input.
    function verify(address account, bytes32 hash, bytes calldata signature)
        external view returns (bool);
}
```

Routing rules:

1. **EOA accounts** (`account.code.length == 0`): the gate verifies a 65-byte ECDSA signature
   against the EIP-191/EIP-712 typed digest via `ecrecover`, compares the recovered address, and
   enforces canonical low-s (`s` above half the secp256k1 group order returns `false` — the EIP-2
   malleability policy, defense-in-depth; replay protection stays consumer-enforced per §4.3).
2. **Contract accounts**: the gate calls `account.isValidSignature(hash, signature)` and accepts
   only the exact magic value `0x1626ba7e` — the account may be a Safe, a Quill Verifier, or any
   compatible smart account.
3. **PQ-required configurations**: no classical fallback exists; the gate fails with an explicit
   error rather than downgrading ([../quill/erc1271.md](../quill/erc1271.md) §4.3). Fallback is
   per-configuration and per-operation, never a silent global behavior.

Implemented routing (`contracts/src/quill/ERC1271Adapter.sol`): a zero `account` returns `false`;
contract accounts are queried via a `try`/`catch` `staticcall` to `isValidSignature(hash, signature)`
and accepted only on the exact `0x1626ba7e` magic value (reverting or non-conforming accounts return
`false`, the hash and signature are forwarded unchanged); EOA accounts accept exactly 65-byte
ECDSA signatures, reject high-s twins (`s > n / 2`, matching the EIP-2 malleability policy and
OpenZeppelin ECDSA so a non-canonical twin verifies nowhere), and compare
`ecrecover(hash, v, r, s)` to `account`. The gate never re-hashes its
input. PQ-required configuration flags (rule 3) are NOT IMPLEMENTED — the adapter has no tier
notion until the precompile ships.

### 4.3 Replay protection (consumer-enforced)

Every accepted authorization is bound to:

1. **Chain ID** — the StarsVPN L1 (`42661`, candidate) inside the EIP-712 domain, blocking
   cross-chain replay.
2. **Account nonces** — per-account, per-operation-class, monotonic, incremented on acceptance.
   **NOT IMPLEMENTED as an adapter-level nonce:** on the implemented path, replay protection comes
   from the per-(session, provider) voucher nonce enforced by `Vouchers.recordVoucher`
   ([micropayments.md](micropayments.md) §4.4), not from a per-account counter in the gate.
3. **Domain separation** — a distinct EIP-712 domain per operation class (settlement vs session
   vs admin): a signature over one class is structurally invalid for another. **Implemented** for
   settlement vouchers: `Settlement.voucherDigest()` hashes the `Voucher(...)` typehash under the
   `StarsVPN-Settlement` domain and passes only that typed digest to the gate.
4. **Classical/PQ separation** — classical and PQ authorization domains never overlap; a classical
   signature is never valid in a PQ-required path and vice versa. Deferred to precompile activation
   (no PQ path exists yet).

### 4.4 What changes when the ML-DSA precompile ships

**Verification-path swap only.** The Quill Verifier's answering path moves from the disabled stub
to the official precompile router ([../quill/architecture.md](../quill/architecture.md) §4.2) via
a governance-approved, timelocked activation after the upstream checklist completes on an
isolated network ([../quill/mldsa-precompile.md](../quill/mldsa-precompile.md) §4.1). Signatures,
hashes, operation flows, events, and consumer contracts are unchanged: a smart account that
already authorized settlement claims via ERC-1271 keeps doing so, now backed by ML-DSA under the
hood; PQ-required configurations begin to accept ML-DSA-backed validity answers. Activation is a
configuration event coordinated with a network upgrade — never automatic, never unaudited.

### 4.5 Gas discipline

Smart-account verification is amortized where it is used: once per settlement claim, once per
session authorization, once per admin action — never per voucher, never per packet
([../quill/architecture.md](../quill/architecture.md) §4.3). ML-DSA signature/key sizes are
kilobyte-scale, so all gas numbers are recorded from measured runs on the pinned official release,
never estimated as fact.

## 5. Dependencies

EIP-1271 semantics; Safe-compatible accounts and Quill Verifiers as owners
([../quill/safe-integration.md](../quill/safe-integration.md)); the official ML-DSA precompile
(upstream) for the PQ answering path; EIP-712 typed-data hashing in all consumers.

## 6. Security assumptions

The gate never re-derives or reinterprets the digest it is handed; magic-value comparison is
bytes4-exact; no signature is accepted across domains, accounts, nonces, or chains; the adapter
adds no cryptography of its own anywhere in the path.

## 7. Limitations

Until the precompile ships, only the classical EOA path and the ERC-1271 magic-value path (any
conforming smart account, such as a Safe) can actually execute, and no production deployment exists
to exercise either outside the unit suite. ML-DSA verification gas, formats, and parameter-set
support are unknown until the official release — all such numbers are upstream facts to be
measured, not designed.

## 8. Test requirements

Magic-value exactness; valid/invalid flows per operation class; EOA/contract-account routing;
PQ-required rejection of classical signatures; replay across chains, nonces, and domains;
adapter conformance before and after activation rehearsal on isolated devnets
([../quill/testing.md](../quill/testing.md),
[../testing/contract-testing.md](../testing/contract-testing.md)).

## 9. Implementation status

**PARTIALLY IMPLEMENTED (unaudited)** — the `ERC1271Adapter` is implemented at skeleton depth in
`contracts/src/quill/ERC1271Adapter.sol` with a dedicated 14-test unit suite
(`contracts/test/ERC1271Adapter.t.sol`: EOA-path vectors, exact magic-value acceptance/rejection on
the contract path, reverting and static-violating accounts, digest non-rehashing, and a smart-account
client settling through Settlement), and it is wired into every settlement signature verification.
**NOT IMPLEMENTED:** the authorization-provenance event (the adapter emits nothing), per-account
adapter nonces, PQ-required configurations, and the admin/verifier-registration acceptance rows
(§4.1). Nothing is deployed or audited, and the PQ answering path stays an **UPSTREAM DEPENDENCY**
(official ML-DSA precompile, ava-labs/libevm PR #329): until it ships, no StarsVPN surface claims
ML-DSA account verification is active.

## 10. Related documents

- [settlement.md](settlement.md) · [escrow.md](escrow.md) · [governance.md](governance.md) ·
  [treasury.md](treasury.md) · [security.md](security.md)
- [../quill/erc1271.md](../quill/erc1271.md) · [../quill/architecture.md](../quill/architecture.md) ·
  [../quill/mldsa-precompile.md](../quill/mldsa-precompile.md) ·
  [../quill/quill-verifier.md](../quill/quill-verifier.md) ·
  [../quill/safe-integration.md](../quill/safe-integration.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) ·
  [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) ·
  [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md) ·
  [../adr/0018-cryptographic-agility.md](../adr/0018-cryptographic-agility.md)

## 11. References

- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
- EIP-712 — https://eips.ethereum.org/EIPS/eip-712
- EIP-191 — https://eips.ethereum.org/EIPS/eip-191
- Quill — https://www.avalanche.com/quill
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- Safe — https://safe.global
