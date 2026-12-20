//! Node identity — the node's ML-KEM-768 decapsulation key AND its
//! ML-DSA-65 signing key, plus their seed files.
//!
//! Status: IMPLEMENTED (unaudited). A node identity is a pair of key pairs:
//!
//! * the ML-KEM-768 decapsulation key whose encapsulation key the directory
//!   announces and the circuit setup encapsulates to
//!   (docs/nodes/node-identity.md, docs/cryptography/hybrid-key-exchange.md
//!   §4.3); and
//! * the ML-DSA-65 (FIPS 204) signing key whose verification-key commitment
//!   ([`NodeIdentity::vk_hash`], SHA-256 of the 1,952-byte verification key)
//!   the directory announces and whose signatures the handshake acks carry.
//!
//! The handshake itself (`stars_crypto::hybrid::Responder`) consumes the
//! KEM key through [`NodeIdentity::mlkem_key`] and the commitment through
//! [`NodeIdentity::vk_hash`]; this module owns generation, the on-disk
//! seeds, and the public values derived from both keys.
//!
//! ## Seed files
//!
//! A node identity lives in TWO files under the operator-owned `keys_dir`,
//! each the raw seed and nothing else — no header, no metadata record — so a
//! file is exactly its seed length and the key pair is reconstructed
//! deterministically from it ([`NodeIdentity::from_key_files`]):
//!
//! * `identity-mlkem768.seed` — the raw 64-byte ML-KEM seed (FIPS 203: seeds
//!   are 64 bytes at every parameter set), [`SEED_BYTES`] bytes;
//! * `identity-mldsa65.seed` — the raw 32-byte ML-DSA-65 seed (FIPS 204),
//!   [`SIGNING_SEED_BYTES`] bytes.
//!
//! [`NodeIdentity::from_seeds`] is the only canonical constructor: a
//! [`NodeIdentity`] is BOTH keys. The former `from_seed` (KEM seed only) was
//! removed rather than kept with a default signing seed — a silent default
//! would give every node built from the same KEM seed the same well-known
//! signing key, exactly the identity substitution the commitment exists to
//! prevent. Every identity carries an explicit, independent signing seed.
//!
//! Keys never live in the repository (SPEC-CANON.md §10). On Unix each seed
//! file must be accessible by its owner only: no group or other permission
//! bits (loading refuses otherwise, fail closed) and saving creates the file
//! with mode `0o600`. Saving never replaces an existing file — a node
//! identity must not be silently regenerated over an existing one.
//!
//! Seeds are returned as plain arrays; this module does not zeroize them on
//! drop (no extra dependency in the node crate). Callers keep them
//! short-lived.

use std::fs;
use std::io::{self, Write as _};
use std::path::Path;

use rand_core::CryptoRng;
use stars_crypto::mldsa::MlDsa65Key;
use stars_crypto::mlkem::MlKem768Key;

/// ML-KEM seed length (FIPS 203: 64 bytes, identical for all parameter sets).
pub const SEED_BYTES: usize = 64;

/// ML-DSA-65 seed length (FIPS 204: 32 bytes).
pub const SIGNING_SEED_BYTES: usize = stars_crypto::mldsa::ML_DSA_65_SEED_BYTES;

/// ML-KEM-768 encapsulation key length (FIPS 203: 1,184 bytes).
pub const EK_BYTES: usize = 1184;

/// ML-DSA-65 verification key length (FIPS 204: 1,952 bytes).
pub const VK_BYTES: usize = stars_crypto::sig::ML_DSA_65_PUBLIC_KEY_BYTES;

/// Length of the encapsulation-key hash (SHA-256).
pub const EK_HASH_BYTES: usize = 32;

/// Length of the verification-key commitment (`node_identity_commitment`,
/// SHA-256).
pub const VK_HASH_BYTES: usize = 32;

/// Owner-only permission bits a seed file must have on Unix
/// (`rw-------`); the file is refused if any group/other bit is set.
#[cfg(unix)]
const SEED_FILE_MODE: u32 = 0o600;

