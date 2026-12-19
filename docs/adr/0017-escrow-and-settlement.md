# ADR-0017: Session Escrow, Off-Chain Accounting, and Batch On-Chain Settlement

- **Status:** Accepted, canonical for v0.1.0
- **Date:** 2026-12-19
- **Purpose / Scope:** Defines the settlement-plane payment flow: STV session escrow, provider
  receipts, off-chain accounting accumulation, idempotent batch settlement with a dispute window,
  and the refund path. Per SPEC-CANON §7 and master spec Part XI §25. The voucher primitive is
  defined in [ADR-0016](0016-micropayments.md).

## Problem

Providers must be paid for measured usage without on-chain per-session bookkeeping, while clients
need guaranteed refunds of unused funds and a fair, evidence-based dispute path. The design must
work when the blockchain is slow, unavailable, or adversarially censored (ADR-0019), and must not
publish per-session economic metadata that could correlate with browsing.

## Requirements

- Flow: quote → client authorizes STV payment → escrow lock → circuit starts → usage measured →
  signed receipts → off-chain accounting → **batch settlement** verified on-chain (idempotent) →
  unused escrow refundable → defined dispute/challenge procedure (SPEC-CANON §7).
- Native STV only; escrow is never an ERC-20 (SPEC-CANON §2).
- Duplicate receipt prevention, session binding, settlement idempotency, refund logic, dispute
  handling (master spec Part XI §26).
- No browsing-derived data on-chain; settlement is aggregate-only.
- Revenue split (candidate): providers 85% (role sub-split candidate: entry 20% / middle 25% /
  exit 55% of the provider share), treasury 7%, validator rewards 3%, security reserve 3%,
  ecosystem 2% — none final until economic simulation (SPEC-CANON §7).

## Research

- **Subnet-EVM** (https://github.com/ava-labs/subnet-evm): the only execution environment; native
  STV gas (docs/blockchain/gas-and-fees.md is the referenced fee configuration); contract-side
  batch verification must be bounded and gas-predictable.
- **Avalanche L1 docs** (https://build.avax.network/docs/avalanche-l1s): single-chain settlement
  topology; no per-hop payment contracts needed since payment is not per-hop routed.
- **zkproof.org** (https://zkproof.org/): optional ZK-assisted accounting commitments
  (ADR-0015) to compress dispute evidence without per-session disclosure.
- **VPN0** (https://arxiv.org/abs/1910.00159): motivation for keeping authorization and accounting
  private relative to public ledgers.

## Alternatives considered

1. Per-session on-chain settlement — rejected: publishes per-session economic metadata and pays
   gas per session unnecessarily.
2. Payment-channel settlement (per-hop HTLC) — rejected for v0.1.0 (ADR-0016 details).
3. Trust-based postpaid invoicing (client pays later from a bill) — rejected: no recourse against
   anonymous clients; escrow is the enforcement mechanism.
4. Custodial payment processor — rejected: a central custodian contradicts the decentralized
   settlement mission and creates a single point of failure and censorship.

## Decision

- **Session escrow (native STV):** sized from the quote plus a candidate buffer; locked at
  circuit start; per-session identifier bound to the circuit nonce. Forwarding beyond escrow
  exhaustion must gracefully degrade (session renegotiation), never create unpaid debt.
- **Provider receipts:** each provider signs receipts over measured usage for its hop, under node
  identity (ML-DSA-65), delivered to the client and to accounting; receipts carry session_id,
  usage counters, interval, and pricing version — no destination data.
- **Off-chain accounting accumulation:** voucher/receipt pairs accumulate per session and per
  provider; accounting produces a settlement claim = (provider, session set, aggregate usage,
  amount, unique settlement ID). Accounting state is off-chain (ADR-0019).
- **Batch on-chain settlement:** a settlement submitter (candidate: the provider; alternates
  documented) posts batches; the contract verifies signatures/commitments and pays out the
  candidate revenue split via the rewards contracts. **Idempotency:** each settlement ID and each
  (session, provider) pair can be claimed exactly once; replays and reordering are rejected.
- **Dispute window (candidate duration):** after batch execution, challenges may be raised only
  with objective evidence (signed receipt contradiction, escrow-cap breach, duplicate claim);
  slashing requires evidence plus appeal per ADR-0006 (provider staking). Frivolous challenges
  cost the challenger a bond (candidate: dispute-cost allocation rule — loser pays, amounts by
  governance before mainnet).
- **Refund path:** unused escrow is claimable by the client after settlement of the session's
  claims or expiry of the dispute window, whichever applies; refunds are permissionless after
  expiry so provider non-cooperation cannot strand funds.

## Security consequences

Escrow bounds client exposure; signatures bind claims to sessions; idempotency prevents
double-claiming; the contract must be tested against reentrancy, integer overflow, and
malformed batches. Settlement submission must not be a single privileged role (censorship
vector) — candidate: provider-submitted with client-verifiable claims.

## Privacy consequences

On-chain state reveals only escrow existence and aggregate batch flows per provider — no
per-session rows, no destinations, no timing-of-visit data. Honest limit: repeat client↔provider
settlement patterns remain visible in aggregate statistics.

## Performance consequences

On-chain load is one batched transaction set per cadence per provider regardless of session
count; gas per batch is bounded by design (candidate batch size caps). Off-chain accounting is
the scaling path; its data stores must meet the logging policy (master spec Part XVI §42).

## Economic consequences

- **Provider cash-flow:** payment arrives only at settlement; the candidate batch cadence is a
  working-capital parameter (exits carry the highest sub-share and highest abuse exposure —
  ADR-0006 role-based stakes).
- **Dispute-cost allocation:** challenger-bond + loser-pays candidates must be finalized by
  governance; mispriced bonds either enable spam or deter honest disputes.
- Fee smoothing: gas amortization over batches; escrow buffer sizing trades client capital
  lockup against renegotiation churn.

## Migration requirements

Settlement contract format v1 must accept new signature suites (ADR-0018) and pricing versions
without redeployment; the dispute window and batch cadence are governance parameters with
timelocked changes (SPEC-CANON §10). Migration from candidate revenue splits to final splits must
not alter historical claims.

## Rejected alternatives

- Per-session settlement; payment channels; custodial processor (above).
- Unbounded dispute windows (capital stranded); zero-bond challenges (spam vector).

## Test requirements

Idempotent replay of settlements; duplicate-claim rejection; escrow-cap breach handling; refund
after expiry with hostile provider; malformed batch rejection; dispute lifecycle including
frivolous challenge cost; revenue-split arithmetic against the candidate table; invariant:
total payouts + refunds ≤ total escrowed.

## Related ADRs/documents

- [ADR-0016 — Micropayments](0016-micropayments.md) — vouchers and receipts.
- [ADR-0006 — Provider staking](0006-provider-staking.md) — slashing and appeal interface.
- [ADR-0015 — ZK proof system](0015-zk-proof-system.md) — optional accounting commitments.
- [ADR-0019 — Blockchain/VPN separation](0019-blockchain-vpn-separation.md).
- [../SPEC.md](../SPEC.md) Part XI §25–§27, Part X §22; [../../SPEC-CANON.md](../../SPEC-CANON.md) §7.

## Implementation status

**PROPOSED** — flow canonical for v0.1.0; contracts are scaffolded at most, unimplemented,
unaudited, and undeployed. Batch cadence, escrow buffers, dispute window, and revenue splits are
candidate parameters pending simulation and governance.

## References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- Avalanche L1 docs — https://build.avax.network/docs/avalanche-l1s
- VPN0 paper — https://arxiv.org/abs/1910.00159
- zkproof.org — https://zkproof.org/
