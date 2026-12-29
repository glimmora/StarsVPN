# Smart-Contract Security — Attack Surface, Defense Mapping, Audit Pipeline

**Status:** PROPOSED (pipeline defined; no audit has occurred, no contract is deployed) · **Spec:** [../SPEC.md](../SPEC.md) §39 · **Canonical:** [SPEC-CANON.md](../../SPEC-CANON.md) §7, §10

## 1. Purpose

Enumerate the attack surface of the StarsVPN contract system (escrow, settlement, accounting,
registry, staking, rewards, disputes, treasury, governance, adapters, ZK verification), map every
attack class to its design control, and define the audit pipeline that must run before any mainnet
deployment.

## 2. Scope

Solidity-level attacks. The contract security *program* (invariants, access-control matrix,
audit-readiness checklist) is [../contracts/security.md](../contracts/security.md); Quill-account
risks are [quill-security.md](quill-security.md); economic abuse is
[economic-attacks.md](economic-attacks.md).

## 3. Background & research

STV is native (not an ERC-20), which removes the approval/allowance exploit class by construction
([ADR-0003](../adr/0003-native-stv-architecture.md)) — and makes every STV movement a payable-flow
discipline that must be invariant-checked. The master spec (§39) lists the required test classes;
all land in the PROPOSED pipeline below. Nothing here is claimed to be in force.

## 4. Design — attack surface and defenses

| Attack class | Concrete vector | Design defense (control) |
|---|---|---|
| **Reentrancy** | Callback re-entry during payout/refund/unbond flows | Reentrancy guards on every STV-moving entry point; checks-effects-interactions; events emitted after state changes; negative reentrancy tests ([../contracts/security.md](../contracts/security.md) §4.6) |
| **Access control** | Unauthorized calls to admin/pause/settlement functions; cross-privilege creep between provider/validator roles | Normative access-control matrix ([../contracts/security.md](../contracts/security.md) §4.2); every administrative operation has a documented authorization policy ([SPEC-CANON.md](../../SPEC-CANON.md) §10); negative tests per row |
| **Replay** | Replayed vouchers, receipts, settlement batches, cross-chain/cross-account signature reuse | Strict monotonic voucher sequences; circuit-nonce session binding; unique settlement IDs; chain-ID-bound domain separators ([ADR-0016](../adr/0016-micropayments.md), [ADR-0009](../adr/0009-pq-wallet-migration.md)) |
| **Unauthorized minting** | Any path that creates STV | **Impossible by construction**: no minting precompile is enabled, all 21,000,000 STV exist at genesis, native-coin accounting has no `mint` interface; any mint-like call reverts and is negative-tested |
| **Supply invariant failure** | Arithmetic or accounting drift breaching the 21,000,000 STV cap | Standing invariant test (total balances ≤ cap) across the full pool-release schedule ([../contracts/security.md](../contracts/security.md) §4.1.1, [../blockchain/genesis.md](../blockchain/genesis.md) §8) |
| **Escrow manipulation** | Over-claiming vs escrow, refunds exceeding locks, buffer abuse | Escrow conservation invariant: Σ payouts + Σ refunds ≤ Σ escrowed, globally and per session; vouchers can never exceed the escrow cap ([ADR-0017](../adr/0017-escrow-and-settlement.md)) |
| **Duplicate settlement** | Same batch or (session, provider) pair settled twice | Idempotency: each settlement ID executes at most once; each (session, provider) pair settles at most once; replays/reordering revert |
| **Front-running (quote/price)** | Adversary observing a pending price/parameter change and transacting around it; provider quote manipulation | Quotes bind a pricing version; pricing/split/tier changes are governance-timelocked so they are observable before effect ([../tokenomics/governance.md](../tokenomics/governance.md) §4.3); settlement is batch-based, not mempool-sensitive per packet. Honest limit: timelocks give observation, not prevention |
| **Governance takeover** | Captured multisig/vote-weight pushes hostile parameters | Multisig + timelock launch posture; immutable-first (no proxies in v1); governance scope confined to ratified parameter envelopes — it can never mint, rewrite genesis, or slash on allegations ([../tokenomics/governance.md](../tokenomics/governance.md) §4.2) |
| **Signature validation errors** | Malleable/ambiguous signatures; wrong hash preimage; missing nonce/domain separation | Strict verification per wallet tier; domain separators bound to (chain ID, contract, nonce, authorization type); unknown suites fail closed ([ADR-0018](../adr/0018-cryptographic-agility.md)) |
| **ERC-1271 integration errors** | Confusion between prehash and raw message; cross-domain signature reuse; oversized-signature gas griefing | Upgrade-ready adapter with bounded input validation; per-operation hashing discipline at every consumer; replay bindings; misuse-case tests ([../quill/erc1271.md](../quill/erc1271.md) §4.4, [quill-security.md](quill-security.md)) |
| **ZK verifier errors** | Forged proofs, wrong verifier binding, trusted-setup misconfiguration | Verifier registry is governance-controlled and timelocked; every ZK feature documents system, setup, circuit, inputs, witnesses, costs, quantum status ([SPEC-CANON.md](../../SPEC-CANON.md) §8); SNARK-based systems are never labeled post-quantum ([../contracts/zk-verification.md](../contracts/zk-verification.md)) |