/// The node's identity: the ML-KEM-768 decapsulation key AND the ML-DSA-65
/// signing key.
///
/// Build with [`NodeIdentity::generate`] (fresh, from a crypto RNG) or
/// [`NodeIdentity::from_seeds`] (deterministic, from both seeds). The
/// `Debug` rendering prints only the public hashes (`ek_hash`, `vk_hash`),
/// never either seed or either private key.
#[derive(Clone)]
pub struct NodeIdentity {
    key: MlKem768Key,
    signing_key: MlDsa65Key,
}

impl NodeIdentity {
    /// Generates a fresh identity from a cryptographically secure RNG. BOTH
    /// keys — the ML-KEM-768 pair and the ML-DSA-65 pair — are drawn from
    /// this one RNG, so a seeded test RNG reproduces the whole identity. The
    /// production RNG is the OS entropy source (`getrandom::SysRng`); tests
    /// inject a deterministic RNG.
    pub fn generate(rng: &mut dyn CryptoRng) -> Self {
        NodeIdentity {
            key: MlKem768Key::generate(rng),
            signing_key: MlDsa65Key::generate(rng),
        }
    }

    /// Reconstructs the identity from both seeds (deterministic: the same
    /// seed pair always yields the same keys and the same public hashes).
    ///
    /// This is the canonical constructor because a `NodeIdentity` is both
    /// keys; there is deliberately no KEM-seed-only constructor. The former
    /// `from_seed` was removed instead of defaulting the signing seed (for
    /// example to a constant): a silent default signing seed would hand
    /// every node built from the same KEM seed the same well-known signing
    /// key. Callers pass an explicit, independent signing seed, or load both
    /// seeds from their files with [`NodeIdentity::from_key_files`].
    pub fn from_seeds(kem_seed: &[u8; SEED_BYTES], sig_seed: &[u8; SIGNING_SEED_BYTES]) -> Self {
        NodeIdentity {
            key: MlKem768Key::from_seed(kem_seed),
            signing_key: MlDsa65Key::from_seed(sig_seed),
        }
    }

    /// Loads the identity from the 64-byte ML-KEM seed file `kem_path`
    /// (exactly [`SEED_BYTES`] bytes, owner-only on Unix), paired with the
    /// explicitly provided signing seed `sig_seed`.
    ///
    /// The signature is wider than the pre-ML-DSA version: a
    /// [`NodeIdentity`] is both keys, and since a default signing seed was
    /// rejected as bad hygiene the caller must state where the signing key
    /// comes from. Operators storing both seeds in files should use
    /// [`NodeIdentity::from_key_files`] instead.
    ///
    /// Fails closed with [`io::ErrorKind::InvalidInput`] for anything that is
    /// not a regular file of exactly 64 bytes, and with
    /// [`io::ErrorKind::PermissionDenied`] when group or other permission
    /// bits are set. Non-Unix platforms are refused as unsupported (the
    /// owner-only permission guarantee cannot be made there).
    pub fn from_seed_file(
        kem_path: &Path,
        sig_seed: &[u8; SIGNING_SEED_BYTES],
    ) -> io::Result<Self> {
        let kem_seed = read_seed_file::<SEED_BYTES>(kem_path)?;
        Ok(Self::from_seeds(&kem_seed, sig_seed))
    }

    /// Loads the identity from its two seed files: the 64-byte ML-KEM seed
    /// file `kem_path` and the 32-byte ML-DSA-65 seed file `sig_path`
    /// (recommended names: `identity-mlkem768.seed` and
    /// `identity-mldsa65.seed`). Each file is checked exactly like
    /// [`NodeIdentity::from_seed_file`] checks the KEM file: regular file,
    /// exact length, owner-only permissions on Unix — both file types share
    /// the same fail-closed loader, so the discipline cannot drift between
    /// them.
    pub fn from_key_files(kem_path: &Path, sig_path: &Path) -> io::Result<Self> {
        let kem_seed = read_seed_file::<SEED_BYTES>(kem_path)?;
        let sig_seed = read_seed_file::<SIGNING_SEED_BYTES>(sig_path)?;
        Ok(Self::from_seeds(&kem_seed, &sig_seed))
    }

