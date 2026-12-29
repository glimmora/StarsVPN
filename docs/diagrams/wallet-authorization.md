# Wallet Authorization Diagram — Security Tiers and Session Authorization

**Status:** PROPOSED (diagram pack; the PQ tier is upstream-gated) · **Canonical parameters:** [SPEC-CANON.md](../../SPEC-CANON.md) §3, §7

## 1. Purpose and scope

How the three wallet security tiers (`CLASSICAL`, `HYBRID`, `POST-QUANTUM SMART ACCOUNT`) authorize a
payment or VPN session, and how contracts verify each tier. Tier labels are always displayed to users
and are computed from actual authorization properties — never inferred from address format alone.

## 2. Tiers and their verification paths

```mermaid
flowchart TB
    QT["Connected wallet - tier computed and always displayed"]
    T1["CLASSICAL - EOA, ECDSA, labeled quantum-vulnerable"]
    T2["HYBRID - classical signature plus PQ authorization policy"]
    T3["POST-QUANTUM SMART ACCOUNT - Quill-compatible"]
    V1["ecrecover verification inside contracts"]
    V2["Smart-account policy engine - PQ path required"]
    V3["ERC-1271 adapter to Quill Verifier - upstream gated"]
    AC["Authorization accepted - escrow lock proceeds"]

    QT --> T1
    QT --> T2
    QT --> T3
    T1 -->|"ECDSA signature"| V1
    T2 -->|"classical signature plus policy check"| V2
    T3 -->|"ML-DSA via ERC-1271"| V3
    V1 --> AC
    V2 --> AC
    V3 --> AC
```

## 3. Session and payment authorization sequence

```mermaid
sequenceDiagram
    participant Cl as Client
    participant W as Wallet tier engine
    participant Mk as Marketplace
    participant Es as Escrow contract
    participant Nd as Circuit nodes
    Cl->>Mk: Request route quote
    Mk-->>Cl: Per-GB and per-minute price with TTL, candidate
    Cl->>W: Authorize the session budget
    Note over W: CLASSICAL signs ECDSA and is shown as quantum-vulnerable
    Note over W: HYBRID signs classically and enforces a PQ authorization policy
    Note over W: PQ smart account signs ML-DSA via ERC-1271, upstream gated
    W-->>Cl: Signed authorization carrying the tier label
    Cl->>Es: Lock STV escrow for the session budget
    Es-->>Cl: Escrow lock event
    Cl->>Nd: Start circuit under the escrow budget
    Nd-->>Cl: Circuit active, usage metering begins
```

## 4. What the diagrams show

One authorization mechanism covers both the escrow lock (payment) and the session start; the tiers
differ only in signature machinery and policy. `CLASSICAL` is a standard EOA signing ECDSA — fully
functional during migration for gas, payments, staking, and governance, but always labeled
quantum-vulnerable; a plain EVM address never receives a PQ badge, because a chain being post-quantum
does not retroactively protect an ECDSA key. `HYBRID` is a classical signature plus a PQ authorization
policy — for example a smart account whose owner set includes a Quill Verifier once the upstream
precompile is active; it is the interim hardening for high-value accounts (treasury, governance,
escrow administration). `POST-QUANTUM SMART ACCOUNT` is a Quill-compatible account authorizing with
ML-DSA through the ERC-1271 adapter — blocked on the upstream ML-DSA precompile (UPSTREAM
DEPENDENCY). The same wallet credential signs the incremental vouchers for metered usage: sequence
numbers strictly monotonic per session, amounts accumulating (each voucher supersedes earlier ones),
never exceeding the escrow cap. Moving up the tiers happens only by explicit user action (ADR-0009);
the network never silently upgrades a wallet's tier. Downgrade protection is policy-enforced on the
transport side: clients configured to require PQ silently refuse classical-only fallbacks, and this
authorization tiering is the payment-side counterpart to that policy. The escrow lock event in the
sequence is what actually gates circuit start — no authorization, no session.

## 5. Related documents

- [../adr/0007-quill-integration.md](../adr/0007-quill-integration.md) · [../adr/0008-evm-wallet-compatibility.md](../adr/0008-evm-wallet-compatibility.md) · [../adr/0009-pq-wallet-migration.md](../adr/0009-pq-wallet-migration.md)
- [../architecture/settlement-plane.md](../architecture/settlement-plane.md) · [../payments/client-payments.md](../payments/client-payments.md) · [../payments/micropayments.md](../payments/micropayments.md)
- [../clients/wallet-integration.md](../clients/wallet-integration.md) · [../clients/quill-wallet.md](../clients/quill-wallet.md)
- [../quill/wallet-migration.md](../quill/wallet-migration.md) · [../quill/erc1271.md](../quill/erc1271.md)
- Companion packs: [quill.md](quill.md) · [payment-flow.md](payment-flow.md) · [evm.md](evm.md)

## 6. Test requirements

Tier classification (EOA → CLASSICAL with the quantum-vulnerable label; Safe + Quill Verifier owner →
POST-QUANTUM SMART ACCOUNT once active; mixed owner sets → HYBRID); a negative test asserting no code
path renders a PQ badge for a plain EOA address; per-tier signature verification inside the
escrow/settlement suites ([../testing/payment-testing.md](../testing/payment-testing.md),
[../testing/quill-testing.md](../testing/quill-testing.md)).

## 7. Implementation status

**PROPOSED** — no wallet integration exists; the PQ tier cannot materialize until the upstream Quill
ML-DSA precompile ships ([SPEC-CANON.md](../../SPEC-CANON.md) §0, §3). Pricing shown is a candidate
parameter (§7).

## 8. References

- Quill — https://www.avalanche.com/quill
- Quill announcement — https://www.avalanche.com/about/blog/introducing-quill-quantum-resistance-on-avalanche
- Quill PoC — https://www.avalanche.com/about/blog/avalanche-publishes-working-proof-of-concept-post-quantum-signature-verification
- FIPS 204 (ML-DSA) — https://csrc.nist.gov/pubs/fips/204/final
- NIST PQC project — https://csrc.nist.gov/Projects/Post-Quantum-Cryptography
