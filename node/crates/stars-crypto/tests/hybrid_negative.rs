//! Negative and adversarial tests for the per-hop hybrid handshake
//! (`stars_crypto::hybrid`, ADR-0011): X25519 + ML-KEM-768 with a
//! transcript-bound HKDF-SHA-256 combiner and mandatory key confirmation.
//!
//! Every test asserts that the handshake **fails closed**: a tampered,
//! reflected, replayed, downgraded or truncated input yields an error and no
//! session key, and the two sides never derive the same hop keys. Results that
//! are expected to be errors are matched with `match`/`assert_eq!`, never
//! `unwrap`ped; nothing on the error path may panic.
//!
//! Determinism: the handshake takes `&mut dyn CryptoRng`, and the crate's unit
//! tests inject `mlkem::test_support::TestRng`, a counter-mode SHA-256 stream.
//! That module is `#[cfg(test)]`-only and therefore not reachable from an
//! integration test, so [`TestRng`] below mirrors its construction exactly
//! (same seed expansion, same block counter), and the relay's ML-KEM key is
//! fixed with `MlKem768Key::from_seed`. Every handshake in this file is thus
//! reproducible byte for byte.

use core::convert::Infallible;

use rand_core::{TryCryptoRng, TryRng};
use sha2::{Digest, Sha256};
use stars_crypto::aead::{AEAD_AES_256_GCM, AEAD_CHACHA20_POLY1305};
use stars_crypto::hybrid::{
    combine, confirm_tag, rekey_confirm, rekey_confirmation_tag, transcript_hash, HandshakeError,
    HopKeyChain, HopSetup, HopSetupAck, HopSetupParams, Initiator, Responder, CONFIRM_TAG_BYTES,
    HANDSHAKE_VERSION,
};
use stars_crypto::kdf::KDF_HKDF_SHA256;
use stars_crypto::kem::{
    KemError, KEM_X25519_PLUS_ML_KEM_768, ML_KEM_768_CIPHERTEXT_BYTES,
    ML_KEM_768_ENCAPSULATION_KEY_BYTES, ML_KEM_768_SHARED_SECRET_BYTES,
};
use stars_crypto::mldsa::{self, MlDsa65Key};
use stars_crypto::mlkem::{encapsulate, MlKem768Key};
use stars_crypto::onion::{peel_onion, seal_onion, Direction, LayerSpec, OnionError};
use stars_crypto::registry::{self, Context, NegotiationError};
use stars_crypto::replay::ReplayWindow;
use stars_crypto::sig::{SigError, ML_DSA_65_SIGNATURE_BYTES, SIG_CONTEXT_SETUP_ACK};
use stars_wire::onion::HopHint;
use stars_wire::{PacketHeader, HEADER_SIZE};
use x25519_dalek::{EphemeralSecret, PublicKey};
use zeroize::Zeroizing;

// ---------------------------------------------------------------------------
// Deterministic randomness (mirror of the crate's unit-test RNG)
// ---------------------------------------------------------------------------

/// Counter-mode SHA-256 stream mirroring `mlkem::test_support::TestRng`:
/// each `fill_bytes` call expands `seed || counter` with SHA-256 and never
/// repeats a block. `TryRng<Error = Infallible>` plus `TryCryptoRng` give the
/// blanket `CryptoRng` implementation, so `&mut TestRng` coerces to the
/// handshake's `&mut dyn CryptoRng` exactly like the in-crate tests.
#[derive(Clone)]
struct TestRng {
    seed: [u8; 32],
    counter: u64,
}

impl TestRng {
    /// Creates the stream identified by `seed` (equal seeds, equal streams).
    fn new(seed: u64) -> Self {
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

// ---------------------------------------------------------------------------
// Fixture: one relay, deterministic clients
// ---------------------------------------------------------------------------

/// Seed of the honest client's RNG (same seed, same handshake).
const CLIENT_SEED: u64 = 0x0102;
/// Seed of a second, independent client (different nonce and ephemeral key).
const OTHER_CLIENT_SEED: u64 = 0x4142;
/// Seed of the relay's deterministic ephemeral-key RNG.
const NODE_EPHEMERAL_SEED: u64 = 0x0506;
/// Seed of a second relay response (different ephemeral key, same node key).
const OTHER_NODE_EPHEMERAL_SEED: u64 = 0x0507;
/// FIPS 203 seed of the relay's ML-KEM decapsulation key.
const NODE_KEM_SEED: [u8; 64] = [0x42; 64];
/// FIPS 203 seed of an unrelated node's ML-KEM key.
const FOREIGN_KEM_SEED: [u8; 64] = [0x09; 64];
/// Seed of the relay's ML-DSA-65 identity key (used by the real-signature test).
const IDENTITY_SEED: [u8; 32] = [0x07; 32];
/// The relay's per-hop nonce.
const NODE_NONCE: [u8; 32] = [0xee; 32];
/// The identity commitment the fixture's directory entry publishes.
const IDENTITY_COMMITMENT: [u8; 32] = [0xab; 32];
/// A classical-only KEM identifier (no registry row; below the policy floor).
const CLASSICAL_KEM: u16 = 0x0300;

/// Deterministic stand-in for ML-DSA-65, as in the crate's unit tests: the
/// "signature" is SHA-256 of the message and verification recomputes it.
fn test_sign(message: &[u8]) -> Result<Vec<u8>, SigError> {
    Ok(Sha256::digest(message).to_vec())
}

fn test_verify(message: &[u8], signature: &[u8]) -> Result<(), SigError> {
    if signature == Sha256::digest(message).as_slice() {
        Ok(())
    } else {
        Err(SigError::VerificationFailed)
    }
}

fn params(hop_index: u8) -> HopSetupParams {
    HopSetupParams {
        kem_suite: KEM_X25519_PLUS_ML_KEM_768,
        kdf_suite: KDF_HKDF_SHA256,
        aead_suite: AEAD_CHACHA20_POLY1305,
        hop_index,
        hop_count: 3,
        circuit_id: 0x0c1c,
        circuit_nonce: [0xc1; 32],
        client_identity_commitment: [0xc2; 32],
        quote_hash: [0xc3; 32],
        escrow_id: [0xc4; 32],
    }
}

/// A relay with a seed-fixed ML-KEM key and its directory entry data.
struct Fixture {
    node: Responder,
    identity_commitment: [u8; 32],
    ek: [u8; ML_KEM_768_ENCAPSULATION_KEY_BYTES],
}

impl Fixture {
    fn with(kem_seed: &[u8; 64], identity_commitment: [u8; 32]) -> Self {
        let key = MlKem768Key::from_seed(kem_seed);
        let ek = key.encapsulation_key();
        Fixture {
            node: Responder::new(key, identity_commitment),
            identity_commitment,
            ek,
        }
    }

    fn new() -> Self {
        Fixture::with(&NODE_KEM_SEED, IDENTITY_COMMITMENT)
    }

    /// Starts a client with the honest seed against the fixture's directory
    /// entry. The honest path must succeed; a refusal here is a test bug.
    fn start(&self, params: &HopSetupParams) -> (HopSetup, Initiator) {
        match self.start_with(params, CLIENT_SEED, self.identity_commitment) {
            Ok(started) => started,
            Err(error) => panic!("honest client start refused: {error}"),
        }
    }

    fn start_with(
        &self,
        params: &HopSetupParams,
        seed: u64,
        expected_commitment: [u8; 32],
    ) -> Result<(HopSetup, Initiator), HandshakeError> {
        Initiator::start(
            params,
            &self.ek,
            expected_commitment,
            &mut TestRng::new(seed),
        )
    }

    /// Runs the relay with its deterministic ephemeral key and the stand-in signer.
    fn respond(&self, setup: &HopSetup) -> Result<(HopSetupAck, HopKeyChain), HandshakeError> {
        self.respond_with(setup, NODE_NONCE, NODE_EPHEMERAL_SEED)
    }

    fn respond_with(
        &self,
        setup: &HopSetup,
        node_nonce: [u8; 32],
        seed: u64,
    ) -> Result<(HopSetupAck, HopKeyChain), HandshakeError> {
        self.node
            .respond(setup, node_nonce, &mut TestRng::new(seed), test_sign)
    }
}

fn complete(
    initiator: Initiator,
    ack: &HopSetupAck,
) -> Result<(HopKeyChain, [u8; 32]), HandshakeError> {
    initiator.complete(ack, test_verify)
}

/// Unwraps a handshake result that must be an error and returns the error.
fn refused(result: Result<(HopKeyChain, [u8; 32]), HandshakeError>) -> HandshakeError {
    match result {
        Ok(_) => panic!("the handshake produced a session key where it must fail closed"),
        Err(error) => error,
    }
}

/// The outcome of an untouched handshake, used as the reference every
/// tampered variant is compared against.
struct Honest {
    setup: HopSetup,
    ack: HopSetupAck,
    client_chain: HopKeyChain,
    node_chain: HopKeyChain,
    transcript: [u8; 32],
}

fn honest_handshake(fx: &Fixture) -> Honest {
    let (setup, initiator) = fx.start(&params(1));
    let (ack, node_chain) = match fx.respond(&setup) {
        Ok(responded) => responded,
        Err(error) => panic!("honest relay refused: {error}"),
    };
    let (client_chain, transcript) = match complete(initiator, &ack) {
        Ok(completed) => completed,
        Err(error) => panic!("honest client refused the ack: {error}"),
    };
    assert_eq!(client_chain, node_chain, "the honest handshake must agree");
    Honest {
        setup,
        ack,
        client_chain,
        node_chain,
        transcript,
    }
}

/// The relay's ML-KEM key, reconstructed from the fixture seed so tests can
/// inspect the KEM layer directly.
fn node_kem_key() -> MlKem768Key {
    MlKem768Key::from_seed(&NODE_KEM_SEED)
}

/// A deterministic X25519 shared secret between two dalek peers.
fn fixed_x25519_share() -> x25519_dalek::SharedSecret {
    let alice = EphemeralSecret::random_from_rng(&mut TestRng::new(0x77));
    let bob = EphemeralSecret::random_from_rng(&mut TestRng::new(0x78));
    alice.diffie_hellman(&PublicKey::from(&bob))
}

// ---------------------------------------------------------------------------
// 1. Tampered ML-KEM ciphertext
// ---------------------------------------------------------------------------

#[test]
fn tampered_mlkem_ciphertext_bit_flip_never_yields_a_shared_secret() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let node_key = node_kem_key();
    let honest_secret = match node_key.decapsulate(&honest.setup.ml_kem_ciphertext) {
        Ok(secret) => secret,
        Err(error) => panic!("honest ciphertext must decapsulate: {error}"),
    };

    // One flipped bit at the start, the middle and the end of the ciphertext.
    let flips = [
        (0usize, 0x01u8),
        (ML_KEM_768_CIPHERTEXT_BYTES / 2, 0x08),
        (ML_KEM_768_CIPHERTEXT_BYTES - 1, 0x80),
    ];
    for (byte, bit) in flips {
        let mut tampered = honest.setup.clone();
        tampered.ml_kem_ciphertext[byte] ^= bit;
        assert_eq!(
            tampered.ml_kem_ciphertext[byte] ^ honest.setup.ml_kem_ciphertext[byte],
            bit,
            "exactly one bit must differ"
        );

        // KEM layer: implicit rejection never errors, but the secret differs
        // from the honest one and is not degenerate.
        let rejected = match node_key.decapsulate(&tampered.ml_kem_ciphertext) {
            Ok(secret) => secret,
            Err(error) => panic!("implicit rejection must not error: {error}"),
        };
        assert_ne!(rejected.as_ref(), honest_secret.as_ref(), "byte {byte}");
        assert_ne!(rejected.as_ref(), &[0u8; ML_KEM_768_SHARED_SECRET_BYTES]);

        // Handshake layer: the relay answers under other keys, the client refuses.
        let (ack, node_chain) = match fx.respond(&tampered) {
            Ok(responded) => responded,
            Err(error) => panic!("byte {byte}: implicit rejection must still answer: {error}"),
        };
        assert_ne!(node_chain, honest.node_chain, "byte {byte}");
        assert_ne!(node_chain.keys(), honest.node_chain.keys(), "byte {byte}");
        assert_ne!(ack.confirm_tag, honest.ack.confirm_tag, "byte {byte}");
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            refused(complete(fresh, &ack)),
            HandshakeError::ConfirmationFailed,
            "byte {byte}"
        );
    }
}

