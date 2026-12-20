# node/ — StarsVPN Rust Workspace (VPN node software)

**Status: IMPLEMENTED (unaudited) — no listeners.** Per the
[status vocabulary](../SPEC-CANON.md#0-honest-stage-status) the node software does not yet exist
as a functional system: per [docs/nodes/overview.md §9](../docs/nodes/overview.md) no socket is
served yet. This workspace is the scaffold for `stars-node`, the single VPN node binary configured
by role (entry / middle / exit). It contains the replay-window logic, the v1 packet-header and
onion-layer framing codecs, the hybrid X25519 + ML-KEM-768 handshake with onion sealing and
peeling, the canonical control-plane envelope and per-hop setup messages, node identity key
handling, the typed control-plane messages with fail-closed negotiation, and the
configuration/role plumbing. All of it is unaudited and every constant is candidate.

## Honest status of the cryptography

**The v1 cryptography is implemented but unaudited.** `stars-crypto` integrates ML-KEM-768,
X25519, ChaCha20-Poly1305 and HKDF-SHA-256 from maintained crates (per
[SPEC-CANON.md §5](../SPEC-CANON.md): "All algorithms come from maintained, reviewed libraries.
Never implement PQC from scratch.") and composes them into the hybrid per-hop handshake
([ADR-0010](../docs/adr/0010-vpn-transport.md), [ADR-0011](../docs/adr/0011-onion-routing.md))
and the symmetric onion layers; nothing is hand-rolled. **ML-DSA-65 is a verification seam
only** — no signature crate is integrated, so the node cannot yet sign or verify its identity.
Nothing here is audited, deployed, or benchmarked: the composition review required by
[docs/cryptography/hybrid-key-exchange.md](../docs/cryptography/hybrid-key-exchange.md) §7 has
not happened, and the listener and runtime work of **milestone M3** ([docs/ROADMAP.md](../docs/ROADMAP.md),
Phases 8–11) is still open.

## Crate map

| Crate | Responsibility | Status |
|---|---|---|
| `stars-crypto` | Replay filter; ML-KEM-768 / X25519 / ChaCha20-Poly1305 / HKDF-SHA-256 wrappers; suite registry; hybrid handshake (`hybrid.rs`); onion seal/peel (`onion.rs`); ML-DSA-65 signature seam | IMPLEMENTED (unaudited); signature seam open |
| `stars-wire` | v1 fixed packet-header codec (16-byte big-endian layout, suite id included), version fail-closed checks, payload ceiling; onion layer framing (`onion.rs`: hop hints, layer bodies) | IMPLEMENTED (unaudited); widths candidate |
| `stars-proto` | Control-plane messages (Hello/HelloAck/CircuitSetupRequest/Heartbeat/Teardown), shared error-code registry, version/suite negotiation; canonical binary envelope (`envelope.rs`); per-hop `HopSetup` / `HopSetupAck` codecs (`hop_setup.rs`) | IMPLEMENTED (unaudited) |
| `stars-node` | The binary: argument parsing, TOML config loading/validation, role model, banner, std-only idle loop; node identity key handling (`identity.rs`); three-hop integration test | IMPLEMENTED (unaudited) skeleton — no listeners |

```mermaid
flowchart LR
    N["stars-node (binary)"] --> C["stars-crypto"]
    N --> W["stars-wire"]
    N --> P["stars-proto"]
```

Dependencies are deliberately minimal: `serde`, `serde_derive`, `toml`, the reviewed
cryptography crates (`ml-kem`, `x25519-dalek`, `chacha20poly1305`, `hkdf`, `sha2`, `zeroize`,
`rand_core`, `getrandom`), and the four workspace crates. No async runtime.

## Build and test

A stable Rust toolchain (edition 2021; any 2026-era stable works):

```
cd node
cargo build        # builds all workspace members
cargo test         # runs the unit and integration tests (replay window, header and
                   # onion framing, hybrid handshake, envelope, hop messages,
                   # identity, negotiation, config validation, serde roundtrips)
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

1. **Header size 16, not 12.** The v1 field set (`u8 + u16 + u32 + u8 + u32 + u16 + u16`)
   sums to 16 bytes: the suite identifier ADR-0012 requires was added to the earlier 14-byte
   layout. The skeleton brief's "12-byte" arithmetic was inconsistent with its own field
   list, and the field list governs (documented in `stars-wire`). All widths remain
   candidate pending the interoperability freeze.
2. **Suite identifiers are candidate `u16` values** (e.g. `0x0301` hybrid
   X25519+ML-KEM-768) pending the agility-registry encoding freeze.
3. **Error-code numbering resolved.** The decimal 1000-range registry in
   `docs/api/errors.md` §4.2 is canonical (the only numeric source) and is what
   `stars-proto` implements; the hex `0x01xx` style formerly sketched in
   `docs/clients/client-protocol.md` §4.7 is retired — it collided with the
   `stars-crypto` suite identifiers (`0x0101`/`0x0201`/`0x0301`).
4. **Wire envelope resolved: canonical binary.** Control-plane messages ride the fixed
   `[type:1][version:1][length:2]` frame with 16-byte alignment implemented in
   `stars-proto::envelope` (unaudited); the byte-exact per-hop handshake messages live in
   `stars-proto::hop_setup`. The serde-typed messages remain for negotiation logic and TOML
   round-trips, not for the wire.

## Test coverage (pure std, no network, deterministic)

- `stars-crypto`: replay window — fresh/duplicate/out-of-order/below-window/zero-index/
  long-jump/window-edge cases; per-circuit state independence; suite wrappers, registry,
  hybrid handshake, and onion sealing/peeling (the crate's own test modules).
- `stars-wire`: header codec roundtrips, golden byte-layout check, short/long/empty buffers,
  unknown-version rejection, payload-ceiling rejection at construct/encode/decode; onion
  framing — hop-hint socket-address roundtrip (IPv4/IPv6, v4-mapped encoding), deliver hint,
  layer-body roundtrip, truncated/overlong/oversized bodies rejected.
- `stars-proto`: negotiation (highest mutual, fail-closed on empty intersection), registry
  code/name mapping, code/name uniqueness, unknown-code pass-through, KEM-payload bound;
  envelope roundtrip and alignment, length-mismatch and unknown-type rejection; `HopSetup`
  exact 1,325-byte layout, `HopSetupAck` signature roundtrip and size bound, version/suite
  rejection, handshake-error-to-registry-code mapping.
- `stars-node`: argument parsing, config validation (roles, keys_dir, privacy refusal,
  defaults), role parsing, cross-crate smoke tests, TOML roundtrips of the message types;
  identity seed-file roundtrip with permission/length checks and seed determinism; a
  three-hop circuit setup with onion forward/return roundtrip, replay rejection, and
  error-code mapping.
