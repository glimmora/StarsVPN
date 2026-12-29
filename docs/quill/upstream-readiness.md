# Quill Upstream Readiness — What Has Shipped, What Has Not, What Flips the Label

**Status:** research (**PROPOSED** per [SPEC-CANON.md](../../SPEC-CANON.md) §0). The feature tracked here — Quill smart accounts — remains **UPSTREAM DEPENDENCY**. **Research date:** 2026-12-20; every fact below was read from a live page on that date. **Decision:** [ADR-0007](../adr/0007-quill-integration.md). It changes no policy in [mldsa-precompile.md](mldsa-precompile.md) §4 or [upstream-compatibility.md](upstream-compatibility.md) §4.3.

## 1. Status and scope

Scope is the smart-account path only: the ML-DSA precompile, the Quill Verifier, and their release pairing.

**Bottom line:** the precompile has **not** shipped in any official Subnet-EVM, libevm, or AvalancheGo release. It exists as an open, unmerged draft pull request plus a newer research branch. Avalanche's 2026-12-07 post calls it a working proof of concept [S19], and Quill runs publicly only on a dedicated Avalanche testnet L1 [S18].

## 2. What upstream must ship

1. **The precompile** — a consensus-deterministic ML-DSA verifier at a fixed address, with a gas schedule, parameter sets, input encoding, and activation mechanism stated in official release notes ([mldsa-precompile.md](mldsa-precompile.md) §4.1 items 1–8).
2. **The Quill Verifier** — the immutable ERC-1271 contract binding one address to one ML-DSA public key, in a form StarsVPN can pin byte-for-byte ([quill-verifier.md](quill-verifier.md) §4.3).
3. **A release pairing** — a Subnet-EVM release and its paired AvalancheGo version whose `go.mod` pins a libevm commit containing the precompile. StarsVPN runs Subnet-EVM unmodified ([../blockchain/subnet-evm.md](../blockchain/subnet-evm.md) §4.1).
4. **An independent audit** — Avalanche says the implementation "is ready for external security auditing" [S18] and is "scheduled for independent audit in early 2027" [S5].

## 3. Current upstream state (2026-12-20)

| Component | Status | Evidence |
|---|---|---|
| ML-DSA precompile PR — ava-labs/libevm #329 | **Open, Draft, not merged.** Label "Status: 🔴 DO NOT MERGE". Opened 2026-12-05, updated 2026-12-16; targets `arr4n/precompilegen`, not `main`; a self-described proof-of-concept with gas benchmarking unfinished. | [S1] |
| Successor design — branch `arr4n/mldsa-precompile-pk-coupled-erc1271`, package `x/evmpqsig` | **Research branch with no PR to `main`.** The #329 author says it "will almost certainly supersede" #329. Latest commits 2026-12-19 (FIPS 140 build guard; experimental SLH-DSA precompile). README: "Gas pricing is preliminary and the precompile address is yet to be determined." | [S2], [S3] |
| libevm `main` | **No ML-DSA code**; the repository root has no `x/` directory. | [S6] |
| Cross-implementation vectors — libevm #335 | **Merged 2026-12-14 into the feature branch, not `main`**; adds ML-DSA-65 vectors from `@noble/post-quantum` 0.7.1. | [S4] |
| Quill Verifier reference implementation | **Only on the feature branch** (`x/evmpqsig/quill`, including a `lean/` proof directory). No `ava-labs/quill` repository exists (organisation search returns 0 results); avalanche.com/quill links its "Quill Key and Verifier contracts" to this branch. | [S20], [S7], [S5] |
| Subnet-EVM release | **v0.8.0 "Granite"** (2025-11-05) is the latest GitHub Release, plugin version 44, "compatible with AvalancheGo version v1.14.0". Release notes v0.7.0–v0.8.0 never mention ML-DSA or Quill; `master` has no ML-DSA precompile directory; newest tag `v0.8.1-db-metrics-fix` (2025-11-06) is not a Release. `go.mod` at v0.8.0 and on `master` pins `libevm v1.13.15-0.20251016142715-1bccf4f2ddb2`, a commit from 2025-10-16. | [S8], [S9], [S10], [S13], [S11], [S12] |
| AvalancheGo release | **v1.15.4 "Helicon.4"** (2026-12-08), plugin version 47, compatible with v1.15.2–v1.15.3; ships a `subnet-evm-linux-amd64-v1.15.4.tar.gz` asset. Release notes mention no ML-DSA or Quill. | [S14] |
| Quill public status | "Live demo on Testnet available now"; "Mainnet launch in Q1 (pending audit)"; L1 operators may "trial deployment on their own testnet L1" but are told to "strongly" wait for the audit. | [S5] |
| Ethereum-side standard | EIP-8051 "Precompile for ML-DSA signature verification" is **Draft** (created 2025-10-15; ML-DSA-65 and -87 only). | [S15] |
| Solidity ML-DSA verifiers | Third-party only. skalenetwork/mldsa-solidity: "Unaudited. This is new cryptographic code." At 32-byte messages ML-DSA-65 costs 3.68M gas (key precomputed) or 9.15M (full computation). PR #329 calls the Fireblocks Solidity verifier "yet to be audited" (its page returned HTTP 403; not cited). | [S16], [S21], [S1] |
| Safe ERC-1271 guidance | Safe documents "Contract signature (EIP-1271)", type 0, carrying the verifier address. The upstream README notes Safe v1.5.0 calls `isValidSignature(bytes32,bytes)`, while v1.3.0 and v1.4.1 call the legacy `(bytes,bytes)` form, "which is not (yet) supported" by a Quill Verifier. | [S17], [S3] |