#[test]
fn tampered_mlkem_ciphertext_every_64th_byte_fails_confirmation() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let mut tested = 0usize;
    for byte in (0..ML_KEM_768_CIPHERTEXT_BYTES).step_by(64) {
        let mut tampered = honest.setup.clone();
        tampered.ml_kem_ciphertext[byte] ^= 0x01;
        let (ack, node_chain) = match fx.respond(&tampered) {
            Ok(responded) => responded,
            Err(error) => panic!("byte {byte}: implicit rejection must still answer: {error}"),
        };
        assert_ne!(node_chain, honest.node_chain, "byte {byte}");
        assert_ne!(node_chain.chain_seed(), honest.node_chain.chain_seed());
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            refused(complete(fresh, &ack)),
            HandshakeError::ConfirmationFailed,
            "byte {byte}"
        );
        tested += 1;
    }
    assert_eq!(tested, 17, "0, 64, ..., 1024");
}

#[test]
fn all_zero_and_all_ff_ciphertexts_fail_closed() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let node_key = node_kem_key();
    for fill in [0x00u8, 0xff] {
        let mut tampered = honest.setup.clone();
        tampered.ml_kem_ciphertext = [fill; ML_KEM_768_CIPHERTEXT_BYTES];
        assert_ne!(tampered.ml_kem_ciphertext, honest.setup.ml_kem_ciphertext);

        let rejected = match node_key.decapsulate(&tampered.ml_kem_ciphertext) {
            Ok(secret) => secret,
            Err(error) => panic!("fill {fill:#04x}: implicit rejection must not error: {error}"),
        };
        assert_ne!(rejected.as_ref(), &[0u8; 32], "fill {fill:#04x}");
        assert_ne!(rejected.as_ref(), &[0xff; 32], "fill {fill:#04x}");

        let (ack, node_chain) = match fx.respond(&tampered) {
            Ok(responded) => responded,
            Err(error) => panic!("fill {fill:#04x}: must still answer: {error}"),
        };
        assert_ne!(node_chain, honest.node_chain, "fill {fill:#04x}");
        assert_ne!(
            node_chain.keys().forward.key,
            honest.node_chain.keys().forward.key
        );
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            refused(complete(fresh, &ack)),
            HandshakeError::ConfirmationFailed,
            "fill {fill:#04x}"
        );
    }
}

// ---------------------------------------------------------------------------
// 2. Tampered X25519 ephemeral public keys
// ---------------------------------------------------------------------------

#[test]
fn tampered_client_x25519_public_key_is_rejected() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    for byte in [0usize, 15, 31] {
        let mut tampered = honest.setup.clone();
        tampered.client_x25519_pk[byte] ^= 0x01;
        let (ack, node_chain) = match fx.respond(&tampered) {
            Ok(responded) => responded,
            Err(error) => panic!("byte {byte}: the relay must answer under other keys: {error}"),
        };
        assert_ne!(node_chain, honest.node_chain, "byte {byte}");
        assert_ne!(
            node_chain.keys().return_.key,
            honest.node_chain.keys().return_.key
        );
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            refused(complete(fresh, &ack)),
            HandshakeError::ConfirmationFailed,
            "byte {byte}"
        );
    }
    // An all-0xff client key: whichever way the classical share falls, the
    // handshake must not complete for anyone but the holder of that key.
    let mut all_ff = honest.setup.clone();
    all_ff.client_x25519_pk = [0xff; 32];
    match fx.respond(&all_ff) {
        Ok((ack, node_chain)) => {
            assert_ne!(node_chain, honest.node_chain);
            let (_, fresh) = fx.start(&params(1));
            assert_eq!(
                refused(complete(fresh, &ack)),
                HandshakeError::ConfirmationFailed
            );
        }
        Err(HandshakeError::NonContributoryShare) => {}
        Err(other) => panic!("unexpected relay outcome for an all-0xff key: {other:?}"),
    }
}

