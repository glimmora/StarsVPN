# ADR-0001: Sovereign Avalanche L1 Selection

**Status:** Accepted, canonical for v0.1.0
**Date:** 2026-12-19
**Supersedes:** none

## Problem

StarsVPN needs a settlement and coordination layer for STV, validator staking, the provider
registry, escrow, payments, rewards, governance, and ZK verification. The choice of where this
ledger lives determines who controls validator admission, the gas asset, fee economics, the
post-quantum upgrade path, and the interop surface with Avalanche's P-Chain validator
coordination. The master spec fixes two hard constraints: exactly one StarsVPN chain, and no
second StarsVPN settlement chain. This ADR selects the deployment model. It covers the
blockchain deployment model only; the execution VM is ADR-0002.

## Requirements

- Exactly one sovereign StarsVPN chain (`SPEC-CANON.md` §2); no second settlement chain or
  application sidechain.
- Own validator set, own economics, native token, own staking rules and governance.
- Official Avalanche validator management (ACP-77/ACP-99 model) with P-Chain coordination via
  Warp/ICM — no invented infrastructure.
- STV as the native gas asset, with STV-denominated fees configured at genesis.
- VPN packet forwarding must never require a per-packet blockchain RPC call (`SPEC-CANON.md` §4).
- A credible path to post-quantum account security (Quill upstream work) without deploying
  unaudited forks.
- Honest status labels: nothing is deployed or audited (§0).

## Research

ACP-77 ("Reinventing Subnets") defines the sovereign L1 model: a chain with its own validator
set, its own economics, and its own native token, no longer required to stake AVAX on the
Primary Network. The Avalanche L1 documentation describes L1s as application chains run by
 AvalancheGo with Subnet-EVM compatibility, deployed with the official tooling, and coordinated
