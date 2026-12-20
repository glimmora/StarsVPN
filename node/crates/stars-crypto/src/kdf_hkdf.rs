//! HKDF-SHA-256 (RFC 5869) behind the [`crate::kdf`] seam.
//!
//! The extraction and expansion steps come from the maintained `hkdf` and
//! `sha2` crates (SPEC-CANON.md §5). This module adds the fail-closed
//! output-length policy the seam documents: a zero-length output is
//! [`KdfError::EmptyOutputRequested`] and a request beyond the construction's
//! expand limit (255 x 32 bytes for SHA-256, RFC 5869 §2.3) is
//! [`KdfError::OutputTooLong`] instead of a panic or a silently truncated key.
//!
//! The hybrid handshake is the main consumer: it extracts over both shared
//! secrets with the transcript as salt ([`crate::hybrid::combine`]) and
//! expands per-hop, per-direction keys from the resulting pseudorandom key
//! ([`crate::hybrid::HopKeyChain`]).

use hkdf::Hkdf;
use sha2::Sha256;

use crate::kdf::{Kdf, KdfError, KDF_HKDF_SHA256};

/// Hash length of SHA-256 and therefore the length of a pseudorandom key.
pub const PRK_BYTES: usize = 32;

/// Largest output HKDF-SHA-256 can produce: 255 blocks of 32 bytes
/// (RFC 5869 §2.3, the counter is a single byte starting at 1).
pub const MAX_OUTPUT_BYTES: usize = 255 * PRK_BYTES;

/// HKDF-SHA-256 (RFC 5869), the v1 KDF ([`crate::kdf::KDF_HKDF_SHA256`]).
///
/// `derive` runs extract-then-expand in one call: `salt` and `ikm` feed
/// the extract step, `info` binds the context (the handshake transcript or
/// a purpose label) into the expand step. A unit struct; nothing secret is
/// stored.
///
/// # Examples
///
/// ```
/// use stars_crypto::kdf::Kdf;
/// use stars_crypto::kdf_hkdf::KdfHkdfSha256;
///
/// let okm = KdfHkdfSha256::derive(b"input key material", b"salt", b"info", 32).expect("derives");
/// assert_eq!(okm.len(), 32);
/// // The same inputs always derive the same output.
/// assert_eq!(okm, KdfHkdfSha256::derive(b"input key material", b"salt", b"info", 32).expect("derives"));
/// ```
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct KdfHkdfSha256;

impl Kdf for KdfHkdfSha256 {
    const SUITE_ID: u16 = KDF_HKDF_SHA256;

    fn derive(
        ikm: &[u8],
        salt: &[u8],
        info: &[u8],
        output_len: usize,
    ) -> Result<Vec<u8>, KdfError> {
        if output_len == 0 {
            return Err(KdfError::EmptyOutputRequested);
        }
        if output_len > MAX_OUTPUT_BYTES {
            return Err(KdfError::OutputTooLong);
        }
        let hkdf = Hkdf::<Sha256>::new(Some(salt), ikm);
        let mut okm = vec![0u8; output_len];
        hkdf.expand(info, &mut okm)
            .map_err(|_| KdfError::OutputTooLong)?;
        Ok(okm)
    }
}

/// RFC 5869 extract step: `PRK = HMAC-SHA-256(salt, IKM)`.
///
/// An empty `salt` is the RFC's "zero-filled salt" case, which the `hkdf`
/// crate applies automatically.
pub fn extract(salt: &[u8], ikm: &[u8]) -> [u8; PRK_BYTES] {
    Hkdf::<Sha256>::extract(Some(salt), ikm).0.into()
}

/// RFC 5869 expand step from an existing pseudorandom key.
///
/// Fails with [`KdfError::EmptyOutputRequested`] for a zero length and with
/// [`KdfError::OutputTooLong`] beyond [`MAX_OUTPUT_BYTES`]. The pseudorandom
/// key is exactly [`PRK_BYTES`] long, the RFC minimum for HMAC-SHA-256, so a
/// too-short key cannot reach the expansion (RFC 5869 §2.3: `PRK` must be at
/// least `HashLen` octets); feed it the output of [`extract`].
pub fn expand(prk: &[u8; PRK_BYTES], info: &[u8], output_len: usize) -> Result<Vec<u8>, KdfError> {
    if output_len == 0 {
        return Err(KdfError::EmptyOutputRequested);
    }
    if output_len > MAX_OUTPUT_BYTES {
        return Err(KdfError::OutputTooLong);
    }
    let hkdf = Hkdf::<Sha256>::from_prk(prk).expect("a 32-byte PRK is never shorter than HashLen");
    let mut okm = vec![0u8; output_len];
    hkdf.expand(info, &mut okm)
        .map_err(|_| KdfError::OutputTooLong)?;
    Ok(okm)
}