#[test]
fn tampered_node_x25519_public_key_is_rejected() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    for byte in [0usize, 15, 31] {
        let mut ack = honest.ack.clone();
        ack.node_x25519_pk[byte] ^= 0x80;
        // The tag is checked before the signature, so a moved node key is a
        // confirmation failure, not a signature failure.
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            refused(complete(fresh, &ack)),
            HandshakeError::ConfirmationFailed,
            "byte {byte}"
        );
    }
    // The identity element is non-contributory.
    let mut ack = honest.ack.clone();
    ack.node_x25519_pk = [0u8; 32];
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::NonContributoryShare
    );
}

// ---------------------------------------------------------------------------
// 3. Tampered transcript / prologue bytes
// ---------------------------------------------------------------------------

#[test]
fn wrong_suite_id_in_setup_is_refused_before_any_key() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);

    // Unknown identifiers in each slot.
    let unknown = [
        (
            "kem",
            0x0302u16,
            0u16,
            0u16,
            HandshakeError::SuiteUnsupported(0x0302),
        ),
        (
            "kdf",
            0u16,
            0x0202,
            0u16,
            HandshakeError::SuiteUnsupported(0x0202),
        ),
        (
            "aead",
            0u16,
            0u16,
            0x9999,
            HandshakeError::SuiteUnsupported(0x9999),
        ),
    ];
    for (slot, kem, kdf, aead, error) in unknown {
        let mut tampered = honest.setup.clone();
        if kem != 0 {
            tampered.kem_suite = kem;
        }
        if kdf != 0 {
            tampered.kdf_suite = kdf;
        }
        if aead != 0 {
            tampered.aead_suite = aead;
        }
        assert_eq!(fx.respond(&tampered), Err(error), "slot {slot}");
    }

    // A known suite in the wrong context's slot is unknown there.
    let mut wrong_context = honest.setup.clone();
    wrong_context.kem_suite = KDF_HKDF_SHA256;
    assert_eq!(
        fx.respond(&wrong_context),
        Err(HandshakeError::SuiteUnsupported(KDF_HKDF_SHA256))
    );
    let mut wrong_context = honest.setup.clone();
    wrong_context.kdf_suite = AEAD_CHACHA20_POLY1305;
    assert_eq!(
        fx.respond(&wrong_context),
        Err(HandshakeError::SuiteUnsupported(AEAD_CHACHA20_POLY1305))
    );
    let mut wrong_context = honest.setup.clone();
    wrong_context.aead_suite = KEM_X25519_PLUS_ML_KEM_768;
    assert_eq!(
        fx.respond(&wrong_context),
        Err(HandshakeError::SuiteUnsupported(KEM_X25519_PLUS_ML_KEM_768))
    );

    // A known, implemented suite the client did not offer: the relay derives
    // other keys and the client refuses it as a downgrade.
    let mut aes = honest.setup.clone();
    aes.aead_suite = AEAD_AES_256_GCM;
    let (ack, node_chain) = match fx.respond(&aes) {
        Ok(responded) => responded,
        Err(error) => panic!("AES-256-GCM is an implemented row: {error}"),
    };
    assert_ne!(node_chain, honest.node_chain);
    assert_ne!(
        transcript_hash(&aes.transcript_bytes(), &ack.transcript_prefix_bytes()),
        honest.transcript
    );
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::DowngradeRefused
    );

    // The initiator refuses to start with an unknown suite as well.
    let mut bad = params(1);
    bad.kem_suite = CLASSICAL_KEM;
    assert_eq!(
        fx.start_with(&bad, CLIENT_SEED, fx.identity_commitment)
            .err(),
        Some(HandshakeError::SuiteUnsupported(CLASSICAL_KEM))
    );
}

#[test]
fn wrong_node_identity_bytes_fail_closed() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let expected =
        HandshakeError::Malformed("node identity commitment differs from the directory entry");

    // One flipped bit in the ack's commitment.
    let mut ack = honest.ack.clone();
    ack.node_identity_commitment[31] ^= 0x01;
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(refused(complete(fresh, &ack)), expected);

    // An all-zero commitment.
    let mut ack = honest.ack.clone();
    ack.node_identity_commitment = [0u8; 32];
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(refused(complete(fresh, &ack)), expected);

    // A client whose directory entry names a different commitment than the
    // one the relay presents.
    let (setup, initiator) = match fx.start_with(&params(1), CLIENT_SEED, [0xac; 32]) {
        Ok(started) => started,
        Err(error) => panic!("client start must not depend on the commitment: {error}"),
    };
    let (ack, _) = match fx.respond(&setup) {
        Ok(responded) => responded,
        Err(error) => panic!("relay must answer: {error}"),
    };
    assert_eq!(ack.node_identity_commitment, fx.identity_commitment);
    assert_eq!(refused(complete(initiator, &ack)), expected);

    // The commitment is also transcript-bound (ack prefix bytes 7..39), so
    // even without the explicit check the confirmation tag would not match.
    let mut prefix = honest.ack.transcript_prefix_bytes();
    prefix[7 + 31] ^= 0x01;
    let moved = transcript_hash(&honest.setup.transcript_bytes(), &prefix);
    assert_ne!(moved, honest.transcript);
    assert_ne!(
        confirm_tag(&honest.node_chain, &moved),
        honest.ack.confirm_tag
    );
}

#[test]
fn wrong_encapsulation_key_hash_is_refused_before_decapsulation() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);

    let mut tampered = honest.setup.clone();
    tampered.ml_kem_ek_hash[0] ^= 0x01;
    assert_eq!(fx.respond(&tampered), Err(HandshakeError::EkHashMismatch));

    let mut tampered = honest.setup.clone();
    tampered.ml_kem_ek_hash = [0u8; 32];
    assert_eq!(fx.respond(&tampered), Err(HandshakeError::EkHashMismatch));

    // The hash the relay expects is SHA-256 of its encapsulation key.
    let expected: [u8; 32] = Sha256::digest(fx.ek).into();
    assert_eq!(fx.node.ek_hash(), expected);
    let mut tampered = honest.setup.clone();
    tampered.ml_kem_ek_hash = expected;
    assert!(
        fx.respond(&tampered).is_ok(),
        "the correct hash is accepted"
    );

    // A client encapsulating to another node's key never matches this node.
    let foreign = MlKem768Key::from_seed(&FOREIGN_KEM_SEED);
    let (setup, _) = match Initiator::start(
        &params(1),
        &foreign.encapsulation_key(),
        fx.identity_commitment,
        &mut TestRng::new(CLIENT_SEED),
    ) {
        Ok(started) => started,
        Err(error) => panic!("start against a foreign key must succeed client-side: {error}"),
    };
    assert_ne!(setup.ml_kem_ek_hash, fx.node.ek_hash());
    assert_eq!(fx.respond(&setup), Err(HandshakeError::EkHashMismatch));
}

#[test]
fn wrong_protocol_version_is_refused_on_both_sides() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    assert_eq!(HANDSHAKE_VERSION, 1);
    for version in [0u8, 2, 0x7f, 255] {
        // The relay refuses another setup version before touching the KEM.
        let mut setup = honest.setup.clone();
        setup.version = version;
        assert_eq!(
            fx.respond(&setup),
            Err(HandshakeError::VersionUnsupported),
            "setup version {version}"
        );
        // The client refuses another ack version before deriving anything.
        let mut ack = honest.ack.clone();
        ack.version = version;
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            refused(complete(fresh, &ack)),
            HandshakeError::VersionUnsupported,
            "ack version {version}"
        );
        // The ack's version byte is part of its transcript prefix.
        let mut prefix = honest.ack.transcript_prefix_bytes();
        prefix[0] = version;
        assert_ne!(
            transcript_hash(&honest.setup.transcript_bytes(), &prefix),
            honest.transcript
        );
    }
}

