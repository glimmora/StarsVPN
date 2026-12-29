//! Circuit state machine — the node-side lifecycle of one data-plane
//! circuit (M3 in-crate scaffolding).
//!
//! **Status: IMPLEMENTED (unaudited)** (SPEC-CANON.md §0). The state
//! machine, per-hop key records, per-hop replay windows, and the teardown
//! path below are real, unit-tested code — but they have had no external
//! review, every constant they touch is candidate, and they are attached
//! to **no listener**: nothing in the skeleton binary constructs a
//! [`Circuit`] yet, and the network listener is NOT attached.
//!
//! ## State machine (docs/architecture/data-plane.md §4.1)
//!
//! A circuit walks construct → establish → transfer → teardown:
//!
//! | From          | Legal next states       | API that performs the move                                        |
//! |---------------|-------------------------|-------------------------------------------------------------------|
//! | `Setup`       | `Establishing`, `TearingDown` | [`Circuit::start_establishing`], [`Circuit::begin_teardown`] / [`Circuit::teardown`] |
//! | `Establishing`| `Established`, `TearingDown` | [`Circuit::finish_establishing`], [`Circuit::begin_teardown`] / [`Circuit::teardown`] |
//! | `Established` | `TearingDown`           | [`Circuit::begin_teardown`] / [`Circuit::teardown`]                |
//! | `TearingDown` | `Closed`                | [`Circuit::teardown`]                                             |
//! | `Closed`      | — (terminal)            | —                                                                 |
//!
//! Every other (from, to) pair — including self-transitions — is rejected
//! with [`CircuitError::IllegalTransition`] (or
//! [`CircuitError::AlreadyClosed`] once the circuit is terminal), and a
//! rejected call never mutates the circuit.
//!
//! ## Per-hop key records and erasure
//!
//! [`HopKeys`] is the node-side per-hop session record: the hop's
//! forward/return AEAD key bytes wrapped in `zeroize::Zeroizing` (zeroized
//! on drop), its per-direction nonce prefixes, its replay window, and its
//! usage counter. [`Circuit::teardown`] first overwrites every key byte in
//! place — the erasure is observable through [`HopKeys::keys_erased`] and
//! [`Circuit::keys_erased`] *before* the circuit is dropped — and the
//! `Zeroizing` wrappers then zeroize the same bytes again on drop:
//! overwrite, then zeroize, per docs/architecture/data-plane.md §4.1
//! ("nodes erase session keys and short-lived state") and
//! docs/nodes/recovery.md §4.3.
//!
//! ## Replay windows
//!
//! Each hop tracks its own sliding window. The window is **reused, not
//! duplicated**: `stars_crypto::replay::ReplayWindow` — the filter the v1
//! header's `replay_tag` feeds, see the stars-wire module docs — is
//! public, so [`HopKeys`] embeds one instance per hop rather than a
//! hand-rolled copy. The window width and the reserved tag 0 are that
//! module's candidate v1 constants. [`Circuit::check_replay`] wraps the
//! filter with the circuit's own state guard (data-plane packets are only
//! accepted while `Established` — fail closed otherwise). The AEAD layer
//! itself lives in `stars_crypto::onion`, which advances a caller-supplied
//! window only *after* a layer authenticates.
//!
//! ## NOT here yet (honesty list)
//!
//! * **No UDP listener / forwarding loop.** The replay windows and key
//!   records are exercised only by the unit tests in this file; no socket
//!   is bound and no packet is forwarded.
//! * **No real handshake wiring.** [`HopKeys`] is built from raw key
//!   bytes; the hybrid X25519 + ML-KEM-768 handshake
//!   (`stars_crypto::hybrid`) is not connected to circuit construction,
//!   and `stars_crypto::hybrid::HopKeys` (the handshake's key output type)
//!   is deliberately a different type from the one defined here.
//! * **No persistence.** A circuit lives in memory only; nothing is
//!   written to disk and a restart forgets every circuit (until the M3
//!   recovery work).
//! * **No rekey epochs, expiry timers, or signed receipts.** The rekey
//!   chain (`stars_crypto::hybrid::HopKeyChain`), circuit-expiry timeouts,
//!   and settlement-plane receipt signing are not wired in; the
//!   [`HopReceipt`] records below are unsigned accounting records.

// M3 scaffolding: no listener constructs this module's types yet (see the
// honesty list above), so the dead-code lint is silenced module-locally
// rather than with an attribute on the `mod circuit;` line in main.rs.
// Remove this allow when the M3 data-plane listener starts owning circuits.
#![allow(dead_code)]

use std::fmt;
use std::time::Duration;

use stars_crypto::aead::KEY_BYTES;
use stars_crypto::replay::ReplayWindow;
use zeroize::{Zeroize, Zeroizing};

/// Minimum hops per circuit. docs/architecture/data-plane.md §4.1: the
/// default route is 3-hop (entry → middle → exit); 2-hop is permitted by
/// policy. Candidate v1 value.
pub const MIN_HOPS: u8 = 2;

/// Maximum hops per circuit (the default 3-hop route). Candidate v1 value.
pub const MAX_HOPS: u8 = 3;

/// Width of the per-hop, per-direction nonce prefix stored in [`HopKeys`].
/// Matches the 4-byte prefix `stars_crypto::onion::layer_nonce` extends
/// with the per-packet counter (the width is fixed by that public
/// signature; the per-hop key schedule that produces prefixes lives in
/// `stars_crypto::hybrid`).
pub const NONCE_PREFIX_BYTES: usize = 4;