### 4.1 Audit pipeline (PROPOSED — none of it has run)

1. **Static analysis** — CI gate on every change; pinned toolchain; findings triaged before merge.
2. **Fuzzing** — voucher/receipt/batch field mutation, split percentages around candidate values,
   cap/batch-size boundaries ([../testing/fuzzing.md](../testing/fuzzing.md)).
3. **Invariant testing** — the standing suites of [../contracts/security.md](../contracts/security.md)
   §4.1 under long randomized hostile interleavings (client vs provider vs submitter)
   ([../testing/invariant-testing.md](../testing/invariant-testing.md)).
4. **External audit** — independent review of the full system (explicitly including the ERC-1271
   adapter and ZK verifier registry seams) before any mainnet deployment; internal review never
   substitutes. Quill-era activation adds its own audit checkpoints
   ([../quill/security-review.md](../quill/security-review.md) §4.1).

Order matters: static findings feed fuzz targets; fuzz findings feed invariant suites; everything
feeds the external audit scope. Audit results gate deployment — no unaudited contract goes to
production ([SPEC-CANON.md](../../SPEC-CANON.md) §10 posture).

## 5. Dependencies

Foundry toolchain pinned with `contracts/`; the pinned Subnet-EVM release for gas/semantics;
CI secret scanning; the test suites under `../testing/`.

## 6. Security assumptions

Multisig signer hygiene (candidate 3-of-5 threshold above minority compromise); timelock gives an
observation window; upstream Subnet-EVM consensus determinism at the pinned release.

## 7. Limitations

**No audit has occurred and no contract is deployed.** The defense column describes required future
state, not current state. Economic parameters (bonds, windows, splits) are candidates whose abuse
resistance needs simulation ([economic-attacks.md](economic-attacks.md)). A first audit may
restructure any design here.

## 8. Test requirements

Every row of §4 becomes: unit tests per control, fuzz campaigns per field class, standing invariant
suites, and negative tests for the "impossible" claims (unauthorized minting attempts revert;
duplicate settlements revert; out-of-matrix calls revert). Consolidated in
[../testing/contract-testing.md](../testing/contract-testing.md),
[../testing/payment-testing.md](../testing/payment-testing.md).

## 9. Implementation status

**PROPOSED** — attack-surface mapping and audit pipeline are design-stage; nothing is implemented,
audited, or deployed (vocabulary per [SPEC-CANON.md §0](../../SPEC-CANON.md)).

## 10. Related documents

- [threat-model.md](threat-model.md) · [quill-security.md](quill-security.md) ·
  [economic-attacks.md](economic-attacks.md) · [incident-response.md](incident-response.md)
- [../contracts/security.md](../contracts/security.md) · [../contracts/settlement.md](../contracts/settlement.md) ·
  [../contracts/escrow.md](../contracts/escrow.md) · [../contracts/governance.md](../contracts/governance.md) ·
  [../contracts/zk-verification.md](../contracts/zk-verification.md) · [../contracts/quill-integration.md](../contracts/quill-integration.md)
- [../adr/0016-micropayments.md](../adr/0016-micropayments.md) ·
  [../adr/0017-escrow-and-settlement.md](../adr/0017-escrow-and-settlement.md)
- [../testing/fuzzing.md](../testing/fuzzing.md) · [../testing/invariant-testing.md](../testing/invariant-testing.md)

## 11. References

- Subnet-EVM — https://github.com/ava-labs/subnet-evm
- EIP-1271 (adapter seam) — https://eips.ethereum.org/EIPS/eip-1271
- Quill (upstream account-stack context) — https://www.avalanche.com/quill
- ZK reference — https://zkproof.org/
- Avalanche L1s — https://build.avax.network/docs/avalanche-l1s
