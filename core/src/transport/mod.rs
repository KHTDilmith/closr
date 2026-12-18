pub mod pairing_tls;
pub mod tls;
pub mod verifier;

pub use pairing_tls::*;
pub use tls::*;
pub use verifier::*;

/// Applies low-latency and liveness socket options (`TCP_NODELAY` + `TCP_KEEPALIVE`)
/// to a connected or accepted TCP stream so silent Wi-Fi drops are detected promptly.
pub fn configure_tcp_stream(stream: &tokio::net::TcpStream) {
    let _ = stream.set_nodelay(true);
    let sock_ref = socket2::SockRef::from(stream);
    let keepalive = socket2::TcpKeepalive::new()
        .with_time(std::time::Duration::from_secs(10))
        .with_interval(std::time::Duration::from_secs(3));
    let _ = sock_ref.set_tcp_keepalive(&keepalive);
}
