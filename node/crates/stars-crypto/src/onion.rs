//! AEAD-backed onion packet construction (seal) and layered verification
//! (peel) — the data-plane half of ADR-0011, layered per ADR-0012.
//!
//! ## Construction
//!
//! The client seals one layer per hop, innermost (exit) first:
//!
//! 1. the innermost layer body wraps the plaintext payload;
//! 2. each body is `hint || inner_len || padding_len || inner || padding`
//!    (the framing codec lives in [`stars_wire::onion`], dependency-free so
//!    the platform clients can mirror it);
//! 3. the body is sealed with ChaCha20-Poly1305 under the hop's
//!    [`DirectionKeys`], binding the hop's fixed [`PacketHeader`] as
//!    associated data;
//! 4. the packet becomes `header || ciphertext || tag`, and the next-outer
//!    layer wraps that whole packet the same way.
//!
//! Every hop therefore sees only its own header, its own hop hint and its
//! own plaintext layer — never the route, never another hop's keys.
//!
//! ## Peeling order (deliberate deviation)
//!
//! [`peel_onion`] authenticates the AEAD layer BEFORE advancing the replay
//! window. docs/adr/0011-onion-routing.md §4.3 lists the replay check
//! first, but an unauthenticated packet must not be able to slide the
//! window (the WireGuard ordering); the deviation is documented here and
//! the design doc records it as an implementation note.
//!
//! ## Overhead accounting
//!
//! [`PER_HOP_OVERHEAD`] is the fixed cost of one layer: 16 header bytes +
//! 22 body-framing bytes + 16 AEAD tag bytes. [`max_payload`] subtracts
//! the per-hop overhead from the wire [`MAX_PAYLOAD`] ceiling so callers
//! can size tunnel MTUs without fragmentation.
//!
//! Status: IMPLEMENTED (unaudited) — candidate constants, no external
//! review yet (SPEC-CANON.md §0 honesty rules).

use crate::aead::{Aead, AeadError};
use crate::aead_chacha::AeadChacha20Poly1305;
use crate::hybrid::DirectionKeys;
use crate::replay::ReplayWindow;
use stars_wire::onion::{decode_layer_body, encode_layer_body, HopHint, LAYER_FIXED_BYTES};
use stars_wire::{HeaderError, PacketHeader, HEADER_SIZE, MAX_PAYLOAD};

/// Length of the AEAD tag appended to every layer (ChaCha20-Poly1305).
const TAG_BYTES: usize = 16;

/// Direction of travel, bound into every layer's associated data so a
/// forward packet can never be replayed into the return path.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Direction {
    /// Client → exit (the client seals, each hop peels).
    Forward,
    /// Exit → client (the exit seals, the client peels).
    Return,
}

impl Direction {
    /// Single-byte domain separator used in the associated data.
    pub fn as_byte(self) -> u8 {
        match self {
            Direction::Forward => 1,
            Direction::Return => 2,
        }
    }
}

/// One hop's sealing parameters: the hop's keys, the fixed header the hop
/// will authenticate, the hop hint the hop reads after peeling, and the
/// padding appended inside this layer.
#[derive(Clone, Copy)]
pub struct LayerSpec<'a> {
    /// Direction keys of the hop that peels this layer.
    pub keys: &'a DirectionKeys,
    /// Fixed header this hop authenticates as associated data. The
    /// `payload_len`/`padding_len` fields are overwritten from the layer
    /// geometry at seal time.
    pub header: PacketHeader,
    /// Where this hop forwards the peeled packet (the exit layer carries
    /// [`HopHint::DELIVER`]).
    pub hop_hint: HopHint,
    /// Padding bytes appended inside this layer's body.
    pub padding: &'a [u8],
}

/// A successfully peeled layer: the authenticated header, the hop hint the
/// hop must act on, and the next packet (or the plaintext at the exit).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PeeledPacket {
    /// The header that was bound as associated data for this layer.
    pub header: PacketHeader,
    /// Routing hint carried inside this layer.
    pub hop_hint: HopHint,
    /// Padding length declared by the sender for this layer.
    pub padding_len: u16,
    /// The enclosed packet for the next hop, or the plaintext payload at
    /// the exit hop (where `hop_hint.is_deliver()`).
    pub inner: Vec<u8>,
}