#[test]
fn circuit_binding_fields_are_transcript_bound() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);

    let mut variants: Vec<(&str, HopSetup)> = Vec::new();
    let mut v = honest.setup.clone();
    v.circuit_id ^= 1;
    variants.push(("circuit_id", v));
    let mut v = honest.setup.clone();
    v.circuit_nonce[31] ^= 0x80;
    variants.push(("circuit_nonce", v));
    let mut v = honest.setup.clone();
    v.hop_index = 0;
    variants.push(("hop_index", v));
    let mut v = honest.setup.clone();
    v.hop_count = 4;
    variants.push(("hop_count", v));
    let mut v = honest.setup.clone();
    v.client_identity_commitment[3] ^= 0x01;
    variants.push(("client_identity_commitment", v));
    let mut v = honest.setup.clone();
    v.client_nonce[7] ^= 0x01;
    variants.push(("client_nonce", v));
    let mut v = honest.setup.clone();
    v.quote_hash[0] ^= 0x01;
    variants.push(("quote_hash", v));
    let mut v = honest.setup.clone();
    v.escrow_id[16] ^= 0x01;
    variants.push(("escrow_id", v));

    for (field, tampered) in variants {
        assert_ne!(
            tampered.transcript_bytes(),
            honest.setup.transcript_bytes(),
            "{field}"
        );
        let (ack, node_chain) = match fx.respond(&tampered) {
            Ok(responded) => responded,
            Err(error) => panic!("{field}: the relay must answer under other keys: {error}"),
        };
        assert_ne!(node_chain, honest.node_chain, "{field}");
        assert_ne!(node_chain.keys(), honest.node_chain.keys(), "{field}");
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            refused(complete(fresh, &ack)),
            HandshakeError::ConfirmationFailed,
            "{field}"
        );
    }
}

// ---------------------------------------------------------------------------
// 4./9. Downgrade and policy floor; suite ids versus the key schedule
// ---------------------------------------------------------------------------

#[test]
fn classical_only_kem_offer_is_refused_by_the_policy_floor() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);

    // The registry floor: HopKem is a post-quantum context and a
    // classical-only identifier has no row, so negotiation fails closed.
    assert!(registry::context_requires_pq(Context::HopKem));
    assert_eq!(registry::lookup(Context::HopKem, CLASSICAL_KEM), None);
    assert_eq!(
        registry::negotiate(Context::HopKem, &[CLASSICAL_KEM], &[CLASSICAL_KEM]),
        Err(NegotiationError::UnknownSuite(CLASSICAL_KEM))
    );
    // Negotiation fails closed on any unknown offer, even next to a good one,
    // and selects the hybrid row when only it is offered.
    assert_eq!(
        registry::negotiate(
            Context::HopKem,
            &[CLASSICAL_KEM, KEM_X25519_PLUS_ML_KEM_768],
            &[KEM_X25519_PLUS_ML_KEM_768]
        ),
        Err(NegotiationError::UnknownSuite(CLASSICAL_KEM))
    );
    assert_eq!(
        registry::negotiate(
            Context::HopKem,
            &[KEM_X25519_PLUS_ML_KEM_768],
            &[KEM_X25519_PLUS_ML_KEM_768]
        ),
        Ok(KEM_X25519_PLUS_ML_KEM_768)
    );

    // The initiator refuses to propose a classical-only KEM.
    let mut classical = params(1);
    classical.kem_suite = CLASSICAL_KEM;
    assert_eq!(
        fx.start_with(&classical, CLIENT_SEED, fx.identity_commitment)
            .err(),
        Some(HandshakeError::SuiteUnsupported(CLASSICAL_KEM))
    );

    // The responder refuses the same proposal before decapsulating: no ack,
    // no chain.
    let mut setup = honest.setup.clone();
    setup.kem_suite = CLASSICAL_KEM;
    assert_eq!(
        fx.respond(&setup),
        Err(HandshakeError::SuiteUnsupported(CLASSICAL_KEM))
    );
    // A non-PQ row from another context does not satisfy the floor either.
    let mut setup = honest.setup.clone();
    setup.kem_suite = KDF_HKDF_SHA256;
    assert_eq!(
        fx.respond(&setup),
        Err(HandshakeError::SuiteUnsupported(KDF_HKDF_SHA256))
    );

    // An ack that selects a classical-only KEM is refused by the client.
    let mut ack = honest.ack.clone();
    ack.kem_suite = CLASSICAL_KEM;
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::SuiteUnsupported(CLASSICAL_KEM)
    );
}

#[test]
fn ack_selecting_an_unoffered_suite_is_a_downgrade() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);

    // Known and implemented, but not what the client offered: refused before
    // the confirmation tag or the signature is looked at.
    let mut ack = honest.ack.clone();
    ack.aead_suite = AEAD_AES_256_GCM;
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::DowngradeRefused
    );

    // Unknown identifiers, one slot at a time.
    let unknown = [
        (
            "kem",
            0x0302u16,
            KEM_X25519_PLUS_ML_KEM_768,
            AEAD_CHACHA20_POLY1305,
            HandshakeError::SuiteUnsupported(0x0302),
        ),
        (
            "kdf",
            KEM_X25519_PLUS_ML_KEM_768,
            0x0202u16,
            AEAD_CHACHA20_POLY1305,
            HandshakeError::SuiteUnsupported(0x0202),
        ),
        (
            "aead",
            KEM_X25519_PLUS_ML_KEM_768,
            KDF_HKDF_SHA256,
            0x0100u16,
            HandshakeError::SuiteUnsupported(0x0100),
        ),
    ];
    for (slot, kem, kdf, aead, error) in unknown {
        let mut ack = honest.ack.clone();
        ack.kem_suite = kem;
        ack.kdf_suite = kdf;
        ack.aead_suite = aead;
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(refused(complete(fresh, &ack)), error, "slot {slot}");
    }

    // Swapping the KEM and KDF identifiers: each is unknown in the other's slot.
    let mut ack = honest.ack.clone();
    ack.kem_suite = KDF_HKDF_SHA256;
    ack.kdf_suite = KEM_X25519_PLUS_ML_KEM_768;
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::SuiteUnsupported(KDF_HKDF_SHA256)
    );

    // Control: the untouched ack completes.
    let (_, fresh) = fx.start(&params(1));
    assert!(complete(fresh, &honest.ack).is_ok());
}

