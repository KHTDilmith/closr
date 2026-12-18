use crate::crypto::cert::DeviceCert;
use crate::crypto::fingerprint::{compute_spki_fingerprint, extract_spki_der};
use crate::error::TlsError;
use crate::ALPN_PAIRING;
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{verify_tls13_signature, WebPkiSupportedAlgorithms};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer, ServerName, UnixTime};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::{
    ClientConfig, DigitallySignedStruct, DistinguishedName, Error as RustlsError, ServerConfig,
    SignatureScheme,
};
use std::sync::{Arc, Mutex};

/// Server certificate verifier for pairing connections.
/// Accepts any valid self-signed certificate, enforces TLS 1.3, verifies cryptographic
/// signatures through the crypto provider, and captures the peer's SPKI fingerprint.
#[derive(Debug)]
pub struct PairingServerCertVerifier {
    supported: WebPkiSupportedAlgorithms,
    peer_fingerprint: Arc<Mutex<Option<String>>>,
}

impl PairingServerCertVerifier {
    pub fn new(peer_fingerprint: Arc<Mutex<Option<String>>>) -> Self {
        let supported = rustls::crypto::ring::default_provider().signature_verification_algorithms;
        Self {
            supported,
            peer_fingerprint,
        }
    }
}

impl ServerCertVerifier for PairingServerCertVerifier {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, RustlsError> {
        let spki = extract_spki_der(end_entity.as_ref())
            .map_err(|e| RustlsError::General(format!("Failed to extract SPKI: {}", e)))?;
        let fp = compute_spki_fingerprint(spki);

        if let Ok(mut lock) = self.peer_fingerprint.lock() {
            *lock = Some(fp);
        }

        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        _message: &[u8],
        _cert: &CertificateDer<'_>,
        _dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, RustlsError> {
        Err(RustlsError::General(
            "TLS 1.2 is strictly rejected; TLS 1.3 required".into(),
        ))
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, RustlsError> {
        verify_tls13_signature(message, cert, dss, &self.supported)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.supported.supported_schemes()
    }
}

/// Client certificate verifier for pairing connections.
/// Requires mutual TLS, enforces TLS 1.3, validates cryptographic signatures,
/// and captures the client's SPKI fingerprint.
#[derive(Debug)]
pub struct PairingClientCertVerifier {
    supported: WebPkiSupportedAlgorithms,
    peer_fingerprint: Arc<Mutex<Option<String>>>,
}

impl PairingClientCertVerifier {
    pub fn new(peer_fingerprint: Arc<Mutex<Option<String>>>) -> Arc<Self> {
        let supported = rustls::crypto::ring::default_provider().signature_verification_algorithms;
        Arc::new(Self {
            supported,
            peer_fingerprint,
        })
    }
}

impl ClientCertVerifier for PairingClientCertVerifier {
    fn offer_client_auth(&self) -> bool {
        true
    }

    fn client_auth_mandatory(&self) -> bool {
        true
    }

    fn root_hint_subjects(&self) -> &[DistinguishedName] {
        &[]
    }

    fn verify_client_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _now: UnixTime,
    ) -> Result<ClientCertVerified, RustlsError> {
        let spki = extract_spki_der(end_entity.as_ref())
            .map_err(|e| RustlsError::General(format!("Failed to extract SPKI: {}", e)))?;
        let fp = compute_spki_fingerprint(spki);

        if let Ok(mut lock) = self.peer_fingerprint.lock() {
            *lock = Some(fp);
        }

        Ok(ClientCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        _message: &[u8],
        _cert: &CertificateDer<'_>,
        _dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, RustlsError> {
        Err(RustlsError::General(
            "TLS 1.2 is strictly rejected; TLS 1.3 required".into(),
        ))
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, RustlsError> {
        verify_tls13_signature(message, cert, dss, &self.supported)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.supported.supported_schemes()
    }
}

/// Builds client TLS config for pairing with ALPN `beside-pair/1`.
pub fn create_pairing_client_tls_config(
    local_cert: &DeviceCert,
    peer_fingerprint_out: Arc<Mutex<Option<String>>>,
) -> Result<ClientConfig, TlsError> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let verifier = Arc::new(PairingServerCertVerifier::new(peer_fingerprint_out));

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

    config.alpn_protocols = vec![ALPN_PAIRING.to_vec()];
    Ok(config)
}

/// Builds server TLS config for pairing with ALPN `beside-pair/1`.
pub fn create_pairing_server_tls_config(
    local_cert: &DeviceCert,
    peer_fingerprint_out: Arc<Mutex<Option<String>>>,
) -> Result<ServerConfig, TlsError> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let client_verifier = PairingClientCertVerifier::new(peer_fingerprint_out);

    let cert_chain = vec![CertificateDer::from(local_cert.cert_der.clone())];
    let private_key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(local_cert.key_der.clone()));

    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let mut config = ServerConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(TlsError::from)?
        .with_client_cert_verifier(client_verifier)
        .with_single_cert(cert_chain, private_key)
        .map_err(TlsError::from)?;

    config.alpn_protocols = vec![ALPN_PAIRING.to_vec()];
    Ok(config)
}

#[cfg(test)]
mod tests {
    use super::*;
    use rustls::pki_types::ServerName;
    use tokio::io::duplex;
    use tokio_rustls::{LazyConfigAcceptor, TlsAcceptor, TlsConnector};

