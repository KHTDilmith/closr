use crate::crypto::fingerprint::{compute_spki_fingerprint, extract_spki_der};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{verify_tls13_signature, WebPkiSupportedAlgorithms};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::{
    AlertDescription, CertificateError, DigitallySignedStruct, DistinguishedName,
    Error as RustlsError, SignatureScheme,
};
use std::sync::Arc;

/// Verifier for incoming server certificates pinned to an expected device SPKI fingerprint.
#[derive(Debug)]
pub struct PinnedServerCertVerifier {
    expected_fingerprint: String,
    supported: WebPkiSupportedAlgorithms,
}

impl PinnedServerCertVerifier {
    pub fn new(expected_fingerprint: String) -> Self {
        let supported = rustls::crypto::ring::default_provider().signature_verification_algorithms;
        Self {
            expected_fingerprint: expected_fingerprint.to_lowercase(),
            supported,
        }
    }
}

impl ServerCertVerifier for PinnedServerCertVerifier {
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
        let actual_fp = compute_spki_fingerprint(spki);

        if !crate::crypto::constant_time_eq(
            actual_fp.as_bytes(),
            self.expected_fingerprint.as_bytes(),
        ) {
            return Err(RustlsError::General(format!(
                "Server fingerprint mismatch: expected {}, got {}",
                self.expected_fingerprint, actual_fp
            )));
        }

        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        _message: &[u8],
        _cert: &CertificateDer<'_>,
        _dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, RustlsError> {
        // Enforce TLS 1.3 only (reject TLS 1.2 clients/servers)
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

/// Verifier for incoming client certificates pinned to an expected device SPKI fingerprint.
#[derive(Debug)]
pub struct PinnedClientCertVerifier {
    expected_fingerprint: String,
    supported: WebPkiSupportedAlgorithms,
}

impl PinnedClientCertVerifier {
    pub fn new(expected_fingerprint: String) -> Arc<Self> {
        let supported = rustls::crypto::ring::default_provider().signature_verification_algorithms;
        Arc::new(Self {
            expected_fingerprint: expected_fingerprint.to_lowercase(),
            supported,
        })
    }
}

impl ClientCertVerifier for PinnedClientCertVerifier {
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
        let actual_fp = compute_spki_fingerprint(spki);

        if !crate::crypto::constant_time_eq(
            actual_fp.as_bytes(),
            self.expected_fingerprint.as_bytes(),
        ) {
            return Err(RustlsError::General(format!(
                "Client fingerprint mismatch: expected {}, got {}",
                self.expected_fingerprint, actual_fp
            )));
        }

        Ok(ClientCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        _message: &[u8],
        _cert: &CertificateDer<'_>,
        _dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, RustlsError> {
        // Enforce TLS 1.3 only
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

/// Verifier for incoming client certificates checking against the trust store live on every connection.
pub struct TrustStoreClientCertVerifier {
    supported: WebPkiSupportedAlgorithms,
    check_fn: Arc<dyn Fn(&str) -> bool + Send + Sync>,
    client_fp_holder: Option<Arc<std::sync::Mutex<Option<String>>>>,
}

impl std::fmt::Debug for TrustStoreClientCertVerifier {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("TrustStoreClientCertVerifier").finish()
    }
}

impl TrustStoreClientCertVerifier {
    pub fn new(check_fn: Arc<dyn Fn(&str) -> bool + Send + Sync>) -> Arc<Self> {
        Self::new_with_holder(check_fn, None)
    }

    pub fn new_with_holder(
        check_fn: Arc<dyn Fn(&str) -> bool + Send + Sync>,
        client_fp_holder: Option<Arc<std::sync::Mutex<Option<String>>>>,
    ) -> Arc<Self> {
        let supported = rustls::crypto::ring::default_provider().signature_verification_algorithms;
        Arc::new(Self {
            supported,
            check_fn,
            client_fp_holder,
        })
    }
}

impl ClientCertVerifier for TrustStoreClientCertVerifier {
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
        let actual_fp = compute_spki_fingerprint(spki);

        if !(self.check_fn)(&actual_fp) {
            return Err(RustlsError::InvalidCertificate(
                CertificateError::ApplicationVerificationFailure,
            ));
        }

        if let Some(ref holder) = self.client_fp_holder {
            if let Ok(mut lock) = holder.lock() {
                *lock = Some(actual_fp.clone());
            }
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

/// Helper to inspect an I/O error and determine if it was caused by a typed Rustls
/// trust-rejection error (e.g. peer's TLS alert AccessDenied, BadCertificate, UnknownCA,
/// or client certificate validation failure).
pub fn is_rustls_trust_rejection_io(err: &std::io::Error) -> bool {
    if let Some(rustls_err) = err.get_ref().and_then(|e| e.downcast_ref::<RustlsError>()) {
        is_rustls_trust_rejection(rustls_err)
    } else {
        false
    }
}

/// Helper to inspect a typed `rustls::Error` and check if it represents a trust rejection.
pub fn is_rustls_trust_rejection(rustls_err: &RustlsError) -> bool {
    match rustls_err {
        RustlsError::AlertReceived(desc) => matches!(
            desc,
            AlertDescription::AccessDenied
                | AlertDescription::BadCertificate
                | AlertDescription::UnknownCA
                | AlertDescription::CertificateRevoked
        ),
        RustlsError::InvalidCertificate(cert_err) => matches!(
            cert_err,
            CertificateError::ApplicationVerificationFailure
                | CertificateError::Revoked
                | CertificateError::UnknownIssuer
                | CertificateError::BadEncoding
        ),
        _ => false,
    }
}