/// Lifecycle state of a circuit (docs/architecture/data-plane.md §4.1).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum CircuitState {
    /// Circuit constructed, route selected; no per-hop keys held yet.
    Setup,
    /// Per-hop setup handshakes are running; hop keys arrive through
    /// [`Circuit::add_hop`].
    Establishing,
    /// All per-hop keys are derived and bound; data-plane packets are
    /// accepted.
    Established,
    /// Teardown has begun: no further packets are accepted and the hop
    /// keys are being erased.
    TearingDown,
    /// Terminal: every hop key is erased and the usage receipts have been
    /// emitted exactly once.
    Closed,
}

impl fmt::Display for CircuitState {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            CircuitState::Setup => "setup",
            CircuitState::Establishing => "establishing",
            CircuitState::Established => "established",
            CircuitState::TearingDown => "tearing-down",
            CircuitState::Closed => "closed",
        })
    }
}

/// Failures reported by the circuit state machine. Every failure is
/// fail-closed: the circuit is left unchanged.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CircuitError {
    /// The requested state move is not a legal transition
    /// (self-transitions included).
    IllegalTransition {
        /// State the circuit is in.
        from: CircuitState,
        /// State the caller asked for.
        to: CircuitState,
    },
    /// The circuit is already `Closed`: teardown erased the keys and
    /// emitted the receipts exactly once, so nothing further is accepted.
    AlreadyClosed,
    /// A non-transition operation was attempted in a state that does not
    /// allow it (for example a replay check before `Established`).
    WrongState {
        /// State the operation requires.
        expected: CircuitState,
        /// State the circuit is actually in.
        found: CircuitState,
    },
    /// Fewer than [`MIN_HOPS`] hops were added before establishment.
    TooFewHops {
        /// The enforced minimum.
        min: u8,
        /// The number of hops actually held.
        found: usize,
    },
    /// More than [`MAX_HOPS`] hops were added.
    TooManyHops {
        /// The enforced maximum.
        max: u8,
        /// The number of hops already held.
        found: usize,
    },
    /// Two hops with the same hop index were added to one circuit.
    DuplicateHopIndex {
        /// The duplicated hop index.
        hop_index: u8,
    },
    /// No hop with this index exists on the circuit.
    UnknownHop {
        /// The hop index that was addressed.
        hop_index: u8,
    },
    /// The replay tag was rejected: duplicate, the reserved zero tag, or
    /// outside the hop's sliding window. The packet is dropped; the
    /// circuit stays `Established` (docs/architecture/data-plane.md §4.2).
    ReplayRejected {
        /// The hop whose window rejected the tag.
        hop_index: u8,
        /// The rejected replay tag.
        tag: u32,
    },
}

impl fmt::Display for CircuitError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            CircuitError::IllegalTransition { from, to } => {
                write!(f, "illegal circuit state transition from {from} to {to}")
            }
            CircuitError::AlreadyClosed => write!(
                f,
                "circuit is already closed: hop keys are erased and receipts \
                 were emitted exactly once"
            ),
            CircuitError::WrongState { expected, found } => {
                write!(
                    f,
                    "circuit is in state {found}; this operation requires {expected}"
                )
            }
            CircuitError::TooFewHops { min, found } => {
                write!(
                    f,
                    "circuit holds {found} hop(s); at least {min} are required"
                )
            }
            CircuitError::TooManyHops { max, found } => {
                write!(
                    f,
                    "circuit already holds {found} hop(s); at most {max} are allowed"
                )
            }
            CircuitError::DuplicateHopIndex { hop_index } => {
                write!(f, "duplicate hop index {hop_index}")
            }
            CircuitError::UnknownHop { hop_index } => {
                write!(f, "unknown hop index {hop_index}")
            }
            CircuitError::ReplayRejected { hop_index, tag } => write!(
                f,
                "replay tag {tag} rejected for hop {hop_index} (duplicate, reserved zero, \
                 or outside the sliding window)"
            ),
        }
    }
}

impl std::error::Error for CircuitError {}

/// One hop's session record: per-hop AEAD key material (zeroized on
/// drop), per-direction nonce prefixes, the hop's replay window, and its
/// usage counter.
///
/// Deliberately not `Clone`: circuit key material must not be duplicated.
pub struct HopKeys {
    /// Position of this hop in the circuit (0 = entry).
    hop_index: u8,
    /// Client → exit AEAD key (ChaCha20-Poly1305, [`KEY_BYTES`] bytes).
    forward_key: Zeroizing<[u8; KEY_BYTES]>,
    /// Exit → client AEAD key.
    return_key: Zeroizing<[u8; KEY_BYTES]>,
    /// Nonce prefix of the forward direction (not secret, but a per-hop
    /// sealing parameter: `stars_crypto::onion::layer_nonce` extends it
    /// with the per-packet counter).
    forward_nonce_prefix: [u8; NONCE_PREFIX_BYTES],
    /// Nonce prefix of the return direction.
    return_nonce_prefix: [u8; NONCE_PREFIX_BYTES],
    /// Replay window guarding the direction this node authenticates for
    /// this hop (client → exit on relays; one filter per hop per
    /// direction, docs/routing/onion-routing.md §4.4).
    window: ReplayWindow,
    /// Bytes relayed through this hop; reported in the teardown receipt.
    /// Saturating: the counter never wraps.
    bytes_relayed: u64,
}

impl HopKeys {
    /// Builds a hop record from raw key bytes and nonce prefixes.
    ///
    /// The key arrays are copied into `Zeroizing` buffers; the caller's
    /// copies remain the caller's to erase. The nonce prefixes are not
    /// secret but complete the hop's sealing parameters.
    pub fn new(
        hop_index: u8,
        forward_key: [u8; KEY_BYTES],
        return_key: [u8; KEY_BYTES],
        forward_nonce_prefix: [u8; NONCE_PREFIX_BYTES],
        return_nonce_prefix: [u8; NONCE_PREFIX_BYTES],
    ) -> Self {
        HopKeys {
            hop_index,
            forward_key: Zeroizing::new(forward_key),
            return_key: Zeroizing::new(return_key),
            forward_nonce_prefix,
            return_nonce_prefix,
            window: ReplayWindow::new(),
            bytes_relayed: 0,
        }
    }

