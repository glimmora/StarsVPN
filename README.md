# StarsVPN

**One sovereign Avalanche L1 · native STV · Quill-ready post-quantum accounts · decentralized multi-hop VPN**

> **Status: pre-alpha foundation (v0.1.0, 2026-12-19).** This repository contains the design corpus
> — the verbatim master engineering specification, canonical parameters, research and architecture
> documents across 19 `docs/` directories, and 20 ADRs — plus skeleton code for the L1 contracts
> (Foundry) and the VPN node workspace (Rust). **Nothing is deployed to any network, nothing has
> been audited, and no benchmarks have been run.** Quill smart-account verification depends on an
> upstream Avalanche release that has not shipped in Subnet-EVM yet, and STV does not exist on any
> network.

## What StarsVPN is

StarsVPN is a decentralized VPN and privacy network that settles on its own sovereign Avalanche
L1. The chain is built on **AvalancheGo + Subnet-EVM** — Subnet-EVM is the only execution VM;
there is no custom VM and no second StarsVPN chain. The native coin is **STV**: 18 decimals, a
hard maximum supply of **21,000,000 STV**, created entirely at genesis and allocated to on-chain
pools (rewards, vesting, treasury); no minting precompile is enabled. STV pays for gas, validator
staking, VPN provider collateral, and client VPN payments. Validators are managed with the
official **ACP-99 `ValidatorManager`** pattern — two-phase registration/removal coordinated with
the P-Chain via Warp messaging — with `NativeTokenStakingManager` as the preferred staking-manager
candidate, subject to the actual upstream interface.

