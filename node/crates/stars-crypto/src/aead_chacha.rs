//! ChaCha20-Poly1305 (RFC 8439) behind the [`crate::aead`] seam.
//!
//! The AEAD itself comes from the maintained `chacha20poly1305` crate
//! (SPEC-CANON.md §5); this module only adapts it to the seam's
//! slice-based, length-checked API and maps failures onto
//! [`AeadError`]. The 16-byte authentication tag is appended to the
//! ciphertext (RFC 8439 §2.8), which is the layout the onion layers
//! ([`crate::onion`]) and the handshake's key-confirmation tag
//! ([`crate::hybrid`]) consume.
//!
//! Nonce discipline is the caller's job: a 96-bit nonce must never repeat
//! under one key. The data plane derives a per-hop, per-direction nonce
//! prefix at setup and builds every nonce as `prefix || counter`
//! ([`crate::onion::layer_nonce`]); the handshake uses the all-zero nonce
//! exactly once per derived confirmation key.

use chacha20poly1305::aead::{Aead as _, KeyInit, Payload};
use chacha20poly1305::{ChaCha20Poly1305, Key, Nonce};

use crate::aead::{Aead, AeadError, AEAD_CHACHA20_POLY1305};

/// ChaCha20-Poly1305 (RFC 8439), the v1 primary AEAD
/// ([`crate::aead::AEAD_CHACHA20_POLY1305`]).
///
/// A unit struct: keys and nonces are explicit per-call values, never
/// object state, so the type carries nothing secret.
///
/// # Examples
///
/// ```
/// use stars_crypto::aead::Aead;
/// use stars_crypto::aead_chacha::AeadChacha20Poly1305;
///
/// let key = [0x42u8; 32];
/// let nonce = [7u8; 12];
/// let sealed = AeadChacha20Poly1305::seal(&key, &nonce, b"aad", b"payload").expect("seals");
/// let opened = AeadChacha20Poly1305::open(&key, &nonce, b"aad", &sealed).expect("authenticates");
/// assert_eq!(opened, b"payload");
/// ```
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AeadChacha20Poly1305;

impl AeadChacha20Poly1305 {
    /// Builds the cipher from validated key and nonce lengths.
    ///
    /// The key is checked first, then the nonce, so a caller that passes
    /// both wrong learns about the key.
    fn cipher(key: &[u8], nonce: &[u8]) -> Result<(ChaCha20Poly1305, Nonce), AeadError> {
        let key: &Key = key.try_into().map_err(|_| AeadError::InvalidKeyLength)?;
        let nonce: &Nonce = nonce
            .try_into()
            .map_err(|_| AeadError::InvalidNonceLength)?;
        Ok((ChaCha20Poly1305::new(key), *nonce))
    }
}

impl Aead for AeadChacha20Poly1305 {
    const SUITE_ID: u16 = AEAD_CHACHA20_POLY1305;

    fn seal(
        key: &[u8],
        nonce: &[u8],
        associated_data: &[u8],
        plaintext: &[u8],
    ) -> Result<Vec<u8>, AeadError> {
        let (cipher, nonce) = Self::cipher(key, nonce)?;
        cipher
            .encrypt(
                &nonce,
                Payload {
                    msg: plaintext,
                    aad: associated_data,
                },
            )
            .map_err(|_| AeadError::AuthenticationFailed)
    }

    fn open(
        key: &[u8],
        nonce: &[u8],
        associated_data: &[u8],
        ciphertext_and_tag: &[u8],
    ) -> Result<Vec<u8>, AeadError> {
        let (cipher, nonce) = Self::cipher(key, nonce)?;
        cipher
            .decrypt(
                &nonce,
                Payload {
                    msg: ciphertext_and_tag,
                    aad: associated_data,
                },
            )
            .map_err(|_| AeadError::AuthenticationFailed)
    }
}

#[cfg(test)]
mod tests {
    use super::AeadChacha20Poly1305;
    use crate::aead::{Aead, AeadError, KEY_BYTES, NONCE_BYTES, TAG_BYTES};

    /// RFC 8439 §2.8.2 test vector (the AEAD section): the plaintext is the
    /// "sunscreen" quote, the key is `80..9f`, the nonce `07 00 00 00
    /// 40 41 42 43 44 45 46 47`, the AAD `50 51 52 53 c0..c7`.
    const PLAINTEXT: &[u8] = b"Ladies and Gentlemen of the class of '99: If I could \
         offer you only one tip for the future, sunscreen would be it.";

    fn rfc8439_inputs() -> ([u8; KEY_BYTES], [u8; NONCE_BYTES], Vec<u8>) {
        let key = core::array::from_fn(|i| 0x80 + i as u8);
        let nonce = [
            0x07, 0x00, 0x00, 0x00, 0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47,
        ];
        let aad: Vec<u8> = [
            0x50, 0x51, 0x52, 0x53, 0xc0, 0xc1, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7,
        ]
        .to_vec();
        (key, nonce, aad)
    }