#[cfg(test)]
mod tests {
    use super::{expand, extract, KdfHkdfSha256, MAX_OUTPUT_BYTES, PRK_BYTES};
    use crate::kdf::{Kdf, KdfError, KDF_HKDF_SHA256};

    fn unhex(s: &str) -> Vec<u8> {
        s.split_whitespace()
            .map(|byte| u8::from_str_radix(byte, 16).expect("hex byte"))
            .collect()
    }

    #[test]
    fn rfc5869_test_case_1() {
        // RFC 5869 Appendix A, Test Case 1 (SHA-256).
        let ikm = unhex("0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b 0b");
        let salt = unhex("00 01 02 03 04 05 06 07 08 09 0a 0b 0c");
        let info = unhex("f0 f1 f2 f3 f4 f5 f6 f7 f8 f9");
        let expected_prk = unhex("07 77 09 36 2c 2e 32 df 0d dc 3f 0d c4 7b ba 63 90 b6 c7 3b b5 0f 9c 31 22 ec 84 4a d7 c2 b3 e5");
        let expected_okm = unhex(
            "3c b2 5f 25 fa ac d5 7a 90 43 4f 64 d0 36 2f 2a \
             2d 2d 0a 90 cf 1a 5a 4c 5d b0 2d 56 ec c4 c5 \
             bf 34 00 72 08 d5 b8 87 18 58 65",
        );

        let prk = extract(&salt, &ikm);
        assert_eq!(prk.to_vec(), expected_prk);
        assert_eq!(expand(&prk, &info, 42).expect("derives"), expected_okm);

        assert_eq!(KdfHkdfSha256::SUITE_ID, KDF_HKDF_SHA256);
        let okm = KdfHkdfSha256::derive(&ikm, &salt, &info, 42).expect("derives");
        assert_eq!(okm, expected_okm);
        // Deterministic: identical inputs, identical output.
        assert_eq!(
            KdfHkdfSha256::derive(&ikm, &salt, &info, 42).expect("derives"),
            okm
        );
        // Changing salt, info or ikm changes the output.
        assert_ne!(
            KdfHkdfSha256::derive(&ikm, &salt[..11], &info, 42).expect("derives"),
            okm
        );
        assert_ne!(
            KdfHkdfSha256::derive(&ikm, &salt, &info[..9], 42).expect("derives"),
            okm
        );
        assert_ne!(
            KdfHkdfSha256::derive(&ikm[..21], &salt, &info, 42).expect("derives"),
            okm
        );
        // A prefix of a longer expansion equals the shorter expansion
        // (HKDF property; what the key schedule relies on when slicing OKM).
        let long = expand(&prk, &info, 64).expect("derives");
        assert_eq!(&long[..42], &expected_okm[..]);
        // Empty salt is the RFC's zero-salt case and still works.
        assert_eq!(extract(&[], &ikm).len(), PRK_BYTES);
        assert!(KdfHkdfSha256::derive(&ikm, &[], &info, 32).is_ok());
    }

    #[test]
    fn empty_output_rejected() {
        assert_eq!(
            KdfHkdfSha256::derive(b"ikm", b"salt", b"info", 0),
            Err(KdfError::EmptyOutputRequested)
        );
        assert_eq!(
            expand(&[0u8; PRK_BYTES], b"info", 0),
            Err(KdfError::EmptyOutputRequested)
        );
        // One byte is the smallest legal request.
        assert_eq!(
            KdfHkdfSha256::derive(b"ikm", b"salt", b"info", 1)
                .expect("derives")
                .len(),
            1
        );
    }

    #[test]
    fn output_too_long_rejected() {
        // One byte past 255 * HashLen is refused ...
        assert_eq!(
            KdfHkdfSha256::derive(b"ikm", b"salt", b"info", MAX_OUTPUT_BYTES + 1),
            Err(KdfError::OutputTooLong)
        );
        assert_eq!(
            expand(&[0u8; PRK_BYTES], b"info", MAX_OUTPUT_BYTES + 1),
            Err(KdfError::OutputTooLong)
        );
        // ... while the exact boundary is servable (255 full blocks).
        let okm =
            KdfHkdfSha256::derive(b"ikm", b"salt", b"info", MAX_OUTPUT_BYTES).expect("derives");
        assert_eq!(okm.len(), MAX_OUTPUT_BYTES);
        assert_eq!(okm.len(), 255 * 32);
        // A slice of the maximum expansion equals the shorter expansion.
        let short = KdfHkdfSha256::derive(b"ikm", b"salt", b"info", 100).expect("derives");
        assert_eq!(&okm[..100], &short[..]);
        assert_eq!(
            KdfError::OutputTooLong.to_string(),
            "KDF output length exceeds the expand limit"
        );
    }
}
