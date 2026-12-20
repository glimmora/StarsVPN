//! ML-DSA-65 (FIPS 204) node-identity signatures over the maintained `ml-dsa`
//! crate.
//!
//! This module is the only place that touches post-quantum signature code:
//! the lattice arithmetic, the Fiat-Shamir transcript and the rejection
//! sampling loop live upstream in `ml-dsa` (SPEC-CANON.md §5: never implement
//! PQC from scratch). What this wrapper adds is the StarsVPN contract around
//! it:
//!
//! * **Seed-based keys.** A node's ML-DSA-65 signing key is stored and handled
//!   as the 32-byte FIPS 204 seed ([`ML_DSA_65_SEED_BYTES`]); the 4,032-byte
//!   expanded form is derived on load and erased on drop (upstream
//!   `ZeroizeOnDrop`). Key files carry the seed, never the expanded form
//!   (docs/cryptography/key-management.md).
//! * **Hedged (randomized) signing is the required production mode.**
//!   [`MlDsa65Key::sign`] draws the FIPS 204 per-signature randomizer from the
//!   caller's RNG via the upstream randomized Sign algorithm, per
//!   docs/cryptography/ml-dsa.md §4.3: if the randomizer quality degrades,
//!   security falls back to the deterministic variant rather than to nonce
//!   reuse. [`MlDsa65Key::sign_deterministic`] exists only for golden and
//!   interop tests and must not be used on production paths.
//! * **Context strings are pinned per surface.** FIPS 204 itself permits any
//!   context string; the wrapper rejects an empty or over-255-byte context
//!   with [`SigError::InvalidContextLength`] before any cryptography runs,
//!   because StarsVPN pins distinct, non-empty per-surface strings
//!   (docs/cryptography/ml-dsa.md §4.1, docs/cryptography/authentication.md).
//! * **Fail-closed verification.** [`verify`] checks the signature length
//!   first, then the context string, then decodes and verifies; every
//!   mismatch surfaces as `Err`, never a panic.
//! * **`node_identity_commitment`.** [`node_identity_commitment`] is the
//!   SHA-256 of the verification key — the value bound into the handshake
//!   transcript for the signature side, mirroring `ek_hash = SHA-256(ek)` on
//!   the KEM side ([`crate::mlkem::ek_hash`]).
//!
//! Sizes are the published FIPS 204 constants mirrored from [`crate::sig`]:
//! verification key 1,952 bytes, signature 3,309 bytes, seed 32 bytes.

use ml_dsa::{
    EncodedVerifyingKey, Generate, Keypair, MlDsa65, Seed, Signature, SigningKey, VerifyingKey,
};
use rand_core::CryptoRng;
use sha2::{Digest, Sha256};

use crate::sig::{
    SigError, SignatureScheme, ML_DSA_65_PUBLIC_KEY_BYTES, ML_DSA_65_SIGNATURE_BYTES, SIG_ML_DSA_65,
};

/// Length of the FIPS 204 seed an ML-DSA-65 signing key is serialized as.
///
/// The seed (32 bytes) is the only form of the secret key this crate stores
/// or exports; the expanded 4,032-byte key is derived on load and zeroized on
/// drop. The returned seed is secret material: callers must not log it.
pub const ML_DSA_65_SEED_BYTES: usize = 32;

/// An ML-DSA-65 signing key (the node's long-lived identity secret).
///
/// Wraps `ml_dsa::SigningKey<MlDsa65>`, which zeroizes the seed and the
/// expanded key on drop. Build one with [`MlDsa65Key::generate`] (fresh key,
/// from a cryptographically secure RNG) or [`MlDsa65Key::from_seed`] (loading
/// a key file); both are seed-based, so [`MlDsa65Key::seed`] always
/// round-trips. Signatures are produced hedged (randomized) via
/// [`MlDsa65Key::sign`]; verification goes through [`verify`].
#[derive(Clone)]
pub struct MlDsa65Key {
    /// The upstream signing key; zeroized on drop by `ml-dsa`.
    sk: SigningKey<MlDsa65>,
}