#[test]
fn mismatched_suite_ids_move_the_key_schedule_and_the_confirm_tag() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);

    // Fixed inputs: a deterministic classical share and the honest ML-KEM secret.
    let ss = fixed_x25519_share();
    let ss_pq = match node_kem_key().decapsulate(&honest.setup.ml_kem_ciphertext) {
        Ok(secret) => secret,
        Err(error) => panic!("honest ciphertext must decapsulate: {error}"),
    };
    let prk = match combine(&ss, &ss_pq, &honest.transcript) {
        Ok(prk) => prk,
        Err(error) => panic!("contributory inputs must combine: {error}"),
    };
    let chain = HopKeyChain::new(prk.clone(), 1);

    // An ack naming another known suite moves the transcript and every key.
    let mut other_ack = honest.ack.clone();
    other_ack.aead_suite = AEAD_AES_256_GCM;
    let other_transcript = transcript_hash(
        &honest.setup.transcript_bytes(),
        &other_ack.transcript_prefix_bytes(),
    );
    assert_ne!(other_transcript, honest.transcript);
    let other_prk = match combine(&ss, &ss_pq, &other_transcript) {
        Ok(prk) => prk,
        Err(error) => panic!("contributory inputs must combine: {error}"),
    };
    let other_chain = HopKeyChain::new(other_prk, 1);
    assert_ne!(other_chain, chain);
    assert_ne!(other_chain.keys(), chain.keys());
    assert_ne!(other_chain.chain_seed(), chain.chain_seed());
    assert_ne!(
        confirm_tag(&other_chain, &other_transcript),
        confirm_tag(&chain, &honest.transcript)
    );

    // The same on the relay side for a setup naming another suite: the ack
    // echoes the suite, so the relay's transcript prefix differs too.
    let mut other_setup = honest.setup.clone();
    other_setup.aead_suite = AEAD_AES_256_GCM;
    let (aes_ack, aes_chain) = match fx.respond(&other_setup) {
        Ok(responded) => responded,
        Err(error) => panic!("AES-256-GCM is an implemented row: {error}"),
    };
    assert_eq!(aes_ack.aead_suite, AEAD_AES_256_GCM);
    let setup_transcript = transcript_hash(
        &other_setup.transcript_bytes(),
        &aes_ack.transcript_prefix_bytes(),
    );
    assert_ne!(setup_transcript, honest.transcript);
    // The ack prefix is the same as the hand-edited ack's above, but the
    // setup bytes differ (AES versus ChaCha), so the consistent AES
    // transcript differs from the mismatched ChaCha-setup/AES-ack one.
    assert_eq!(
        aes_ack.transcript_prefix_bytes(),
        other_ack.transcript_prefix_bytes()
    );
    assert_ne!(setup_transcript, other_transcript);
    let setup_prk = match combine(&ss, &ss_pq, &setup_transcript) {
        Ok(prk) => prk,
        Err(error) => panic!("contributory inputs must combine: {error}"),
    };
    assert_ne!(setup_prk, prk);
    assert_ne!(HopKeyChain::new(setup_prk, 1).keys(), chain.keys());

    // The relay's tag confirms exactly its own transcript, never the
    // ChaCha one.
    assert_eq!(
        aes_ack.confirm_tag,
        confirm_tag(&aes_chain, &setup_transcript)
    );
    assert_ne!(
        aes_ack.confirm_tag,
        confirm_tag(&aes_chain, &honest.transcript)
    );
    let mut cross = honest.ack.clone();
    cross.confirm_tag = aes_ack.confirm_tag;
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &cross)),
        HandshakeError::ConfirmationFailed
    );

    // When both sides agree on the other suite the handshake completes, under
    // keys distinct from the ChaCha handshake's.
    let mut aes_params = params(1);
    aes_params.aead_suite = AEAD_AES_256_GCM;
    let (setup, initiator) = fx.start(&aes_params);
    let (ack, aes_node_chain) = match fx.respond(&setup) {
        Ok(responded) => responded,
        Err(error) => panic!("relay must accept the AES offer: {error}"),
    };
    let (aes_client_chain, aes_transcript) = match complete(initiator, &ack) {
        Ok(completed) => completed,
        Err(error) => panic!("client must complete the AES handshake: {error}"),
    };
    assert_eq!(aes_client_chain, aes_node_chain);
    assert_ne!(aes_client_chain, honest.client_chain);
    assert_ne!(aes_transcript, honest.transcript);
}

// ---------------------------------------------------------------------------
// 5. Key confirmation
// ---------------------------------------------------------------------------

#[test]
fn corrupted_confirm_tag_is_detected_at_every_byte_and_bit() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    assert_eq!(honest.ack.confirm_tag.len(), CONFIRM_TAG_BYTES);

    for byte in 0..CONFIRM_TAG_BYTES {
        for bit in [0x01u8, 0x80] {
            let mut ack = honest.ack.clone();
            ack.confirm_tag[byte] ^= bit;
            let (_, fresh) = fx.start(&params(1));
            assert_eq!(
                refused(complete(fresh, &ack)),
                HandshakeError::ConfirmationFailed,
                "tag byte {byte}, bit {bit:#04x}"
            );
        }
    }

    // An all-zero tag.
    let mut ack = honest.ack.clone();
    ack.confirm_tag = [0u8; CONFIRM_TAG_BYTES];
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::ConfirmationFailed
    );

    // A tag computed under another chain's key over the honest transcript.
    let other_chain = HopKeyChain::new(Zeroizing::new([0x5a; 32]), 1);
    let mut ack = honest.ack.clone();
    ack.confirm_tag = confirm_tag(&other_chain, &honest.transcript);
    assert_ne!(ack.confirm_tag, honest.ack.confirm_tag);
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::ConfirmationFailed
    );

    // A tag computed over another transcript under the honest key.
    let mut ack = honest.ack.clone();
    ack.confirm_tag = confirm_tag(&honest.node_chain, &[0x00; 32]);
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::ConfirmationFailed
    );

    // The rekey confirmation tag of the same chain is a different purpose.
    let mut ack = honest.ack.clone();
    ack.confirm_tag = rekey_confirmation_tag(&honest.node_chain);
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::ConfirmationFailed
    );

    // The honest tag still completes.
    let (_, fresh) = fx.start(&params(1));
    assert!(complete(fresh, &honest.ack).is_ok());
}

#[test]
fn tampered_or_missing_node_signature_is_rejected() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let refused_sig = HandshakeError::Signature(SigError::VerificationFailed);

    // One flipped byte.
    let mut ack = honest.ack.clone();
    ack.signature[0] ^= 0xff;
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(refused(complete(fresh, &ack)), refused_sig);

    // Empty signature.
    let mut ack = honest.ack.clone();
    ack.signature.clear();
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(refused(complete(fresh, &ack)), refused_sig);

    // A signature over some other message.
    let mut ack = honest.ack.clone();
    ack.signature = match test_sign(b"another message") {
        Ok(signature) => signature,
        Err(error) => panic!("stand-in signer cannot fail: {error}"),
    };
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(refused(complete(fresh, &ack)), refused_sig);

    // The signature must cover the confirm tag as well: signing only the
    // transcript prefix does not verify.
    let mut ack = honest.ack.clone();
    ack.signature = match test_sign(&honest.ack.transcript_prefix_bytes()) {
        Ok(signature) => signature,
        Err(error) => panic!("stand-in signer cannot fail: {error}"),
    };
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(refused(complete(fresh, &ack)), refused_sig);

    // A signer failure on the relay propagates: no ack or chain is produced.
    let failing = |_message: &[u8]| Err::<Vec<u8>, _>(SigError::InvalidKeyLength);
    assert_eq!(
        fx.node.respond(
            &honest.setup,
            NODE_NONCE,
            &mut TestRng::new(NODE_EPHEMERAL_SEED),
            failing
        ),
        Err(HandshakeError::Signature(SigError::InvalidKeyLength))
    );
}

#[test]
fn real_mldsa65_signature_tampering_and_wrong_key_or_context_fail_closed() {
    let id_key = MlDsa65Key::from_seed(&IDENTITY_SEED);
    let vk = id_key.verification_key();
    let commitment = mldsa::node_identity_commitment(&vk);
    let fx = Fixture::with(&NODE_KEM_SEED, commitment);

    let (setup, initiator) = fx.start(&params(1));
    let (ack, node_chain) = match fx.node.respond(
        &setup,
        NODE_NONCE,
        &mut TestRng::new(NODE_EPHEMERAL_SEED),
        |message| id_key.sign_deterministic(SIG_CONTEXT_SETUP_ACK, message),
    ) {
        Ok(responded) => responded,
        Err(error) => panic!("real signer must produce an ack: {error}"),
    };
    assert_eq!(ack.signature.len(), ML_DSA_65_SIGNATURE_BYTES);
    assert_eq!(ack.node_identity_commitment, commitment);
    assert_eq!(
        &ack.node_identity_commitment[..],
        Sha256::digest(vk).as_slice()
    );

    // Control: the genuine signature verifies and the chains agree.
    let (client_chain, _) = match initiator.complete(&ack, |message, signature| {
        mldsa::verify(&vk, SIG_CONTEXT_SETUP_ACK, message, signature)
    }) {
        Ok(completed) => completed,
        Err(error) => panic!("genuine ML-DSA-65 signature must verify: {error}"),
    };
    assert_eq!(client_chain, node_chain);

    let verify = |message: &[u8], signature: &[u8]| {
        mldsa::verify(&vk, SIG_CONTEXT_SETUP_ACK, message, signature)
    };
    let refused_sig = HandshakeError::Signature(SigError::VerificationFailed);

    // One flipped byte anywhere in the 3,309-byte signature.
    for byte in [
        0usize,
        1,
        ML_DSA_65_SIGNATURE_BYTES / 2,
        ML_DSA_65_SIGNATURE_BYTES - 1,
    ] {
        let mut tampered = ack.clone();
        tampered.signature[byte] ^= 0x01;
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            refused(fresh.complete(&tampered, verify)),
            refused_sig,
            "signature byte {byte}"
        );
    }

    // The same key signing the same bytes under another context string.
    let mut wrong_context = ack.clone();
    wrong_context.signature =
        match id_key.sign_deterministic(b"starsvpn/other", &ack.signed_bytes()) {
            Ok(signature) => signature,
            Err(error) => panic!("signing must succeed: {error}"),
        };
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(refused(fresh.complete(&wrong_context, verify)), refused_sig);

    // Another node's identity key signing the same bytes.
    let other_key = MlDsa65Key::from_seed(&[0x08; 32]);
    let mut other_signer = ack.clone();
    other_signer.signature =
        match other_key.sign_deterministic(SIG_CONTEXT_SETUP_ACK, &ack.signed_bytes()) {
            Ok(signature) => signature,
            Err(error) => panic!("signing must succeed: {error}"),
        };
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(refused(fresh.complete(&other_signer, verify)), refused_sig);

    // Verifying against another node's verification key.
    let other_vk = other_key.verification_key();
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(fresh.complete(&ack, |message, signature| {
            mldsa::verify(&other_vk, SIG_CONTEXT_SETUP_ACK, message, signature)
        })),
        refused_sig
    );
}

