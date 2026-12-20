//! ML-KEM-768 (FIPS 203) wrapper over the maintained `ml-kem` crate.
//!
//! This module is the only place that touches post-quantum KEM code. The
//! lattice arithmetic, the Fujisaki-Okamoto transform and the implicit
//! rejection step all live upstream in `ml-kem` (SPEC-CANON.md §5: never
//! implement PQC from scratch). What this wrapper adds is the StarsVPN
//! contract around it:
//!
//! * **Seed-based keys.** A node's ML-KEM decapsulation key is stored and
//!   handled as the 64-byte FIPS 203 seed ([`ML_KEM_768_SEED_BYTES`]); the
//!   crate derives the 2,400-byte expanded key on load and erases it on drop
//!   (`zeroize` feature). Key files therefore never carry the expanded form
//!   (docs/cryptography/key-management.md).
//! * **Length checks before any decapsulation.** [`MlKem768Key::decapsulate`]
//!   rejects a ciphertext that is not exactly
//!   [`ML_KEM_768_CIPHERTEXT_BYTES`] long before the KEM sees it.
//! * **Implicit rejection is preserved, not "fixed".** A ciphertext that was
//!   not produced for this key still yields a pseudorandom 32-byte secret
//!   instead of an error (FIPS 203 §7.3). That is deliberate: it hides
//!   *which* check failed from an attacker. The hybrid handshake therefore
//!   authenticates the result with a key-confirmation tag
//!   ([`crate::hybrid`]) rather than expecting the KEM to signal failure.
//! * **Encapsulation-key validation.** [`encapsulate`] runs the FIPS 203
//!   §7.2 encapsulation-key check (type and modulus) through the crate
//!   before encapsulating, so a malformed directory entry fails closed.
//!
//! Sizes are the published FIPS 203 constants mirrored from [`crate::kem`]:
//! encapsulation key 1,184 bytes, ciphertext 1,088 bytes, shared secret
//! 32 bytes. The hybrid handshake composes this KEM with X25519
//! (ADR-0011, docs/cryptography/hybrid-key-exchange.md); this module knows
//! nothing about the composition.

use core::fmt;

use ml_kem::ml_kem_768::{DecapsulationKey, EncapsulationKey};
use ml_kem::{Decapsulate, Encapsulate, Generate, Key, KeyExport, Seed, SharedKey};
use rand_core::CryptoRng;
use zeroize::Zeroizing;

use crate::kem::{
    KemError, ML_KEM_768_CIPHERTEXT_BYTES, ML_KEM_768_ENCAPSULATION_KEY_BYTES,
    ML_KEM_768_SHARED_SECRET_BYTES,
};

/// Length of the FIPS 203 seed a decapsulation key is serialized as.
///
/// The seed (64 bytes: `d || z`) is the only form of the secret key this
/// crate stores or exports; the expanded 2,400-byte key is derived on load
/// and zeroized on drop.
pub const ML_KEM_768_SEED_BYTES: usize = 64;

/// An ML-KEM-768 decapsulation key (the node's long-lived KEM secret).
///
/// Wraps `ml_kem::ml_kem_768::DecapsulationKey`, which erases its secret
/// polynomial material on drop. The [`fmt::Debug`] implementation prints
/// no key material. Build one with [`MlKem768Key::generate`] (fresh key) or
/// [`MlKem768Key::from_seed`] (loading a key file); both are seed-based, so
/// [`MlKem768Key::seed`] always round-trips.
///
/// # Examples
///
/// ```
/// use stars_crypto::mlkem::{encapsulate, MlKem768Key};
///
/// let mut rng = rand_core::UnwrapErr(getrandom::SysRng);
/// let node = MlKem768Key::generate(&mut rng);
/// let ek = node.encapsulation_key();
/// let (ciphertext, client_secret) = encapsulate(&ek, &mut rng).expect("valid ek");
/// let node_secret = node.decapsulate(&ciphertext).expect("ciphertext length");
/// assert_eq!(client_secret.as_ref(), node_secret.as_ref());
/// ```
#[derive(Clone)]
pub struct MlKem768Key {
    /// The upstream decapsulation key; zeroized on drop by `ml-kem`.
    key: DecapsulationKey,
}

impl MlKem768Key {
    /// Generates a fresh ML-KEM-768 key pair from `rng`.
    ///
    /// `rng` must be a cryptographically secure source; the seed drawn here
    /// is the node's long-lived secret (docs/nodes/node-identity.md).
    pub fn generate(rng: &mut dyn CryptoRng) -> Self {
        MlKem768Key {
            key: DecapsulationKey::generate_from_rng(rng),
        }
    }