    /// Position of this hop in the circuit (0 = entry).
    pub fn hop_index(&self) -> u8 {
        self.hop_index
    }

    /// True when both key buffers read back as all zeros — the observable
    /// half of overwrite-then-zeroize (see [`Circuit::teardown`]). Note
    /// that this is a byte-level observation, not proof of erasure: it is
    /// vacuously true for keys that were installed as all zeros.
    pub fn keys_erased(&self) -> bool {
        self.forward_key.iter().all(|&byte| byte == 0)
            && self.return_key.iter().all(|&byte| byte == 0)
    }

    /// Bytes relayed through this hop so far (the teardown receipt value).
    pub fn bytes_relayed(&self) -> u64 {
        self.bytes_relayed
    }

    /// Highest replay tag this hop's window has accepted (0 before the
    /// first accept).
    pub fn highest_seen(&self) -> u64 {
        self.window.highest_seen()
    }

    /// Overwrites every key byte in place with zeros.
    ///
    /// This is the explicit "overwrite" half of overwrite-then-zeroize:
    /// it makes the erasure observable through [`keys_erased`](Self::keys_erased)
    /// while the circuit is still alive. The `Zeroizing` wrappers zeroize
    /// the same bytes again when the hop record is dropped.
    fn erase_keys(&mut self) {
        self.forward_key.zeroize();
        self.return_key.zeroize();
    }
}

impl fmt::Debug for HopKeys {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        // Key bytes never reach logs or panic messages: the debug output
        // is structural only (same discipline as stars-crypto keys).
        f.debug_struct("HopKeys")
            .field("hop_index", &self.hop_index)
            .field("bytes_relayed", &self.bytes_relayed)
            .field("keys_erased", &self.keys_erased())
            .finish_non_exhaustive()
    }
}

/// Per-hop usage receipt emitted at teardown
/// (docs/architecture/data-plane.md §4.1: usage counters are emitted
/// exactly once per circuit).
///
/// An unsigned accounting record: settlement-plane receipt signing is NOT
/// wired in yet (see the module honesty list).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HopReceipt {
    /// Position of the hop in the circuit.
    pub hop_index: u8,
    /// Bytes this hop relayed for the circuit (saturating counter).
    pub bytes_relayed: u64,
}

/// Result of a successful [`Circuit::teardown`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TeardownReport {
    /// The circuit the receipts belong to.
    pub circuit_id: u32,
    /// One receipt per hop the circuit held, in insertion (route) order.
    pub receipts: Vec<HopReceipt>,
    /// Exactly-once guard: `true` on every report `teardown` returns. A
    /// duplicate teardown call never returns a report — it fails with
    /// [`CircuitError::AlreadyClosed`] — so `true` here marks the single
    /// emission of this circuit's receipts.
    pub receipt_issued: bool,
}

/// The complete legal-transition table of the circuit state machine. Every
/// public method routes its state change through [`Circuit::transition`],
/// so this table is the single definition of legal circuit state.
const LEGAL_TRANSITIONS: &[(CircuitState, CircuitState)] = &[
    (CircuitState::Setup, CircuitState::Establishing),
    (CircuitState::Establishing, CircuitState::Established),
    (CircuitState::Setup, CircuitState::TearingDown),
    (CircuitState::Establishing, CircuitState::TearingDown),
    (CircuitState::Established, CircuitState::TearingDown),
    (CircuitState::TearingDown, CircuitState::Closed),
];

/// One data-plane circuit on this node: its identifier, lifecycle state,
/// per-hop session records, and creation time.
#[derive(Debug)]
pub struct Circuit {
    /// Relay-local circuit handle (the v1 header's `circuit_id` field).
    id: u32,
    /// Current lifecycle state.
    state: CircuitState,
    /// Per-hop session records, in route order.
    hops: Vec<HopKeys>,
    /// Caller-clock reading at construction (stored, never interpreted).
    created_at: Duration,
    /// Exactly-once guard: set when teardown emits the receipts.
    receipts_issued: bool,
}

impl Circuit {
    /// Creates a circuit in [`CircuitState::Setup`].
    ///
    /// `id` is the relay-local circuit handle carried in the v1 packet
    /// header (`stars_wire::PacketHeader::circuit_id`, candidate width
    /// `u32`). Circuit id 0 is NOT rejected: docs/routing/packet-format.md
    /// §4.1 defines the field as a relay-local handle "assigned at setup"
    /// and reserves no value, and the stars-wire codec round-trips 0 — so
    /// there is no 0-is-invalid convention to enforce here.
    ///
    /// `created_at` is a reading of the caller's monotonic clock (for
    /// example `Instant::elapsed` since process start). It is stored and
    /// returned verbatim, never interpreted: the M3 runtime owns the clock
    /// and any expiry policy.
    pub fn new(id: u32, created_at: Duration) -> Self {
        Circuit {
            id,
            state: CircuitState::Setup,
            hops: Vec::new(),
            created_at,
            receipts_issued: false,
        }
    }

    /// The relay-local circuit handle.
    pub fn id(&self) -> u32 {
        self.id
    }

    /// Current lifecycle state.
    pub fn state(&self) -> CircuitState {
        self.state
    }

    /// The caller-clock reading supplied at construction.
    pub fn created_at(&self) -> Duration {
        self.created_at
    }

    /// Number of hop records currently held.
    pub fn hop_count(&self) -> usize {
        self.hops.len()
    }

    /// True when every hop's key bytes read back as all zeros.
    ///
    /// Vacuously true while the circuit holds no hops (there is no key
    /// material to erase); after [`teardown`](Self::teardown) it is true
    /// for every hop and stays true until the circuit is dropped.
    pub fn keys_erased(&self) -> bool {
        self.hops.iter().all(HopKeys::keys_erased)
    }