// ---------------------------------------------------------------------------
// 6. Reflection and replay
// ---------------------------------------------------------------------------

#[test]
fn reflected_and_replayed_messages_cannot_complete_a_handshake() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);

    // The responder's ack replayed into a different handshake (a client with
    // another nonce and ephemeral key) is refused.
    let (_, other_client) =
        match fx.start_with(&params(1), OTHER_CLIENT_SEED, fx.identity_commitment) {
            Ok(started) => started,
            Err(error) => panic!("second client must start: {error}"),
        };
    assert_eq!(
        refused(complete(other_client, &honest.ack)),
        HandshakeError::ConfirmationFailed
    );

    // The responder's own ephemeral public key reflected back as the client's:
    // the relay answers a *different* session (its new ephemeral is not the
    // one in the old ack, whose secret no longer exists), and the honest
    // client refuses that ack.
    let mut reflected = honest.setup.clone();
    reflected.client_x25519_pk = honest.ack.node_x25519_pk;
    let (ack, node_chain) = match fx.respond(&reflected) {
        Ok(responded) => responded,
        Err(error) => panic!("the relay must answer a reflected key: {error}"),
    };
    assert_ne!(node_chain, honest.node_chain);
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::ConfirmationFailed
    );

    // The client's own ephemeral key reflected back as the node's
    // (unknown-key-share): the share is contributory but wrong.
    let mut ack = honest.ack.clone();
    ack.node_x25519_pk = honest.setup.client_x25519_pk;
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::ConfirmationFailed
    );

    // A captured setup replayed to the responder yields a genuine ack for
    // the original client's secrets only: a different client cannot complete
    // it, while the original client can (the relay is stateless and holds the
    // same KEM key; the replay gives the attacker nothing without the
    // client's X25519 and ML-KEM secrets).
    let (replay_ack, replay_chain) =
        match fx.respond_with(&honest.setup, [0xdd; 32], OTHER_NODE_EPHEMERAL_SEED) {
            Ok(responded) => responded,
            Err(error) => panic!("replayed setup must be answered: {error}"),
        };
    assert_ne!(replay_chain, honest.node_chain);
    let (_, other_client) =
        match fx.start_with(&params(1), OTHER_CLIENT_SEED, fx.identity_commitment) {
            Ok(started) => started,
            Err(error) => panic!("second client must start: {error}"),
        };
    assert_eq!(
        refused(complete(other_client, &replay_ack)),
        HandshakeError::ConfirmationFailed
    );
    let (_, original_client) = fx.start(&params(1));
    assert!(complete(original_client, &replay_ack).is_ok());
}

// ---------------------------------------------------------------------------
// 7. Nonce and sequence reuse under the derived keys
// ---------------------------------------------------------------------------

fn onion_header(replay_tag: u32) -> PacketHeader {
    match PacketHeader::new(AEAD_CHACHA20_POLY1305, 0x0c1c, 1, replay_tag, 0, 0) {
        Ok(header) => header,
        Err(error) => panic!("fixture header must be valid: {error}"),
    }
}

#[test]
fn derived_packet_keys_reject_replayed_and_misdirected_packets() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let keys = honest.client_chain.keys();
    assert_eq!(keys, honest.node_chain.keys());
    assert_ne!(keys.forward.key, keys.return_.key);
    assert_ne!(keys.forward.nonce_prefix, keys.return_.nonce_prefix);

    let seal = |keys: &stars_crypto::hybrid::DirectionKeys, replay_tag: u32, payload: &[u8]| {
        let layers = [LayerSpec {
            keys,
            header: onion_header(replay_tag),
            hop_hint: HopHint::DELIVER,
            padding: &[],
        }];
        seal_onion(payload, &layers, Direction::Forward)
    };
    let packet = match seal(&keys.forward, 7, b"first packet") {
        Ok(packet) => packet,
        Err(error) => panic!("seal must succeed: {error}"),
    };

    // Fresh counter accepted; the very same packet again is a replay.
    let mut window = ReplayWindow::new();
    assert!(peel_onion(&packet, &keys.forward, Direction::Forward, &mut window).is_ok());
    assert_eq!(window.highest_seen(), 7);
    assert_eq!(
        peel_onion(&packet, &keys.forward, Direction::Forward, &mut window),
        Err(OnionError::ReplayDetected)
    );
    assert_eq!(window.highest_seen(), 7);

    // Counter 0 is reserved and always rejected, even on an empty window.
    let zero = match seal(&keys.forward, 0, b"zero counter") {
        Ok(packet) => packet,
        Err(error) => panic!("seal must succeed: {error}"),
    };
    let mut fresh_window = ReplayWindow::new();
    assert_eq!(
        peel_onion(&zero, &keys.forward, Direction::Forward, &mut fresh_window),
        Err(OnionError::ReplayDetected)
    );
    assert_eq!(fresh_window.highest_seen(), 0);

    // An unauthenticated packet must not slide the window.
    let mut tampered = match seal(&keys.forward, 8, b"genuine eight") {
        Ok(packet) => packet,
        Err(error) => panic!("seal must succeed: {error}"),
    };
    let last = tampered.len() - 1;
    tampered[last] ^= 0x01;
    assert_eq!(
        peel_onion(&tampered, &keys.forward, Direction::Forward, &mut window),
        Err(OnionError::AuthenticationFailed)
    );
    assert_eq!(window.highest_seen(), 7);
    let genuine = match seal(&keys.forward, 8, b"genuine eight") {
        Ok(packet) => packet,
        Err(error) => panic!("seal must succeed: {error}"),
    };
    assert!(peel_onion(&genuine, &keys.forward, Direction::Forward, &mut window).is_ok());
    assert_eq!(window.highest_seen(), 8);

    // Direction and key binding: the return keys, the return direction byte
    // or another handshake's keys never open a forward layer.
    let mut fresh_window = ReplayWindow::new();
    assert_eq!(
        peel_onion(
            &genuine,
            &keys.return_,
            Direction::Forward,
            &mut fresh_window
        ),
        Err(OnionError::AuthenticationFailed)
    );
    assert_eq!(
        peel_onion(
            &genuine,
            &keys.forward,
            Direction::Return,
            &mut fresh_window
        ),
        Err(OnionError::AuthenticationFailed)
    );
    let stranger = Fixture::with(&FOREIGN_KEM_SEED, IDENTITY_COMMITMENT);
    let stranger_keys = honest_handshake(&stranger).client_chain.keys();
    assert_ne!(stranger_keys, keys);
    assert_eq!(
        peel_onion(
            &genuine,
            &stranger_keys.forward,
            Direction::Forward,
            &mut fresh_window
        ),
        Err(OnionError::AuthenticationFailed)
    );
    assert_eq!(fresh_window.highest_seen(), 0);
}

