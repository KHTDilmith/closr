use crate::crypto::fingerprint::compute_spki_fingerprint;
use crate::error::TlsError;
use rcgen::{CertificateParams, DistinguishedName, DnType, KeyPair, PKCS_ED25519};

#[derive(Clone, Debug)]
pub struct DeviceCert {
    pub cert_der: Vec<u8>,
    pub key_der: Vec<u8>,
    pub spki_der: Vec<u8>,
    pub fingerprint: String,
}

impl DeviceCert {
    /// Generates a self-signed Ed25519 certificate and private key.
    /// Identity fingerprint is SHA-256 of the SubjectPublicKeyInfo (SPKI).
    pub fn generate(device_name: &str) -> Result<Self, TlsError> {
        let key_pair = KeyPair::generate_for(&PKCS_ED25519).map_err(TlsError::Rcgen)?;
        let spki_der = key_pair.public_key_der();
        let fingerprint = compute_spki_fingerprint(&spki_der);

        let mut params = CertificateParams::default();
        let mut dn = DistinguishedName::new();
        dn.push(DnType::CommonName, device_name);
        params.distinguished_name = dn;

        let cert = params.self_signed(&key_pair).map_err(TlsError::Rcgen)?;
        let cert_der = cert.der().to_vec();
        let key_der = key_pair.serialize_der();

        Ok(Self {
            cert_der,
            key_der,
            spki_der,
            fingerprint,
        })
    }

    /// Reconstructs a DeviceCert from raw DER certificate and private key bytes.
    pub fn from_der(cert_der: Vec<u8>, key_der: Vec<u8>) -> Result<Self, TlsError> {
        let spki_der = crate::crypto::fingerprint::extract_spki_der(&cert_der)?.to_vec();
        let fingerprint = compute_spki_fingerprint(&spki_der);
        Ok(Self {
            cert_der,
            key_der,
            spki_der,
            fingerprint,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_device_cert_generation() {
        let dev_cert = DeviceCert::generate("Beside Test Device").expect("generate failed");
        assert!(!dev_cert.cert_der.is_empty());
        assert!(!dev_cert.key_der.is_empty());
        assert!(!dev_cert.spki_der.is_empty());
        assert_eq!(dev_cert.fingerprint.len(), 64);
        assert_eq!(
            dev_cert.fingerprint,
            compute_spki_fingerprint(&dev_cert.spki_der)
        );
    }
}