    /// Writes the 64-byte ML-KEM seed to `path` with mode `0o600` on Unix.
    /// Fails with [`io::ErrorKind::AlreadyExists`] rather than replacing an
    /// existing file; a pre-existing identity is loaded, never overwritten.
    pub fn save_seed(&self, path: &Path) -> io::Result<()> {
        write_seed_file(path, &self.seed())
    }

    /// Writes the 32-byte ML-DSA-65 signing seed to `path` with mode `0o600`
    /// on Unix (recommended name: `identity-mldsa65.seed`). Same
    /// create-new-only, crash-safe discipline as [`NodeIdentity::save_seed`].
    pub fn save_signing_seed(&self, path: &Path) -> io::Result<()> {
        write_seed_file(path, &self.signing_seed())
    }

    /// Saves both seed files of the identity: the ML-KEM seed to `kem_path`
    /// and the ML-DSA-65 signing seed to `sig_path` (recommended names:
    /// `identity-mlkem768.seed` and `identity-mldsa65.seed`). Each file is
    /// created new (never replaced) with mode `0o600` and synced to stable
    /// storage before success is reported. If the second save fails, the
    /// first file remains in place; re-saving later is safe because existing
    /// files are never replaced.
    pub fn save_key_files(&self, kem_path: &Path, sig_path: &Path) -> io::Result<()> {
        self.save_seed(kem_path)?;
        self.save_signing_seed(sig_path)
    }

    /// The 64-byte ML-KEM seed the decapsulation key is derived from. Secret:
    /// do not log or transmit it.
    pub fn seed(&self) -> [u8; SEED_BYTES] {
        self.key.seed()
    }

    /// The 32-byte ML-DSA-65 seed the signing key is derived from. Secret:
    /// do not log or transmit it.
    pub fn signing_seed(&self) -> [u8; SIGNING_SEED_BYTES] {
        self.signing_key.seed()
    }

    /// The public encapsulation key (1,184 bytes) the directory announces.
    pub fn ek_bytes(&self) -> [u8; EK_BYTES] {
        self.key.encapsulation_key()
    }

    /// The public ML-DSA-65 verification key (1,952 bytes) the directory
    /// announces; handshake ack signatures verify under it.
    pub fn vk_bytes(&self) -> [u8; VK_BYTES] {
        self.signing_key.verification_key()
    }

    /// SHA-256 of [`NodeIdentity::ek_bytes`]: the value bound into the
    /// handshake as `ml_kem_ek_hash` so a KEM key substitution fails the
    /// setup.
    pub fn ek_hash(&self) -> [u8; EK_HASH_BYTES] {
        stars_crypto::mlkem::ek_hash(&self.key.encapsulation_key())
    }

    /// SHA-256 of [`NodeIdentity::vk_bytes`] — the `node_identity_commitment`
    /// (`stars_crypto::mldsa::node_identity_commitment`) the directory
    /// announces and the handshake binds: the initiator refuses an ack whose
    /// commitment differs from the directory entry, and the ack signature
    /// verifies under the verification key this commitment hashes. This is
    /// NOT the ML-KEM encapsulation-key hash ([`NodeIdentity::ek_hash`]).
    pub fn vk_hash(&self) -> [u8; VK_HASH_BYTES] {
        stars_crypto::mldsa::node_identity_commitment(&self.vk_bytes())
    }

    /// The underlying ML-KEM key for the handshake responder.
    pub fn mlkem_key(&self) -> &MlKem768Key {
        &self.key
    }

    /// The underlying ML-DSA-65 signing key; the M3 control-plane listener
    /// signs handshake acks (and later control-plane surfaces) with it under
    /// the pinned per-surface FIPS 204 context strings.
    pub fn signing_key(&self) -> &MlDsa65Key {
        &self.signing_key
    }
}

/// Reads a raw seed file of exactly `N` bytes: refuses anything that is not
/// a regular file of exactly `N` bytes ([`io::ErrorKind::InvalidInput`]) and,
/// on Unix, any file readable by group or others
/// ([`io::ErrorKind::PermissionDenied`]). Shared by both seed file types —
/// the 64-byte ML-KEM seed file and the 32-byte ML-DSA-65 seed file.
fn read_seed_file<const N: usize>(path: &Path) -> io::Result<[u8; N]> {
    let metadata = fs::metadata(path)?;
    if !metadata.is_file() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            format!("{} is not a regular file", path.display()),
        ));
    }
    require_owner_only(path, &metadata)?;
    let bytes = fs::read(path)?;
    let seed: [u8; N] = bytes.as_slice().try_into().map_err(|_| {
        io::Error::new(
            io::ErrorKind::InvalidInput,
            format!(
                "{} holds {} bytes; a seed file must be exactly {} bytes",
                path.display(),
                bytes.len(),
                N
            ),
        )
    })?;
    Ok(seed)
}

