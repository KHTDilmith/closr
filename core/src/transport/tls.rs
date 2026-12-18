use crate::crypto::cert::DeviceCert;
use crate::error::TlsError;
use crate::transport::verifier::{PinnedClientCertVerifier, PinnedServerCertVerifier};
use crate::ALPN_PROTOCOL;
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use rustls::{ClientConfig, ServerConfig};
use std::sync::Arc;

pub fn ensure_crypto_provider() {
    let _ = rustls::crypto::ring::default_provider().install_default();
}

/// Builds a client TLS 1.3 configuration with pinned server SPKI fingerprint and local client certificate.
pub fn create_client_tls_config(
    local_cert: &DeviceCert,
    expected_server_fingerprint: &str,
) -> Result<ClientConfig, TlsError> {
    ensure_crypto_provider();
    let verifier = Arc::new(PinnedServerCertVerifier::new(
        expected_server_fingerprint.to_string(),
    ));

    let cert_chain = vec![CertificateDer::from(local_cert.cert_der.clone())];
    let private_key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(local_cert.key_der.clone()));

    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let mut config = ClientConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(TlsError::from)?
        .dangerous()
        .with_custom_certificate_verifier(verifier)
        .with_client_auth_cert(cert_chain, private_key)
        .map_err(TlsError::from)?;

    config.alpn_protocols = vec![ALPN_PROTOCOL.to_vec()];
    Ok(config)
}

/// Builds a server TLS 1.3 configuration with pinned client SPKI fingerprint and local server certificate.
pub fn create_server_tls_config(
    local_cert: &DeviceCert,
    expected_client_fingerprint: &str,
) -> Result<ServerConfig, TlsError> {
    ensure_crypto_provider();
    let client_verifier = PinnedClientCertVerifier::new(expected_client_fingerprint.to_string());

    let cert_chain = vec![CertificateDer::from(local_cert.cert_der.clone())];
    let private_key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(local_cert.key_der.clone()));

    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let mut config = ServerConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(TlsError::from)?
        .with_client_cert_verifier(client_verifier)
        .with_single_cert(cert_chain, private_key)
        .map_err(TlsError::from)?;

    config.alpn_protocols = vec![ALPN_PROTOCOL.to_vec()];
    Ok(config)
}

/// Builds a server TLS 1.3 configuration checking incoming clients against the trust store live.
pub fn create_trust_store_server_tls_config(
    local_cert: &DeviceCert,
    check_fn: Arc<dyn Fn(&str) -> bool + Send + Sync>,
) -> Result<ServerConfig, TlsError> {
    create_trust_store_server_tls_config_with_holder(local_cert, check_fn, None)
}

/// Builds a server TLS 1.3 configuration checking incoming clients against the trust store live,
/// and recording the verified client's SPKI fingerprint into the provided holder.
pub fn create_trust_store_server_tls_config_with_holder(
    local_cert: &DeviceCert,
    check_fn: Arc<dyn Fn(&str) -> bool + Send + Sync>,
    client_fp_holder: Option<Arc<std::sync::Mutex<Option<String>>>>,
) -> Result<ServerConfig, TlsError> {
    ensure_crypto_provider();
    let client_verifier = crate::transport::verifier::TrustStoreClientCertVerifier::new_with_holder(
        check_fn,
        client_fp_holder,
    );

    let cert_chain = vec![CertificateDer::from(local_cert.cert_der.clone())];
    let private_key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(local_cert.key_der.clone()));

    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let mut config = ServerConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(TlsError::from)?
        .with_client_cert_verifier(client_verifier)
        .with_single_cert(cert_chain, private_key)
        .map_err(TlsError::from)?;

    config.alpn_protocols = vec![crate::ALPN_TRANSFER.to_vec()];
    Ok(config)
}

#[cfg(test)]
mod tests {
    use super::*;
    use rustls::pki_types::ServerName;
    use tokio::io::duplex;
    use tokio_rustls::{TlsAcceptor, TlsConnector};

