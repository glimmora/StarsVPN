//! Onion layer framing — hop hints and the per-layer length fields.
//!
//! Status: IMPLEMENTED (unaudited); every width below is a candidate until the
//! interoperability freeze (docs/routing/packet-format.md §7). This module is
//! the byte-level shape of one onion layer body as described in
//! docs/routing/packet-format.md §4.2–§4.3: the plaintext that a hop's AEAD
//! layer decrypts to. It is pure framing and performs **no cryptography**:
//! sealing and opening the nested AEAD layers (ChaCha20-Poly1305 under the
//! per-hop keys derived at circuit setup) is `stars_crypto::onion`, which
//! consumes this module so the two crates cannot disagree about the layout.
//!
//! ## Layer body layout (all integers big-endian)
//!
//! | Offset | Size | Field         | Type      |
//! |--------|------|---------------|-----------|
//! | 0      | 18   | `hop_hint`    | see below |
//! | 18     | 2    | `inner_len`   | `u16`     |
//! | 20     | 2    | `padding_len` | `u16`     |
//! | 22     | n    | inner payload | bytes     |
//! | 22 + n | m    | padding       | bytes     |
//!
//! The fixed part is [`LAYER_FIXED_BYTES`] (22) bytes; `inner_len +
//! padding_len` must consume the remaining buffer exactly — a body that
//! declares less or more than it carries is rejected, never padded or
//! truncated on the fly (fail closed at the parse boundary). The 16-byte AEAD
//! tag is appended by the AEAD construction and is therefore not part of this
//! layout.
//!
//! ## Hop hint (18 bytes)
//!
//! A hop hint is the authenticated forwarding directive a relay reads after
//! opening its layer (docs/routing/onion-routing.md §4.3): either the address
//! of the next hop, or the all-zero [`HopHint::DELIVER`] telling the exit hop
//! to deliver the inner payload.
//!
//! | Offset | Size | Field | Type  |
//! |--------|------|-------|-------|
//! | 0      | 16   | addr  | IPv6 address; IPv4 stored as the v4-mapped form `::ffff:a.b.c.d` |
//! | 16     | 2    | port  | `u16` |
//!
//! IPv4 and IPv6 share one 18-byte encoding so the hint width does not leak
//! the address family of the next hop. Consequences an implementer must know:
//!
//! * An IPv6 address that is itself in the v4-mapped range decodes to the
//!   equivalent IPv4 address (the two encodings are identical bytes).
//! * The all-zero encoding is reserved for [`HopHint::DELIVER`];
//!   [`HopHint::to_socket_addr`] returns `None` for it, so a relay can never
//!   mistake a deliver directive for a next hop. The price is that the IPv6
//!   unspecified address with port zero (`[::]:0`) is not a representable next
//!   hop — a relay never listens there.
//!
//! Like the fixed header, this framing is mirrored byte-for-byte by the four
//! platform clients (docs/clients/client-protocol.md §4.1), so it stays
//! dependency-free and explicit about endianness.

use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};

/// Encoded size of a hop hint: 16 address bytes plus a 2-byte port.
pub const HOP_HINT_BYTES: usize = 18;

/// Size of the address part of a hop hint (an IPv6 address; IPv4 is stored
/// v4-mapped inside it).
const ADDR_BYTES: usize = 16;

/// Offset of the big-endian port inside a hop hint.
const PORT_OFFSET: usize = ADDR_BYTES;

/// The first twelve bytes of the v4-mapped IPv6 encoding (`::ffff/96`): ten
/// zero bytes followed by `0xff 0xff`.
const V4_MAPPED_PREFIX: [u8; 12] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff];

/// Fixed part of a layer body: hop hint (18) + inner length (2) + padding
/// length (2).
pub const LAYER_FIXED_BYTES: usize = 22;

/// An authenticated per-hop forwarding directive: the next hop's address, or
/// [`HopHint::DELIVER`] for "this hop is the exit; deliver the payload".
///
/// Build with [`HopHint::next_hop`] or the [`HopHint::DELIVER`] constant;
/// inspect with [`HopHint::to_socket_addr`] and [`HopHint::is_deliver`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HopHint([u8; HOP_HINT_BYTES]);

impl HopHint {
    /// The deliver directive (all-zero encoding): the hop that reads it is the
    /// exit and forwards the inner payload to the destination instead of to
    /// another relay.
    pub const DELIVER: HopHint = HopHint([0u8; HOP_HINT_BYTES]);