    #[tokio::test]
    async fn test_pairing_tls_mutual_handshake_success() {
        let alice_cert = DeviceCert::generate("Alice").unwrap();
        let bob_cert = DeviceCert::generate("Bob").unwrap();

        let alice_peer_fp = Arc::new(Mutex::new(None));
        let bob_peer_fp = Arc::new(Mutex::new(None));

        let server_cfg = create_pairing_server_tls_config(&bob_cert, bob_peer_fp.clone()).unwrap();
        let client_cfg =
            create_pairing_client_tls_config(&alice_cert, alice_peer_fp.clone()).unwrap();

        let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
        let connector = TlsConnector::from(Arc::new(client_cfg));

        let (client_io, server_io) = duplex(4096);

        let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await.unwrap() });

        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let _client_stream = connector.connect(server_name, client_io).await.unwrap();
        let _server_stream = server_fut.await.unwrap();

        // Fingerprints must be captured
        assert_eq!(
            *alice_peer_fp.lock().unwrap(),
            Some(bob_cert.fingerprint.clone())
        );
        assert_eq!(
            *bob_peer_fp.lock().unwrap(),
            Some(alice_cert.fingerprint.clone())
        );
    }

    #[tokio::test]
    async fn test_pairing_connection_with_cert_without_matching_private_key_rejected() {
        // Amendment 2: Pairing verifiers must still verify handshake signatures via the crypto
        // provider, require TLS 1.3 only, and require a client certificate.
        // Test: pairing connection with a cert but without its private key is rejected.
        let legitimate_bob = DeviceCert::generate("Bob").unwrap();
        let attacker_alice = DeviceCert::generate("Attacker Alice").unwrap();
        let victim_charlie = DeviceCert::generate("Victim Charlie").unwrap();

        let bob_peer_fp = Arc::new(Mutex::new(None));
        let server_cfg =
            create_pairing_server_tls_config(&legitimate_bob, bob_peer_fp.clone()).unwrap();

        // Alice attempts to use Charlie's public cert but signs with her own private key!
        let verifier = Arc::new(PairingServerCertVerifier::new(Arc::new(Mutex::new(None))));
        let fake_cert_chain = vec![CertificateDer::from(victim_charlie.cert_der.clone())];
        let attacker_private_key =
            PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(attacker_alice.key_der.clone()));

        let provider = Arc::new(rustls::crypto::ring::default_provider());
        let client_cfg_res = ClientConfig::builder_with_provider(provider)
            .with_protocol_versions(&[&rustls::version::TLS13])
            .unwrap()
            .dangerous()
            .with_custom_certificate_verifier(verifier)
            .with_client_auth_cert(fake_cert_chain, attacker_private_key);

        match client_cfg_res {
            Err(e) => {
                // Rejected upfront by rustls: private key does not match certificate public key!
                let err_str = format!("{:?}", e);
                assert!(
                    err_str.contains("KeyMismatch") || err_str.contains("InconsistentKeys"),
                    "Expected key mismatch error, got: {}",
                    err_str
                );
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
                    "Pairing handshake with cert not matching private key MUST be rejected"
                );
            }
        }
    }

    #[tokio::test]
    async fn test_pairing_tls12_client_rejected() {
        let server_cert = DeviceCert::generate("Server Device").unwrap();
        let client_cert = DeviceCert::generate("Client Device").unwrap();

        let server_cfg =
            create_pairing_server_tls_config(&server_cert, Arc::new(Mutex::new(None))).unwrap();
        let verifier = Arc::new(PairingServerCertVerifier::new(Arc::new(Mutex::new(None))));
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
            "Pairing TLS 1.2 client must be rejected"
        );
    }

    #[tokio::test]
    async fn test_lazy_config_acceptor_rejects_pairing_when_window_closed() {
        let _bob_cert = DeviceCert::generate("Bob").unwrap();
        let alice_cert = DeviceCert::generate("Alice").unwrap();

        let client_cfg =
            create_pairing_client_tls_config(&alice_cert, Arc::new(Mutex::new(None))).unwrap();
        let connector = TlsConnector::from(Arc::new(client_cfg));

        let (client_io, server_io) = duplex(4096);

        // Server side uses LazyConfigAcceptor
        let server_fut = tokio::spawn(async move {
            let acceptor = LazyConfigAcceptor::new(rustls::server::Acceptor::default(), server_io);
            let start_handshake = acceptor.await.expect("Acceptor failed");

            // Inspect client ALPN
            let alpn = start_handshake
                .client_hello()
                .alpn()
                .and_then(|mut it| it.next().map(|b| b.to_vec()));

            let pairing_window_open = false; // Window is CLOSED

            if alpn.as_deref() == Some(ALPN_PAIRING) && !pairing_window_open {
                // Reject beside-pair/1 when window is closed
                drop(start_handshake); // Dropping abruptly closes TLS connection before handshake
                return Err(std::io::Error::new(
                    std::io::ErrorKind::ConnectionRefused,
                    "Pairing window closed",
                ));
            }

            Ok(())
        });

        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let client_res = connector.connect(server_name, client_io).await;
        let server_res = server_fut.await.unwrap();

        assert!(server_res.is_err());
        assert!(
            client_res.is_err(),
            "Client handshake must fail when server rejects pairing window"
        );
    }
}