/// Fixed byte cost of one onion layer: header + body framing + AEAD tag.
pub const PER_HOP_OVERHEAD: usize = HEADER_SIZE + LAYER_FIXED_BYTES + TAG_BYTES;

/// Maximum plaintext payload that fits after `hops` layers of overhead.
///
/// Three default hops leave 1,400 − 3 × 54 = 1,238 bytes.
pub fn max_payload(hops: usize) -> usize {
    MAX_PAYLOAD as usize - hops * PER_HOP_OVERHEAD
}

/// Per-packet nonce for one layer: the direction's 4-byte prefix followed
/// by the packet counter in little-endian order.
pub fn layer_nonce(prefix: &[u8; 4], counter: u64) -> [u8; 12] {
    let mut nonce = [0u8; 12];
    nonce[..4].copy_from_slice(prefix);
    nonce[4..].copy_from_slice(&counter.to_le_bytes());
    nonce
}

/// Associated data for one layer: the 16 header bytes plus the direction
/// byte, so a forward layer can never be replayed into the return path.
pub fn layer_aad(header_bytes: &[u8; HEADER_SIZE], direction: Direction) -> [u8; HEADER_SIZE + 1] {
    let mut aad = [0u8; HEADER_SIZE + 1];
    aad[..HEADER_SIZE].copy_from_slice(header_bytes);
    aad[HEADER_SIZE] = direction.as_byte();
    aad
}

/// Failures reported by the onion construction. Every failure is
/// fail-closed: nothing is forwarded and no state advances.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OnionError {
    /// The fixed header failed to decode or validate.
    Header(HeaderError),
    /// The packet is shorter than the fixed header.
    Truncated,
    /// The declared payload length does not match the actual ciphertext.
    PayloadLengthMismatch,
    /// AEAD authentication failed (tampering, wrong key or wrong
    /// direction) — the packet is dropped.
    AuthenticationFailed,
    /// The packet's counter was already accepted (replay).
    ReplayDetected,
    /// The decrypted layer body violated the framing rules.
    BodyMalformed(&'static str),
    /// The payload does not fit after the per-hop overhead.
    PayloadTooLarge,
}

impl std::fmt::Display for OnionError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            OnionError::Header(err) => write!(f, "header error: {err}"),
            OnionError::Truncated => write!(f, "packet shorter than the fixed header"),
            OnionError::PayloadLengthMismatch => write!(f, "payload length mismatch"),
            OnionError::AuthenticationFailed => write!(f, "AEAD authentication failed"),
            OnionError::ReplayDetected => write!(f, "replayed packet rejected"),
            OnionError::BodyMalformed(reason) => write!(f, "malformed layer body: {reason}"),
            OnionError::PayloadTooLarge => write!(f, "payload exceeds the layered MTU"),
        }
    }
}

impl std::error::Error for OnionError {}

impl From<HeaderError> for OnionError {
    fn from(err: HeaderError) -> Self {
        OnionError::Header(err)
    }
}