## 4. What is deliverable today without upstream

- **ERC-1271 adapter seam — deliverable (PROPOSED).** [`ERC1271Adapter.sol`](../../contracts/src/quill/ERC1271Adapter.sol) routes EOAs through `ecrecover` and contract accounts through `isValidSignature` with an exact `0x1626ba7e` check. Both paths run on Subnet-EVM v0.8.0 or later without any precompile; the seam is undeployed and unaudited.
- **CLASSICAL tier — deliverable.** An EOA, or a smart account whose owners sign with ECDSA, authorizes today and carries the mandatory "quantum-vulnerable" label ([smart-account.md](smart-account.md) §4.1).
- **HYBRID tier — not deliverable as defined.** The tier is computed from on-chain authorization structure ([smart-account.md](smart-account.md) §4.2), and no on-chain ML-DSA verification exists. The two workarounds fail for specific reasons:
  - *ML-DSA held off-chain:* a backend verifies an ML-DSA signature and an ECDSA key then submits the transaction; the L1 never sees ML-DSA, so the quantum-vulnerable key stays the only on-chain authority. That is an application-layer attestation, not the HYBRID tier, and must not be labelled as such.
  - *User-space (Solidity) verifier:* implementations exist but are unaudited (§3), cost millions of gas per verification, and are barred from production and public networks by [SPEC-CANON.md](../../SPEC-CANON.md) §3 and [mldsa-precompile.md](mldsa-precompile.md) §4.2. Lifting that bar needs an accepted ADR and an audited implementation; neither exists.
- **Isolated-devnet rehearsal — allowed as EXPERIMENTAL.** A private devnet built from the pinned upstream research branch is permitted ([mldsa-precompile.md](mldsa-precompile.md) §4.2); it is never public and never changes a label.

## 5. What is blocked and why

- **POST-QUANTUM SMART ACCOUNT tier — BLOCKED (UPSTREAM DEPENDENCY).** Without the precompile a Quill Verifier fails closed — the upstream README says "calling an address without the precompile fails closed" — so such an owner could never approve anything.
- **HYBRID tier — blocked** (§4).
- **PQ-required policies and migration to a PQ destination account — blocked**, as [erc1271.md](erc1271.md) §4.3 and [wallet-migration.md](wallet-migration.md) §7 already state.
- **Precompile address and gas figures (QT-12)** — unknown until a release states them; upstream marks both as unsettled [S3].

## 6. Migration trigger — BLOCKED to IMPLEMENTED

The label flips only when **all** of these hold:

1. An official Subnet-EVM release (or AvalancheGo-bundled Subnet-EVM binary, whichever the official L1 documentation designates) pins a libevm commit containing the precompile, with release notes stating address, gas schedule, parameter sets, input format, and activation — completing [mldsa-precompile.md](mldsa-precompile.md) §4.1 against that exact version.
2. An independent audit of the Quill Verifier and precompile is published.
3. The StarsVPN release pipeline ([upstream-compatibility.md](upstream-compatibility.md) §4.2) has run on that release through governance approval.

**Not triggers:** PR #329 or its successor merging into any branch; Avalanche's testnet L1 going live; the C-Chain activating the precompile — StarsVPN is a separate L1 and needs its own upgrade.

Changes the flip implies:

- `contracts/src/quill/ERC1271Adapter.sol` — the consumer seam (`ISignatureGate.verify`) does not change; what answers the contract path does: a Quill Verifier deployed via the upstream `quill.InitCode()` + CREATE2 flow at the pinned precompile address, behind a versioned interface per [ADR-0018](../adr/0018-cryptographic-agility.md). The NatSpec "UPSTREAM DEPENDENCY" block is rewritten to cite the pinned release.
- `docs/quill/mldsa-precompile.md` — §3 status, the §4.1 checklist (filled from release notes), and §9 move to IMPLEMENTED or PARTIALLY IMPLEMENTED.
- Wallet tier labels — [smart-account.md](smart-account.md) §4.3 item 4 (the migration-pending state) gives way to the enabled PQ tier; [erc1271.md](erc1271.md) §4.3, [wallet-migration.md](wallet-migration.md) §7 and §9, [../blockchain/subnet-evm.md](../blockchain/subnet-evm.md) §4.3, `README.md`, and [SPEC-CANON.md](../../SPEC-CANON.md) §3 are updated together, the canon by ADR.