    /// Encodes a next-hop address. IPv4 is stored as the v4-mapped IPv6 form
    /// (`::ffff:a.b.c.d`, 16 bytes); the port is big-endian at bytes 16..18.
    pub fn next_hop(addr: SocketAddr) -> HopHint {
        let mut bytes = [0u8; HOP_HINT_BYTES];
        match addr.ip() {
            IpAddr::V4(v4) => {
                bytes[..V4_MAPPED_PREFIX.len()].copy_from_slice(&V4_MAPPED_PREFIX);
                bytes[V4_MAPPED_PREFIX.len()..ADDR_BYTES].copy_from_slice(&v4.octets());
            }
            IpAddr::V6(v6) => bytes[..ADDR_BYTES].copy_from_slice(&v6.octets()),
        }
        bytes[PORT_OFFSET..].copy_from_slice(&addr.port().to_be_bytes());
        HopHint(bytes)
    }

    /// The next-hop address this hint encodes, or `None` when the hint is the
    /// reserved [`HopHint::DELIVER`] encoding (see the module docs for the
    /// `[::]:0` consequence).
    pub fn to_socket_addr(&self) -> Option<SocketAddr> {
        if self.is_deliver() {
            return None;
        }
        let port = self.port();
        if self.0[..V4_MAPPED_PREFIX.len()] == V4_MAPPED_PREFIX {
            let octets: [u8; 4] = [self.0[12], self.0[13], self.0[14], self.0[15]];
            Some(SocketAddr::new(IpAddr::V4(Ipv4Addr::from(octets)), port))
        } else {
            let mut octets = [0u8; 16];
            octets.copy_from_slice(&self.0[..ADDR_BYTES]);
            Some(SocketAddr::new(IpAddr::V6(Ipv6Addr::from(octets)), port))
        }
    }

    /// Whether this is the deliver directive (all-zero encoding).
    pub fn is_deliver(&self) -> bool {
        self.0 == [0u8; HOP_HINT_BYTES]
    }

    /// The raw 18-byte encoding (the exact bytes placed at the start of a
    /// layer body).
    pub fn as_bytes(&self) -> &[u8; HOP_HINT_BYTES] {
        &self.0
    }

    /// The big-endian port field.
    fn port(&self) -> u16 {
        u16::from_be_bytes([self.0[PORT_OFFSET], self.0[PORT_OFFSET + 1]])
    }
}

/// One decoded onion layer body: the hop hint, the declared padding length,
/// and the inner payload. The padding bytes themselves follow `inner` in the
/// decoded buffer and are not returned (the padding policy engine of
/// docs/routing/traffic-obfuscation.md decides what to check them for).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LayerBody<'a> {
    /// The forwarding directive authenticated by this layer.
    pub hop_hint: HopHint,
    /// Padding bytes appended after `inner` in this layer.
    pub padding_len: u16,
    /// The enclosed payload: the next layer's ciphertext for a relaying hop,
    /// the plaintext for the exit hop.
    pub inner: &'a [u8],
}

/// Framing failures for the layer body codec.
///
/// A body that fails to decode was produced by a buggy or malicious peer (the
/// AEAD layer already authenticated it), so callers drop the packet and count
/// it under `MESSAGE_MALFORMED` (docs/api/errors.md §4.2); nothing is forwarded.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OnionFrameError {
    /// The buffer is shorter than the fixed [`LAYER_FIXED_BYTES`] part.
    Truncated,
    /// `inner_len + padding_len` does not exactly consume the bytes after the
    /// fixed part (the body declares less or more than it carries).
    LengthMismatch,
    /// The inner payload or the padding exceeds the `u16` length field.
    InnerTooLarge,
}

impl std::fmt::Display for OnionFrameError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            OnionFrameError::Truncated => {
                write!(
                    f,
                    "layer body shorter than the {LAYER_FIXED_BYTES}-byte fixed part"
                )
            }
            OnionFrameError::LengthMismatch => write!(
                f,
                "layer body length fields do not exactly consume the buffer"
            ),
            OnionFrameError::InnerTooLarge => {
                write!(f, "inner payload or padding exceeds 65535 bytes")
            }
        }
    }
}

impl std::error::Error for OnionFrameError {}

/// Encodes a layer body: `hop_hint || inner_len (u16 BE) || padding_len (u16
/// BE) || inner || padding`. This is the plaintext handed to the hop's AEAD
/// layer; `padding` is appended verbatim (the caller generates it).
///
/// Fails with [`OnionFrameError::InnerTooLarge`] when `inner` or `padding` is
/// longer than a `u16` can declare.
pub fn encode_layer_body(
    hint: &HopHint,
    inner: &[u8],
    padding: &[u8],
) -> Result<Vec<u8>, OnionFrameError> {
    let inner_len = u16::try_from(inner.len()).map_err(|_| OnionFrameError::InnerTooLarge)?;
    let padding_len = u16::try_from(padding.len()).map_err(|_| OnionFrameError::InnerTooLarge)?;
    let mut out = Vec::with_capacity(LAYER_FIXED_BYTES + inner.len() + padding.len());
    out.extend_from_slice(hint.as_bytes());
    out.extend_from_slice(&inner_len.to_be_bytes());
    out.extend_from_slice(&padding_len.to_be_bytes());
    out.extend_from_slice(inner);
    out.extend_from_slice(padding);
    Ok(out)
}

