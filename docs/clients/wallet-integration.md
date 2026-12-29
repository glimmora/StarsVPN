# Wallet Integration — EVM Wallets, Chain Add, Tiers, and Transaction Monitoring

**Status:** PROPOSED (PQ account tier: UPSTREAM DEPENDENCY) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §2, §3 · **Decisions:** [ADR-0008](../adr/0008-evm-wallet-compatibility.md), [ADR-0009](../adr/0009-pq-wallet-migration.md)

## 1. Purpose

Specify how StarsVPN clients integrate EVM wallets on the StarsVPN L1: chain addition and chain-ID
validation, wallet classes (MetaMask, standard EVM wallets, WalletConnect where applicable, Safe +
ERC-1271 smart accounts), STV balance and gas estimation, transaction status and event monitoring,
and the mandatory account-tier display rules with their honesty constraints.

## 2. Scope

Wallet-facing client behavior shared by all four platforms. Tier semantics are
[../quill/smart-account.md](../quill/smart-account.md); migration is
[../quill/wallet-migration.md](../quill/wallet-migration.md); the post-quantum account experience
is [quill-wallet.md](quill-wallet.md). Chain/RPC parameters are defined by
[../blockchain/rpc.md](../blockchain/rpc.md) §4.5; contract ABIs are the shared set of
`docs/contracts/` (one ABI set across platforms, [SPEC-CANON.md](../../SPEC-CANON.md) §9).

## 3. Background & research

Master spec §29 requires support for MetaMask, WalletConnect-compatible wallets, standard EVM
wallets, Quill-compatible smart accounts, Safe, and ERC-1271 — with chain add, chain-ID
validation, RPC configuration, STV balance, gas estimation, signing, contract interaction,
transaction status, event monitoring, and always-visible tier labels. ADR-0008 adds the honesty
rule that makes this file non-trivial: a plain EVM address is an ECDSA key and stays
quantum-vulnerable; the PQ badge may never derive from address format. EIP-3085
(`wallet_addEthereumChain`) is the standard chain-add flow for injected wallets; EIP-1193 is the
standard provider interface; ERC-1271 is the smart-account signature validation standard.

## 4. Design

### 4.1 Chain add parameters (candidate until genesis-final)

| Field | Value | Status |
|---|---|---|
| Chain name | StarsVPN | fixed |
| Chain ID | `42661` (`0xa6a5`) | **candidate** — finalized in genesis before any public deployment ([../blockchain/genesis.md](../blockchain/genesis.md)) |
| Native currency | StarsVPN / **STV**, 18 decimals | fixed |
| RPC URL | from the deployment artifacts of the live environment | defined at deployment — never guessed in advance ([../blockchain/rpc.md](../blockchain/rpc.md) §4.2) |
| Block explorer URL | from the deployment artifacts | defined at deployment |

Clients request `wallet_addEthereumChain` with these fields. **Chain-ID validation is mandatory
before any transaction:** after connecting, the client reads `eth_chainId` from the wallet's
RPC and refuses to interact on mismatch (shared error `CHAIN_ID_MISMATCH`,
[client-protocol.md](client-protocol.md) §4.7) — preventing a misconfigured wallet from silently
signing against a different chain.

### 4.2 Wallet classes and where they apply

| Class | Mechanism | Platforms |
|---|---|---|
| MetaMask | mobile deep links / WalletConnect; injected EIP-1193 where an embedded web surface exists | all, per platform capabilities |
| Standard EVM wallets | EIP-1193-compatible providers; local signer tooling on desktop | all |
| WalletConnect | WalletConnect pairing sessions ("where applicable": where a companion wallet app exists) | Android, iOS, desktop |
| Safe + ERC-1271 smart accounts | client submits typed data; account validates via `isValidSignature` (ERC-1271) | all |

Wallets sign; the clients never take custody of CLASSICAL keys
([android.md](android.md) §4.7). Desktop headless hosts may use local signer tooling
([linux.md](linux.md) §4.5).

### 4.3 Tier display rules (mandatory, identical copy across platforms)

1. Every user-facing wallet surface displays the computed tier: **CLASSICAL** (labeled
   "quantum-vulnerable"), **HYBRID**, or **POST-QUANTUM SMART ACCOUNT** — computed from actual
   on-chain authorization structure, never from address format
   ([../quill/smart-account.md](../quill/smart-account.md) §4.2).
2. **Never a PQ badge for a plain EVM address** ([SPEC-CANON.md](../../SPEC-CANON.md) §3). A
   dedicated negative test (no code path renders a PQ badge for an EOA) is a release gate
   ([../quill/testing.md](../quill/testing.md) QT-14).
3. Until the official ML-DSA precompile activates, no account can honestly hold the
   POST-QUANTUM SMART ACCOUNT tier on any StarsVPN network; surfaces display the honest
   migration-pending state instead ([../quill/wallet-migration.md](../quill/wallet-migration.md)).
4. Adding the StarsVPN chain to a classical wallet does not change its tier — the label follows
   the account, not the network ([../blockchain/rpc.md](../blockchain/rpc.md) §4.5).