    /// True once teardown has emitted this circuit's receipts (the
    /// exactly-once guard; a second teardown call fails with
    /// [`CircuitError::AlreadyClosed`]).
    pub fn receipts_issued(&self) -> bool {
        self.receipts_issued
    }

    /// The single state-mutation gate: applies `to` only if
    /// `(current, to)` is in [`LEGAL_TRANSITIONS`].
    ///
    /// Private on purpose — the public methods below route through it (or
    /// check `Closed` first for the clearer [`CircuitError::AlreadyClosed`]
    /// error), so the table stays the complete definition of legal state.
    fn transition(&mut self, to: CircuitState) -> Result<(), CircuitError> {
        if LEGAL_TRANSITIONS.contains(&(self.state, to)) {
            self.state = to;
            Ok(())
        } else {
            Err(CircuitError::IllegalTransition {
                from: self.state,
                to,
            })
        }
    }

    /// Shared guard for data-plane operations: they run only on an
    /// `Established` circuit and must address an existing hop. Fails
    /// closed in every other state.
    fn established_hop_mut(&mut self, hop_index: u8) -> Result<&mut HopKeys, CircuitError> {
        if self.state == CircuitState::Closed {
            return Err(CircuitError::AlreadyClosed);
        }
        if self.state != CircuitState::Established {
            return Err(CircuitError::WrongState {
                expected: CircuitState::Established,
                found: self.state,
            });
        }
        self.hops
            .iter_mut()
            .find(|hop| hop.hop_index == hop_index)
            .ok_or(CircuitError::UnknownHop { hop_index })
    }

    /// `Setup` → `Establishing`: the per-hop setup handshakes start.
    pub fn start_establishing(&mut self) -> Result<(), CircuitError> {
        if self.state == CircuitState::Closed {
            return Err(CircuitError::AlreadyClosed);
        }
        self.transition(CircuitState::Establishing)
    }

    /// Adds one hop's key record while `Establishing`.
    ///
    /// Guards (fail closed, nothing stored on error):
    /// the circuit is `Establishing` ([`CircuitError::WrongState`] or
    /// [`CircuitError::AlreadyClosed`] otherwise), at most [`MAX_HOPS`]
    /// hops are held ([`CircuitError::TooManyHops`]), and the hop index is
    /// unique on this circuit ([`CircuitError::DuplicateHopIndex`]).
    pub fn add_hop(&mut self, keys: HopKeys) -> Result<(), CircuitError> {
        if self.state == CircuitState::Closed {
            return Err(CircuitError::AlreadyClosed);
        }
        if self.state != CircuitState::Establishing {
            return Err(CircuitError::WrongState {
                expected: CircuitState::Establishing,
                found: self.state,
            });
        }
        if self.hops.len() >= usize::from(MAX_HOPS) {
            return Err(CircuitError::TooManyHops {
                max: MAX_HOPS,
                found: self.hops.len(),
            });
        }
        if self.hops.iter().any(|hop| hop.hop_index == keys.hop_index) {
            return Err(CircuitError::DuplicateHopIndex {
                hop_index: keys.hop_index,
            });
        }
        self.hops.push(keys);
        Ok(())
    }

    /// `Establishing` → `Established`: all per-hop keys are bound.
    ///
    /// Enforces the hop-count bounds: at least [`MIN_HOPS`]
    /// ([`CircuitError::TooFewHops`]) and at most [`MAX_HOPS`]
    /// ([`CircuitError::TooManyHops`]; the latter is defensive —
    /// [`add_hop`](Self::add_hop) already caps the count).
    pub fn finish_establishing(&mut self) -> Result<(), CircuitError> {
        if self.state == CircuitState::Closed {
            return Err(CircuitError::AlreadyClosed);
        }
        if self.state != CircuitState::Establishing {
            return Err(CircuitError::IllegalTransition {
                from: self.state,
                to: CircuitState::Established,
            });
        }
        let found = self.hops.len();
        if found < usize::from(MIN_HOPS) {
            return Err(CircuitError::TooFewHops {
                min: MIN_HOPS,
                found,
            });
        }
        if found > usize::from(MAX_HOPS) {
            return Err(CircuitError::TooManyHops {
                max: MAX_HOPS,
                found,
            });
        }
        self.state = CircuitState::Established;
        Ok(())
    }

    /// Enters `TearingDown` from any live state (`Setup`, `Establishing`,
    /// or `Established`): the circuit stops accepting data-plane packets
    /// and waits for [`teardown`](Self::teardown) to erase the keys.
    ///
    /// Idempotent while already `TearingDown`; fails with
    /// [`CircuitError::AlreadyClosed`] once the circuit is terminal.
    pub fn begin_teardown(&mut self) -> Result<(), CircuitError> {
        if self.state == CircuitState::Closed {
            return Err(CircuitError::AlreadyClosed);
        }
        if self.state == CircuitState::TearingDown {
            return Ok(());
        }
        self.transition(CircuitState::TearingDown)
    }