with the P-Chain for validator registration through Warp messaging and the ICM contracts.
AvalancheGo is the actively maintained Avalanche node implementation; using it means StarsVPN
inherits upstream consensus work instead of maintaining a fork. The staking and validator
management material confirms that L1 validators pay continuous P-Chain AVAX operational fees and
that validator sets are managed by on-chain `ValidatorManager` contracts. The Quill upstream
work (ML-DSA precompile, ava-labs/libevm PR #329) is Avalanche-specific, which favors choosing
the Avalanche stack for any chain intending to adopt post-quantum account security early.

### References

- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- AvalancheGo — https://github.com/ava-labs/avalanchego
- Warp messaging — https://build.avax.network/docs/avalanche-l1s/precompiles/warp-messenger
- ICM contracts — https://build.avax.network/docs/cross-chain/icm-contracts/overview
- Staking & validator management blog — https://build.avax.network/blog/staking-and-validator-management
- ML-DSA EVM research (libevm PR #329) — https://github.com/ava-labs/libevm/pull/329

## Alternatives considered

1. **Deploy on an existing L1/L2 (Ethereum, Avalanche C-Chain, a rollup).** Cheapest to launch,
   but StarsVPN would not control validator admission or the fee asset; STV would have to be an
   ERC-20 in a foreign gas economy, adding bridging and fee-volatility risk; the VPN settlement
   plane would inherit foreign congestion. PQ account verification could not be scheduled
   independently.
2. **Build on another appchain stack (Cosmos SDK, Polkadot parachain, a generic rollup SDK).**
   Viable in principle, but each brings a larger bespoke audit surface, a different toolchain,
   foreign-relay or foreign-L1 settlement (violating the sovereignty requirement), and no
   alignment with the Avalanche-specific Quill/libevm upstream path. Parachains settle to a
   relay chain; rollups settle to a host L1 — both are second-ledger dependencies the spec
   forbids.
3. **General-purpose fork of an existing chain codebase.** Maximum control, but every upstream
   security patch would have to be re-ported by hand forever. The project cannot honestly commit
   to that maintenance burden while also building a VPN network, four platform clients, and a
   PQ cryptography stack.

## Decision

StarsVPN builds exactly **one sovereign Avalanche L1** (the StarsVPN L1), following the ACP-77
model: AvalancheGo + Subnet-EVM, own validator set, own economics, native STV as gas, chain ID
**42661 (candidate, final in genesis before any public deployment)**. The Avalanche Primary
Network and P-Chain are external infrastructure used for L1 registration and validator
coordination via Warp/ICM — they are not StarsVPN chains. No second StarsVPN chain is created for
any feature (settlement, marketplace, payments, governance all live on this one chain). STV
native-coin architecture is ADR-0003; validator management is ADR-0004.

```mermaid
flowchart LR
    C[StarsVPN clients] -->|control/data| N[VPN nodes]
    N -->|settlement only: escrow, stakes, rewards| L1[StarsVPN L1 - AvalancheGo + Subnet-EVM]
    L1 <-->|Warp / ICM validator coordination| P[P-Chain - external infrastructure]
```

## Security consequences

Positive: validator admission follows StarsVPN's own ACP-99 policy, so security is not delegated
to a foreign network's tokenholders. Negative: sovereignty means security is *not inherited* —
the L1 must attract and retain enough honest, well-isolated validators itself, and a small
validator set is a real risk during early operation. P-Chain coordination is a trusted external
dependency for registration/removal messaging.

## Privacy consequences

All on-chain activity is settlement-plane only (stakes, escrow, receipts, commitments); VPN
traffic and per-packet metadata never touch the chain. Public on-chain data is limited to
payment/staking semantics; provider addresses are public by design. The strict data/control/
settlement plane separation — and the rule that no VPN traffic or per-packet metadata ever
reaches the chain — is defined in [ADR-0019](0019-blockchain-vpn-separation.md).

## Performance consequences

Settlement performance is independent of foreign-chain congestion; gas is STV-denominated and
configured at genesis. No VPN data-plane path depends on chain liveness for forwarding. No
throughput figures are claimed until benchmarked (§0: no benchmarks have been run).

## Economic consequences

Own gas economy in STV; validators pay continuous P-Chain AVAX operational fees, read from live
fee parameters at runtime and never hardcoded. No 2,000 AVAX Primary Network validator
requirement applies to L1 validators. STV utility concentrates on one chain (staking, collateral,
payments, governance), avoiding split liquidity.

## Migration requirements

Nothing is deployed, so "migration" is genesis-level finalization: chain ID, STV supply and
allocation (ADR-0003), fee configuration, and validator manager wiring must all be final in the
reproducible genesis before any public deployment. Later changes require the coordinated network
upgrade pipeline of `../SPEC.md` §8.1.

### Test requirements

- Reproducible genesis build (checksummed artifacts, chain ID 42661 candidate).
- Local multi-validator network boot with P-Chain simulator; validator lifecycle per ADR-0004.
- Supply invariant test at genesis (ADR-0003).
- Gas/fee configuration sanity tests in STV units.

## Rejected alternatives

- Deployment on an existing L1/L2: rejected — foreign validator admission, foreign gas asset,
  bridging risk, no control of PQ upgrade timing.
- Another appchain stack (Cosmos/Polkadot/rollup SDK): rejected — larger audit surface,
  foreign settlement, no Quill alignment; deferred permanently unless Avalanche upstream dies.
- General-purpose chain fork: rejected — unmaintainable divergence from upstream security patches.
- Two-chain model (app chain + separate settlement chain): rejected — violates the one-chain
  constraint and doubles validator economics, bridges, and audit surface.

## Related ADRs / documents

- [ADR-0002 — Subnet-EVM selection](0002-subnet-evm-selection.md)
- [ADR-0003 — Native STV architecture](0003-native-stv-architecture.md)
- [ADR-0004 — Validator management](0004-validator-management.md)
- [ADR-0019 — Blockchain/VPN plane separation](0019-blockchain-vpn-separation.md)
- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §2 · [`../SPEC.md`](../SPEC.md) Parts I–II

## Implementation status

PROPOSED — the architectural decision is accepted and canonical for v0.1.0; no chain is
deployed, no genesis is published, and no audit has occurred.