/// Decodes a layer body from the AEAD plaintext of one hop's layer.
///
/// Fails closed: a buffer without the full fixed part is
/// [`OnionFrameError::Truncated`]; a body whose declared `inner_len +
/// padding_len` differs from the bytes actually present is
/// [`OnionFrameError::LengthMismatch`].
pub fn decode_layer_body(plaintext: &[u8]) -> Result<LayerBody<'_>, OnionFrameError> {
    if plaintext.len() < LAYER_FIXED_BYTES {
        return Err(OnionFrameError::Truncated);
    }
    let mut hint_bytes = [0u8; HOP_HINT_BYTES];
    hint_bytes.copy_from_slice(&plaintext[..HOP_HINT_BYTES]);
    let inner_len = u16::from_be_bytes([plaintext[HOP_HINT_BYTES], plaintext[HOP_HINT_BYTES + 1]]);
    let padding_len =
        u16::from_be_bytes([plaintext[HOP_HINT_BYTES + 2], plaintext[HOP_HINT_BYTES + 3]]);
    let declared_len = LAYER_FIXED_BYTES + usize::from(inner_len) + usize::from(padding_len);
    if plaintext.len() != declared_len {
        return Err(OnionFrameError::LengthMismatch);
    }
    let inner_end = LAYER_FIXED_BYTES + usize::from(inner_len);
    let inner = &plaintext[LAYER_FIXED_BYTES..inner_end];
    Ok(LayerBody {
        hop_hint: HopHint(hint_bytes),
        padding_len,
        inner,
    })
}

#[cfg(test)]
mod tests {
    use super::{
        decode_layer_body, encode_layer_body, HopHint, LayerBody, OnionFrameError, HOP_HINT_BYTES,
        LAYER_FIXED_BYTES,
    };
    use std::net::SocketAddr;
    use std::str::FromStr;

    #[test]
    fn hop_hint_socket_addr_roundtrip_v4_and_v6() {
        let v4 = SocketAddr::from_str("203.0.113.7:4433").expect("valid IPv4 socket address");
        let hint = HopHint::next_hop(v4);
        // IPv4 is stored as the v4-mapped IPv6 form: ten zeros, 0xffff, octets.
        let mut expected = [0u8; HOP_HINT_BYTES];
        expected[10] = 0xff;
        expected[11] = 0xff;
        expected[12..16].copy_from_slice(&[203, 0, 113, 7]);
        expected[16..18].copy_from_slice(&4433u16.to_be_bytes());
        assert_eq!(hint.as_bytes(), &expected);
        assert_eq!(hint.to_socket_addr(), Some(v4));
        assert!(!hint.is_deliver());

        let v6 = SocketAddr::from_str("[2001:db8::1]:8445").expect("valid IPv6 socket address");
        let hint = HopHint::next_hop(v6);
        assert_eq!(hint.to_socket_addr(), Some(v6));
        assert!(!hint.is_deliver());
        // A v4-mapped IPv6 address encodes identically to the IPv4 form and
        // therefore decodes to the IPv4 address (documented normalization).
        let mapped = SocketAddr::from_str("[::ffff:203.0.113.7]:4433").expect("valid IPv6");
        assert_eq!(HopHint::next_hop(mapped), HopHint::next_hop(v4));

        // Extremes survive too: maximal port, link-local, multicast.
        let max_port = SocketAddr::from_str("198.51.100.1:65535").expect("valid IPv4");
        assert_eq!(HopHint::next_hop(max_port).to_socket_addr(), Some(max_port));
        let link_local = SocketAddr::from_str("[fe80::1%0]:1").expect("valid IPv6");
        assert_eq!(
            HopHint::next_hop(link_local).to_socket_addr(),
            Some(link_local)
        );
    }

    #[test]
    fn deliver_hint_is_all_zero() {
        assert_eq!(HopHint::DELIVER.as_bytes(), &[0u8; HOP_HINT_BYTES]);
        assert!(HopHint::DELIVER.is_deliver());
        // The deliver directive carries no next hop: it must never decode to
        // an address a relay could forward to.
        assert_eq!(HopHint::DELIVER.to_socket_addr(), None);
        // The reserved encoding is reachable only through the unspecified
        // address with port zero, which no relay listens on.
        let unspecified = SocketAddr::from_str("[::]:0").expect("valid IPv6");
        assert!(HopHint::next_hop(unspecified).is_deliver());
        let v4_unspecified = SocketAddr::from_str("0.0.0.0:0").expect("valid IPv4");
        // IPv4 is v4-mapped, so 0.0.0.0:0 is NOT the deliver encoding.
        assert!(!HopHint::next_hop(v4_unspecified).is_deliver());
    }