impl MlDsa65Key {
    /// Generates a fresh ML-DSA-65 key pair from a cryptographically secure
    /// RNG. The 32-byte seed drawn here is the node's long-lived identity
    /// secret; the production RNG is the OS entropy source and tests inject a
    /// deterministic generator.
    pub fn generate(rng: &mut dyn CryptoRng) -> Self {
        MlDsa65Key {
            sk: SigningKey::<MlDsa65>::generate_from_rng(rng),
        }
    }

    /// Reconstructs the key pair from its 32-byte FIPS 204 seed.
    ///
    /// Deterministic: the same seed always yields the same verification key
    /// ([`MlDsa65Key::verification_key`]), which is what makes key files
    /// reproducible across restarts and hosts.
    pub fn from_seed(seed: &[u8; ML_DSA_65_SEED_BYTES]) -> Self {
        MlDsa65Key {
            sk: SigningKey::<MlDsa65>::from_seed(&Seed::from(*seed)),
        }
    }

    /// Returns the 32-byte seed this key is serialized as.
    ///
    /// Secret material: do not log or transmit it (SPEC-CANON.md §4
    /// privacy-preserving logging, §10 no secrets in the repository).
    pub fn seed(&self) -> [u8; ML_DSA_65_SEED_BYTES] {
        self.sk.to_seed().into()
    }

    /// Returns the public verification key (1,952 bytes, FIPS 204).
    ///
    /// This is the value the directory publishes for the node; peers feed it
    /// to [`verify`] and bind its SHA-256 ([`node_identity_commitment`]) into
    /// the handshake transcript.
    pub fn verification_key(&self) -> [u8; ML_DSA_65_PUBLIC_KEY_BYTES] {
        self.sk.verifying_key().encode().into()
    }

    /// Signs `message` under `context` with the hedged (randomized) FIPS 204
    /// Sign algorithm — the required production mode
    /// (docs/cryptography/ml-dsa.md §4.3).
    ///
    /// The per-signature randomizer is drawn from `rng` (production passes
    /// the OS entropy source; tests a deterministic generator). The context
    /// must be non-empty and at most 255 bytes
    /// ([`SigError::InvalidContextLength`] otherwise). Upstream signing
    /// failures are mapped to [`SigError::VerificationFailed`]; the wrapper
    /// never panics on rejection sampling.
    pub fn sign(
        &self,
        context: &[u8],
        message: &[u8],
        rng: &mut dyn CryptoRng,
    ) -> Result<Vec<u8>, SigError> {
        check_context(context)?;
        let signature = self
            .sk
            .expanded_key()
            .sign_randomized(message, context, rng)
            .map_err(|_| SigError::VerificationFailed)?;
        Ok(signature.encode().into())
    }

    /// Signs `message` under `context` with the deterministic FIPS 204 Sign
    /// variant. **Tests only** (golden and interop vectors): hedged
    /// ([`MlDsa65Key::sign`]) is the required production mode
    /// (docs/cryptography/ml-dsa.md §4.3 — deterministic-only signing is
    /// exposed to fault-injection and side-channel nonce analysis), so this
    /// method must not be used on production paths.
    pub fn sign_deterministic(&self, context: &[u8], message: &[u8]) -> Result<Vec<u8>, SigError> {
        check_context(context)?;
        let signature = self
            .sk
            .expanded_key()
            .sign_deterministic(message, context)
            .map_err(|_| SigError::VerificationFailed)?;
        Ok(signature.encode().into())
    }
}

/// Verifies an ML-DSA-65 `signature` over `message` under the 1,952-byte
/// verification key `vk` and the FIPS 204 `context` string.
///
/// Checks run in order, fail closed, and never panic: the signature must be
/// exactly [`ML_DSA_65_SIGNATURE_BYTES`] bytes
/// ([`SigError::InvalidSignatureLength`]), the context must be non-empty and
/// at most 255 bytes ([`SigError::InvalidContextLength`]), and the decoded
/// signature must verify under the decoded key
/// ([`SigError::VerificationFailed`] otherwise).
pub fn verify(
    vk: &[u8; ML_DSA_65_PUBLIC_KEY_BYTES],
    context: &[u8],
    message: &[u8],
    signature: &[u8],
) -> Result<(), SigError> {
    if signature.len() != ML_DSA_65_SIGNATURE_BYTES {
        return Err(SigError::InvalidSignatureLength);
    }
    check_context(context)?;
    let signature =
        Signature::<MlDsa65>::try_from(signature).map_err(|_| SigError::VerificationFailed)?;
    let encoded = EncodedVerifyingKey::<MlDsa65>::from(*vk);
    let vk = VerifyingKey::<MlDsa65>::decode(&encoded);
    if vk.verify_with_context(message, context, &signature) {
        Ok(())
    } else {
        Err(SigError::VerificationFailed)
    }
}

