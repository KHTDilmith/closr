use thiserror::Error;

#[derive(Error, Debug)]
pub enum BesideError {
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),

    #[error("Protocol error: {0}")]
    Protocol(#[from] ProtocolError),

    #[error("Crypto / TLS error: {0}")]
    Tls(#[from] TlsError),

    #[error("File operation error: {0}")]
    File(#[from] FileError),

    #[error("Transfer error: {0}")]
    Transfer(String),

    #[error("Discovery error: {0}")]
    Discovery(#[from] DiscoveryError),
}

impl BesideError {
    /// Returns true if this error was caused by a typed TLS trust rejection
    /// (e.g. fatal Alert AccessDenied, BadCertificate, UnknownCA, or CertificateRevoked).
    pub fn is_trust_rejection(&self) -> bool {
        match self {
            BesideError::Io(e) => crate::transport::is_rustls_trust_rejection_io(e),
            BesideError::Protocol(ProtocolError::Io(e)) => {
                crate::transport::is_rustls_trust_rejection_io(e)
            }
            BesideError::Tls(TlsError::Rustls(re)) => {
                crate::transport::is_rustls_trust_rejection(re)
            }
            _ => false,
        }
    }
}

impl From<PathSanitizeError> for BesideError {
    fn from(err: PathSanitizeError) -> Self {
        BesideError::File(FileError::Path(err))
    }
}

#[derive(Error, Debug)]
pub enum ProtocolError {
    #[error("Control message size {actual} exceeds maximum allowed {max} bytes")]
    OversizedMessage { actual: usize, max: usize },

    #[error("Invalid frame: {0}")]
    InvalidFrame(String),

    #[error("JSON serialization error: {0}")]
    Json(#[from] serde_json::Error),

    #[error("Operation timed out waiting for {0}")]
    Timeout(&'static str),

    #[error("Stream stalled: no progress for {timeout_secs} seconds while {context}")]
    StalledStream {
        timeout_secs: u64,
        context: &'static str,
    },

    #[error("Throughput floor breached: throughput fell below {floor_bytes_per_sec} B/s for {consecutive_windows} consecutive window(s) (actual: {actual_bytes_per_sec} B/s)")]
    ThroughputFloorBreached {
        floor_bytes_per_sec: u64,
        consecutive_windows: u32,
        actual_bytes_per_sec: u64,
    },

    #[error("Unsupported protocol version: expected {expected}, got {got}")]
    VersionMismatch { expected: u32, got: u32 },

    #[error("Invalid UTF-8 sequence")]
    InvalidUtf8,

    #[error("Peer protocol error ({code}): {message}")]
    PeerError { code: String, message: String },

    #[error("Connection closed unexpectedly")]
    ConnectionClosed,

    #[error("Unexpected message: {0}")]
    UnexpectedMessage(String),

    #[error("I/O error: {0}")]
    Io(std::io::Error),

    #[error("Protocol error: {0}")]
    General(String),
}

impl From<std::io::Error> for ProtocolError {
    fn from(err: std::io::Error) -> Self {
        ProtocolError::Io(err)
    }
}

impl From<&str> for ProtocolError {
    fn from(s: &str) -> Self {
        ProtocolError::General(s.to_string())
    }
}

impl From<String> for ProtocolError {
    fn from(s: String) -> Self {
        ProtocolError::General(s)
    }
}

#[derive(Error, Debug)]
pub enum TlsError {
    #[error("Fingerprint mismatch: expected {expected}, got {actual}")]
    FingerprintMismatch { expected: String, actual: String },

    #[error("Missing or invalid certificate: {0}")]
    InvalidCertificate(String),

    #[error("TLS 1.2 or earlier was attempted: TLS 1.3 is strictly required")]
    TlsVersionRejected,

    #[error("Rustls error: {0}")]
    Rustls(#[from] rustls::Error),

    #[error("Certificate generation error: {0}")]
    Rcgen(#[from] rcgen::Error),
}

#[derive(Error, Debug, Clone, PartialEq, Eq)]
pub enum PathSanitizeError {
    #[error("Path is absolute: {0}")]
    AbsolutePath(String),

    #[error("Path contains directory traversal segment: {0}")]
    Traversal(String),

    #[error("Path contains drive letter: {0}")]
    DriveLetter(String),

    #[error("Path contains backslash separator: {0}")]
    BackslashNotAllowed(String),

    #[error("Path contains NUL or control characters")]
    ControlCharacter,

    #[error("Path component is empty or path is empty")]
    EmptyComponent,

    #[error("Path component exceeds 255 bytes: {0}")]
    ComponentTooLong(String),

    #[error("Path component has reserved Windows name: {0}")]
    WindowsReservedName(String),

    #[error("Path component has trailing dot or space: {0}")]
    TrailingDotOrSpace(String),

    #[error("Path component contains forbidden characters: {0}")]
    ForbiddenCharacter(String),

    #[error("Path nesting depth {0} exceeds maximum limit of 64")]
    TooDeeplyNested(usize),

    #[error("Path escapes target root directory")]
    EscapesRoot,

    #[error("Path component contains Unicode bidirectional control character: {0}")]
    BidiControlCharacter(String),
}

#[derive(Error, Debug)]
pub enum FileError {
    #[error("Filename exceeds maximum length of {max} bytes: {actual} bytes")]
    FilenameTooLong { actual: usize, max: usize },

    #[error("Invalid filename after sanitization: {0}")]
    InvalidFilename(String),

    #[error("Path sanitization error: {0}")]
    Path(#[from] PathSanitizeError),

    #[error("Insufficient storage: required {requested} bytes, available {available} bytes")]
    InsufficientStorage { requested: u64, available: u64 },

    #[error("SHA-256 hash mismatch: expected {expected}, calculated {actual}")]
    HashMismatch { expected: String, actual: String },

    #[error("Transfer was cancelled by {0}")]
    Cancelled(String),

    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
}

#[derive(Error, Debug, Clone)]
pub enum DiscoveryError {
    #[error("mDNS daemon error: {0}")]
    Mdns(String),

    #[error("Discovery timed out")]
    Timeout,

    #[error("Invalid service info: {0}")]
    InvalidServiceInfo(String),

    #[error("Port blocked or unavailable: {0}")]
    PortBlocked(String),

    #[error("No site-local IPv4 address found for LAN binding")]
    NoSiteLocalAddress,

    #[error("Invalid bind address: {0}")]
    InvalidBindAddress(String),
}