    /// Tears the circuit down: erases every hop key, then emits one usage
    /// receipt per hop exactly once, and closes the circuit
    /// (docs/architecture/data-plane.md §4.1; docs/nodes/recovery.md
    /// §4.2–§4.3).
    ///
    /// Legal from `Setup`, `Establishing`, `Established`, and
    /// `TearingDown` (completing a teardown begun with
    /// [`begin_teardown`](Self::begin_teardown)). The erasure is an
    /// in-place overwrite of every key byte — observable through
    /// [`keys_erased`](Self::keys_erased) before drop — and the
    /// `Zeroizing` wrappers zeroize the same bytes again on drop
    /// (overwrite, then zeroize). Hop records stay readable (keys zeroed,
    /// counters final) for diagnostics until the `Circuit` is dropped.
    ///
    /// Calling `teardown` again returns [`CircuitError::AlreadyClosed`]
    /// and emits nothing, so the [`TeardownReport`] receipts are produced
    /// exactly once per circuit.
    pub fn teardown(&mut self) -> Result<TeardownReport, CircuitError> {
        if self.state == CircuitState::Closed {
            return Err(CircuitError::AlreadyClosed);
        }
        // Exactly-once guard, checked defensively even though `Closed`
        // above already implies it: the receipts are emitted by the one
        // call that also erases the keys and closes the circuit.
        if self.receipts_issued {
            return Err(CircuitError::AlreadyClosed);
        }
        if self.state != CircuitState::TearingDown {
            self.transition(CircuitState::TearingDown)?;
        }
        for hop in &mut self.hops {
            hop.erase_keys();
        }
        let receipts = self
            .hops
            .iter()
            .map(|hop| HopReceipt {
                hop_index: hop.hop_index,
                bytes_relayed: hop.bytes_relayed,
            })
            .collect();
        self.transition(CircuitState::Closed)?;
        self.receipts_issued = true;
        Ok(TeardownReport {
            circuit_id: self.id,
            receipts,
            receipt_issued: true,
        })
    }

    /// Checks `tag` against `hop_index`'s sliding window and, if fresh,
    /// records it. The `u32` wire tag is widened to `u64` for the filter,
    /// exactly as `stars_crypto::replay` documents.
    ///
    /// Fail closed: only an `Established` circuit accepts data-plane tags;
    /// a circuit that is still setting up, tearing down, or closed rejects
    /// everything. A rejected tag never mutates the circuit and never
    /// tears it down — a replayed packet is dropped and counted, and
    /// repeated violations feed node-health scoring
    /// (docs/architecture/data-plane.md §4.2).
    pub fn check_replay(&mut self, hop_index: u8, tag: u32) -> Result<(), CircuitError> {
        let hop = self.established_hop_mut(hop_index)?;
        if !hop.window.check_and_accept(u64::from(tag)) {
            return Err(CircuitError::ReplayRejected { hop_index, tag });
        }
        Ok(())
    }

    /// Adds `bytes` to `hop_index`'s usage counter — the value the
    /// teardown receipt reports. Saturating: the counter never wraps.
    /// Same state guard as [`check_replay`](Self::check_replay).
    pub fn record_relayed(&mut self, hop_index: u8, bytes: u64) -> Result<(), CircuitError> {
        let hop = self.established_hop_mut(hop_index)?;
        hop.bytes_relayed = hop.bytes_relayed.saturating_add(bytes);
        Ok(())
    }

    /// Highest replay tag `hop_index`'s window has accepted (0 before the
    /// first accept). Read-only diagnostic: allowed in every state,
    /// including `Closed`.
    pub fn highest_seen(&self, hop_index: u8) -> Result<u64, CircuitError> {
        self.hops
            .iter()
            .find(|hop| hop.hop_index == hop_index)
            .map(HopKeys::highest_seen)
            .ok_or(CircuitError::UnknownHop { hop_index })
    }
}

#[cfg(test)]
mod tests {
    use super::{
        Circuit, CircuitError, CircuitState, HopKeys, LEGAL_TRANSITIONS, MAX_HOPS, MIN_HOPS,
    };
    use stars_crypto::aead::KEY_BYTES;
    use std::time::Duration;

    const ALL_STATES: [CircuitState; 5] = [
        CircuitState::Setup,
        CircuitState::Establishing,
        CircuitState::Established,
        CircuitState::TearingDown,
        CircuitState::Closed,
    ];

    /// Deterministic, non-zero hop keys for tests (forward keys read
    /// 0x10 + index, return keys 0x20 + index).
    fn test_hop(hop_index: u8) -> HopKeys {
        HopKeys::new(
            hop_index,
            [0x10 + hop_index; KEY_BYTES],
            [0x20 + hop_index; KEY_BYTES],
            [hop_index, 0xA1, 0xA2, 0xA3],
            [hop_index, 0xB1, 0xB2, 0xB3],
        )
    }

    /// A circuit walked to `Established` over `hops` test hops.
    fn established_circuit(id: u32, hops: u8) -> Circuit {
        let mut circuit = Circuit::new(id, Duration::from_secs(1));
        circuit.start_establishing().expect("setup -> establishing");
        for index in 0..hops {
            circuit.add_hop(test_hop(index)).expect("add hop");
        }
        circuit
            .finish_establishing()
            .expect("establishing -> established");
        assert_eq!(circuit.state(), CircuitState::Established);
        circuit
    }

    /// A circuit in `target`, built by walking the legal public-API path.
    fn circuit_in(target: CircuitState) -> Circuit {
        let mut circuit = Circuit::new(1, Duration::from_secs(1));
        if target == CircuitState::Setup {
            return circuit;
        }
        circuit.start_establishing().expect("setup -> establishing");
        if target == CircuitState::Establishing {
            return circuit;
        }
        for index in 0..MAX_HOPS {
            circuit.add_hop(test_hop(index)).expect("add hop");
        }
        circuit
            .finish_establishing()
            .expect("establishing -> established");
        if target == CircuitState::Established {
            return circuit;
        }
        circuit
            .begin_teardown()
            .expect("established -> tearing down");
        if target == CircuitState::TearingDown {
            return circuit;
        }
        circuit.teardown().expect("tearing down -> closed");
        assert_eq!(circuit.state(), CircuitState::Closed);
        circuit
    }

