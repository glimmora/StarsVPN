//! Node identity — the node's ML-KEM-768 decapsulation key and its seed file.
//!
//! Status: IMPLEMENTED (unaudited). The identity key is the ML-KEM-768
//! decapsulation key whose encapsulation key the directory announces and
//! the circuit setup encapsulates to (docs/nodes/node-identity.md,
//! docs/cryptography/hybrid-key-exchange.md §4.3). The handshake itself
//! (`stars_crypto::hybrid::Responder`) consumes the key through
//! [`NodeIdentity::mlkem_key`]; this module owns generation, the on-disk
//! seed, and the two public values derived from it.
//!
//! ## Seed file
//!
//! The seed file is the raw 64-byte ML-KEM seed (FIPS 203: seeds are 64
//! bytes at every parameter set) and nothing else — no header, no metadata
//! record — so a file is exactly [`SEED_BYTES`] bytes long and the
//! decapsulation key is reconstructed deterministically from it
//! ([`NodeIdentity::from_seed`]). Keys never live in the repository
//! (SPEC-CANON.md §10): the file belongs under the operator-owned
//! `keys_dir` the configuration names.
//!
//! On Unix the file must be accessible by its owner only: no group or other
//! permission bits ([`NodeIdentity::from_seed_file`] refuses otherwise, fail
//! closed) and [`NodeIdentity::save_seed`] creates it with mode `0o600`.
//! Saving never replaces an existing file — a node identity must not be
//! silently regenerated over an existing one.
//!
//! Seeds are returned as plain arrays; this module does not zeroize them on
//! drop (no extra dependency in the node crate). Callers keep them
//! short-lived.

use std::fs;
use std::io::{self, Write as _};
use std::path::Path;

use rand_core::CryptoRng;
use stars_crypto::mlkem::MlKem768Key;

/// ML-KEM seed length (FIPS 203: 64 bytes, identical for all parameter sets).
pub const SEED_BYTES: usize = 64;

/// ML-KEM-768 encapsulation key length (FIPS 203: 1,184 bytes).
pub const EK_BYTES: usize = 1184;

/// Length of the encapsulation-key hash (SHA-256).
pub const EK_HASH_BYTES: usize = 32;

/// Owner-only permission bits a seed file must have on Unix
/// (`rw-------`); the file is refused if any group/other bit is set.
#[cfg(unix)]
const SEED_FILE_MODE: u32 = 0o600;

/// The node's ML-KEM-768 identity key.
///
/// Build with [`NodeIdentity::generate`] (fresh, from a crypto RNG),
/// [`NodeIdentity::from_seed`], or [`NodeIdentity::from_seed_file`]. The
/// `Debug` rendering prints only the public encapsulation-key hash, never
/// the seed or the decapsulation key.
#[derive(Clone)]
pub struct NodeIdentity {
    key: MlKem768Key,
}

impl NodeIdentity {
    /// Generates a fresh identity from a cryptographically secure RNG. The
    /// production RNG is the OS entropy source (`getrandom::SysRng`); tests
    /// inject a deterministic RNG.
    pub fn generate(rng: &mut dyn CryptoRng) -> Self {
        NodeIdentity {
            key: MlKem768Key::generate(rng),
        }
    }

    /// Reconstructs the identity from its 64-byte seed (deterministic: the
    /// same seed always yields the same decapsulation and encapsulation keys).
    pub fn from_seed(seed: &[u8; SEED_BYTES]) -> Self {
        NodeIdentity {
            key: MlKem768Key::from_seed(seed),
        }
    }