/// SHA-256 of an ML-DSA-65 verification key: the node identity commitment
/// bound into the handshake transcript, mirroring `ek_hash = SHA-256(ek)` on
/// the KEM side ([`crate::mlkem::ek_hash`]), so a key substitution fails the
/// setup (docs/cryptography/hybrid-key-exchange.md).
pub fn node_identity_commitment(vk: &[u8; ML_DSA_65_PUBLIC_KEY_BYTES]) -> [u8; 32] {
    let digest = Sha256::digest(vk);
    let mut out = [0u8; 32];
    out.copy_from_slice(&digest);
    out
}

/// Enforces the StarsVPN context-string policy: non-empty, at most 255 bytes.
///
/// FIPS 204 itself permits any context; StarsVPN pins distinct, non-empty
/// per-surface strings (docs/cryptography/ml-dsa.md §4.1), so the wrapper
/// rejects both before any cryptography runs.
fn check_context(context: &[u8]) -> Result<(), SigError> {
    if context.is_empty() || context.len() > 255 {
        return Err(SigError::InvalidContextLength);
    }
    Ok(())
}

impl SignatureScheme for MlDsa65Key {
    /// Candidate suite identifier: ML-DSA-65
    /// ([`crate::sig::SIG_ML_DSA_65`]).
    const SUITE_ID: u16 = SIG_ML_DSA_65;

    /// Signs `message` under `context` hedged (randomized), reconstructing
    /// the signing key from `secret_key`, which must be the 32-byte seed the
    /// key file carries ([`SigError::InvalidKeyLength`] for any other
    /// length; the expanded 4,032-byte form is never accepted).
    fn sign(
        secret_key: &[u8],
        context: &[u8],
        message: &[u8],
        rng: &mut dyn CryptoRng,
    ) -> Result<Vec<u8>, SigError> {
        let seed: &[u8; ML_DSA_65_SEED_BYTES] = secret_key
            .try_into()
            .map_err(|_| SigError::InvalidKeyLength)?;
        Self::from_seed(seed).sign(context, message, rng)
    }

    /// Verifies `signature` over `message` under `public_key` (the
    /// 1,952-byte verification key) and `context`; a public key of any other
    /// length is refused as [`SigError::InvalidKeyLength`]. Delegates to
    /// [`verify`]; callers fail closed on `Err`.
    fn verify(
        public_key: &[u8],
        context: &[u8],
        message: &[u8],
        signature: &[u8],
    ) -> Result<(), SigError> {
        let vk: &[u8; ML_DSA_65_PUBLIC_KEY_BYTES] = public_key
            .try_into()
            .map_err(|_| SigError::InvalidKeyLength)?;
        verify(vk, context, message, signature)
    }
}

#[cfg(test)]
pub(crate) mod test_support {
    //! Deterministic RNG shared by the crate's test modules: mirrors the
    //! `TestRng` in `stars-node`'s identity module (production code never
    //! uses it).

    use core::convert::Infallible;

    use rand_core::{TryCryptoRng, TryRng};

    /// xorshift64*-style generator: deterministic, never constant-time
    /// (tests only; never a production entropy source).
    #[derive(Debug, Clone)]
    pub(crate) struct TestRng(u64);

    impl TestRng {
        /// A generator seeded with a non-zero constant.
        pub(crate) fn new(seed: u64) -> Self {
            TestRng(seed | 1)
        }
    }

    impl TryRng for TestRng {
        type Error = Infallible;