    #[test]
    fn legal_transition_walk_reaches_every_state() {
        let mut circuit = Circuit::new(0x0BAD_C0DE, Duration::from_millis(7));
        assert_eq!(circuit.id(), 0x0BAD_C0DE);
        assert_eq!(circuit.created_at(), Duration::from_millis(7));
        assert_eq!(circuit.state(), CircuitState::Setup);
        assert_eq!(circuit.hop_count(), 0);

        circuit.start_establishing().expect("setup -> establishing");
        assert_eq!(circuit.state(), CircuitState::Establishing);

        for index in 0..MAX_HOPS {
            circuit
                .add_hop(test_hop(index))
                .expect("add hop while establishing");
        }
        assert_eq!(circuit.hop_count(), usize::from(MAX_HOPS));

        circuit
            .finish_establishing()
            .expect("establishing -> established");
        assert_eq!(circuit.state(), CircuitState::Established);

        circuit
            .begin_teardown()
            .expect("established -> tearing down");
        assert_eq!(circuit.state(), CircuitState::TearingDown);

        let report = circuit.teardown().expect("tearing down -> closed");
        assert_eq!(circuit.state(), CircuitState::Closed);
        assert_eq!(report.receipts.len(), usize::from(MAX_HOPS));
    }

    #[test]
    fn every_illegal_transition_is_rejected() {
        for from in ALL_STATES {
            for to in ALL_STATES {
                let mut circuit = circuit_in(from);
                let outcome = circuit.transition(to);
                if LEGAL_TRANSITIONS.contains(&(from, to)) {
                    outcome.unwrap_or_else(|error| {
                        panic!("legal transition {from:?} -> {to:?} was rejected: {error}")
                    });
                    assert_eq!(circuit.state(), to);
                } else {
                    assert_eq!(
                        outcome,
                        Err(CircuitError::IllegalTransition { from, to }),
                        "transition {from:?} -> {to:?} must be rejected"
                    );
                    assert_eq!(
                        circuit.state(),
                        from,
                        "a rejected transition must not mutate the state"
                    );
                }
            }
        }
        // Self-transitions are never legal.
        for (from, to) in LEGAL_TRANSITIONS {
            assert_ne!(from, to, "self-transitions must not appear in the table");
        }
    }

    #[test]
    fn teardown_erases_every_hop_key_in_place() {
        let mut circuit = established_circuit(11, MAX_HOPS);
        for hop in &circuit.hops {
            assert!(!hop.keys_erased(), "live keys must not read as zero");
        }
        assert!(!circuit.keys_erased());

        circuit.teardown().expect("teardown");

        // Overwrite before drop: the erasure is observable while the
        // circuit is still alive (the Zeroizing wrappers zeroize again on
        // drop when the circuit is finally released).
        assert!(circuit.keys_erased());
        for hop in &circuit.hops {
            assert!(hop.keys_erased());
            for (position, byte) in hop.forward_key.iter().enumerate() {
                assert_eq!(*byte, 0, "forward key byte {position} still set");
            }
            for (position, byte) in hop.return_key.iter().enumerate() {
                assert_eq!(*byte, 0, "return key byte {position} still set");
            }
        }
    }

    #[test]
    fn teardown_emits_receipts_exactly_once() {
        let mut circuit = established_circuit(42, 3);
        circuit.record_relayed(0, 100).expect("hop 0 usage");
        let first = circuit.teardown().expect("first teardown");
        assert!(first.receipt_issued, "the emitting call marks the report");
        assert_eq!(first.receipts.len(), 3);
        assert_eq!(circuit.state(), CircuitState::Closed);
        assert!(circuit.receipts_issued());

        // The exactly-once guard: a second call emits no receipts at all.
        assert_eq!(circuit.teardown(), Err(CircuitError::AlreadyClosed));
        assert!(circuit.receipts_issued());
    }

    #[test]
    fn receipts_carry_per_hop_bytes_in_route_order() {
        let mut circuit = established_circuit(7, MAX_HOPS);
        circuit.record_relayed(0, 1_000).expect("hop 0 usage");
        circuit.record_relayed(1, 2_050).expect("hop 1 usage");
        circuit.record_relayed(2, 3_000).expect("hop 2 usage");
        let report = circuit.teardown().expect("teardown");
        let summary: Vec<(u8, u64)> = report
            .receipts
            .iter()
            .map(|receipt| (receipt.hop_index, receipt.bytes_relayed))
            .collect();
        assert_eq!(summary, vec![(0, 1_000), (1, 2_050), (2, 3_000)]);
        assert_eq!(report.circuit_id, 7);
    }

    #[test]
    fn teardown_during_establishing_erases_partial_keys() {
        let mut circuit = Circuit::new(3, Duration::from_secs(2));
        circuit.start_establishing().expect("setup -> establishing");
        circuit.add_hop(test_hop(0)).expect("first hop");
        let report = circuit.teardown().expect("teardown from establishing");
        assert_eq!(circuit.state(), CircuitState::Closed);
        assert_eq!(report.receipts.len(), 1);
        assert_eq!(report.receipts[0].hop_index, 0);
        assert!(circuit.keys_erased());
    }

    #[test]
    fn teardown_before_any_hop_closes_cleanly() {
        let mut circuit = Circuit::new(4, Duration::ZERO);
        let report = circuit.teardown().expect("teardown from setup");
        assert_eq!(circuit.state(), CircuitState::Closed);
        assert!(report.receipts.is_empty());
        assert!(report.receipt_issued);
        assert_eq!(circuit.hop_count(), 0);
    }

    #[test]
    fn begin_teardown_is_idempotent() {
        let mut circuit = established_circuit(5, MIN_HOPS);
        circuit.begin_teardown().expect("begin teardown");
        assert_eq!(circuit.state(), CircuitState::TearingDown);
        circuit
            .begin_teardown()
            .expect("a second begin_teardown is a no-op");
        assert_eq!(circuit.state(), CircuitState::TearingDown);
        // Completing a begun teardown still emits the receipts once.
        let report = circuit.teardown().expect("complete the teardown");
        assert_eq!(report.receipts.len(), usize::from(MIN_HOPS));
        assert_eq!(circuit.state(), CircuitState::Closed);
        assert_eq!(circuit.teardown(), Err(CircuitError::AlreadyClosed));
    }