#[test]
fn sender_side_nonce_reuse_is_caught_by_the_receiver_window() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let keys = honest.client_chain.keys();

    // The sender re-seals under the SAME key and counter with a different
    // payload: `seal_onion` derives the nonce purely from the header and
    // keeps no sender state, so this is a true nonce reuse at the AEAD layer.
    let layers = [LayerSpec {
        keys: &keys.forward,
        header: onion_header(7),
        hop_hint: HopHint::DELIVER,
        padding: &[],
    }];
    let first = match seal_onion(b"first", &layers, Direction::Forward) {
        Ok(packet) => packet,
        Err(error) => panic!("seal must succeed: {error}"),
    };
    let reused = match seal_onion(b"other", &layers, Direction::Forward) {
        Ok(packet) => packet,
        Err(error) => panic!("seal must succeed: {error}"),
    };
    assert_ne!(first, reused, "different payloads, same nonce");

    // A receiver that already accepted counter 7 rejects the reuse as a
    // replay (the only guard the API offers against this).
    let mut window = ReplayWindow::new();
    assert!(peel_onion(&first, &keys.forward, Direction::Forward, &mut window).is_ok());
    assert_eq!(
        peel_onion(&reused, &keys.forward, Direction::Forward, &mut window),
        Err(OnionError::ReplayDetected)
    );
    assert_eq!(window.highest_seen(), 7);

    // The tag of a re-sealed packet with the same nonce must still bind the
    // header: a replayed counter with a tampered body never authenticates.
    let mut tampered = reused.clone();
    let last = tampered.len() - 1;
    tampered[last] ^= 0x01;
    let mut fresh_window = ReplayWindow::new();
    assert_eq!(
        peel_onion(
            &tampered,
            &keys.forward,
            Direction::Forward,
            &mut fresh_window
        ),
        Err(OnionError::AuthenticationFailed)
    );
}

#[test]
fn rekey_confirmation_replay_and_epoch_reuse_are_rejected() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let mut receiver = honest.client_chain.clone();
    let n = receiver.epoch();
    assert_eq!(n, 0);

    // The sender confirms epoch n+1 and ratchets.
    let tag = rekey_confirmation_tag(&honest.client_chain);
    assert_eq!(rekey_confirm(&receiver, n + 1, &tag), Ok(()));
    assert_eq!(
        receiver, honest.client_chain,
        "verification must not mutate the chain"
    );
    receiver.advance();

    // Replaying the same confirmation for the next epoch is refused, as is
    // any epoch other than exactly the receiver's next one.
    assert_eq!(
        rekey_confirm(&receiver, n + 2, &tag),
        Err(HandshakeError::ConfirmationFailed)
    );
    assert_eq!(
        rekey_confirm(&receiver, n + 1, &tag),
        Err(HandshakeError::ConfirmationFailed)
    );
    assert_eq!(
        rekey_confirm(&receiver, n, &tag),
        Err(HandshakeError::ConfirmationFailed)
    );
    assert_eq!(
        rekey_confirm(&receiver, 0, &tag),
        Err(HandshakeError::ConfirmationFailed)
    );
    // The same tag twice in a row for the same epoch is also refused once the
    // chain has moved past it: there is no state in which it verifies again.
    let mut flipped = tag;
    flipped[15] ^= 0x01;
    assert_eq!(
        rekey_confirm(&receiver, n + 2, &flipped),
        Err(HandshakeError::ConfirmationFailed)
    );
    // A confirmation derived from another chain is refused.
    let stranger = HopKeyChain::new(Zeroizing::new([0x5a; 32]), honest.client_chain.hop_index());
    assert_eq!(
        rekey_confirm(&receiver, n + 2, &rekey_confirmation_tag(&stranger)),
        Err(HandshakeError::ConfirmationFailed)
    );
    assert_eq!(receiver.epoch(), n + 1, "no failure may advance the chain");
}

// ---------------------------------------------------------------------------
// 8. Combiner sanity
// ---------------------------------------------------------------------------

#[test]
fn combiner_output_is_32_bytes_deterministic_and_rejects_small_order_shares() {
    let ss = fixed_x25519_share();
    assert!(ss.was_contributory());
    let transcript = [0x11; 32];

    let prk = match combine(&ss, &[0x22; 32], &transcript) {
        Ok(prk) => prk,
        Err(error) => panic!("contributory inputs must combine: {error}"),
    };
    assert_eq!(prk.as_slice().len(), ML_KEM_768_SHARED_SECRET_BYTES);
    assert_eq!(prk.as_slice().len(), 32);
    assert_ne!(prk.as_slice(), &[0u8; 32]);
    assert_ne!(prk.as_slice(), &[0xff; 32]);

    // Deterministic for fixed inputs; every input moves the output.
    assert_eq!(combine(&ss, &[0x22; 32], &transcript), Ok(prk.clone()));
    assert_ne!(combine(&ss, &[0x23; 32], &transcript), Ok(prk.clone()));
    assert_ne!(combine(&ss, &[0x22; 32], &[0x12; 32]), Ok(prk.clone()));
    let other = EphemeralSecret::random_from_rng(&mut TestRng::new(0x79))
        .diffie_hellman(&PublicKey::from([0x09; 32]));
    if other.was_contributory() {
        assert_ne!(combine(&other, &[0x22; 32], &transcript), Ok(prk.clone()));
    }

    // The combiner has no all-zero / all-0xff sanity check on the ML-KEM
    // share: both are accepted and must still yield a fixed-size,
    // deterministic, non-degenerate pseudorandom key. (If a check is added,
    // this is the place that must change.)
    for fill in [0x00u8, 0xff] {
        let degenerate = match combine(&ss, &[fill; 32], &transcript) {
            Ok(prk) => prk,
            Err(error) => {
                panic!("no all-{fill:#04x} check exists in `combine` today; if one was added, update this test: {error}")
            }
        };
        assert_eq!(degenerate.as_slice().len(), 32);
        assert_ne!(degenerate.as_slice(), &[0u8; 32], "fill {fill:#04x}");
        assert_ne!(degenerate.as_slice(), &[0xff; 32], "fill {fill:#04x}");
        assert_eq!(combine(&ss, &[fill; 32], &transcript), Ok(degenerate));
    }

    // The classical half IS checked: the identity and small-order peer keys
    // produce an all-zero share, refused as non-contributory.
    let mut order_one = [0u8; 32];
    order_one[0] = 1;
    let mut minus_one = [0xff; 32];
    minus_one[0] = 0xed;
    minus_one[31] = 0x7f;
    for (name, peer) in [
        ("identity", [0u8; 32]),
        ("order-1", order_one),
        ("p-1", minus_one),
    ] {
        let share = EphemeralSecret::random_from_rng(&mut TestRng::new(0x7a))
            .diffie_hellman(&PublicKey::from(peer));
        assert!(!share.was_contributory(), "{name} must be small order");
        assert_eq!(
            combine(&share, &[0x22; 32], &transcript),
            Err(HandshakeError::NonContributoryShare),
            "{name}"
        );
    }

    // A fixed pseudorandom key expands deterministically.
    let mut chain = HopKeyChain::new(prk, 1);
    let mut again = HopKeyChain::new(
        match combine(&ss, &[0x22; 32], &transcript) {
            Ok(prk) => prk,
            Err(error) => panic!("contributory inputs must combine: {error}"),
        },
        1,
    );
    assert_eq!(chain.keys(), again.keys());
    assert_eq!(chain.chain_seed(), again.chain_seed());
    assert_eq!(chain.advance(), again.advance());
}

// ---------------------------------------------------------------------------
// 10. Truncated messages
// ---------------------------------------------------------------------------

#[test]
fn truncated_mlkem_ciphertext_and_key_are_rejected_at_every_length() {
    let node_key = node_kem_key();
    let ek = node_key.encapsulation_key();
    let (ct, secret) = match encapsulate(&ek, &mut TestRng::new(0x11)) {
        Ok(encapsulated) => encapsulated,
        Err(error) => panic!("the fixture key must encapsulate: {error}"),
    };
    assert_eq!(ct.len(), ML_KEM_768_CIPHERTEXT_BYTES);

    // Every proper prefix of the ciphertext is refused before decapsulation;
    // only the exact length runs the KEM and yields the encapsulated secret.
    for len in 0..ML_KEM_768_CIPHERTEXT_BYTES {
        assert_eq!(
            node_key.decapsulate(&ct[..len]),
            Err(KemError::InvalidCiphertextLength),
            "ciphertext prefix {len}"
        );
    }
    assert_eq!(node_key.decapsulate(&ct), Ok(secret));

    // The same for the encapsulation key on the client side.
    let mut rng = TestRng::new(0x12);
    for len in 0..ML_KEM_768_ENCAPSULATION_KEY_BYTES {
        assert_eq!(
            encapsulate(&ek[..len], &mut rng),
            Err(KemError::InvalidKeyLength),
            "encapsulation key prefix {len}"
        );
    }
    assert!(encapsulate(&ek, &mut rng).is_ok());

    // Inside the handshake the ciphertext is a fixed-size field, so a short
    // value cannot even be represented: the transcript is a fixed 1,324 bytes.
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    assert_eq!(
        honest.setup.transcript_bytes().len(),
        6 + 2 + 4 + 6 * 32 + 32 + 1088
    );
}

