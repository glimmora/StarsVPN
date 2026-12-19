# The Quill Wallet Experience — Post-Quantum Accounts for Users

**Status:** PROPOSED (PQ account tier: UPSTREAM DEPENDENCY) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §3 · **Decisions:** [ADR-0007](../adr/0007-quill-integration.md), [ADR-0009](../adr/0009-pq-wallet-migration.md)

## 1. Purpose

Specify what a **Quill-compatible account** means for a StarsVPN user — in user-visible terms:
ML-DSA keys, ERC-1271 authorization, the tier label it earns — and the key ceremonies a client
must support: generation, backup, recovery, rotation, and device migration. This file is the
client-side companion to the Quill corpus and states the honesty constraints that gate the
post-quantum wallet experience.

## 2. Scope

User experience and key-ceremony support in the clients. Key cryptography and lifecycle rules are
[../quill/quill-keys.md](../quill/quill-keys.md); the account architecture is
[../quill/architecture.md](../quill/architecture.md) and [../quill/smart-account.md](../quill/smart-account.md);
migration mechanics are [../quill/wallet-migration.md](../quill/wallet-migration.md); the wallet
integration surface is [wallet-integration.md](wallet-integration.md).

## 3. Background & research

Quill is Avalanche's post-quantum smart-account architecture: **ML-DSA (FIPS 204)** keys, an
on-chain **Quill Verifier** binding an address to its key, **ERC-1271** signature validation, and
**Safe** smart-account integration. Status: **UPSTREAM DEPENDENCY** — on-chain ML-DSA
verification waits for an official Subnet-EVM/libevm release (research: ava-labs/libevm PR #329);
StarsVPN builds upgrade-ready ERC-1271 adapters and honest labels, never an unaudited
experimental fork ([SPEC-CANON.md](../../SPEC-CANON.md) §3). ML-DSA-65 artifacts are an order of
magnitude larger than ECDSA's (≈2 KB public keys, ≈3.3 KB signatures), which shapes every
ceremony below ([../quill/quill-keys.md](../quill/quill-keys.md) §3).

## 4. Design

### 4.1 What "Quill-compatible" means for a user

| Element | Plain-language meaning |
|---|---|
| ML-DSA key (Quill Key) | your account is authorized by a post-quantum signature key, not by a classical ECDSA key that a future quantum computer could forge |
| Quill Verifier | a contract that binds your account address to your key — the account *is* the smart account, not a seed phrase |
| ERC-1271 validation | any StarsVPN surface verifies your signature by asking the account contract, so PQ authorization works with normal EVM tooling |
| Safe integration | the PQ owner can sit inside a Safe with multisig and recovery, not a raw single key |
| Tier label | the account displays **POST-QUANTUM SMART ACCOUNT** — the only label that ever carries PQ wording ([../quill/smart-account.md](../quill/smart-account.md) §4.1) |

Honest consequence: signatures are kilobytes-scale and verification cost is an upstream property
not yet published; where costs are unknown, clients state unknowns rather than estimates.

### 4.2 Key ceremonies (client support)

- **Generation:** audited FIPS 204 libraries only; entropy from platform CSPRNG/hardware RNG;
  the seed is never user-chosen, never logged ([../quill/quill-keys.md](../quill/quill-keys.md) §4.2).
  On mobile the ceremony runs in the wallet context, with the wrapping approach of
  [ios.md](ios.md) §4.3 / [android.md](android.md) §4.7 (the Secure Enclave cannot hold ML-DSA
  keys natively — clients wrap them with Enclave/StrongBox-protected keys instead).
- **Backup:** encrypted export under a user passphrase stretched with a reviewed memory-hard KDF
  (candidate); optional split custody of the encrypted backup via reviewed tooling (candidate).
  Backups never leave the device unencrypted ([../quill/quill-keys.md](../quill/quill-keys.md) §4.4).
- **Recovery:** account-level recovery through Safe recovery owner sets — social recovery or
  assisted recovery modules (candidate options, audited modules only); recovery never depends on
  a StarsVPN operator ([../quill/recovery.md](../quill/recovery.md)).
- **Rotation:** never edits a deployed verifier (immutable binding). The authorized path is:
  deploy a new verifier bound to the new key → swap the account's owner reference through the
  account's own timelocked authorization → deprecate the old verifier after a notice window
  (candidate duration) ([../quill/quill-keys.md](../quill/quill-keys.md) §4.5).
- **Device migration:** import the encrypted backup, or generate a fresh key and follow the
  rotation path — always with an authorization from the existing key or the recovery quorum;
  never an unauthenticated takeover ([../quill/quill-keys.md](../quill/quill-keys.md) §4.7).

### 4.3 Migration from classical accounts

The supported flow is user-authorized and tooling-assisted ([../quill/wallet-migration.md](../quill/wallet-migration.md)):
review what will be preserved (STV balances, stakes, escrow positions, rewards, governance
eligibility, permissions) → deploy/receive a Safe-compatible account → add a PQ owner once
upstream is active → authorize **each** movement individually → migration-aware contracts
re-assign eligibility. No automatic conversion, no sweep, no custody: inaction keeps the
CLASSICAL tier and keeps assets. Clients keep the CLASSICAL label visible after migration for
the drained account ([ADR-0009](../adr/0009-pq-wallet-migration.md)).

### 4.4 Status honesty in the UX

1. Until the official precompile activates, no client renders a `POST-QUANTUM SMART ACCOUNT`
   tier anywhere; the surface shows the honest migration-pending state
   ([../quill/smart-account.md](../quill/smart-account.md) §4.3).
2. CLASSICAL always carries the "quantum-vulnerable" wording; HYBRID is labeled as classical
   plus a PQ authorization policy; no PQ badge derives from an EVM address
   ([wallet-integration.md](wallet-integration.md) §4.3).
3. Clients never claim ML-DSA precompile activation dates; upstream tracking is
   [../quill/upstream-compatibility.md](../quill/upstream-compatibility.md).
4. A drained-but-unmigrated old account stays CLASSICAL — tier follows authorization structure,
   not migration history.

## 5. Dependencies

Upstream ML-DSA precompile (official Subnet-EVM/libevm release — ava-labs/libevm PR #329);
audited FIPS 204 libraries; Safe deployment tooling and recovery modules; the ERC-1271 adapter
set ([../quill/erc1271.md](../quill/erc1271.md)); platform secure storage
([android.md](android.md) §4.7, [ios.md](ios.md) §4.3, [windows.md](windows.md) §4.1,
[linux.md](linux.md) §4.5).

## 6. Security assumptions

Generation/storage/backup rules of [../quill/quill-keys.md](../quill/quill-keys.md) hold; the
account layer's authorization cannot be bypassed; replay protection binds every authorization
to (chain ID 42661 candidate, target contract, account nonce, authorization-type domain
separator) ([../quill/wallet-migration.md](../quill/wallet-migration.md) §4.4).

## 7. Limitations

Nothing exists: no PQ account can be created, held, or migrated to on any production StarsVPN
network today. Ceremony copy and flows are design-level; exact library, backup format, KDF, and
recovery parameters are open questions with candidate answers resolved at implementation time
([../quill/quill-keys.md](../quill/quill-keys.md) §7).

## 8. Test requirements

Ceremony conformance ([../quill/testing.md](../quill/testing.md): generation validity, storage
isolation, rotation-through-authorization-only, device-migration negatives); tier-display
suites and the no-PQ-badge negative test (QT-14); migration preservation/replay suites (QT-15,
QT-16, QT-17) run against devnet and Fuji before any mainnet migration claim.

## 9. Implementation status

**PROPOSED** — the client-side PQ wallet experience is designed only; no code exists. The PQ
account tier itself is **UPSTREAM DEPENDENCY** on the official ML-DSA precompile and cannot be
honestly offered before that release ships ([SPEC-CANON.md](../../SPEC-CANON.md) §3).

## 10. Related documents

- [overview.md](overview.md) · [wallet-integration.md](wallet-integration.md) · [android.md](android.md) · [ios.md](ios.md) · [windows.md](windows.md) · [linux.md](linux.md)
- [../quill/quill-keys.md](../quill/quill-keys.md) · [../quill/smart-account.md](../quill/smart-account.md) ·
  [../quill/wallet-migration.md](../quill/wallet-migration.md) · [../quill/erc1271.md](../quill/erc1271.md) ·
  [../quill/recovery.md](../quill/recovery.md) · [../quill/upstream-compatibility.md](../quill/upstream-compatibility.md)
- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) ·
  [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) ·
  [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)

## 11. References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
- EIP-1271 — https://eips.ethereum.org/EIPS/eip-1271
- Safe — https://safe.global