    #[test]
    fn duplicate_hop_index_is_rejected() {
        let mut circuit = Circuit::new(6, Duration::ZERO);
        circuit.start_establishing().expect("setup -> establishing");
        circuit.add_hop(test_hop(0)).expect("hop 0");
        assert_eq!(
            circuit.add_hop(test_hop(0)),
            Err(CircuitError::DuplicateHopIndex { hop_index: 0 })
        );
        assert_eq!(circuit.hop_count(), 1, "a rejected hop must not be stored");
    }

    #[test]
    fn minimum_hop_count_is_enforced() {
        let mut circuit = Circuit::new(7, Duration::ZERO);
        circuit.start_establishing().expect("setup -> establishing");
        circuit.add_hop(test_hop(0)).expect("hop 0");
        assert_eq!(
            circuit.finish_establishing(),
            Err(CircuitError::TooFewHops {
                min: MIN_HOPS,
                found: 1
            })
        );
        assert_eq!(circuit.state(), CircuitState::Establishing);
        circuit.add_hop(test_hop(1)).expect("hop 1");
        circuit
            .finish_establishing()
            .expect("two hops satisfy the minimum");
        assert_eq!(circuit.state(), CircuitState::Established);
    }

    #[test]
    fn maximum_hop_count_is_enforced() {
        let mut circuit = Circuit::new(8, Duration::ZERO);
        circuit.start_establishing().expect("setup -> establishing");
        for index in 0..MAX_HOPS {
            circuit
                .add_hop(test_hop(index))
                .expect("hop within the maximum");
        }
        assert_eq!(
            circuit.add_hop(test_hop(MAX_HOPS)),
            Err(CircuitError::TooManyHops {
                max: MAX_HOPS,
                found: usize::from(MAX_HOPS)
            })
        );
        assert_eq!(circuit.hop_count(), usize::from(MAX_HOPS));
        circuit
            .finish_establishing()
            .expect("three hops are the legal maximum");
    }

    #[test]
    fn hop_keys_can_only_be_added_while_establishing() {
        let mut circuit = Circuit::new(9, Duration::ZERO);
        assert_eq!(
            circuit.add_hop(test_hop(0)),
            Err(CircuitError::WrongState {
                expected: CircuitState::Establishing,
                found: CircuitState::Setup
            })
        );
        circuit.start_establishing().expect("setup -> establishing");
        circuit.add_hop(test_hop(0)).expect("hop 0");
        circuit.add_hop(test_hop(1)).expect("hop 1");
        circuit
            .finish_establishing()
            .expect("establishing -> established");
        assert_eq!(
            circuit.add_hop(test_hop(2)),
            Err(CircuitError::WrongState {
                expected: CircuitState::Establishing,
                found: CircuitState::Established
            })
        );
        circuit.teardown().expect("teardown");
        assert_eq!(
            circuit.add_hop(test_hop(2)),
            Err(CircuitError::AlreadyClosed)
        );
    }

    #[test]
    fn replay_window_rejects_duplicate_tags() {
        let mut circuit = established_circuit(10, MIN_HOPS);
        circuit.check_replay(0, 1).expect("first tag");
        assert_eq!(
            circuit.check_replay(0, 1),
            Err(CircuitError::ReplayRejected {
                hop_index: 0,
                tag: 1
            })
        );
        // A replay drops the packet; it does not tear the circuit down
        // (docs/architecture/data-plane.md §4.2).
        assert_eq!(circuit.state(), CircuitState::Established);
    }

    #[test]
    fn replay_window_rejects_out_of_window_tags() {
        let mut circuit = established_circuit(11, MIN_HOPS);
        circuit
            .check_replay(0, 1_000)
            .expect("window opens at 1000");
        // The window covers 873..=1000 (width 128, stars_crypto::replay::WINDOW).
        circuit
            .check_replay(0, 873)
            .expect("the lower edge is inside");
        assert_eq!(
            circuit.check_replay(0, 872),
            Err(CircuitError::ReplayRejected {
                hop_index: 0,
                tag: 872
            })
        );
    }

    #[test]
    fn replay_window_accepts_in_order_tags() {
        let mut circuit = established_circuit(12, MIN_HOPS);
        for tag in 1..=5u32 {
            circuit
                .check_replay(0, tag)
                .expect("strictly increasing tags are fresh");
        }
        assert_eq!(circuit.highest_seen(0), Ok(5));
    }

    #[test]
    fn replay_window_accepts_reordering_within_window() {
        let mut circuit = established_circuit(13, MIN_HOPS);
        circuit.check_replay(0, 200).expect("newest tag");
        for tag in [199u32, 193, 73] {
            circuit
                .check_replay(0, tag)
                .expect("out-of-order tag inside the window");
        }
        for tag in [199u32, 193, 73] {
            assert_eq!(
                circuit.check_replay(0, tag),
                Err(CircuitError::ReplayRejected { hop_index: 0, tag })
            );
        }
    }

    #[test]
    fn replay_window_rejects_the_reserved_zero_tag() {
        let mut circuit = established_circuit(14, MIN_HOPS);
        // Tag 0 is reserved by stars_crypto::replay (sequence numbers start
        // at 1) and is rejected even on a fresh window.
        assert_eq!(
            circuit.check_replay(0, 0),
            Err(CircuitError::ReplayRejected {
                hop_index: 0,
                tag: 0
            })
        );
    }