    /// Reconstructs the key pair from its 64-byte FIPS 203 seed.
    ///
    /// Deterministic: the same seed always yields the same encapsulation key
    /// ([`MlKem768Key::encapsulation_key`]), which is what makes key files
    /// reproducible across restarts and hosts.
    pub fn from_seed(seed: &[u8; ML_KEM_768_SEED_BYTES]) -> Self {
        MlKem768Key {
            key: DecapsulationKey::from_seed(Seed::from(*seed)),
        }
    }

    /// Returns the 64-byte seed this key is serialized as.
    ///
    /// The returned array is secret material; callers must not log it
    /// (SPEC-CANON.md §4 privacy-preserving logging, §10 no secrets in the
    /// repository).
    pub fn seed(&self) -> [u8; ML_KEM_768_SEED_BYTES] {
        // Only seed-initialized keys can be built through this type, so the
        // upstream export is always available (the expanded-key path is
        // never taken here).
        self.key
            .to_seed()
            .map(|seed| seed.into())
            .expect("seed-based ML-KEM key always exports its seed")
    }

    /// Returns the public encapsulation key (1,184 bytes, FIPS 203).
    ///
    /// This is the value the directory publishes for the node; clients feed
    /// it to [`encapsulate`] and bind its SHA-256 into the handshake
    /// transcript (`crate::hybrid::Responder::ek_hash`).
    pub fn encapsulation_key(&self) -> [u8; ML_KEM_768_ENCAPSULATION_KEY_BYTES] {
        self.key.encapsulation_key().to_bytes().into()
    }

    /// Decapsulates a 1,088-byte ciphertext to the 32-byte shared secret.
    ///
    /// The length is checked first and reported as
    /// [`KemError::InvalidCiphertextLength`]. Beyond that the call never
    /// fails on content: a ciphertext not produced for this key returns a
    /// pseudorandom secret (FIPS 203 implicit rejection) instead of an
    /// error, so an attacker cannot tell a bad ciphertext from a good one.
    /// Callers must therefore authenticate the outcome out of band, which
    /// the hybrid handshake does through its key-confirmation tag.
    pub fn decapsulate(
        &self,
        ct: &[u8],
    ) -> Result<Zeroizing<[u8; ML_KEM_768_SHARED_SECRET_BYTES]>, KemError> {
        if ct.len() != ML_KEM_768_CIPHERTEXT_BYTES {
            return Err(KemError::InvalidCiphertextLength);
        }
        let ct = ct.try_into().expect("length checked above");
        let shared: SharedKey = self.key.decapsulate(ct);
        Ok(Zeroizing::new(shared.into()))
    }
}

impl fmt::Debug for MlKem768Key {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        // Never render key material: the decapsulation key is the node's
        // long-lived secret and the seed derives it outright.
        f.write_str("MlKem768Key { .. }")
    }
}

/// Encapsulates a fresh 32-byte shared secret to `ek_bytes`.
///
/// `ek_bytes` must be exactly [`ML_KEM_768_ENCAPSULATION_KEY_BYTES`] long
/// (else [`KemError::InvalidKeyLength`]) and must pass the FIPS 203 §7.2
/// encapsulation-key checks; a key of the right length whose encoded
/// coefficients fail the modulus check is also reported as
/// [`KemError::InvalidKeyLength`], because the [`crate::kem`] error vocabulary
/// distinguishes only key length today. Both cases mean the same thing to a
/// caller: the peer's published encapsulation key is unusable, fail closed.
///
/// Returns the 1,088-byte ciphertext to send plus the shared secret, which
/// is zeroized on drop.
/// SHA-256 of an ML-KEM-768 encapsulation key: the value the handshake
/// binds as `ml_kem_ek_hash` so a key substitution fails the setup
/// (docs/cryptography/hybrid-key-exchange.md §4.3).
pub fn ek_hash(ek_bytes: &[u8]) -> [u8; 32] {
    use sha2::{Digest, Sha256};
    let digest = Sha256::digest(ek_bytes);
    let mut out = [0u8; 32];
    out.copy_from_slice(&digest);
    out
}