/// Writes a raw seed file with mode `0o600` on Unix: created new only, never
/// replacing an existing file, and synced to stable storage before success
/// is reported.
fn write_seed_file(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let mut file = open_new_owner_only(path)?;
    file.write_all(bytes)?;
    // The identity must survive a crash that follows immediately; push it to
    // stable storage before reporting success.
    file.sync_all()?;
    pin_owner_only(path)?;
    Ok(())
}

/// On Unix, refuses a seed file that grants any permission to group or
/// others. Other platforms cannot make the owner-only guarantee and are
/// refused as unsupported (fail closed).
#[cfg(unix)]
fn require_owner_only(path: &Path, metadata: &fs::Metadata) -> io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    let mode = metadata.permissions().mode();
    if mode & 0o077 != 0 {
        return Err(io::Error::new(
            io::ErrorKind::PermissionDenied,
            format!(
                "{} is accessible by group or others (mode {:04o}); a seed file must be 0600",
                path.display(),
                mode & 0o777
            ),
        ));
    }
    Ok(())
}

#[cfg(not(unix))]
fn require_owner_only(path: &Path, _metadata: &fs::Metadata) -> io::Result<()> {
    Err(io::Error::new(
        io::ErrorKind::Unsupported,
        format!(
            "{}: seed files require owner-only file permissions (Unix)",
            path.display()
        ),
    ))
}

/// Creates a seed file for writing only, never replacing an existing file,
/// with mode `0o600` at creation (a umask may narrow it, never widen).
#[cfg(unix)]
fn open_new_owner_only(path: &Path) -> io::Result<fs::File> {
    use std::os::unix::fs::OpenOptionsExt;
    fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(SEED_FILE_MODE)
        .open(path)
}

#[cfg(not(unix))]
fn open_new_owner_only(path: &Path) -> io::Result<fs::File> {
    Err(io::Error::new(
        io::ErrorKind::Unsupported,
        format!(
            "{}: seed files require owner-only file permissions (Unix)",
            path.display()
        ),
    ))
}

/// Pins the mode of a just-written seed file to exactly `0o600` regardless
/// of the umask it was created under.
#[cfg(unix)]
fn pin_owner_only(path: &Path) -> io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    fs::set_permissions(path, fs::Permissions::from_mode(SEED_FILE_MODE))
}

#[cfg(not(unix))]
fn pin_owner_only(_path: &Path) -> io::Result<()> {
    Ok(())
}

impl std::fmt::Debug for NodeIdentity {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        // Public information only: neither seed and neither private key
        // reaches a log line.
        f.debug_struct("NodeIdentity")
            .field("ek_hash", &to_hex(&self.ek_hash()))
            .field("vk_hash", &to_hex(&self.vk_hash()))
            .finish()
    }
}

fn to_hex(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for byte in bytes {
        use std::fmt::Write as _;
        let _ = write!(out, "{byte:02x}");
    }
    out
}

/// Minimal deterministic RNG for tests: `rand_core` 0.10 wants implementors
/// of `TryRng` (with an infallible error type) and the `TryCryptoRng` marker;
/// the infallible `CryptoRng` bound used by the production API then follows
/// from the blanket implementations.
#[cfg(test)]
pub(crate) mod test_support {
    use std::convert::Infallible;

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
    use super::{
        NodeIdentity, EK_BYTES, EK_HASH_BYTES, SEED_BYTES, SIGNING_SEED_BYTES, VK_BYTES,
        VK_HASH_BYTES,
    };
    use std::fs;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    /// A private directory per test under the system temp dir.
    struct TempDir(PathBuf);

