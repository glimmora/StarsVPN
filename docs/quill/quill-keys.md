# Quill Keys — ML-DSA Key Lifecycle

**Status:** UPSTREAM DEPENDENCY · **Decision:** [ADR-0007](../adr/0007-quill-integration.md) · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §3, §5

## 1. Purpose

Specify the lifecycle of Quill Keys — the ML-DSA (FIPS 204) key pairs that authorize post-quantum smart accounts: generation, storage, backup, use, rotation, revocation, device migration, and multisig recovery.

## 2. Scope

Wallet/account keys only. Node identity keys (also ML-DSA-65) are a separate domain with separate storage and rotation rules ([../cryptography/key-management.md](../cryptography/key-management.md)); validator and provider operational keys are out of scope here.

## 3. Background & research

FIPS 204 defines ML-DSA in three parameter sets (44/65/87). StarsVPN's primary candidate for account keys is **ML-DSA-65**, matching the node-identity selection ([../../SPEC-CANON.md](../../SPEC-CANON.md) §5); the final set is whatever the official precompile supports and governance pins at activation. ML-DSA keys are generated from a 32-byte seed with an approved expansion process. Key material, public keys (≈2 KB for ML-DSA-65), and signatures (≈3.3 KB) are an order of magnitude larger than ECDSA's, which shapes storage, backup, and UX throughout this file. The master spec requires the full lifecycle ([../SPEC.md](../SPEC.md) §7.1) and forbids plaintext private-key storage or logging absolutely.

## 4. Design

### 4.1 Lifecycle

```mermaid
flowchart LR
    G["Generate - audited library, secure entropy"] --> ST["Store - hardware-backed where supported, encrypted otherwise"]
    ST --> B["Backup - encrypted export, split custody candidate"]
    ST --> U["Use - sign domain-separated hashes only"]
    U --> RT["Rotate - account-authorized, timelocked"]
    RT --> RV["Revoke - old key stops being accepted"]
    ST --> MG["Device migration - explicit re-binding"]
    RT --> RC["Recover - multisig or social recovery"]
```

### 4.2 Generation

- **Audited libraries only.** Never hand-rolled cryptography ([../../SPEC-CANON.md](../../SPEC-CANON.md) §5); the concrete library is chosen at implementation time from maintained, reviewed FIPS 204 implementations.
- **Secure entropy.** Generation draws from the platform CSPRNG or a hardware RNG; the seed is never user-chosen, never derived from weak sources, never logged.
- **Parameter set.** ML-DSA-65 (candidate); confirmed against official precompile support at activation.

### 4.3 Storage

- **Hardware-backed where supported:** secure enclaves and hardware security modules hold the seed; signing occurs inside the hardware boundary where available.
- **Software fallback:** OS keychain/keystore with at-rest encryption and OS-level access control.
- **Absolute prohibitions:** never plaintext in application databases; never in logs, analytics, crash reports, or anything reachable from public RPC ([../SPEC.md](../SPEC.md) §7.1); keys always isolated from public infrastructure ([../../SPEC-CANON.md](../../SPEC-CANON.md) §10).

### 4.4 Backup

Encrypted export under a user-held passphrase stretched with a reviewed KDF (candidate: memory-hard KDF); optional splitting of the encrypted backup across custodians using reviewed tooling only (candidate option). Backups never leave the device unencrypted, and no backup format is standardized by StarsVPN before wallet implementations exist.

### 4.5 Rotation — through account authorization, never silent replacement

Rotation never edits a deployed verifier: its binding is immutable ([quill-verifier.md](quill-verifier.md)). The authorized path is: deploy a **new** verifier bound to the **new** key, then swap the account's owner/verifier reference through the account's own authorization machinery (Safe owner change, timelocked — [recovery.md](recovery.md)). The old verifier is then deprecated and consumer policy stops accepting it after a notice window (candidate duration).

### 4.6 Revocation

Revocation is the complement of rotation: an authorized decision that the old key must stop being accepted. It is enforced at the account layer (owner swap plus policy); it cannot be enforced inside an immutable verifier — which is exactly why binding changes happen at account level and never inside verifiers.

### 4.7 Device migration

A new device either imports the encrypted backup or generates a fresh key and follows the rotation path (explicit re-binding). Migration always requires an authorization from the existing key or the recovery quorum — never an unauthenticated takeover.

### 4.8 Multisig recovery

High-value accounts hold their PQ owner inside a Safe with a recovery owner set and timelocked recovery actions ([recovery.md](recovery.md)); individual users choose between assisted recovery and social recovery (candidate options, audited modules only).

## 5. Dependencies

Maintained FIPS 204 implementations; platform secure-storage APIs; the account layer (Safe + verifier-swap machinery); the upstream precompile for any on-chain validation of these keys.

## 6. Security assumptions

The generation library's entropy handling and constant-time behavior are correct (inherited assumption, tracked with dependency updates); platform secure storage resists the local adversary model; the account layer's authorization cannot be bypassed.

## 7. Limitations

Key handling is client-side and depends on wallet implementations that do not exist yet in StarsVPN. Open questions with candidate answers: exact library, backup format, KDF choice, and recovery parameters — all resolved at implementation time. Until the precompile ships, these keys cannot authorize anything on any production StarsVPN network.

## 8. Test requirements

Key-generation validity and cross-library consistency; storage isolation (no key material in logs or dumps); rotation through authorization only; revocation acceptance windows; device-migration negative tests ([testing.md](testing.md) QT-1, QT-9, QT-10).

## 9. Implementation status

**UPSTREAM DEPENDENCY** — the lifecycle design is complete at design level ([ADR-0007](../adr/0007-quill-integration.md), [../SPEC.md](../SPEC.md) §7.1); no key-management code, wallet integration, or recovery module exists. On-chain use of these keys additionally waits for the official ML-DSA precompile.

## 10. Related documents

- [overview.md](overview.md) · [architecture.md](architecture.md) · [quill-verifier.md](quill-verifier.md) · [recovery.md](recovery.md) · [smart-account.md](smart-account.md)
- [../cryptography/ml-dsa.md](../cryptography/ml-dsa.md) · [../cryptography/key-management.md](../cryptography/key-management.md) · [../clients/quill-wallet.md](../clients/quill-wallet.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md)

## 11. References

- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