## 7. Test plan for the flip

Run the [testing.md](testing.md) matrix on an isolated devnet built from the pinned release, then on Fuji:

- **QT-13** — compatibility suite; precompile address, input layout, and gas match the release notes exactly.
- **QT-2, QT-3** — verifier bytecode equals the pinned `quill.InitCode()` output; the CREATE2 address recomputes from public key and context.
- **QT-4–QT-6** — valid, tampered, and wrong-key signatures, including upstream zero-`t1` key rejection and the `@noble/post-quantum` vectors from PR #335.
- **QT-12** — gas per parameter set (44/65/87) measured and recorded.
- **QT-7, QT-11, QT-16, QT-17** — ERC-1271 flows per operation class; cross-chain replay (one key gives the same verifier address on every chain, so chain-ID binding is the caller's job); classical signatures rejected in PQ-required paths.
- **QT-8** — Quill Verifier as a Safe owner where `isValidSignature(bytes32,bytes)` is called; a negative test proves the legacy `(bytes,bytes)` form is rejected.
- **QT-14** — labels flip only after the above pass; the no-PQ-badge-for-an-EOA negative test still passes.
- **Determinism and fail-closed** — identical results across nodes; a call to an address without the precompile yields no approval.

## 8. Open questions

1. **Which artifact carries the precompile for an L1** — a standalone `subnet-evm` release (latest v0.8.0, paired with AvalancheGo v1.14.0) or the Subnet-EVM binary inside AvalancheGo releases (v1.15.4 assets)? *Candidate:* whichever the official L1 documentation names as the supported pair; today neither contains it.
2. **Which design ships** — PR #329's `StorePublicKey` plus Safe Guard, or the key-coupled `x/evmpqsig/quill` verifier? *Candidate:* the key-coupled design; #329 is marked DO NOT MERGE and avalanche.com/quill links to the successor branch.
3. **Which Safe version must StarsVPN standardize on?** *Candidate:* one calling `isValidSignature(bytes32,bytes)` (Safe v1.5.0 behaviour per the upstream README); the adapter's `IERC1271` already uses that form.
4. **Which ML-DSA parameter set, and how is the precompile activated?** *Candidate:* ML-DSA-65 stays the preference (upstream supports 44/65/87; gas per set is unsettled), activated by a scheduled upgrade like Granite — to be read from release notes, not assumed.
5. **Could an audited Solidity verifier serve as an interim HYBRID path?** *Candidate:* not under the current canon; it needs an ADR amending SPEC-CANON §3 and an audited implementation, and none is audited today.

## 9. Sources (all fetched 2026-12-20)

- [S1] libevm PR #329 — https://github.com/ava-labs/libevm/pull/329
- [S2] libevm feature-branch commits — https://github.com/ava-labs/libevm/commits/arr4n/mldsa-precompile-pk-coupled-erc1271
- [S3] `x/evmpqsig` README (feature branch) — https://github.com/ava-labs/libevm/tree/arr4n/mldsa-precompile-pk-coupled-erc1271/x/evmpqsig
- [S4] libevm PR #335 — https://github.com/ava-labs/libevm/pull/335
- [S5] Quill product page and FAQ — https://www.avalanche.com/quill
- [S6] libevm repository root — https://github.com/ava-labs/libevm
- [S7] GitHub repository search, `quill org:ava-labs` — https://api.github.com/search/repositories?q=quill+org:ava-labs
- [S8] Subnet-EVM releases — https://github.com/ava-labs/subnet-evm/releases
- [S9] Subnet-EVM v0.8.0 — https://github.com/ava-labs/subnet-evm/releases/tag/v0.8.0
- [S10] Subnet-EVM `precompile/` directory — https://github.com/ava-labs/subnet-evm/tree/master/precompile
- [S11] Subnet-EVM `go.mod` at v0.8.0 — https://raw.githubusercontent.com/ava-labs/subnet-evm/v0.8.0/go.mod
- [S12] Subnet-EVM `go.mod` on master — https://raw.githubusercontent.com/ava-labs/subnet-evm/master/go.mod
- [S13] Subnet-EVM tags — https://github.com/ava-labs/subnet-evm/tags
- [S14] AvalancheGo releases — https://github.com/ava-labs/avalanchego/releases
- [S15] EIP-8051 — https://eips.ethereum.org/EIPS/eip-8051
- [S16] skalenetwork/mldsa-solidity — https://github.com/skalenetwork/mldsa-solidity
- [S17] Safe docs, smart account signatures — https://docs.safe.global/advanced/smart-account-signatures
- [S18] Quill announcement, 2026-12-17 — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- [S19] Quill proof-of-concept post, 2026-12-07 — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- [S20] `quill/` package (feature branch) — https://github.com/ava-labs/libevm/tree/arr4n/mldsa-precompile-pk-coupled-erc1271/x/evmpqsig/quill
- [S21] GitHub repository search, `ml-dsa verifier solidity` — https://api.github.com/search/repositories?q=ml-dsa+verifier+solidity