        fn try_next_u64(&mut self) -> Result<u64, Self::Error> {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            Ok(self.0.wrapping_mul(0x2545_f491_4f6c_dd1d))
        }

        fn try_next_u32(&mut self) -> Result<u32, Self::Error> {
            Ok(u32::try_from(self.try_next_u64()? & 0xffff_ffff).expect("fits"))
        }

        fn try_fill_bytes(&mut self, dst: &mut [u8]) -> Result<(), Self::Error> {
            for chunk in dst.chunks_mut(8) {
                let word = self.try_next_u64()?.to_le_bytes();
                chunk.copy_from_slice(&word[..chunk.len()]);
            }
            Ok(())
        }
    }

    impl TryCryptoRng for TestRng {}
}

#[cfg(test)]
mod tests {
    use super::test_support::TestRng;
    use super::{node_identity_commitment, verify, MlDsa65Key, ML_DSA_65_SEED_BYTES};
    use crate::sig::{
        SigError, SignatureScheme, ML_DSA_65_PUBLIC_KEY_BYTES, ML_DSA_65_SIGNATURE_BYTES,
        SIG_CONTEXT_SETUP_ACK, SIG_ML_DSA_65,
    };
    use sha2::{Digest, Sha256};

    const GOLDEN_SEED: [u8; ML_DSA_65_SEED_BYTES] = [0x42; ML_DSA_65_SEED_BYTES];

    fn golden_message() -> Vec<u8> {
        (0..119u8).map(|i| i % 251).collect()
    }

    #[test]
    fn seed_roundtrip_and_determinism() {
        let seed = GOLDEN_SEED;
        let left = MlDsa65Key::from_seed(&seed);
        let right = MlDsa65Key::from_seed(&seed);
        assert_eq!(left.seed(), seed);
        assert_eq!(right.seed(), seed);
        assert_eq!(left.verification_key(), right.verification_key());

        // generate() is seed-driven: the same RNG stream reproduces the same
        // key, and a different stream yields a different one.
        let first = MlDsa65Key::generate(&mut TestRng::new(1));
        let again = MlDsa65Key::generate(&mut TestRng::new(1));
        let different = MlDsa65Key::generate(&mut TestRng::new(2));
        assert_eq!(first.seed(), again.seed());
        assert_eq!(first.verification_key(), again.verification_key());
        assert_ne!(first.seed(), different.seed());
        assert_ne!(first.verification_key(), different.verification_key());

        // A generated key round-trips through from_seed.
        let reloaded = MlDsa65Key::from_seed(&first.seed());
        assert_eq!(reloaded.verification_key(), first.verification_key());

        // Different seeds yield different verification keys.
        let mut other_seed = seed;
        other_seed[0] ^= 0xff;
        let other = MlDsa65Key::from_seed(&other_seed);
        assert_ne!(left.verification_key(), other.verification_key());
        assert_eq!(other.seed(), other_seed);
    }

    #[test]
    fn sizes_match_fips204_and_sig_consts() {
        let key = MlDsa65Key::from_seed(&GOLDEN_SEED);
        let vk = key.verification_key();
        assert_eq!(vk.len(), 1952);
        assert_eq!(vk.len(), ML_DSA_65_PUBLIC_KEY_BYTES);

        let deterministic = key
            .sign_deterministic(SIG_CONTEXT_SETUP_ACK, &golden_message())
            .expect("deterministic sign");
        assert_eq!(deterministic.len(), 3309);
        assert_eq!(deterministic.len(), ML_DSA_65_SIGNATURE_BYTES);

        let hedged = key
            .sign(
                SIG_CONTEXT_SETUP_ACK,
                &golden_message(),
                &mut TestRng::new(9),
            )
            .expect("hedged sign");
        assert_eq!(hedged.len(), ML_DSA_65_SIGNATURE_BYTES);

        assert_eq!(key.seed().len(), 32);
        assert_eq!(key.seed().len(), ML_DSA_65_SEED_BYTES);
    }

