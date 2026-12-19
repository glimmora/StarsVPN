# node/ — StarsVPN Rust Workspace (VPN node software)

**Status: PROPOSED (skeleton)** — per the [status vocabulary](../SPEC-CANON.md#0-honest-stage-status).
This workspace is the scaffold for `stars-node`, the single VPN node binary configured by role
(entry / middle / exit). Per [docs/nodes/overview.md §9](../docs/nodes/overview.md), the node
software does not exist as a functional system yet: this skeleton contains the replay-window
logic, the v1 packet-header codec, the typed control-plane messages with fail-closed
negotiation, and the configuration/role plumbing — and nothing else.

## Honest status of the cryptography

**No post-quantum cryptography is implemented anywhere in this workspace.**
`stars-crypto` defines seams only: traits, candidate suite identifiers, and the FIPS 203/204
published parameter sizes. The ML-KEM-768 / ML-DSA-65 / ChaCha20-Poly1305 / HKDF-SHA-256
integration from maintained, audited crates lands in **milestone M3** ([docs/ROADMAP.md](../docs/ROADMAP.md),
Phases 8–11), per [SPEC-CANON.md §5](../SPEC-CANON.md): "All algorithms come from maintained,
reviewed libraries. Never implement PQC from scratch." Nothing here is audited, deployed, or
benchmarked.

## Crate map

| Crate | Responsibility | Status |
|---|---|---|
| `stars-crypto` | Replay filter (implemented); AEAD/KDF/KEM/signature seams; candidate suite registry; key-metadata records | PROPOSED — crypto seams; replay window implemented |
| `stars-wire` | v1 fixed packet-header codec (14-byte big-endian layout), version fail-closed checks, payload ceiling | PROPOSED — codec implemented; widths candidate |
| `stars-proto` | Control-plane messages (Hello/HelloAck/CircuitSetupRequest/Heartbeat/Teardown), shared error-code registry, version/suite negotiation | PROPOSED — typed messages + negotiation implemented |
| `stars-node` | The binary: argument parsing, TOML config loading/validation, role model, banner, std-only idle loop | PROPOSED — skeleton |

```mermaid
flowchart LR
    N["stars-node (binary)"] --> C["stars-crypto"]
    N --> W["stars-wire"]
    N --> P["stars-proto"]
```

Dependencies are deliberately minimal: `serde`, `serde_derive`, `toml` only, plus the four
workspace crates. No async runtime, no crypto crates yet — those arrive with reviewed M3
integration choices, not with the skeleton.

## Build and test

A stable Rust toolchain (edition 2021; any 2026-era stable works):

```
cd node
cargo build        # builds all workspace members
cargo test         # runs the pure-std unit tests (replay window, header codec,
                   # negotiation, config validation, role parsing, serde roundtrips)
```

Note: the sandbox that authored this skeleton could not run cargo (no toolchain installed);
CI performs the first build. The code is written conservatively for that reason — stable
APIs only, no nightly features, no trait tricks.

Run the binary against the example configuration:

```
cargo run -p stars-node -- --config config.example.toml --role entry
```

The skeleton prints an honest banner and idles; press Enter (or send EOF) for the graceful
std-only stop. Ctrl-C uses the OS default (immediate termination — harmless for the
skeleton); real signal handling lands with the M3 runtime decision.

## Configuration

See [`config.example.toml`](config.example.toml). Two security stances are enforced at load
time, not just documented:

- **Keys are never in the repository** ([SPEC-CANON.md §10](../SPEC-CANON.md)): `keys_dir`
  names an operator-owned private directory; this workspace contains no key material and
  the node refuses an empty `keys_dir`.
- **Privacy-preserving log defaults are enforced**: a configuration that enables traffic,
  client-endpoint, or destination logging refuses to load ([docs/nodes/operations.md](../docs/nodes/operations.md)).

## Design documents that govern this code

- [docs/nodes/overview.md](../docs/nodes/overview.md) — crate responsibilities, role matrix, isolation principles
- [docs/architecture/control-plane.md](../docs/architecture/control-plane.md) — handshake, discovery, health, config distribution
- [docs/clients/client-protocol.md](../docs/clients/client-protocol.md) — the shared client protocol and message set
- [docs/routing/packet-format.md](../docs/routing/packet-format.md) — v1 packet format (all sizes candidate)
- [docs/cryptography/protocol-versioning.md](../docs/cryptography/protocol-versioning.md) — version negotiation semantics
- [docs/cryptography/ml-kem.md](../docs/cryptography/ml-kem.md) / [ml-dsa.md](../docs/cryptography/ml-dsa.md) — published parameter sizes
- [docs/api/errors.md](../docs/api/errors.md) — the shared error-code registry
- [docs/adr/0018-cryptographic-agility.md](../docs/adr/0018-cryptographic-agility.md) — suite registry / agility policy

## Known candidate decisions recorded in code

1. **Header size 14, not 12.** The v1 field set (`u8 + u32 + u8 + u32 + u16 + u16`) sums to
   14 bytes; the skeleton brief's "12-byte" arithmetic was inconsistent with its own field
   list, and the field list governs (documented in `stars-wire`). All widths remain
   candidate pending the interoperability freeze.
2. **Suite identifiers are candidate `u16` values** (e.g. `0x0301` hybrid
   X25519+ML-KEM-768) pending the agility-registry encoding freeze.
3. **Error-code numbering reconciliation.** `docs/api/errors.md` (1000–1999 decimal) and
   `docs/clients/client-protocol.md §4.7` (0x01xx… style) both describe candidate
   registries; the skeleton implements the decimal registry names and flags the conflict as
   an open question to resolve at the freeze.
4. **Wire envelope undecided.** Control-plane messages are serde-typed but the envelope
   (JSON vs compact binary) is an open M3 decision; tests round-trip through TOML only to
   prove the serde seams.

## Test coverage (pure std, no network, deterministic)

- `stars-crypto`: replay window — fresh/duplicate/out-of-order/below-window/zero-index/
  long-jump/window-edge cases; per-circuit state independence.
- `stars-wire`: codec roundtrips, golden byte-layout check, short/long/empty buffers,
  unknown-version rejection, payload-ceiling rejection at construct/encode/decode.
- `stars-proto`: negotiation (highest mutual, fail-closed on empty intersection), registry
  code/name mapping, code/name uniqueness, unknown-code pass-through, KEM-payload bound.
- `stars-node`: argument parsing, config validation (roles, keys_dir, privacy refusal,
  defaults), role parsing, cross-crate smoke tests, TOML roundtrips of the message types.