    impl TempDir {
        fn new(tag: &str) -> Self {
            static COUNTER: AtomicU64 = AtomicU64::new(0);
            let unique = format!(
                "stars-node-identity-{}-{}-{tag}",
                std::process::id(),
                COUNTER.fetch_add(1, Ordering::Relaxed)
            );
            let path = std::env::temp_dir().join(unique);
            fs::create_dir_all(&path).expect("temp dir is created");
            TempDir(path)
        }

        fn path(&self) -> &std::path::Path {
            &self.0
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn identity_seed_file_roundtrip() {
        let dir = TempDir::new("roundtrip");
        let kem_path = dir.path().join("identity-mlkem768.seed");
        let sig_path = dir.path().join("identity-mldsa65.seed");
        let identity =
            NodeIdentity::from_seeds(&[0x07u8; SEED_BYTES], &[0x17u8; SIGNING_SEED_BYTES]);

        identity
            .save_key_files(&kem_path, &sig_path)
            .expect("key files are saved");
        let kem_stored = fs::read(&kem_path).expect("KEM seed file is readable");
        let sig_stored = fs::read(&sig_path).expect("signing seed file is readable");
        assert_eq!(kem_stored.len(), SEED_BYTES);
        assert_eq!(kem_stored, identity.seed());
        assert_eq!(sig_stored.len(), SIGNING_SEED_BYTES);
        assert_eq!(sig_stored, identity.signing_seed());
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            for path in [&kem_path, &sig_path] {
                let mode = fs::metadata(path).expect("metadata").permissions().mode();
                assert_eq!(mode & 0o777, 0o600, "{}", path.display());
            }
        }

        // Both files reconstruct exactly the identity that was saved.
        let loaded = NodeIdentity::from_key_files(&kem_path, &sig_path).expect("key files load");
        assert_eq!(loaded.seed(), identity.seed());
        assert_eq!(loaded.signing_seed(), identity.signing_seed());
        assert_eq!(loaded.ek_bytes(), identity.ek_bytes());
        assert_eq!(loaded.vk_bytes(), identity.vk_bytes());
        assert_eq!(loaded.ek_hash(), identity.ek_hash());
        assert_eq!(loaded.vk_hash(), identity.vk_hash());

        // Saving again never replaces an existing identity file (either one).
        let error = NodeIdentity::from_seeds(&[9u8; SEED_BYTES], &[0x91u8; SIGNING_SEED_BYTES])
            .save_key_files(&kem_path, &sig_path)
            .expect_err("an existing seed file is never replaced");
        assert_eq!(error.kind(), std::io::ErrorKind::AlreadyExists);
        assert_eq!(fs::read(&kem_path).expect("unchanged"), kem_stored);
        assert_eq!(fs::read(&sig_path).expect("unchanged"), sig_stored);

        // Debug output carries the public hashes only — never either seed.
        let rendered = format!("{identity:?}");
        assert!(rendered.contains("NodeIdentity"));
        let kem_seed_hex: String = identity
            .seed()
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        let sig_seed_hex: String = identity
            .signing_seed()
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        assert!(!rendered.contains(&kem_seed_hex));
        assert!(!rendered.contains(&sig_seed_hex));
        assert!(rendered.contains(&super::to_hex(&identity.ek_hash())));
        assert!(rendered.contains(&super::to_hex(&identity.vk_hash())));
    }

