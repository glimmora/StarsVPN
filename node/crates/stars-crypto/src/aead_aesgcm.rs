//! AES-256-GCM (NIST SP 800-38D) behind the [`crate::aead`] seam.
//!
//! The AEAD itself comes from the maintained `aes-gcm` crate
//! (SPEC-CANON.md §5); this module only adapts it to the seam's
//! slice-based, length-checked API and maps failures onto
//! [`AeadError`], exactly like [`crate::aead_chacha`]. The 16-byte
//! authentication tag is appended to the ciphertext (NIST SP 800-38D
//! §5.2.1 postfix form), which is the layout the onion layers
//! ([`crate::onion`]) and the handshake's key-confirmation tag
//! ([`crate::hybrid`]) consume.
//!
//! v1 status: the hardware-AES alternative to the ChaCha20-Poly1305
//! primary. The registry row ([`crate::aead::AEAD_AES_256_GCM`]) becomes
//! selectable, but the data plane still seals with ChaCha until suite
//! selection is wired into [`crate::onion`] (M3 follow-up).
//!
//! Nonce discipline is the caller's job: a 96-bit nonce must never repeat
//! under one key (NIST SP 800-38D §8). The data plane's per-hop,
//! per-direction nonce construction ([`crate::onion::layer_nonce`]) is
//! suite-agnostic and applies here unchanged.

use aes_gcm::aead::{Aead as _, KeyInit, Nonce, Payload};
use aes_gcm::{Aes256Gcm, Key};

use crate::aead::{Aead, AeadError, AEAD_AES_256_GCM};

/// AES-256-GCM (NIST SP 800-38D), the hardware-AES alternative AEAD
/// ([`crate::aead::AEAD_AES_256_GCM`]).
///
/// A unit struct: keys and nonces are explicit per-call values, never
/// object state, so the type carries nothing secret.
///
/// # Examples
///
/// ```
/// use stars_crypto::aead::Aead;
/// use stars_crypto::aead_aesgcm::AeadAes256Gcm;
///
/// let key = [0x42u8; 32];
/// let nonce = [7u8; 12];
/// let sealed = AeadAes256Gcm::seal(&key, &nonce, b"aad", b"payload").expect("seals");
/// let opened = AeadAes256Gcm::open(&key, &nonce, b"aad", &sealed).expect("authenticates");
/// assert_eq!(opened, b"payload");
/// ```
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AeadAes256Gcm;

impl AeadAes256Gcm {
    /// Builds the cipher from validated key and nonce lengths.
    ///
    /// The key is checked first, then the nonce, so a caller that passes
    /// both wrong learns about the key.
    fn cipher(key: &[u8], nonce: &[u8]) -> Result<(Aes256Gcm, Nonce<Aes256Gcm>), AeadError> {
        let key: &Key<Aes256Gcm> = key.try_into().map_err(|_| AeadError::InvalidKeyLength)?;
        let nonce: &Nonce<Aes256Gcm> = nonce
            .try_into()
            .map_err(|_| AeadError::InvalidNonceLength)?;
        Ok((Aes256Gcm::new(key), *nonce))
    }
}

impl Aead for AeadAes256Gcm {
    const SUITE_ID: u16 = AEAD_AES_256_GCM;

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
    use super::AeadAes256Gcm;
    use crate::aead::{Aead, AeadError, KEY_BYTES, NONCE_BYTES, TAG_BYTES};