pub fn encapsulate(
    ek_bytes: &[u8],
    rng: &mut dyn CryptoRng,
) -> Result<([u8; ML_KEM_768_CIPHERTEXT_BYTES], Zeroizing<[u8; 32]>), KemError> {
    let ek: &Key<EncapsulationKey> = ek_bytes
        .try_into()
        .map_err(|_| KemError::InvalidKeyLength)?;
    let ek = EncapsulationKey::new(ek).map_err(|_| KemError::InvalidKeyLength)?;
    let (ct, shared) = ek.encapsulate_with_rng(rng);
    Ok((ct.into(), Zeroizing::new(shared.into())))
}

#[cfg(test)]
pub(crate) mod test_support {
    //! Deterministic RNG shared by the crate's test modules.
    //!
    //! Production code never uses it: it exists so tests can assert exact
    //! key-derivation outcomes and reproduce interleavings deterministically.

    use core::convert::Infallible;

    use rand_core::{TryCryptoRng, TryRng};
    use sha2::{Digest, Sha256};

    /// Counter-mode SHA-256 stream: each `fill_bytes` call expands
    /// `seed || counter` with SHA-256 and never repeats a block.
    #[derive(Clone)]
    pub(crate) struct TestRng {
        seed: [u8; 32],
        counter: u64,
    }

    impl TestRng {
        /// Creates a stream identified by `seed` (distinct seeds give
        /// distinct streams; equal seeds give identical ones).
        pub(crate) fn new(seed: u64) -> Self {
            let mut material = [0u8; 40];
            material[..8].copy_from_slice(&seed.to_be_bytes());
            let digest = Sha256::digest(material);
            TestRng {
                seed: digest.into(),
                counter: 0,
            }
        }
    }

    impl TryRng for TestRng {
        type Error = Infallible;

        fn try_next_u32(&mut self) -> Result<u32, Self::Error> {
            let mut buf = [0u8; 4];
            self.try_fill_bytes(&mut buf)?;
            Ok(u32::from_be_bytes(buf))
        }

        fn try_next_u64(&mut self) -> Result<u64, Self::Error> {
            let mut buf = [0u8; 8];
            self.try_fill_bytes(&mut buf)?;
            Ok(u64::from_be_bytes(buf))
        }

        fn try_fill_bytes(&mut self, dest: &mut [u8]) -> Result<(), Self::Error> {
            let mut input = [0u8; 40];
            input[..32].copy_from_slice(&self.seed);
            for chunk in dest.chunks_mut(32) {
                input[32..].copy_from_slice(&self.counter.to_be_bytes());
                self.counter += 1;
                let block = Sha256::digest(input);
                chunk.copy_from_slice(&block[..chunk.len()]);
            }
            Ok(())
        }
    }

    impl TryCryptoRng for TestRng {}
}

#[cfg(test)]
mod tests {
    use super::test_support::TestRng;
    use super::{encapsulate, MlKem768Key, ML_KEM_768_SEED_BYTES};
    use crate::kem::{KemError, ML_KEM_768_CIPHERTEXT_BYTES, ML_KEM_768_ENCAPSULATION_KEY_BYTES};

    #[test]
    fn encapsulate_decapsulate_roundtrip() {
        let mut rng = TestRng::new(1);
        let node = MlKem768Key::generate(&mut rng);
        let ek = node.encapsulation_key();
        assert_eq!(ek.len(), ML_KEM_768_ENCAPSULATION_KEY_BYTES);
        let (ct, client_secret) = encapsulate(&ek, &mut rng).expect("valid encapsulation key");
        assert_eq!(ct.len(), ML_KEM_768_CIPHERTEXT_BYTES);
        let node_secret = node.decapsulate(&ct).expect("correct ciphertext length");
        assert_eq!(client_secret.as_ref(), node_secret.as_ref());
        assert_eq!(client_secret.as_ref().len(), 32);
    }

    #[test]
    fn wrong_length_ciphertext_rejected_before_decapsulation() {
        let mut rng = TestRng::new(2);
        let node = MlKem768Key::generate(&mut rng);
        let (ct, _) = encapsulate(&node.encapsulation_key(), &mut rng).expect("valid ek");
        for bad_len in [
            0usize,
            1,
            ML_KEM_768_CIPHERTEXT_BYTES - 1,
            ML_KEM_768_CIPHERTEXT_BYTES + 1,
        ] {
            let mut bad = vec![0u8; bad_len];
            if bad_len > ML_KEM_768_CIPHERTEXT_BYTES {
                bad[..ML_KEM_768_CIPHERTEXT_BYTES].copy_from_slice(&ct);
            }
            assert_eq!(
                node.decapsulate(&bad),
                Err(KemError::InvalidCiphertextLength),
                "length {bad_len} must be rejected before the KEM runs"
            );
        }
        // Sanity: the untouched ciphertext still decapsulates afterwards.
        assert!(node.decapsulate(&ct).is_ok());
    }