    #[cfg(unix)]
    #[test]
    fn seed_file_permission_and_length_checks() {
        use std::os::unix::fs::PermissionsExt;
        let dir = TempDir::new("permissions");
        let identity =
            NodeIdentity::from_seeds(&[0xabu8; SEED_BYTES], &[0xbau8; SIGNING_SEED_BYTES]);
        let sig_seed = [0x71u8; SIGNING_SEED_BYTES];
        // A valid KEM seed file beside which the signing-seed-file cases run.
        let kem_path = dir.path().join("identity-mlkem768.seed");
        identity.save_seed(&kem_path).expect("KEM seed is saved");

        // Group-readable (and worse) files are refused without being read —
        // for both file types.
        for mode in [0o640u32, 0o644, 0o604, 0o666] {
            let kem_file = dir.path().join(format!("mode-{mode:o}.mlkem768.seed"));
            identity.save_seed(&kem_file).expect("seed is saved");
            fs::set_permissions(&kem_file, fs::Permissions::from_mode(mode)).expect("mode is set");
            match NodeIdentity::from_seed_file(&kem_file, &sig_seed) {
                Err(error) => assert_eq!(error.kind(), std::io::ErrorKind::PermissionDenied),
                Ok(_) => panic!("mode {mode:o} must be refused"),
            }
            let sig_file = dir.path().join(format!("mode-{mode:o}.mldsa65.seed"));
            identity
                .save_signing_seed(&sig_file)
                .expect("signing seed is saved");
            fs::set_permissions(&sig_file, fs::Permissions::from_mode(mode)).expect("mode is set");
            match NodeIdentity::from_key_files(&kem_path, &sig_file) {
                Err(error) => assert_eq!(error.kind(), std::io::ErrorKind::PermissionDenied),
                Ok(_) => panic!("mode {mode:o} must be refused"),
            }
        }

        // Owner-only variants of 0o600 (read-only for the owner) still load.
        let kem_file = dir.path().join("mode-400.mlkem768.seed");
        identity.save_seed(&kem_file).expect("seed is saved");
        fs::set_permissions(&kem_file, fs::Permissions::from_mode(0o400)).expect("mode is set");
        assert_eq!(
            NodeIdentity::from_seed_file(&kem_file, &sig_seed)
                .expect("loads")
                .seed(),
            identity.seed()
        );
        let sig_file = dir.path().join("mode-400.mldsa65.seed");
        identity
            .save_signing_seed(&sig_file)
            .expect("signing seed is saved");
        fs::set_permissions(&sig_file, fs::Permissions::from_mode(0o400)).expect("mode is set");
        assert_eq!(
            NodeIdentity::from_key_files(&kem_path, &sig_file)
                .expect("loads")
                .signing_seed(),
            identity.signing_seed()
        );

        // Wrong lengths are refused as malformed, fail closed. The KEM seed
        // file is exactly 64 bytes...
        for len in [0usize, 1, SEED_BYTES - 1, SEED_BYTES + 1, 128] {
            let path = dir.path().join(format!("len-{len}.mlkem768.seed"));
            fs::write(&path, vec![0u8; len]).expect("file is written");
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).expect("mode is set");
            match NodeIdentity::from_seed_file(&path, &sig_seed) {
                Err(error) => assert_eq!(error.kind(), std::io::ErrorKind::InvalidInput),
                Ok(_) => panic!("{len} bytes must be refused"),
            }
        }
        // ...and the signing seed file exactly 32; a 64-byte KEM seed where
        // the signing seed belongs is refused too (lengths never cross).
        for len in [
            0usize,
            1,
            SIGNING_SEED_BYTES - 1,
            SIGNING_SEED_BYTES + 1,
            SEED_BYTES,
        ] {
            let path = dir.path().join(format!("len-{len}.mldsa65.seed"));
            fs::write(&path, vec![0u8; len]).expect("file is written");
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).expect("mode is set");
            match NodeIdentity::from_key_files(&kem_path, &path) {
                Err(error) => assert_eq!(error.kind(), std::io::ErrorKind::InvalidInput),
                Ok(_) => panic!("{len} bytes must be refused"),
            }
        }

        // A directory is not a seed file (either type).
        let error =
            NodeIdentity::from_seed_file(dir.path(), &sig_seed).expect_err("directory is refused");
        assert_eq!(error.kind(), std::io::ErrorKind::InvalidInput);
        let error =
            NodeIdentity::from_key_files(&kem_path, dir.path()).expect_err("directory is refused");
        assert_eq!(error.kind(), std::io::ErrorKind::InvalidInput);

