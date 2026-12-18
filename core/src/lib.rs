//! Beside Core
//! Local-first file and text sharing core library.

// Legacy-compatible wire names — must not be renamed so Closr stays interoperable with Beside-Setup-v0.3.0 and existing Android builds.
pub const PROTOCOL_NAME: &str = "Beside";
pub const ALPN_PROTOCOL: &[u8] = b"beside/1";
pub const ALPN_TRANSFER: &[u8] = b"beside/1";
pub const ALPN_PAIRING: &[u8] = b"beside-pair/1";
pub const PROTOCOL_VERSION: u32 = 2;

pub const MAX_CONTROL_MESSAGE_SIZE: usize = 4 * 1024 * 1024; // 4 MB (accommodates batch manifests up to 10,000 files)
pub const MAX_MANIFEST_ENTRIES: usize = 10_000;
pub const MAX_TEXT_SIZE: usize = 1_048_576; // 1 MB
pub const MAX_TEXT_PREVIEW_CHARS: usize = 200;
pub const MAX_FILENAME_BYTES: usize = 255;
pub const DEFAULT_CHUNK_SIZE: usize = 65_536; // 64 KB

pub const HANDSHAKE_TIMEOUT_SECS: u64 = 10;
pub const CONTROL_READ_TIMEOUT_SECS: u64 = 30;
pub const STALLED_STREAM_TIMEOUT_SECS: u64 = 35;
pub const RESPONSE_WAIT_TIMEOUT_SECS: u64 = 60;
pub const PAIRING_WINDOW_TIMEOUT_SECS: u64 = 60;

pub const DEFAULT_MAX_CONCURRENT_PEER_TRANSFERS_WINDOWS: usize = 4;
pub const DEFAULT_MAX_CONCURRENT_PEER_TRANSFERS_ANDROID: usize = 2;
pub const MAX_CONCURRENT_PEER_TRANSFERS_HARD_CAP: usize = 8;

pub mod audit;
pub mod crypto;
pub mod discovery;
pub mod error;
pub mod file_io;
pub mod identity;
pub mod net;
pub mod policy;
pub mod protocol;
pub mod smart_inbox;
pub mod transfer;
pub mod transport;