    #[test]
    fn layer_body_roundtrip() {
        let inner = b"the next layer's ciphertext, or the exit's plaintext";
        let padding = [0x5au8; 13];
        let hint = HopHint::next_hop(SocketAddr::from_str("192.0.2.10:9701").expect("valid"));
        let body = encode_layer_body(&hint, inner, &padding).expect("encodes");
        assert_eq!(body.len(), LAYER_FIXED_BYTES + inner.len() + padding.len());

        // Golden layout: hint, inner_len, padding_len, inner, padding.
        assert_eq!(&body[..HOP_HINT_BYTES], hint.as_bytes());
        assert_eq!(
            &body[HOP_HINT_BYTES..HOP_HINT_BYTES + 2],
            &u16::try_from(inner.len()).expect("fits").to_be_bytes()
        );
        assert_eq!(&body[20..22], &13u16.to_be_bytes());
        assert_eq!(
            &body[LAYER_FIXED_BYTES..LAYER_FIXED_BYTES + inner.len()],
            inner
        );
        assert_eq!(&body[LAYER_FIXED_BYTES + inner.len()..], &padding);

        let decoded = decode_layer_body(&body).expect("decodes");
        assert_eq!(
            decoded,
            LayerBody {
                hop_hint: hint,
                padding_len: 13,
                inner,
            }
        );

        // The deliver hint and empty inner/padding are both legal.
        let deliver = encode_layer_body(&HopHint::DELIVER, b"payload", &[]).expect("encodes");
        let decoded = decode_layer_body(&deliver).expect("decodes");
        assert!(decoded.hop_hint.is_deliver());
        assert_eq!(decoded.padding_len, 0);
        assert_eq!(decoded.inner, b"payload");
        let empty = encode_layer_body(&HopHint::DELIVER, &[], &[]).expect("encodes");
        assert_eq!(empty.len(), LAYER_FIXED_BYTES);
        assert_eq!(
            decode_layer_body(&empty).expect("decodes"),
            LayerBody {
                hop_hint: HopHint::DELIVER,
                padding_len: 0,
                inner: &[]
            }
        );
    }

    #[test]
    fn truncated_and_overlong_bodies_rejected() {
        let hint = HopHint::next_hop(SocketAddr::from_str("192.0.2.10:9701").expect("valid"));
        let body = encode_layer_body(&hint, b"0123456789", &[0u8; 4]).expect("encodes");

        // Anything shorter than the fixed part is truncated.
        assert_eq!(decode_layer_body(&[]), Err(OnionFrameError::Truncated));
        assert_eq!(
            decode_layer_body(&body[..LAYER_FIXED_BYTES - 1]),
            Err(OnionFrameError::Truncated)
        );

        // Declared lengths must match the buffer exactly: too few bytes ...
        let mut short = body.clone();
        short.truncate(short.len() - 1);
        assert_eq!(
            decode_layer_body(&short),
            Err(OnionFrameError::LengthMismatch)
        );
        // ... and too many bytes are both refused.
        let mut long = body.clone();
        long.push(0xff);
        assert_eq!(
            decode_layer_body(&long),
            Err(OnionFrameError::LengthMismatch)
        );
        // A bare fixed part that still declares payload is short, not valid.
        assert_eq!(
            decode_layer_body(&body[..LAYER_FIXED_BYTES]),
            Err(OnionFrameError::LengthMismatch)
        );

        // Length fields that do not fit u16 are refused at encode time.
        let huge_inner = vec![0u8; usize::from(u16::MAX) + 1];
        assert_eq!(
            encode_layer_body(&hint, &huge_inner, &[]),
            Err(OnionFrameError::InnerTooLarge)
        );
        let huge_padding = vec![0u8; usize::from(u16::MAX) + 1];
        assert_eq!(
            encode_layer_body(&hint, &[], &huge_padding),
            Err(OnionFrameError::InnerTooLarge)
        );
        // The exact u16 ceiling is accepted.
        let max_inner = vec![0u8; usize::from(u16::MAX)];
        let encoded = encode_layer_body(&hint, &max_inner, &[]).expect("encodes");
        let decoded = decode_layer_body(&encoded).expect("decodes");
        assert_eq!(decoded.inner.len(), usize::from(u16::MAX));
    }
}