    /// Loads the identity from a seed file that must be exactly
    /// [`SEED_BYTES`] bytes and, on Unix, readable by its owner only.
    ///
    /// Fails closed with [`io::ErrorKind::InvalidInput`] for anything that is
    /// not a regular file of exactly 64 bytes, and with
    /// [`io::ErrorKind::PermissionDenied`] when group or other permission
    /// bits are set. Non-Unix platforms are refused as unsupported (the
    /// owner-only permission guarantee cannot be made there).
    pub fn from_seed_file(path: &Path) -> io::Result<Self> {
        let metadata = fs::metadata(path)?;
        if !metadata.is_file() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                format!("{} is not a regular file", path.display()),
            ));
        }
        require_owner_only(path, &metadata)?;
        let bytes = fs::read(path)?;
        let seed: [u8; SEED_BYTES] = bytes.as_slice().try_into().map_err(|_| {
            io::Error::new(
                io::ErrorKind::InvalidInput,
                format!(
                    "{} holds {} bytes; a seed file must be exactly {} bytes",
                    path.display(),
                    bytes.len(),
                    SEED_BYTES
                ),
            )
        })?;
        Ok(Self::from_seed(&seed))
    }

    /// Writes the 64-byte seed to `path` with mode `0o600` on Unix. Fails
    /// with [`io::ErrorKind::AlreadyExists`] rather than replacing an
    /// existing file; a pre-existing identity is loaded, never overwritten.
    pub fn save_seed(&self, path: &Path) -> io::Result<()> {
        let seed = self.seed();
        let mut file = open_new_owner_only(path)?;
        file.write_all(&seed)?;
        // The identity must survive a crash that follows immediately; push
        // it to stable storage before reporting success.
        file.sync_all()?;
        pin_owner_only(path)?;
        Ok(())
    }

    /// The 64-byte seed the decapsulation key is derived from. Secret: do not
    /// log or transmit it.
    pub fn seed(&self) -> [u8; SEED_BYTES] {
        self.key.seed()
    }

    /// The public encapsulation key (1,184 bytes) the directory announces.
    pub fn ek_bytes(&self) -> [u8; EK_BYTES] {
        self.key.encapsulation_key()
    }

    /// SHA-256 of [`NodeIdentity::ek_bytes`]: the value bound into the
    /// handshake as `ml_kem_ek_hash` so a key substitution fails the setup.
    pub fn ek_hash(&self) -> [u8; EK_HASH_BYTES] {
        stars_crypto::mlkem::ek_hash(&self.key.encapsulation_key())
    }

    /// The underlying ML-KEM key for the handshake responder.
    pub fn mlkem_key(&self) -> &MlKem768Key {
        &self.key
    }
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

