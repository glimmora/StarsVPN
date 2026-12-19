# ADR-0003: Native STV Architecture

**Status:** Accepted, canonical for v0.1.0
**Date:** 2026-12-19
**Supersedes:** none

## Problem

StarsVPN needs one asset that serves as gas, validator stake, provider collateral, client payment
asset, escrow unit, and governance asset. This ADR fixes how STV is implemented at the chain
level: native coin versus token contract, supply policy, and emission mechanics. The choice is
permanent for any deployed genesis: it defines the attack surface of the monetary base and the
wiring of ADR-0005 (validator staking) and ADR-0006 (provider staking).

## Requirements

- STV is the native gas asset of the StarsVPN L1 (Subnet-EVM native asset configuration), 18
  decimals.
- Maximum supply **21,000,000 STV** — a hard invariant.
- No hidden inflation; no unrestricted minting; supply changes must be verifiable.
- All STV exists at genesis, allocated to on-chain pools (vesting/treasury/rewards); emissions
  are scheduled releases from those pools; no minting precompile is enabled.
- A supply invariant test is mandatory.
- STV is **not** an ERC-20; a wrapped-STV representation may only be proposed later through
  governance (`SPEC-CANON.md` §2).

## Research

The Avalanche L1 model (ACP-77) gives each L1 a native token used for gas, with Subnet-EVM
exposing native-asset genesis configuration and fee handling. The staking and validator
management material shows that native-token staking managers operate on the chain's own asset
class — staking the native coin avoids an ERC-20 allowance layer between validators and their
stake. A fixed, fully-premined supply with pool-based releases is the mechanism with the smallest
surprise surface: no mint authority exists anywhere, so the circulating supply at any future time
is a pure function of the published pool release schedules — verifiable by anyone with a
read-only RPC node. This is why `SPEC-CANON.md` §2 records the entire genesis allocation
(candidate: provider rewards 40% / ecosystem & community 15% / treasury 15% / team & contributors
12% / early community 10% / liquidity 5% / security & research 3%, summing to exactly
21,000,000 STV).

### References

- ACP-77 — https://build.avax.network/docs/acps/77-reinventing-subnets
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- L1 deployment — https://build.avax.network/docs/tooling/avalanche-deploy/deploy-l1
- Staking & validator management blog — https://build.avax.network/blog/staking-and-validator-management

## Alternatives considered

1. **ERC-20 STV on the L1.** Familiar tooling. Rejected as the primary form: the chain's gas
   would still have to be a native asset, forcing a dual-asset design (one token for gas, one for
   everything else); staking and escrow would ride on ERC-20 approvals (extra attack surface);
   and the spec explicitly forbids implementing STV "merely as an ERC-20".
2. **Mintable native supply (mint precompile governed by multisig/DAO).** Allows responsive
   monetary policy. Rejected: any mint authority is a permanent honeypot and a hidden-inflation
   vector; `SPEC-CANON.md` §2 forbids enabling a minting precompile; emissions are better
   expressed as pool releases.
3. **Dual token (gas token + staking/payment token).** Splits liquidity and user attention,
   doubles oracle/fee complexity, and creates permanent conversion friction between staking
   rewards and gas. Rejected.
4. **Native coin with a governance-controlled burn/buyback program.** Not needed at v0.1.0; burns
   would complicate the 21,000,000 invariant accounting. Deferred: can be proposed via
   governance later without breaking this ADR's scope.

## Decision

STV is implemented as the **native coin** of the StarsVPN L1 (18 decimals), with the entire
**21,000,000 STV** maximum supply created at genesis and allocated to on-chain pools per the
candidate allocation above. **No minting precompile is enabled.** Emissions are scheduled
releases from those pools (vesting, rewards, treasury drawdowns), executed by ordinary
transactions from pool contracts under documented authorization. A mandatory supply invariant
test asserts that pool balances + circulating balances + burned amounts never exceed
21,000,000 STV and that no code path can increase total supply. Wrapped-STV representations are
out of scope until separately proposed through governance.

## Security consequences

No mint authority exists anywhere in the system — the monetary base is not attacker-controllable
by any key compromise short of chain takeover. Pool *release* logic remains privileged code and
must follow the immutable-first, documented-authorization policy of `SPEC-CANON.md` §10. The
supply invariant test is the primary runtime guard.

## Privacy consequences

Native transfers use standard EVM semantics; no extra token-contract events are emitted. Balances
of pools and stakes are public, as with any EVM chain; VPN usage is not on-chain (ADR-0001).

## Performance consequences

Native-coin transfers avoid ERC-20 call overhead; gas and payment are the same asset, so clients
need no approve/transferFrom round trips for escrow funding.

## Economic consequences

Fixed 21,000,000 STV supply with fully published release schedules; no hidden inflation and no
guaranteed yields (`SPEC-CANON.md` §7). Validator rewards (3% of service fees plus a
governance-defined emission tranche) remain an open tokenomics question that must be resolved by
simulation before mainnet. Genesis allocation percentages are candidate parameters pending
governance ratification.

## Migration requirements

If any pre-existing StarsVPN artifact holds STV-like balances as an ERC-20, migration to native
STV must use a verifiable migration mechanism with explicit user authorization — never automatic
conversion (`../SPEC.md` §46). All pool contracts and release schedules must be final in the
reproducible genesis before public deployment.

### Test requirements

- Supply invariant test (pools + balances + burned ≤ 21,000,000 STV; no supply-increasing path).
- Pool release schedule tests against the published schedule.
- Genesis allocation sum check = 21,000,000 STV exactly, reproducible genesis build.
- Negative tests: any attempt to enable mint-style operations reverts.

## Rejected alternatives

- ERC-20 primary token: rejected (dual-asset complexity, approval attack surface, spec
  prohibition).
- Mintable native supply: rejected (permanent mint-authority honeypot; hidden inflation risk).
- Dual token: rejected (split liquidity, conversion friction, double governance).
- Deflationary/burn mechanics at genesis: deferred — not needed for v0.1.0 and complicates the
  invariant.

## Related ADRs / documents

- [ADR-0001 — Sovereign Avalanche L1 selection](0001-avalanche-l1-selection.md)
- [ADR-0002 — Subnet-EVM selection](0002-subnet-evm-selection.md)
- [ADR-0005 — Native staking manager](0005-native-staking-manager.md)
- [ADR-0006 — Provider staking](0006-provider-staking.md)
- [ADR-0009 — PQ wallet migration](0009-pq-wallet-migration.md) (balance preservation)
- [`../../SPEC-CANON.md`](../../SPEC-CANON.md) §2, §7 · [`../SPEC.md`](../SPEC.md) Part III

## Implementation status

PROPOSED — decision accepted and canonical for v0.1.0; no genesis exists, no allocation is
published, and no invariant test has been run against a live chain.