Account security is designed around **Avalanche Quill**: ML-DSA (FIPS 204) keys, Quill Verifier
contracts that bind an address to its key, ERC-1271 signature validation, and Safe smart-account
integration. Quill is an **UPSTREAM DEPENDENCY**: the ML-DSA precompile (upstream work:
ava-labs/libevm PR #329) has not shipped in an official Subnet-EVM/libevm release, so StarsVPN
builds upgrade-ready ERC-1271 adapters and labels wallets honestly with three tiers:
`CLASSICAL` (EOA/ECDSA, quantum-vulnerable), `HYBRID`, and `POST-QUANTUM SMART ACCOUNT`.

The VPN itself is a **three-plane system**: a data plane (onion-encrypted traffic — never
on-chain, and never a per-packet blockchain RPC), a control plane (discovery, identity, circuit
setup, health), and a settlement plane (STV escrow, vouchers, batch settlement, disputes).
Default circuits are **3-hop** — entry sees the client endpoint only, middle sees adjacent hops
only, exit sees the destination only; these are design goals, not unconditional guarantees — with
post-quantum transport: hybrid X25519 + ML-KEM-768 per-hop key establishment at circuit setup,
ML-DSA-65 node identity, ChaCha20-Poly1305 per-hop AEAD, HKDF-SHA-256, per-hop replay windows,
and periodic rekeying. Mandatory honest claim: **multi-hop VPN does not guarantee anonymity
against a global passive adversary.**

## Key properties

| Property | Value | Status |
|---|---|---|
| Chain | One sovereign Avalanche L1 (AvalancheGo + Subnet-EVM, no custom VM) | PROPOSED |
| Native coin | STV — 18 decimals, max supply 21,000,000, native gas asset, not an ERC-20 | PROPOSED |
| Validator management | ACP-99 `ValidatorManager`; candidate `NativeTokenStakingManager`; P-Chain via Warp | PROPOSED |
| PQ smart accounts | Quill — ML-DSA keys, Quill Verifiers, ERC-1271, Safe | UPSTREAM DEPENDENCY |
| VPN crypto (v1) | X25519 + ML-KEM-768, ML-DSA-65, SLH-DSA (optional), ChaCha20-Poly1305, HKDF-SHA-256 | PROPOSED |
| Routing | 3-hop onion circuits (2-hop by policy), exit-selection policies, diversity rules | PROPOSED |
| Payments | STV escrow, per-GB + per-minute, incrementally signed vouchers, idempotent batch settlement | PROPOSED |
| Privacy | Selective ZK (STARK-family preferred), optional Loopix-inspired cover traffic (off by default) | PROPOSED |
| Clients | Android (Kotlin) · Windows/Linux (Rust) · iOS (Swift) | PROPOSED |
| Governance | Multisig + timelock at launch, progressive decentralization | PROPOSED |

## Architecture at a glance

- **Data plane** — onion-encrypted VPN packets between the client and entry/middle/exit nodes;
  never on-chain.
- **Control plane** — node discovery, identity, circuit setup, health checks, configuration.
- **Settlement plane** — STV escrow, voucher accounting, batch settlement, rewards, disputes.

VPN cryptography suite (v1, per [SPEC-CANON.md](SPEC-CANON.md) §5):

| Purpose | v1 selection | Notes |
|---|---|---|
| Circuit key establishment (per hop) | Hybrid **X25519 + ML-KEM-768** | FIPS 203; combined via HKDF-SHA-256 over the full handshake transcript |
| Node identity & control-plane signatures | **ML-DSA-65** | FIPS 204 |
| Long-lived anchor signatures (optional) | **SLH-DSA** | FIPS 205, where hash-based defense-in-depth is justified |
| AEAD | **ChaCha20-Poly1305** (primary), AES-256-GCM only where hardware AES is justified | strict nonce management, per-hop keys |
| KDF | **HKDF-SHA-256** | session binding, rekey derivation |
| Replay protection | per-hop replay windows + circuit nonces | |

## Repository layout

| Path | Contents | Status |
|---|---|---|
| `contracts/` | Foundry project — Solidity on StarsVPN Subnet-EVM (native STV): provider registry, provider staking, escrow, payment vouchers, settlement, rewards, treasury, governance, ERC-1271 adapter | Skeleton (PROPOSED) |
| `node/` | Rust workspace — VPN node software (cryptography, wire format, control plane, node binary) | Skeleton (PROPOSED) |
| `clients/` | Platform clients: `android/`, `windows/`, `linux/`, `ios/` | PROPOSED (planned) |
| `docs/` | Documentation tree: master spec, index, roadmap, changelog, glossary, 19 subdirectories, ADRs | Foundation corpus |
| `.github/` | CI workflows (contracts, node, docs, security), issue/PR templates, hygiene configs | Configured |
| `SPEC-CANON.md` | Canonical parameters, documentation standard, agent rules | CANONICAL |

## Current status

- **Pre-alpha foundation v0.1.0** — master-spec Phases 1–3 (repository audit, research,
  architecture) delivered as a design corpus; Phases 4+ are scaffolded. See
  [docs/ROADMAP.md](docs/ROADMAP.md).
- **Skeletons, not products:** the Foundry contracts project and the Rust node workspace compile
  and run under CI, but implement no production protocol logic yet.
- **Nothing deployed.** No network, no genesis, no tokens. **No audit, no benchmarks.**
- **Quill is an upstream dependency.** StarsVPN will not claim post-quantum smart-account
  verification until an official Subnet-EVM/libevm release ships the ML-DSA precompile, and it
  will never deploy an unaudited experimental fork.
- **STV does not exist on any network.** Anyone offering StarsVPN tokens today is not this
  project.
- Multi-hop routing is a design goal, **not an anonymity guarantee** against a global passive
  adversary.

## Development quickstart

Prerequisites: Git, Foundry (`forge`) for contracts, a stable Rust toolchain (`cargo`, `rustfmt`,
`clippy`) for the node, and an editor honoring [`.editorconfig`](.editorconfig).

Contracts (Foundry, in `contracts/`):

```sh
forge build
forge test
```

Node (Rust workspace, in `node/`):

```sh
cargo build
cargo test
cargo fmt --all -- --check
cargo clippy --all-targets -- -D warnings
```

Documentation: every file under `docs/` follows the documentation standard
([SPEC-CANON.md](SPEC-CANON.md) §12) and carries an honest status label; architectural changes
require an ADR — see [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md) and
[docs/adr/README.md](docs/adr/README.md).

## Documentation

| Document | Path |
|---|---|
| Canonical parameters (read first) | [SPEC-CANON.md](SPEC-CANON.md) |
| Master engineering specification (verbatim) | [docs/SPEC.md](docs/SPEC.md) |
| Documentation index | [docs/README.md](docs/README.md) |
| Roadmap (M0–M5, 16 master-spec phases) | [docs/ROADMAP.md](docs/ROADMAP.md) |
| Changelog | [docs/CHANGELOG.md](docs/CHANGELOG.md) |
| Glossary | [docs/GLOSSARY.md](docs/GLOSSARY.md) |
| Contributing guide | [CONTRIBUTING.md](CONTRIBUTING.md) → [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md) |
| Security policy | [SECURITY.md](SECURITY.md) |
| Architecture decision records | [docs/adr/README.md](docs/adr/README.md) |

## License

MIT — see [LICENSE](LICENSE).