    #[test]
    fn hedged_signing_depends_on_rng() {
        let context = SIG_CONTEXT_SETUP_ACK;
        let message = golden_message();
        let key = MlDsa65Key::from_seed(&GOLDEN_SEED);

        // The same (seed, context, message) with different RNG streams
        // yields different hedged signatures: the randomizer is fresh.
        let stream_one = key
            .sign(context, &message, &mut TestRng::new(1))
            .expect("hedged sign, stream 1");
        let stream_two = key
            .sign(context, &message, &mut TestRng::new(2))
            .expect("hedged sign, stream 2");
        assert_ne!(stream_one, stream_two);

        // Replaying the same stream reproduces the same signature exactly.
        let replay = key
            .sign(context, &message, &mut TestRng::new(1))
            .expect("hedged sign, stream 1 replay");
        assert_eq!(stream_one, replay);

        // Every variant still verifies.
        let vk = key.verification_key();
        verify(&vk, context, &message, &stream_one).expect("stream 1 verifies");
        verify(&vk, context, &message, &stream_two).expect("stream 2 verifies");
    }

    #[test]
    fn sign_verify_roundtrip_and_fail_closed() {
        let context = SIG_CONTEXT_SETUP_ACK;
        let message = golden_message();
        let key = MlDsa65Key::from_seed(&GOLDEN_SEED);
        let vk = key.verification_key();

        // Hedged and deterministic signatures both verify under their key.
        let hedged = key
            .sign(context, &message, &mut TestRng::new(5))
            .expect("hedged sign");
        verify(&vk, context, &message, &hedged).expect("hedged verifies");
        let deterministic = key
            .sign_deterministic(context, &message)
            .expect("deterministic sign");
        verify(&vk, context, &message, &deterministic).expect("deterministic verifies");

        // A signature signed under a different (valid) context fails.
        let other_context = b"starsvpn/identity/other-surface";
        assert_eq!(
            verify(&vk, other_context, &message, &hedged),
            Err(SigError::VerificationFailed)
        );

        // A signature from a different key fails under this key.
        let stranger = MlDsa65Key::from_seed(&[0x43; ML_DSA_65_SEED_BYTES]);
        let stranger_sig = stranger
            .sign(context, &message, &mut TestRng::new(5))
            .expect("hedged sign");
        assert_eq!(
            verify(&vk, context, &message, &stranger_sig),
            Err(SigError::VerificationFailed)
        );

        // A single flipped bit fails verification.
        let mut corrupted = hedged.clone();
        corrupted[0] ^= 0x01;
        assert_eq!(
            verify(&vk, context, &message, &corrupted),
            Err(SigError::VerificationFailed)
        );

        // Wrong lengths are rejected before any cryptography runs.
        let mut truncated = hedged.clone();
        truncated.truncate(3308);
        assert_eq!(
            verify(&vk, context, &message, &truncated),
            Err(SigError::InvalidSignatureLength)
        );
        let mut overlong = hedged.clone();
        overlong.push(0x00);
        assert_eq!(
            verify(&vk, context, &message, &overlong),
            Err(SigError::InvalidSignatureLength)
        );

        // The context policy is enforced by the wrapper on both sides.
        assert_eq!(
            verify(&vk, &[], &message, &hedged),
            Err(SigError::InvalidContextLength)
        );
        assert_eq!(
            key.sign(&[], &message, &mut TestRng::new(5)),
            Err(SigError::InvalidContextLength)
        );
        let oversized = [0x20u8; 256];
        assert_eq!(
            verify(&vk, &oversized, &message, &hedged),
            Err(SigError::InvalidContextLength)
        );
        assert_eq!(
            key.sign(&oversized, &message, &mut TestRng::new(5)),
            Err(SigError::InvalidContextLength)
        );
        // Exactly 255 bytes is accepted and verifies (FIPS 204 upper bound).
        let max_context = [0x20u8; 255];
        let max_sig = key
            .sign(&max_context, &message, &mut TestRng::new(5))
            .expect("255-byte context signs");
        verify(&vk, &max_context, &message, &max_sig).expect("255-byte context verifies");
    }