#[test]
fn truncated_signature_is_rejected_at_every_prefix_length() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let len = honest.ack.signature.len();
    assert_eq!(len, 32, "the stand-in signature is a SHA-256 digest");
    for prefix in 0..len {
        let mut ack = honest.ack.clone();
        ack.signature.truncate(prefix);
        assert_eq!(ack.signature.len(), prefix);
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            refused(complete(fresh, &ack)),
            HandshakeError::Signature(SigError::VerificationFailed),
            "signature prefix {prefix}"
        );
    }
    let (_, fresh) = fx.start(&params(1));
    assert!(complete(fresh, &honest.ack).is_ok());
}

#[test]
fn truncated_mldsa65_signature_is_rejected_at_every_prefix_length() {
    let id_key = MlDsa65Key::from_seed(&IDENTITY_SEED);
    let vk = id_key.verification_key();
    let message = b"StarsVPN hop-handshake v1 signed bytes";
    let signature = match id_key.sign_deterministic(SIG_CONTEXT_SETUP_ACK, message) {
        Ok(signature) => signature,
        Err(error) => panic!("signing must succeed: {error}"),
    };
    assert_eq!(signature.len(), ML_DSA_65_SIGNATURE_BYTES);

    for prefix in 0..ML_DSA_65_SIGNATURE_BYTES {
        assert_eq!(
            mldsa::verify(&vk, SIG_CONTEXT_SETUP_ACK, message, &signature[..prefix]),
            Err(SigError::InvalidSignatureLength),
            "signature prefix {prefix}"
        );
    }
    assert_eq!(
        mldsa::verify(&vk, SIG_CONTEXT_SETUP_ACK, message, &signature),
        Ok(())
    );
    let mut extended = signature.clone();
    extended.push(0);
    assert_eq!(
        mldsa::verify(&vk, SIG_CONTEXT_SETUP_ACK, message, &extended),
        Err(SigError::InvalidSignatureLength)
    );

    // The same prefixes through the handshake's verify closure.
    let fx = Fixture::with(&NODE_KEM_SEED, mldsa::node_identity_commitment(&vk));
    let (setup, _) = fx.start(&params(1));
    let (ack, _) = match fx.node.respond(
        &setup,
        NODE_NONCE,
        &mut TestRng::new(NODE_EPHEMERAL_SEED),
        |bytes| id_key.sign_deterministic(SIG_CONTEXT_SETUP_ACK, bytes),
    ) {
        Ok(responded) => responded,
        Err(error) => panic!("real signer must produce an ack: {error}"),
    };
    assert_eq!(ack.signature.len(), ML_DSA_65_SIGNATURE_BYTES);
    for prefix in [0usize, 1, 16, ML_DSA_65_SIGNATURE_BYTES - 1] {
        let mut short = ack.clone();
        short.signature.truncate(prefix);
        assert_eq!(short.signature.len(), prefix);
        let (_, fresh) = fx.start(&params(1));
        assert_eq!(
            refused(fresh.complete(&short, |bytes, signature| {
                mldsa::verify(&vk, SIG_CONTEXT_SETUP_ACK, bytes, signature)
            })),
            HandshakeError::Signature(SigError::InvalidSignatureLength),
            "signature prefix {prefix}"
        );
    }
}

#[test]
fn truncated_transcript_inputs_never_panic_and_never_reproduce_the_keys() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let setup_bytes = honest.setup.transcript_bytes();
    let ack_prefix = honest.ack.transcript_prefix_bytes();
    assert_eq!(
        transcript_hash(&setup_bytes, &ack_prefix),
        honest.transcript
    );

    // Every prefix of either transcript half hashes to a full 32-byte value
    // that differs from the honest transcript.
    for len in 0..setup_bytes.len() {
        let truncated = transcript_hash(&setup_bytes[..len], &ack_prefix);
        assert_eq!(truncated.len(), 32);
        assert_ne!(truncated, honest.transcript, "setup prefix {len}");
    }
    for len in 0..ack_prefix.len() {
        let truncated = transcript_hash(&setup_bytes, &ack_prefix[..len]);
        assert_eq!(truncated.len(), 32);
        assert_ne!(truncated, honest.transcript, "ack prefix {len}");
    }

    // Empty inputs are a pure hash, not a panic, and still domain-separated.
    assert_eq!(transcript_hash(&[], &[]), transcript_hash(&[], &[]));
    assert_ne!(transcript_hash(&[], &[]), honest.transcript);

    // A confirmation tag over a truncated transcript is refused by the client.
    let short = transcript_hash(&setup_bytes[..setup_bytes.len() - 1], &ack_prefix);
    let mut ack = honest.ack.clone();
    ack.confirm_tag = confirm_tag(&honest.node_chain, &short);
    assert_ne!(ack.confirm_tag, honest.ack.confirm_tag);
    let (_, fresh) = fx.start(&params(1));
    assert_eq!(
        refused(complete(fresh, &ack)),
        HandshakeError::ConfirmationFailed
    );
}

#[test]
fn truncated_onion_packet_is_rejected_at_every_prefix_length() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let keys = honest.client_chain.keys();
    let layers = [LayerSpec {
        keys: &keys.forward,
        header: onion_header(1),
        hop_hint: HopHint::DELIVER,
        padding: &[0u8; 3],
    }];
    let packet = match seal_onion(b"truncation", &layers, Direction::Forward) {
        Ok(packet) => packet,
        Err(error) => panic!("seal must succeed: {error}"),
    };
    assert!(packet.len() > HEADER_SIZE);

    let mut window = ReplayWindow::new();
    for len in 0..packet.len() {
        let result = peel_onion(
            &packet[..len],
            &keys.forward,
            Direction::Forward,
            &mut window,
        );
        match result {
            Ok(_) => panic!("a {len}-byte prefix must not peel"),
            Err(OnionError::Truncated) if len < HEADER_SIZE => {}
            Err(OnionError::PayloadLengthMismatch | OnionError::AuthenticationFailed) => {}
            Err(other) => panic!("unexpected error for prefix {len}: {other:?}"),
        }
        assert_eq!(
            window.highest_seen(),
            0,
            "prefix {len} must not advance the window"
        );
    }
    assert!(peel_onion(&packet, &keys.forward, Direction::Forward, &mut window).is_ok());
    assert_eq!(window.highest_seen(), 1);
}

// ---------------------------------------------------------------------------
// Geometry (structural refusal on both sides)
// ---------------------------------------------------------------------------

#[test]
fn hop_geometry_outside_the_circuit_is_malformed_on_both_sides() {
    let fx = Fixture::new();
    let honest = honest_handshake(&fx);
    let malformed = HandshakeError::Malformed("hop index outside the circuit");

    let mut beyond = params(3);
    beyond.hop_count = 3;
    assert_eq!(
        fx.start_with(&beyond, CLIENT_SEED, fx.identity_commitment)
            .err(),
        Some(malformed)
    );
    let mut empty = params(0);
    empty.hop_count = 0;
    assert_eq!(
        fx.start_with(&empty, CLIENT_SEED, fx.identity_commitment)
            .err(),
        Some(malformed)
    );

    let mut setup = honest.setup.clone();
    setup.hop_index = 3;
    assert_eq!(fx.respond(&setup), Err(malformed));
    let mut setup = honest.setup.clone();
    setup.hop_count = 0;
    setup.hop_index = 0;
    assert_eq!(fx.respond(&setup), Err(malformed));
}