/// Creates the seed file for writing only, never replacing an existing
/// file, with mode `0o600` at creation (a umask may narrow it, never widen).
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
        // Public information only: the seed and the decapsulation key never
        // reach a log line.
        f.debug_struct("NodeIdentity")
            .field("ek_hash", &to_hex(&self.ek_hash()))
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
    use super::{NodeIdentity, EK_BYTES, EK_HASH_BYTES, SEED_BYTES};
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
        let path = dir.path().join("identity.seed");
        let mut rng = TestRng::new(7);
        let identity = NodeIdentity::generate(&mut rng);

        identity.save_seed(&path).expect("seed is saved");
        let stored = fs::read(&path).expect("seed file is readable");
        assert_eq!(stored.len(), SEED_BYTES);
        assert_eq!(stored, identity.seed());
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = fs::metadata(&path).expect("metadata").permissions().mode();
            assert_eq!(mode & 0o777, 0o600);
        }
        // From_seed_file is checked separately below: this test pins the
        // on-disk bytes and the permission the save path creates.
        let loaded = NodeIdentity::from_seed_file(&path).expect("seed loads");
        assert_eq!(loaded.seed(), identity.seed());
        assert_eq!(loaded.ek_bytes(), identity.ek_bytes());
        assert_eq!(loaded.ek_hash(), identity.ek_hash());

        // Saving again never replaces an existing identity file.
        let error = NodeIdentity::from_seed(&[9u8; SEED_BYTES])
            .save_seed(&path)
            .expect_err("an existing seed file is never replaced");
        assert_eq!(error.kind(), std::io::ErrorKind::AlreadyExists);
        assert_eq!(fs::read(&path).expect("unchanged"), stored);

        // Debug output carries the public hash only — never the seed.
        let rendered = format!("{identity:?}");
        assert!(rendered.contains("NodeIdentity"));
        assert!(!rendered.is_empty());
        let seed_hex: String = identity
            .seed()
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        assert!(!rendered.contains(&seed_hex));
        assert!(rendered.contains(&super::to_hex(&identity.ek_hash())));
    }

    #[cfg(unix)]
    #[test]
    fn seed_file_permission_and_length_checks() {
        use std::os::unix::fs::PermissionsExt;
        let dir = TempDir::new("permissions");
        let identity = NodeIdentity::from_seed(&[0xabu8; SEED_BYTES]);

        // Group-readable (and worse) files are refused without being read.
        for mode in [0o640u32, 0o644, 0o604, 0o666] {
            let path = dir.path().join(format!("mode-{mode:o}.seed"));
            identity.save_seed(&path).expect("seed is saved");
            fs::set_permissions(&path, fs::Permissions::from_mode(mode)).expect("mode is set");
            match NodeIdentity::from_seed_file(&path) {
                Err(error) => assert_eq!(error.kind(), std::io::ErrorKind::PermissionDenied),
                Ok(_) => panic!("mode {mode:o} must be refused"),
            }
        }
        // Owner-only variants of 0o600 (read-only for the owner) still load.
        let path = dir.path().join("mode-400.seed");
        identity.save_seed(&path).expect("seed is saved");
        fs::set_permissions(&path, fs::Permissions::from_mode(0o400)).expect("mode is set");
        assert_eq!(
            NodeIdentity::from_seed_file(&path).expect("loads").seed(),
            identity.seed()
        );

        // Wrong lengths are refused as malformed, fail closed.
        for len in [0usize, 1, SEED_BYTES - 1, SEED_BYTES + 1, 128] {
            let path = dir.path().join(format!("len-{len}.seed"));
            fs::write(&path, vec![0u8; len]).expect("file is written");
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).expect("mode is set");
            match NodeIdentity::from_seed_file(&path) {
                Err(error) => assert_eq!(error.kind(), std::io::ErrorKind::InvalidInput),
                Ok(_) => panic!("{len} bytes must be refused"),
            }
        }
        // A directory is not a seed file.
        let error = NodeIdentity::from_seed_file(dir.path()).expect_err("directory is refused");
        assert_eq!(error.kind(), std::io::ErrorKind::InvalidInput);
        // A missing file surfaces the ordinary NotFound error.
        let error = NodeIdentity::from_seed_file(&dir.path().join("absent.seed"))
            .expect_err("missing file");
        assert_eq!(error.kind(), std::io::ErrorKind::NotFound);
    }

    #[test]
    fn generate_is_deterministic_for_same_seed() {
        let seed = [0x42u8; SEED_BYTES];
        let left = NodeIdentity::from_seed(&seed);
        let right = NodeIdentity::from_seed(&seed);
        assert_eq!(left.seed(), seed);
        assert_eq!(right.seed(), seed);
        assert_eq!(left.ek_bytes(), right.ek_bytes());
        assert_eq!(left.ek_hash(), right.ek_hash());
        assert_eq!(left.ek_bytes().len(), EK_BYTES);
        assert_eq!(left.ek_hash().len(), EK_HASH_BYTES);

        // Different seeds yield different keys (and the hash follows the key).
        let other = NodeIdentity::from_seed(&[0x43u8; SEED_BYTES]);
        assert_ne!(left.ek_bytes(), other.ek_bytes());
        assert_ne!(left.ek_hash(), other.ek_hash());

        // generate() is seed-driven: the same RNG stream reproduces the same
        // identity, and a different stream yields a different one.
        let first = NodeIdentity::generate(&mut TestRng::new(1));
        let again = NodeIdentity::generate(&mut TestRng::new(1));
        let different = NodeIdentity::generate(&mut TestRng::new(2));
        assert_eq!(first.seed(), again.seed());
        assert_eq!(first.ek_hash(), again.ek_hash());
        assert_ne!(first.seed(), different.seed());
        assert_ne!(first.ek_hash(), different.ek_hash());
        // A generated identity round-trips through from_seed.
        assert_eq!(
            NodeIdentity::from_seed(&first.seed()).ek_bytes(),
            first.ek_bytes()
        );
        assert_ne!(first.seed(), [0u8; SEED_BYTES]);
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
}