    /// NIST SP 800-38D (the GCM specification) Appendix B, Test Cases 13
    /// and 14: the all-zero 256-bit key and the all-zero 96-bit IV.
    /// Case 13 encrypts the empty plaintext (the output is exactly the
    /// tag); case 14 encrypts 16 zero bytes.
    #[test]
    fn nist_gcm_spec_test_cases_13_and_14() {
        let key = [0u8; KEY_BYTES];
        let nonce = [0u8; NONCE_BYTES];

        // Test Case 13: empty plaintext, empty AAD -> empty ciphertext,
        // tag 530f8afbc74536b9a963b4f1c4cb738b.
        let sealed = AeadAes256Gcm::seal(&key, &nonce, &[], &[]).expect("seals");
        assert_eq!(sealed.len(), TAG_BYTES);
        assert_eq!(
            sealed,
            &[
                0x53, 0x0f, 0x8a, 0xfb, 0xc7, 0x45, 0x36, 0xb9, 0xa9, 0x63, 0xb4, 0xf1, 0xc4, 0xcb,
                0x73, 0x8b,
            ]
        );
        assert!(AeadAes256Gcm::open(&key, &nonce, &[], &sealed)
            .expect("opens")
            .is_empty());

        // Test Case 14: 16 zero plaintext bytes -> ciphertext
        // cea7403d4d606b6e074ec5d3baf39d18, tag d0d1c8a799996bf0265b98b5d48ab919.
        let plaintext = [0u8; 16];
        let sealed = AeadAes256Gcm::seal(&key, &nonce, &[], &plaintext).expect("seals");
        assert_eq!(sealed.len(), plaintext.len() + TAG_BYTES);
        let (ciphertext, tag) = sealed.split_at(plaintext.len());
        assert_eq!(
            ciphertext,
            &[
                0xce, 0xa7, 0x40, 0x3d, 0x4d, 0x60, 0x6b, 0x6e, 0x07, 0x4e, 0xc5, 0xd3, 0xba, 0xf3,
                0x9d, 0x18,
            ]
        );
        assert_eq!(
            tag,
            &[
                0xd0, 0xd1, 0xc8, 0xa7, 0x99, 0x99, 0x6b, 0xf0, 0x26, 0x5b, 0x98, 0xb5, 0xd4, 0x8a,
                0xb9, 0x19,
            ]
        );
        // Round trip under the same inputs.
        let opened = AeadAes256Gcm::open(&key, &nonce, &[], &sealed).expect("opens");
        assert_eq!(opened, plaintext);
    }

    /// The GCM proposal's sample vector with the counting key: the key is
    /// `00 01 .. 1f`, the IV `000000030000000000000000`, the plaintext 16
    /// zero bytes. Cross-verified RustCrypto vs OpenSSL; note it is not in
    /// the revised specification's Appendix B (the proposal's other samples
    /// were renumbered there as Test Cases 13-16).
    #[test]
    fn gcm_spec_sample_key_vector() {
        let key: [u8; KEY_BYTES] = core::array::from_fn(|i| i as u8);
        let nonce = [
            0x00, 0x00, 0x00, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        ];
        let plaintext = [0u8; 16];
        let sealed = AeadAes256Gcm::seal(&key, &nonce, &[], &plaintext).expect("seals");
        assert_eq!(sealed.len(), plaintext.len() + TAG_BYTES);
        let (ciphertext, tag) = sealed.split_at(plaintext.len());
        assert_eq!(
            ciphertext,
            &[
                0xbe, 0xa6, 0x15, 0x9c, 0xbb, 0x9b, 0x2a, 0x28, 0x30, 0x48, 0xcd, 0x60, 0x2c, 0x7e,
                0xc8, 0xdb,
            ]
        );
        assert_eq!(
            tag,
            &[
                0x46, 0x8f, 0x3b, 0xad, 0x9a, 0x1a, 0x8e, 0xf7, 0xf5, 0x44, 0x85, 0x76, 0x41, 0x11,
                0xda, 0x14,
            ]
        );
        // Round trip under the same inputs.
        let opened = AeadAes256Gcm::open(&key, &nonce, &[], &sealed).expect("opens");
        assert_eq!(opened, plaintext);
    }