5. Tiers change only by the owner's explicit action; the network never re-labels an account
   silently ([../quill/wallet-migration.md](../quill/wallet-migration.md) §4.2).

### 4.4 Payment interaction (STV)

Session authorization follows the settlement flow — quote → wallet authorization → escrow lock
→ circuit ([../architecture/settlement-plane.md](../architecture/settlement-plane.md) §4.1):
the client builds the escrow-lock transaction, the wallet signs it by tier (ECDSA today;
ERC-1271 adapter for smart accounts, upgrade-ready and gated on the Quill precompile), and the
client monitors the escrow lock event to start circuit setup with the **quote hash + escrow id**
session binding ([client-protocol.md](client-protocol.md) §4.5).

### 4.5 Balance and gas estimation

- **STV balance:** native-coin reads via `eth_getBalance` (STV is native gas, not an ERC-20 —
  no token contract is read); displayed with the 18-decimal scale.
- **Gas estimation:** `eth_estimateGas` per transaction with a candidate safety margin set at
  implementation time; fees are STV-denominated per the Subnet-EVM fee configuration
  ([../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md)).
- **Honesty:** the client displays estimates as estimates; it never forecasts final gas cost.

### 4.6 Transaction status and event monitoring

- Submission via `eth_sendRawTransaction`; status via `eth_getTransactionReceipt` with
  reorg-aware confirmation policy (candidate depth).
- Event monitoring via logs (polling or subscription per platform capability) for the events the
  UX depends on: escrow lock, settlement batch, refund — event names and ABIs are candidates
  from the shared ABI set in `docs/contracts/` ([../contracts/escrow.md](../contracts/escrow.md),
  [../contracts/settlement.md](../contracts/settlement.md)), finalized with the contracts.
- Failures surface shared-registry codes (e.g., `ESCROW_LOCK_FAILED`, `INSUFFICIENT_STV`,
  [client-protocol.md](client-protocol.md) §4.7) identically on all platforms.

## 5. Dependencies

Live RPC endpoints (deployment artifacts); the shared ABI set; wallet-side support for
EIP-3085/EIP-1193/WalletConnect/ERC-1271; Safe accounts for the smart-account path; the upstream
ML-DSA precompile for the POST-QUANTUM tier.

## 6. Security assumptions

Wallets are trusted for key custody and signature requests; RPC responses are authenticated by
chain-ID checks and used read-only except for transactions the user signed; tier computation
re-reads on-chain state and never caches across authorization-structure changes
([../quill/smart-account.md](../quill/smart-account.md) §6).

## 7. Limitations

No StarsVPN network or wallet integration exists anywhere yet; the PQ tier is blocked upstream
(ava-labs/libevm PR #329); wallet ecosystem support for a new chain varies and can only be
verified by the recorded drills of [../blockchain/rpc.md](../blockchain/rpc.md) §8
(MetaMask-class add-chain flow plus at least two additional standard wallets).

## 8. Test requirements

Chain add and `eth_chainId` validation drills (mismatch refused); tier-classification suites
(EOA → CLASSICAL with quantum-vulnerable label; PQ-owner Safe → POST-QUANTUM once active; mixed
→ HYBRID); the no-PQ-badge negative test (QT-14); balance/estimation display correctness;
receipt/event monitoring including reorg handling; error-code parity across platforms
([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/vpn-testing.md](../testing/vpn-testing.md)).

## 9. Implementation status

**PROPOSED** — no client wallet code exists. The `POST-QUANTUM SMART ACCOUNT` tier is
**UPSTREAM DEPENDENCY** on the official ML-DSA precompile; `CLASSICAL` and the tier-labeling
machinery are design-canonical per [ADR-0008](../adr/0008-evm-wallet-compatibility.md).

## 10. Related documents

- [overview.md](overview.md) · [quill-wallet.md](quill-wallet.md) · [client-protocol.md](client-protocol.md) · [tunnel-management.md](tunnel-management.md)
- [../quill/smart-account.md](../quill/smart-account.md) · [../quill/erc1271.md](../quill/erc1271.md) ·
  [../quill/safe-integration.md](../quill/safe-integration.md) · [../quill/wallet-migration.md](../quill/wallet-migration.md)
- [../blockchain/rpc.md](../blockchain/rpc.md) · [../blockchain/gas-and-fees.md](../blockchain/gas-and-fees.md) ·
  [../contracts/escrow.md](../contracts/escrow.md) · [../contracts/settlement.md](../contracts/settlement.md)
- [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) ·
  [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md) ·
  [../SPEC.md](../SPEC.md) §29

## 11. References

- EIP-3085 (`wallet_addEthereumChain`) — https://eips.ethereum.org/EIPS/eip-3085
- EIP-1193 (provider interface) — https://eips.ethereum.org/EIPS/eip-1193
- EIP-1271 (smart-account signature validation) — https://eips.ethereum.org/EIPS/eip-1271
- Safe — https://safe.global
- WalletConnect — https://walletconnect.network/
- MetaMask docs — https://docs.metamask.io/
- Quill (PQ tier context) — https://www.avalanche.com/quill
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