    #[test]
    fn tampered_ciphertext_yields_different_secret_not_error() {
        // FIPS 203 implicit rejection: a ciphertext not produced for this key
        // returns a pseudorandom secret, never an error, so that an attacker
        // cannot distinguish "wrong key" from "valid encapsulation".
        let mut rng = TestRng::new(3);
        let node = MlKem768Key::generate(&mut rng);
        let (mut ct, expected) =
            encapsulate(&node.encapsulation_key(), &mut rng).expect("valid ek");
        ct[0] ^= 0x01;
        let bogus = node
            .decapsulate(&ct)
            .expect("implicit rejection is not an error");
        assert_ne!(bogus.as_ref(), expected.as_ref());
        assert_ne!(bogus.as_ref(), &[0u8; 32]);
    }

    #[test]
    fn ek_length_validation() {
        let mut rng = TestRng::new(4);
        let node = MlKem768Key::generate(&mut rng);
        let ek = node.encapsulation_key();
        for bad_len in [
            0usize,
            1,
            ML_KEM_768_ENCAPSULATION_KEY_BYTES - 1,
            ML_KEM_768_ENCAPSULATION_KEY_BYTES + 1,
        ] {
            let bad = vec![0u8; bad_len];
            assert_eq!(encapsulate(&bad, &mut rng), Err(KemError::InvalidKeyLength));
        }
        // Right length but a coefficient encoding outside the field fails the
        // FIPS 203 §7.2 modulus check: fail closed, never encapsulate.
        // ByteEncode_12 packs two 12-bit coefficients per three bytes; force
        // the first coefficient to 0xFFF (4095 >= q = 3329), which cannot
        // round-trip ByteDecode_12/ByteEncode_12.
        let mut malformed = ek;
        malformed[0] = 0xff;
        malformed[1] |= 0x0f;
        assert_eq!(
            encapsulate(&malformed, &mut rng),
            Err(KemError::InvalidKeyLength),
            "content-invalid encapsulation key must be refused"
        );
    }

    #[test]
    fn seed_keygen_is_deterministic() {
        let seed = [0x42u8; ML_KEM_768_SEED_BYTES];
        let a = MlKem768Key::from_seed(&seed);
        let b = MlKem768Key::from_seed(&seed);
        assert_eq!(a.encapsulation_key(), b.encapsulation_key());
        assert_eq!(a.seed(), seed);
        assert_eq!(b.seed(), seed);
        // The seed is `d || z`: `d` derives the key pair, so changing it
        // changes the encapsulation key (and the exported seed is kept).
        let mut other_seed = seed;
        other_seed[0] ^= 0xff;
        let c = MlKem768Key::from_seed(&other_seed);
        assert_ne!(a.encapsulation_key(), c.encapsulation_key());
        assert_eq!(c.seed(), other_seed);
        // `z` only randomizes implicit rejection: same encapsulation key, but
        // a ciphertext not produced for the key maps to a different secret.
        let mut other_z = seed;
        other_z[63] ^= 0xff;
        let d = MlKem768Key::from_seed(&other_z);
        assert_eq!(a.encapsulation_key(), d.encapsulation_key());
        let mut rng = TestRng::new(6);
        let (mut ct, _) = encapsulate(&a.encapsulation_key(), &mut rng).expect("valid ek");
        ct[0] ^= 0x01;
        let rejected_a = a
            .decapsulate(&ct)
            .expect("implicit rejection is not an error");
        let rejected_d = d
            .decapsulate(&ct)
            .expect("implicit rejection is not an error");
        assert_ne!(rejected_a.as_ref(), rejected_d.as_ref());
        // Generated keys also round-trip through their seed.
        let mut rng = TestRng::new(5);
        let generated = MlKem768Key::generate(&mut rng);
        let reloaded = MlKem768Key::from_seed(&generated.seed());
        assert_eq!(generated.encapsulation_key(), reloaded.encapsulation_key());
        // The Debug output never carries key material.
        let rendered = format!("{generated:?}");
        assert_eq!(rendered, "MlKem768Key { .. }");
    }
}