    #[tokio::test]
    async fn test_mutual_tls13_handshake_success() {
        let server_cert = DeviceCert::generate("Server Device").unwrap();
        let client_cert = DeviceCert::generate("Client Device").unwrap();

        let server_cfg = create_server_tls_config(&server_cert, &client_cert.fingerprint).unwrap();
        let client_cfg = create_client_tls_config(&client_cert, &server_cert.fingerprint).unwrap();

        let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
        let connector = TlsConnector::from(Arc::new(client_cfg));

        let (client_io, server_io) = duplex(4096);

        let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await });

        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let client_res = connector.connect(server_name, client_io).await;
        let server_res = server_fut.await.unwrap();

        assert!(
            client_res.is_ok(),
            "Client TLS handshake should succeed: {:?}",
            client_res.err()
        );
        assert!(
            server_res.is_ok(),
            "Server TLS handshake should succeed: {:?}",
            server_res.err()
        );
    }

    #[tokio::test]
    async fn test_mismatched_server_fingerprint_rejected() {
        let server_cert = DeviceCert::generate("Server Device").unwrap();
        let client_cert = DeviceCert::generate("Client Device").unwrap();

        // Client pins a different/bogus fingerprint
        let fake_fingerprint = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
        let server_cfg = create_server_tls_config(&server_cert, &client_cert.fingerprint).unwrap();
        let client_cfg = create_client_tls_config(&client_cert, fake_fingerprint).unwrap();

        let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
        let connector = TlsConnector::from(Arc::new(client_cfg));

        let (client_io, server_io) = duplex(4096);

        let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await });

        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let client_res = connector.connect(server_name, client_io).await;
        let _ = server_fut.await;

        assert!(
            client_res.is_err(),
            "Client should reject unpinned server fingerprint"
        );
    }

    #[tokio::test]
    async fn test_mismatched_client_fingerprint_rejected() {
        let server_cert = DeviceCert::generate("Server Device").unwrap();
        let client_cert = DeviceCert::generate("Client Device").unwrap();

        // Server pins a different/bogus fingerprint
        let fake_fingerprint = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
        let server_cfg = create_server_tls_config(&server_cert, fake_fingerprint).unwrap();
        let client_cfg = create_client_tls_config(&client_cert, &server_cert.fingerprint).unwrap();

        let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
        let connector = TlsConnector::from(Arc::new(client_cfg));

        let (client_io, server_io) = duplex(4096);

        let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await });

        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let _ = connector.connect(server_name, client_io).await;
        let server_res = server_fut.await.unwrap();

        assert!(
            server_res.is_err(),
            "Server should reject unpinned client fingerprint"
        );
    }

    #[tokio::test]
    async fn test_right_cert_without_matching_private_key_rejected() {
        let victim_cert = DeviceCert::generate("Victim").unwrap();
        let attacker_cert = DeviceCert::generate("Attacker").unwrap();
        let server_cert = DeviceCert::generate("Server").unwrap();

        let server_cfg = create_server_tls_config(&server_cert, &victim_cert.fingerprint).unwrap();

        let verifier = Arc::new(PinnedServerCertVerifier::new(
            server_cert.fingerprint.clone(),
        ));
        let cert_chain = vec![CertificateDer::from(victim_cert.cert_der.clone())];
        let private_key =
            PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(attacker_cert.key_der.clone()));

        let provider = Arc::new(rustls::crypto::ring::default_provider());
        let client_cfg_res = ClientConfig::builder_with_provider(provider)
            .with_protocol_versions(&[&rustls::version::TLS13])
            .unwrap()
            .dangerous()
            .with_custom_certificate_verifier(verifier)
            .with_client_auth_cert(cert_chain, private_key);

        match client_cfg_res {
            Err(_) => {
                // Rejected at config creation: private key does not match certificate public key!
            }
            Ok(client_cfg) => {
                let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
                let connector = TlsConnector::from(Arc::new(client_cfg));
                let (client_io, server_io) = duplex(4096);

                let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await });

                let server_name = ServerName::try_from("localhost").unwrap().to_owned();
                let client_res = connector.connect(server_name, client_io).await;
                let server_res = server_fut.await.unwrap();

                assert!(
                    client_res.is_err() || server_res.is_err(),
                    "Handshake must fail when private key does not match certificate"
                );
            }
        }
    }

    #[tokio::test]
    async fn test_tls12_client_rejected() {
        let server_cert = DeviceCert::generate("Server Device").unwrap();
        let client_cert = DeviceCert::generate("Client Device").unwrap();

        let server_cfg = create_server_tls_config(&server_cert, &client_cert.fingerprint).unwrap();

        let verifier = Arc::new(PinnedServerCertVerifier::new(
            server_cert.fingerprint.clone(),
        ));
        let cert_chain = vec![CertificateDer::from(client_cert.cert_der.clone())];
        let private_key =
            PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(client_cert.key_der.clone()));

        let provider = Arc::new(rustls::crypto::ring::default_provider());
        let client_cfg = ClientConfig::builder_with_provider(provider)
            .with_protocol_versions(&[&rustls::version::TLS12])
            .unwrap()
            .dangerous()
            .with_custom_certificate_verifier(verifier)
            .with_client_auth_cert(cert_chain, private_key)
            .unwrap();

        let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
        let connector = TlsConnector::from(Arc::new(client_cfg));

        let (client_io, server_io) = duplex(4096);

        let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await });

        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let client_res = connector.connect(server_name, client_io).await;
        let server_res = server_fut.await.unwrap();

        assert!(
            client_res.is_err() || server_res.is_err(),
            "TLS 1.2 client must be rejected"
        );
    }

    #[tokio::test]
    async fn test_trust_store_server_tls_with_lazy_acceptor_holder() {
        let server_cert = DeviceCert::generate("Server Device").unwrap();
        let client_cert = DeviceCert::generate("Client Device").unwrap();
        let client_fp = client_cert.fingerprint.clone();

        let client_cfg = create_client_tls_config(&client_cert, &server_cert.fingerprint).unwrap();
        let holder = Arc::new(std::sync::Mutex::new(None));
        let holder_clone = holder.clone();
        let check_fp = client_fp.clone();
        let server_cfg = create_trust_store_server_tls_config_with_holder(
            &server_cert,
            Arc::new(move |fp| fp == check_fp),
            Some(holder_clone),
        )
        .unwrap();

        let (client_io, server_io) = duplex(4096);
        let holder_for_server = holder.clone();
        let server_fut = tokio::spawn(async move {
            let acceptor =
                tokio_rustls::LazyConfigAcceptor::new(rustls::server::Acceptor::default(), server_io);
            let start = acceptor.await.unwrap();
            let stream = start.into_stream(Arc::new(server_cfg)).await.unwrap();
            let extracted_fp = holder_for_server.lock().unwrap().clone();
            (stream, extracted_fp)
        });

        let connector = TlsConnector::from(Arc::new(client_cfg));
        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let _client_stream = connector.connect(server_name, client_io).await.unwrap();

        let (_server_stream, extracted_fp) = server_fut.await.unwrap();
        assert_eq!(extracted_fp, Some(client_fp));
    }
}