        // A missing file surfaces the ordinary NotFound error.
        let error = NodeIdentity::from_seed_file(&dir.path().join("absent.seed"), &sig_seed)
            .expect_err("missing file");
        assert_eq!(error.kind(), std::io::ErrorKind::NotFound);
        let error = NodeIdentity::from_key_files(&kem_path, &dir.path().join("absent.seed"))
            .expect_err("missing file");
        assert_eq!(error.kind(), std::io::ErrorKind::NotFound);
    }

    #[test]
    fn generate_is_deterministic_for_same_seed() {
        let kem_seed = [0x42u8; SEED_BYTES];
        let sig_seed = [0x24u8; SIGNING_SEED_BYTES];
        let left = NodeIdentity::from_seeds(&kem_seed, &sig_seed);
        let right = NodeIdentity::from_seeds(&kem_seed, &sig_seed);
        assert_eq!(left.seed(), kem_seed);
        assert_eq!(left.signing_seed(), sig_seed);
        assert_eq!(left.ek_bytes(), right.ek_bytes());
        assert_eq!(left.vk_bytes(), right.vk_bytes());
        assert_eq!(left.ek_hash(), right.ek_hash());
        assert_eq!(left.vk_hash(), right.vk_hash());
        assert_eq!(left.ek_bytes().len(), EK_BYTES);
        assert_eq!(left.vk_bytes().len(), VK_BYTES);
        assert_eq!(left.ek_hash().len(), EK_HASH_BYTES);
        assert_eq!(left.vk_hash().len(), VK_HASH_BYTES);

        // A different KEM seed changes the KEM half only...
        let other_kem = NodeIdentity::from_seeds(&[0x43u8; SEED_BYTES], &sig_seed);
        assert_ne!(left.ek_hash(), other_kem.ek_hash());
        assert_eq!(left.vk_hash(), other_kem.vk_hash());
        // ...and a different signing seed changes the signature half only.
        let other_sig = NodeIdentity::from_seeds(&kem_seed, &[0x25u8; SIGNING_SEED_BYTES]);
        assert_eq!(left.ek_hash(), other_sig.ek_hash());
        assert_ne!(left.vk_hash(), other_sig.vk_hash());

        // generate() is seed-driven: the same RNG stream reproduces the same
        // identity (both keys), and a different stream yields a different one.
        let first = NodeIdentity::generate(&mut TestRng::new(1));
        let again = NodeIdentity::generate(&mut TestRng::new(1));
        let different = NodeIdentity::generate(&mut TestRng::new(2));
        assert_eq!(first.seed(), again.seed());
        assert_eq!(first.signing_seed(), again.signing_seed());
        assert_eq!(first.ek_hash(), again.ek_hash());
        assert_eq!(first.vk_hash(), again.vk_hash());
        assert_ne!(first.seed(), different.seed());
        assert_ne!(first.signing_seed(), different.signing_seed());
        assert_ne!(first.vk_hash(), different.vk_hash());
        // A generated identity round-trips through from_seeds.
        assert_eq!(
            NodeIdentity::from_seeds(&first.seed(), &first.signing_seed()).ek_bytes(),
            first.ek_bytes()
        );
        assert_eq!(
            NodeIdentity::from_seeds(&first.seed(), &first.signing_seed()).vk_bytes(),
            first.vk_bytes()
        );
        assert_ne!(first.seed(), [0u8; SEED_BYTES]);
        assert_ne!(first.signing_seed(), [0u8; SIGNING_SEED_BYTES]);
    }

    #[test]
    fn ek_hash_matches_the_handshake_responder() {
        // The identity's ek hash is the value the handshake binds as
        // `ml_kem_ek_hash`; a responder built from the same key must
        // advertise the same encapsulation key and hash.
        let identity = NodeIdentity::generate(&mut TestRng::new(3));
        let responder =
            stars_crypto::hybrid::Responder::new(identity.mlkem_key().clone(), [0u8; 32]);
        assert_eq!(responder.ek_hash(), identity.ek_hash());
    }

    #[test]
    fn vk_hash_matches_the_handshake_commitment() {
        // The identity's vk hash is the node_identity_commitment the
        // handshake binds: a responder built for this identity must present
        // exactly that commitment in its acks, and the commitment is the
        // SHA-256 of the verification key
        // (stars_crypto::mldsa::node_identity_commitment).
        let identity = NodeIdentity::generate(&mut TestRng::new(5));
        let responder =
            stars_crypto::hybrid::Responder::new(identity.mlkem_key().clone(), identity.vk_hash());
        assert_eq!(responder.node_identity_commitment(), identity.vk_hash());
        assert_eq!(
            identity.vk_hash(),
            stars_crypto::mldsa::node_identity_commitment(&identity.vk_bytes())
        );
    }
}