    #[test]
    fn golden_seed_vectors() {
        // Crate-regression golden, not an ACVP vector: pinned to the
        // deterministic ml-dsa 0.1.3 implementation so an upstream bump that
        // shifts key derivation or deterministic signing is noticed here
        // first. Hedged (production) signatures are not pinned — only their
        // length and verifiability are.
        let key = MlDsa65Key::from_seed(&GOLDEN_SEED);
        let vk = key.verification_key();

        let expected_commitment: [u8; 32] = [
            0x2f, 0x40, 0x04, 0x8b, 0x72, 0x02, 0xcf, 0x1d, 0x33, 0xe0, 0xaf, 0x88, 0xf0, 0x69,
            0x5e, 0x07, 0x6d, 0x00, 0xfe, 0xa5, 0xbe, 0x3d, 0x20, 0x1d, 0x66, 0x70, 0x21, 0xaf,
            0xe0, 0x9c, 0x23, 0xc1,
        ];
        assert_eq!(
            node_identity_commitment(&vk),
            expected_commitment,
            "SHA-256 of the verification key must match the golden commitment"
        );

        let signature = key
            .sign_deterministic(SIG_CONTEXT_SETUP_ACK, &golden_message())
            .expect("deterministic golden sign");
        let expected_signature: [u8; 32] = [
            0xaf, 0x3d, 0x4c, 0x23, 0xab, 0xd4, 0xc3, 0x7a, 0x43, 0x71, 0xfd, 0xc4, 0x42, 0xd0,
            0xaf, 0x21, 0x15, 0x85, 0xee, 0xa4, 0x3c, 0x12, 0xa1, 0xd3, 0x45, 0x96, 0x90, 0xd4,
            0xcf, 0xaa, 0xbb, 0x6c,
        ];
        let signature_hash: [u8; 32] = Sha256::digest(&signature).into();
        assert_eq!(
            signature_hash, expected_signature,
            "SHA-256 of the deterministic signature must match the golden vector"
        );

        // The golden signature verifies under the golden verification key.
        verify(&vk, SIG_CONTEXT_SETUP_ACK, &golden_message(), &signature)
            .expect("golden signature verifies");
    }

    #[test]
    fn trait_impl_maps_seed_and_suite() {
        let context = SIG_CONTEXT_SETUP_ACK;
        let message = golden_message();
        let key = MlDsa65Key::from_seed(&GOLDEN_SEED);
        let seed = key.seed();

        // SignatureScheme::sign takes the 32-byte seed and produces a hedged
        // signature that SignatureScheme::verify accepts under the matching
        // verification key.
        let signature =
            <MlDsa65Key as SignatureScheme>::sign(&seed, context, &message, &mut TestRng::new(7))
                .expect("trait sign from seed");
        let vk = key.verification_key();
        <MlDsa65Key as SignatureScheme>::verify(&vk, context, &message, &signature)
            .expect("trait verify accepts the trait signature");

        assert_eq!(<MlDsa65Key as SignatureScheme>::SUITE_ID, SIG_ML_DSA_65);
        assert_eq!(<MlDsa65Key as SignatureScheme>::SUITE_ID, 0x0401);

        // A 31-byte secret key is refused before any cryptography runs.
        let short_seed = &seed[..ML_DSA_65_SEED_BYTES - 1];
        assert_eq!(
            <MlDsa65Key as SignatureScheme>::sign(
                short_seed,
                context,
                &message,
                &mut TestRng::new(7)
            ),
            Err(SigError::InvalidKeyLength)
        );

        // A verification key of the wrong length is refused the same way.
        assert_eq!(
            <MlDsa65Key as SignatureScheme>::verify(&vk[..1951], context, &message, &signature),
            Err(SigError::InvalidKeyLength)
        );
    }

    #[test]
    fn node_identity_commitment_is_sha256_of_vk() {
        let key = MlDsa65Key::from_seed(&GOLDEN_SEED);
        let vk = key.verification_key();
        let inline: [u8; 32] = Sha256::digest(vk).into();
        assert_eq!(node_identity_commitment(&vk), inline);

        // The commitment follows the key: a different seed yields a
        // different commitment.
        let other = MlDsa65Key::from_seed(&[0x43; ML_DSA_65_SEED_BYTES]);
        let other_vk = other.verification_key();
        assert_ne!(
            node_identity_commitment(&vk),
            node_identity_commitment(&other_vk)
        );
    }
}