/// Seals `payload` through every layer in `layers`, outermost first.
///
/// `layers[0]` is the entry hop's layer; the LAST layer must carry
/// [`HopHint::DELIVER`] (the exit hop). Each layer's header
/// `payload_len`/`padding_len` fields are overwritten from the actual
/// layer geometry, so callers only need to fill the routing fields.
pub fn seal_onion(
    payload: &[u8],
    layers: &[LayerSpec<'_>],
    direction: Direction,
) -> Result<Vec<u8>, OnionError> {
    if layers.is_empty() {
        return Err(OnionError::BodyMalformed("no layers"));
    }
    if !layers[layers.len() - 1].hop_hint.is_deliver() {
        return Err(OnionError::BodyMalformed(
            "the exit layer must carry the DELIVER hint",
        ));
    }
    if payload.len() > max_payload(layers.len()) {
        return Err(OnionError::PayloadTooLarge);
    }

    let mut packet: Vec<u8> = payload.to_vec();
    for layer in layers.iter().rev() {
        let padding_len =
            u16::try_from(layer.padding.len()).map_err(|_| OnionError::PayloadTooLarge)?;
        let body = encode_layer_body(&layer.hop_hint, &packet, layer.padding)
            .map_err(|_| OnionError::BodyMalformed("layer framing"))?;
        let payload_len = u16::try_from(body.len()).map_err(|_| OnionError::PayloadTooLarge)?;

        let mut header = layer.header;
        header.payload_len = payload_len;
        header.padding_len = padding_len;
        let header_bytes = header.encode()?;

        let nonce = layer_nonce(&layer.keys.nonce_prefix, u64::from(header.replay_tag));
        let aad = layer_aad(&header_bytes, direction);
        let ciphertext = AeadChacha20Poly1305::seal(layer.keys.key.as_ref(), &nonce, &aad, &body)
            .map_err(map_aead_error)?;

        packet = header_bytes.to_vec();
        packet.extend_from_slice(&ciphertext);
    }
    Ok(packet)
}

/// Peels one layer: decodes and validates the header, authenticates the
/// AEAD layer, parses the layer body, and only then advances the replay
/// window (WireGuard ordering — see the module docs).
pub fn peel_onion(
    packet: &[u8],
    keys: &DirectionKeys,
    direction: Direction,
    window: &mut ReplayWindow,
) -> Result<PeeledPacket, OnionError> {
    if packet.len() < HEADER_SIZE {
        return Err(OnionError::Truncated);
    }
    let (header_bytes, ciphertext) = packet.split_at(HEADER_SIZE);
    let header = PacketHeader::decode(header_bytes)?;

    let body_len = usize::from(header.payload_len);
    if ciphertext.len() != body_len + TAG_BYTES {
        return Err(OnionError::PayloadLengthMismatch);
    }

    let mut header_array = [0u8; HEADER_SIZE];
    header_array.copy_from_slice(header_bytes);
    let aad = layer_aad(&header_array, direction);
    let nonce = layer_nonce(&keys.nonce_prefix, u64::from(header.replay_tag));
    let body = AeadChacha20Poly1305::open(keys.key.as_ref(), &nonce, &aad, ciphertext)
        .map_err(map_aead_error)?;

    let framed =
        decode_layer_body(&body).map_err(|_| OnionError::BodyMalformed("layer framing"))?;

    // Replay is checked only after the packet authenticated: an unauthenticated
    // sender must not be able to slide the window.
    if !window.check_and_accept(u64::from(header.replay_tag)) {
        return Err(OnionError::ReplayDetected);
    }

    Ok(PeeledPacket {
        header,
        hop_hint: framed.hop_hint,
        padding_len: framed.padding_len,
        inner: framed.inner.to_vec(),
    })
}

fn map_aead_error(err: AeadError) -> OnionError {
    match err {
        AeadError::AuthenticationFailed => OnionError::AuthenticationFailed,
        AeadError::InvalidKeyLength => OnionError::BodyMalformed("key length"),
        AeadError::InvalidNonceLength => OnionError::BodyMalformed("nonce length"),
    }
}

#[cfg(test)]
mod tests {
    use super::{
        layer_aad, layer_nonce, max_payload, peel_onion, seal_onion, Direction, LayerSpec,
        OnionError, PER_HOP_OVERHEAD,
    };
    use crate::aead_chacha::AeadChacha20Poly1305;
    use crate::hybrid::DirectionKeys;
    use crate::replay::ReplayWindow;
    use stars_wire::onion::HopHint;
    use stars_wire::PacketHeader;
    use std::net::SocketAddr;
    use zeroize::Zeroizing;

    fn keys(seed: u8) -> DirectionKeys {
        DirectionKeys {
            key: Zeroizing::new([seed; 32]),
            nonce_prefix: [seed, 0xA1, 0xA2, 0xA3],
        }
    }

    fn header(hop_index: u8, replay_tag: u32) -> PacketHeader {
        PacketHeader::new(0x0301, 0xC0FF_EE01, hop_index, replay_tag, 0, 0).expect("valid header")
    }

    fn addr(port: u16) -> SocketAddr {
        SocketAddr::from(([203u8, 0, 113, port as u8], port))
    }

    /// Per-hop forward keys for a three-hop circuit (entry, middle, exit).
    fn hop_keys() -> [DirectionKeys; 3] {
        [keys(1), keys(2), keys(3)]
    }

    /// Builds a three-hop layer stack over caller-owned keys; hints point
    /// entry -> middle -> exit -> DELIVER.
    fn layers_for(hop_keys: &[DirectionKeys; 3]) -> Vec<LayerSpec<'_>> {
        vec![
            LayerSpec {
                keys: &hop_keys[0],
                header: header(0, 10),
                hop_hint: HopHint::next_hop(addr(2)),
                padding: &[0u8; 4],
            },
            LayerSpec {
                keys: &hop_keys[1],
                header: header(1, 20),
                hop_hint: HopHint::next_hop(addr(3)),
                padding: &[0u8; 8],
            },
            LayerSpec {
                keys: &hop_keys[2],
                header: header(2, 30),
                hop_hint: HopHint::DELIVER,
                padding: &[],
            },
        ]
    }

    #[test]
    fn three_hop_seal_peel_roundtrip() {
        let payload = b"starsvpn onion roundtrip payload".to_vec();
        let hop_keys = hop_keys();
        let layers = layers_for(&hop_keys);
        let packet = seal_onion(&payload, &layers, Direction::Forward).expect("seal");
        assert!(packet.len() <= 1400, "packet exceeds the wire ceiling");

        let mut window = ReplayWindow::new();
        let entry =
            peel_onion(&packet, &hop_keys[0], Direction::Forward, &mut window).expect("entry peel");
        assert_eq!(entry.hop_hint, HopHint::next_hop(addr(2)));
        assert_eq!(entry.padding_len, 4);

        let middle = peel_onion(&entry.inner, &hop_keys[1], Direction::Forward, &mut window)
            .expect("middle peel");
        assert_eq!(middle.hop_hint, HopHint::next_hop(addr(3)));
        assert_eq!(middle.padding_len, 8);

        let exit = peel_onion(&middle.inner, &hop_keys[2], Direction::Forward, &mut window)
            .expect("exit peel");
        assert!(exit.hop_hint.is_deliver());
        assert_eq!(exit.inner, payload);
    }

    #[test]
    fn tampering_any_layer_fails_at_that_hop() {
        let payload = b"tamper me".to_vec();
        let hop_keys = hop_keys();
        let layers = layers_for(&hop_keys);
        let packet = seal_onion(&payload, &layers, Direction::Forward).expect("seal");

        // Outermost ciphertext tamper: the entry hop fails closed.
        let mut tampered = packet.clone();
        let last = tampered.len() - 1;
        tampered[last] ^= 0x01;
        let mut window = ReplayWindow::new();
        assert_eq!(
            peel_onion(&tampered, &hop_keys[0], Direction::Forward, &mut window),
            Err(OnionError::AuthenticationFailed)
        );

        // Tamper the middle layer's packet after the entry peel: the middle
        // hop fails, proving each layer authenticates independently.
        let mut window = ReplayWindow::new();
        let entry =
            peel_onion(&packet, &hop_keys[0], Direction::Forward, &mut window).expect("entry peel");
        let mut inner = entry.inner.clone();
        let last = inner.len() - 1;
        inner[last] ^= 0x80;
        assert_eq!(
            peel_onion(&inner, &hop_keys[1], Direction::Forward, &mut window),
            Err(OnionError::AuthenticationFailed)
        );
    }

    #[test]
    fn wrong_hop_key_fails() {
        let payload = b"wrong key".to_vec();
        let hop_keys = hop_keys();
        let layers = layers_for(&hop_keys);
        let packet = seal_onion(&payload, &layers, Direction::Forward).expect("seal");
        let mut window = ReplayWindow::new();
        // The middle hop's keys cannot open the entry hop's layer.
        assert_eq!(
            peel_onion(&packet, &hop_keys[1], Direction::Forward, &mut window),
            Err(OnionError::AuthenticationFailed)
        );
    }

    #[test]
    fn header_bit_flip_fails_every_layer() {
        let payload = b"header binding".to_vec();
        let hop_keys = hop_keys();
        let layers = layers_for(&hop_keys);
        let packet = seal_onion(&payload, &layers, Direction::Forward).expect("seal");
        let mut tampered = packet.clone();
        tampered[3] ^= 0x01; // inside the header (circuit_id)
        let mut window = ReplayWindow::new();
        assert_eq!(
            peel_onion(&tampered, &hop_keys[0], Direction::Forward, &mut window),
            Err(OnionError::AuthenticationFailed)
        );
    }

    #[test]
    fn forward_packet_cannot_be_peeled_with_return_keys() {
        let payload = b"direction binding".to_vec();
        let hop_keys = hop_keys();
        let layers = layers_for(&hop_keys);
        let packet = seal_onion(&payload, &layers, Direction::Forward).expect("seal");
        let mut window = ReplayWindow::new();
        // Same key bytes, wrong direction byte in the AAD.
        assert_eq!(
            peel_onion(&packet, &hop_keys[0], Direction::Return, &mut window),
            Err(OnionError::AuthenticationFailed)
        );
    }

    #[test]
    fn replayed_packet_rejected_by_window() {
        let payload = b"replay".to_vec();
        let hop_keys = hop_keys();
        let layers = layers_for(&hop_keys);
        let packet = seal_onion(&payload, &layers, Direction::Forward).expect("seal");
        let mut window = ReplayWindow::new();
        assert!(peel_onion(&packet, &hop_keys[0], Direction::Forward, &mut window).is_ok());
        // The same packet again: the counter is already accepted.
        assert_eq!(
            peel_onion(&packet, &hop_keys[0], Direction::Forward, &mut window),
            Err(OnionError::ReplayDetected)
        );
    }

    #[test]
    fn payload_overhead_enforced() {
        assert_eq!(PER_HOP_OVERHEAD, 54);
        assert_eq!(max_payload(3), 1238);
        let hop_keys = hop_keys();
        let layers = layers_for(&hop_keys);
        let too_big = vec![0u8; max_payload(3) + 1];
        assert_eq!(
            seal_onion(&too_big, &layers, Direction::Forward),
            Err(OnionError::PayloadTooLarge)
        );
        // The exact maximum still seals.
        let fits = vec![0u8; max_payload(3)];
        assert!(seal_onion(&fits, &layers, Direction::Forward).is_ok());
    }

    #[test]
    fn nonce_layout_prefix_plus_le_counter() {
        assert_eq!(
            layer_nonce(&[1, 2, 3, 4], 0x0102_0304_0506_0708),
            [1, 2, 3, 4, 8, 7, 6, 5, 4, 3, 2, 1]
        );
    }

    #[test]
    fn aad_binds_direction_byte() {
        let mut header_bytes = [0u8; 16];
        header_bytes[0] = 1;
        let forward = layer_aad(&header_bytes, Direction::Forward);
        let ret = layer_aad(&header_bytes, Direction::Return);
        assert_eq!(forward[16], 1);
        assert_eq!(ret[16], 2);
        assert_eq!(&forward[..16], &header_bytes[..]);
        assert_ne!(forward, ret);
    }

    #[test]
    fn suite_id_is_bound_through_the_header() {
        // The suite identifier travels in the header, so it is covered by
        // the associated data of every layer.
        let payload = b"suite binding".to_vec();
        let hop_keys = hop_keys();
        let layers = layers_for(&hop_keys);
        let packet = seal_onion(&payload, &layers, Direction::Forward).expect("seal");
        let mut window = ReplayWindow::new();
        let peeled =
            peel_onion(&packet, &hop_keys[0], Direction::Forward, &mut window).expect("peel");
        assert_eq!(peeled.header.suite_id, 0x0301);
        // The AEAD suite the layers are sealed with is the registry row for
        // ChaCha20-Poly1305, independent of the KEM suite carried in the header.
        assert_eq!(
            <AeadChacha20Poly1305 as crate::aead::Aead>::SUITE_ID,
            crate::aead::AEAD_CHACHA20_POLY1305
        );
    }
}