    #[test]
    fn rfc8439_vector() {
        let (key, nonce, aad) = rfc8439_inputs();
        let sealed = AeadChacha20Poly1305::seal(&key, &nonce, &aad, PLAINTEXT).expect("seals");
        assert_eq!(sealed.len(), PLAINTEXT.len() + TAG_BYTES);
        let (ciphertext, tag) = sealed.split_at(PLAINTEXT.len());
        // RFC 8439 §2.8.2 pins the first 16 ciphertext bytes and the tag.
        assert_eq!(
            &ciphertext[..16],
            &[
                0xd3, 0x1a, 0x8d, 0x34, 0x64, 0x8e, 0x60, 0xdb, 0x7b, 0x86, 0xaf, 0xbc, 0x53, 0xef,
                0x7e, 0xc2,
            ]
        );
        assert_eq!(
            tag,
            &[
                0x1a, 0xe1, 0x0b, 0x59, 0x4f, 0x09, 0xe2, 0x6a, 0x7e, 0x90, 0x2e, 0xcb, 0xd0, 0x60,
                0x06, 0x91,
            ]
        );
        // Round trip under the same inputs.
        let opened = AeadChacha20Poly1305::open(&key, &nonce, &aad, &sealed).expect("opens");
        assert_eq!(opened, PLAINTEXT);
    }

    #[test]
    fn aad_mismatch_fails() {
        let (key, nonce, aad) = rfc8439_inputs();
        let sealed = AeadChacha20Poly1305::seal(&key, &nonce, &aad, PLAINTEXT).expect("seals");
        // Any AAD change, truncation, or omission must fail closed.
        let mut wrong = aad.clone();
        wrong[3] ^= 0x01;
        assert_eq!(
            AeadChacha20Poly1305::open(&key, &nonce, &wrong, &sealed),
            Err(AeadError::AuthenticationFailed)
        );
        assert_eq!(
            AeadChacha20Poly1305::open(&key, &nonce, &aad[..aad.len() - 1], &sealed),
            Err(AeadError::AuthenticationFailed)
        );
        assert_eq!(
            AeadChacha20Poly1305::open(&key, &nonce, &[], &sealed),
            Err(AeadError::AuthenticationFailed)
        );
        // Ciphertext and tag tampering fail as well, and the window state
        // is never touched by a failed open (the caller decides).
        let mut tampered = sealed.clone();
        tampered[0] ^= 0x01;
        assert_eq!(
            AeadChacha20Poly1305::open(&key, &nonce, &aad, &tampered),
            Err(AeadError::AuthenticationFailed)
        );
        let mut bad_tag = sealed.clone();
        let last = bad_tag.len() - 1;
        bad_tag[last] ^= 0x80;
        assert_eq!(
            AeadChacha20Poly1305::open(&key, &nonce, &aad, &bad_tag),
            Err(AeadError::AuthenticationFailed)
        );
        // A wrong nonce is an authentication failure, not a length error.
        let other_nonce = [0u8; NONCE_BYTES];
        assert_eq!(
            AeadChacha20Poly1305::open(&key, &other_nonce, &aad, &sealed),
            Err(AeadError::AuthenticationFailed)
        );
        // A short "ciphertext" (no room for a tag) fails closed too.
        assert_eq!(
            AeadChacha20Poly1305::open(&key, &nonce, &aad, &sealed[..TAG_BYTES - 1]),
            Err(AeadError::AuthenticationFailed)
        );
    }

    #[test]
    fn key_and_nonce_length_errors() {
        let (key, nonce, aad) = rfc8439_inputs();
        let sealed = AeadChacha20Poly1305::seal(&key, &nonce, &aad, PLAINTEXT).expect("seals");
        for bad_len in [0usize, KEY_BYTES - 1, KEY_BYTES + 1] {
            let bad_key = vec![0u8; bad_len];
            assert_eq!(
                AeadChacha20Poly1305::seal(&bad_key, &nonce, &aad, PLAINTEXT),
                Err(AeadError::InvalidKeyLength)
            );
            assert_eq!(
                AeadChacha20Poly1305::open(&bad_key, &nonce, &aad, &sealed),
                Err(AeadError::InvalidKeyLength)
            );
        }
        for bad_len in [0usize, NONCE_BYTES - 1, NONCE_BYTES + 1] {
            let bad_nonce = vec![0u8; bad_len];
            assert_eq!(
                AeadChacha20Poly1305::seal(&key, &bad_nonce, &aad, PLAINTEXT),
                Err(AeadError::InvalidNonceLength)
            );
            assert_eq!(
                AeadChacha20Poly1305::open(&key, &bad_nonce, &aad, &sealed),
                Err(AeadError::InvalidNonceLength)
            );
        }
        // Both wrong: the key error wins (checked first).
        assert_eq!(
            AeadChacha20Poly1305::seal(&[], &[], &aad, PLAINTEXT),
            Err(AeadError::InvalidKeyLength)
        );
        // Empty plaintext is legal and yields exactly the 16-byte tag.
        let empty = AeadChacha20Poly1305::seal(&key, &nonce, &[], &[]).expect("seals");
        assert_eq!(empty.len(), TAG_BYTES);
        assert!(AeadChacha20Poly1305::open(&key, &nonce, &[], &empty)
            .expect("opens")
            .is_empty());
    }
}