    #[test]
    fn replay_windows_are_independent_per_hop() {
        let mut circuit = established_circuit(15, MAX_HOPS);
        for hop_index in 0..MAX_HOPS {
            circuit
                .check_replay(hop_index, 5)
                .expect("the same tag is fresh on every hop");
        }
        assert_eq!(
            circuit.check_replay(1, 5),
            Err(CircuitError::ReplayRejected {
                hop_index: 1,
                tag: 5
            })
        );
        for hop_index in 0..MAX_HOPS {
            assert_eq!(circuit.highest_seen(hop_index), Ok(5));
        }
    }

    #[test]
    fn replay_checks_reject_unknown_hops() {
        let mut circuit = established_circuit(16, MIN_HOPS);
        assert_eq!(
            circuit.check_replay(MAX_HOPS, 1),
            Err(CircuitError::UnknownHop {
                hop_index: MAX_HOPS
            })
        );
        assert_eq!(
            circuit.highest_seen(MAX_HOPS),
            Err(CircuitError::UnknownHop {
                hop_index: MAX_HOPS
            })
        );
        // A failed lookup advances nothing.
        assert_eq!(circuit.highest_seen(0), Ok(0));
    }

    #[test]
    fn data_plane_operations_fail_closed_outside_established() {
        let mut circuit = Circuit::new(9, Duration::ZERO);
        let wrong_state = |found: CircuitState| CircuitError::WrongState {
            expected: CircuitState::Established,
            found,
        };
        assert_eq!(
            circuit.check_replay(0, 1),
            Err(wrong_state(CircuitState::Setup))
        );
        assert_eq!(
            circuit.record_relayed(0, 1),
            Err(wrong_state(CircuitState::Setup))
        );

        circuit.start_establishing().expect("setup -> establishing");
        assert_eq!(
            circuit.check_replay(0, 1),
            Err(wrong_state(CircuitState::Establishing))
        );

        circuit
            .begin_teardown()
            .expect("establishing -> tearing down");
        assert_eq!(
            circuit.check_replay(0, 1),
            Err(wrong_state(CircuitState::TearingDown))
        );

        circuit.teardown().expect("tearing down -> closed");
        assert_eq!(circuit.check_replay(0, 1), Err(CircuitError::AlreadyClosed));
        assert_eq!(
            circuit.record_relayed(0, 1),
            Err(CircuitError::AlreadyClosed)
        );
    }

    #[test]
    fn circuit_id_zero_is_a_valid_handle() {
        // docs/routing/packet-format.md §4.1 defines the circuit id as a
        // relay-local handle "assigned at setup" and reserves no value;
        // the stars-wire header codec round-trips id 0. There is no
        // 0-is-invalid convention to enforce, so Circuit::new accepts it.
        let circuit = Circuit::new(0, Duration::from_millis(3));
        assert_eq!(circuit.id(), 0);
        assert_eq!(circuit.created_at(), Duration::from_millis(3));
        assert_eq!(circuit.state(), CircuitState::Setup);
    }

    #[test]
    fn usage_counters_accumulate_and_saturate() {
        let mut circuit = established_circuit(17, MIN_HOPS);
        circuit.record_relayed(0, 100).expect("record");
        circuit.record_relayed(0, 50).expect("record");
        assert_eq!(circuit.hops[0].bytes_relayed(), 150);
        circuit.record_relayed(0, u64::MAX).expect("record");
        assert_eq!(
            circuit.hops[0].bytes_relayed(),
            u64::MAX,
            "the counter must saturate, never wrap"
        );
    }

    #[test]
    fn usage_accounting_rejects_unknown_hops() {
        let mut circuit = established_circuit(18, MIN_HOPS);
        assert_eq!(
            circuit.record_relayed(9, 1),
            Err(CircuitError::UnknownHop { hop_index: 9 })
        );
    }

    #[test]
    fn debug_output_is_redacted() {
        let mut circuit = established_circuit(19, MIN_HOPS);
        circuit.record_relayed(0, 7).expect("record");
        let rendered = format!("{:?}", circuit.hops[0]);
        assert_eq!(
            rendered,
            "HopKeys { hop_index: 0, bytes_relayed: 7, keys_erased: false, .. }"
        );
        // Whole-circuit debug output carries structure only: the hop
        // records appear in their redacted form, never with key bytes.
        let circuit_debug = format!("{circuit:?}");
        assert!(circuit_debug.contains("Circuit"), "debug: {circuit_debug}");
        assert!(
            circuit_debug
                .contains("HopKeys { hop_index: 0, bytes_relayed: 7, keys_erased: false, .. }"),
            "debug: {circuit_debug}"
        );
    }

    #[test]
    fn state_display_names_are_lowercase() {
        assert_eq!(CircuitState::Setup.to_string(), "setup");
        assert_eq!(CircuitState::Establishing.to_string(), "establishing");
        assert_eq!(CircuitState::Established.to_string(), "established");
        assert_eq!(CircuitState::TearingDown.to_string(), "tearing-down");
        assert_eq!(CircuitState::Closed.to_string(), "closed");
    }

    #[test]
    fn error_messages_name_the_offending_values() {
        let rendered = CircuitError::IllegalTransition {
            from: CircuitState::Closed,
            to: CircuitState::Setup,
        }
        .to_string();
        assert!(rendered.contains("closed"), "message: {rendered}");
        assert!(rendered.contains("setup"), "message: {rendered}");

        let rendered = CircuitError::TooFewHops {
            min: MIN_HOPS,
            found: 1,
        }
        .to_string();
        assert!(rendered.contains('2'), "message: {rendered}");
        assert!(rendered.contains('1'), "message: {rendered}");

        let rendered = CircuitError::ReplayRejected {
            hop_index: 1,
            tag: 9,
        }
        .to_string();
        assert!(rendered.contains("replay"), "message: {rendered}");
        assert!(rendered.contains('9'), "message: {rendered}");

        let rendered = CircuitError::AlreadyClosed.to_string();
        assert!(rendered.contains("closed"), "message: {rendered}");
    }
}