    #[test]
    fn aad_mismatch_fails() {
        let key = [0x42u8; KEY_BYTES];
        let nonce = [7u8; NONCE_BYTES];
        let aad = [0x50u8, 0x51, 0x52, 0x53];
        let plaintext = b"payload";
        let sealed = AeadAes256Gcm::seal(&key, &nonce, &aad, plaintext).expect("seals");
        // Any AAD change, truncation, or omission must fail closed.
        let mut wrong = aad;
        wrong[3] ^= 0x01;
        assert_eq!(
            AeadAes256Gcm::open(&key, &nonce, &wrong, &sealed),
            Err(AeadError::AuthenticationFailed)
        );
        assert_eq!(
            AeadAes256Gcm::open(&key, &nonce, &aad[..aad.len() - 1], &sealed),
            Err(AeadError::AuthenticationFailed)
        );
        assert_eq!(
            AeadAes256Gcm::open(&key, &nonce, &[], &sealed),
            Err(AeadError::AuthenticationFailed)
        );
        // Ciphertext and tag tampering fail as well.
        let mut tampered = sealed.clone();
        tampered[0] ^= 0x01;
        assert_eq!(
            AeadAes256Gcm::open(&key, &nonce, &aad, &tampered),
            Err(AeadError::AuthenticationFailed)
        );
        let mut bad_tag = sealed.clone();
        let last = bad_tag.len() - 1;
        bad_tag[last] ^= 0x80;
        assert_eq!(
            AeadAes256Gcm::open(&key, &nonce, &aad, &bad_tag),
            Err(AeadError::AuthenticationFailed)
        );
        // A wrong nonce is an authentication failure, not a length error.
        let other_nonce = [0u8; NONCE_BYTES];
        assert_eq!(
            AeadAes256Gcm::open(&key, &other_nonce, &aad, &sealed),
            Err(AeadError::AuthenticationFailed)
        );
        // A short "ciphertext" (no room for a tag) fails closed too.
        assert_eq!(
            AeadAes256Gcm::open(&key, &nonce, &aad, &sealed[..TAG_BYTES - 1]),
            Err(AeadError::AuthenticationFailed)
        );
    }

    #[test]
    fn key_and_nonce_length_errors() {
        let key = [0x42u8; KEY_BYTES];
        let nonce = [7u8; NONCE_BYTES];
        let plaintext = b"payload";
        let sealed = AeadAes256Gcm::seal(&key, &nonce, &[], plaintext).expect("seals");
        for bad_len in [0usize, KEY_BYTES - 1, KEY_BYTES + 1] {
            let bad_key = vec![0u8; bad_len];
            assert_eq!(
                AeadAes256Gcm::seal(&bad_key, &nonce, &[], plaintext),
                Err(AeadError::InvalidKeyLength)
            );
            assert_eq!(
                AeadAes256Gcm::open(&bad_key, &nonce, &[], &sealed),
                Err(AeadError::InvalidKeyLength)
            );
        }
        for bad_len in [0usize, NONCE_BYTES - 1, NONCE_BYTES + 1] {
            let bad_nonce = vec![0u8; bad_len];
            assert_eq!(
                AeadAes256Gcm::seal(&key, &bad_nonce, &[], plaintext),
                Err(AeadError::InvalidNonceLength)
            );
            assert_eq!(
                AeadAes256Gcm::open(&key, &bad_nonce, &[], &sealed),
                Err(AeadError::InvalidNonceLength)
            );
        }
        // Both wrong: the key error wins (checked first).
        assert_eq!(
            AeadAes256Gcm::seal(&[], &[], &[], plaintext),
            Err(AeadError::InvalidKeyLength)
        );
        // Empty plaintext is legal and yields exactly the 16-byte tag.
        let empty = AeadAes256Gcm::seal(&key, &nonce, &[], &[]).expect("seals");
        assert_eq!(empty.len(), TAG_BYTES);
        assert!(AeadAes256Gcm::open(&key, &nonce, &[], &empty)
            .expect("opens")
            .is_empty());
    }
}
