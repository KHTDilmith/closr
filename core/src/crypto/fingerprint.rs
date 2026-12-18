use sha2::{Digest, Sha256};

/// Computes the Beside device identity fingerprint from the DER-encoded SubjectPublicKeyInfo (SPKI).
/// Output is 64 lowercase hexadecimal characters.
pub fn compute_spki_fingerprint(spki_der: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(spki_der);
    let result = hasher.finalize();
    let mut hex = String::with_capacity(64);
    for byte in result {
        use std::fmt::Write;
        let _ = write!(&mut hex, "{:02x}", byte);
    }
    hex
}

/// Extract SubjectPublicKeyInfo (SPKI) DER slice from an X.509 DER Certificate.
/// Parses the outer Certificate SEQUENCE -> TBSCertificate SEQUENCE -> finds the 7th field (subjectPublicKeyInfo).
pub fn extract_spki_der(cert_der: &[u8]) -> Result<&[u8], crate::error::TlsError> {
    parse_spki_from_der(cert_der).map_err(crate::error::TlsError::InvalidCertificate)
}

fn parse_spki_from_der(cert_der: &[u8]) -> Result<&[u8], String> {
    // 1. Certificate is SEQUENCE { tbsCertificate, signatureAlgorithm, signatureValue }
    let (cert_contents, _) = read_sequence(cert_der)?;

    // 2. First element of Certificate is tbsCertificate (SEQUENCE)
    let (tbs_contents, _) = read_sequence(cert_contents)?;
    let mut cursor = tbs_contents;

    // Field 0: version (optional [0] EXPLICIT)
    if !cursor.is_empty() && cursor[0] == 0xa0 {
        let (_, rest) = read_tlv(cursor)?;
        cursor = rest;
    }

    // Field 1: serialNumber (INTEGER: 0x02)
    let (_, rest) = expect_tag_and_read(cursor, 0x02)?;
    cursor = rest;

    // Field 2: signature (SEQUENCE: 0x30)
    let (_, rest) = expect_tag_and_read(cursor, 0x30)?;
    cursor = rest;

    // Field 3: issuer (SEQUENCE: 0x30)
    let (_, rest) = expect_tag_and_read(cursor, 0x30)?;
    cursor = rest;

    // Field 4: validity (SEQUENCE: 0x30)
    let (_, rest) = expect_tag_and_read(cursor, 0x30)?;
    cursor = rest;

    // Field 5: subject (SEQUENCE: 0x30)
    let (_, rest) = expect_tag_and_read(cursor, 0x30)?;
    cursor = rest;

    // Field 6: subjectPublicKeyInfo (SEQUENCE: 0x30)
    // We want the entire TLV of the SubjectPublicKeyInfo
    let spki_tlv = get_tlv(cursor)?;
    Ok(spki_tlv)
}

fn read_tlv(input: &[u8]) -> Result<(&[u8], &[u8]), String> {
    if input.is_empty() {
        return Err("Unexpected EOF reading tag".into());
    }
    let (len, len_bytes) = read_length(&input[1..])?;
    let total_len = 1 + len_bytes + len;
    if input.len() < total_len {
        return Err("Unexpected EOF reading value".into());
    }
    let value = &input[1 + len_bytes..total_len];
    let rest = &input[total_len..];
    Ok((value, rest))
}

fn get_tlv(input: &[u8]) -> Result<&[u8], String> {
    if input.is_empty() {
        return Err("Unexpected EOF reading tag".into());
    }
    let (len, len_bytes) = read_length(&input[1..])?;
    let total_len = 1 + len_bytes + len;
    if input.len() < total_len {
        return Err("Unexpected EOF reading TLV".into());
    }
    Ok(&input[..total_len])
}

fn expect_tag_and_read(input: &[u8], expected_tag: u8) -> Result<(&[u8], &[u8]), String> {
    if input.is_empty() {
        return Err("Unexpected EOF reading tag".into());
    }
    if input[0] != expected_tag {
        return Err(format!(
            "Expected tag {:02x}, found {:02x}",
            expected_tag, input[0]
        ));
    }
    read_tlv(input)
}

fn read_sequence(input: &[u8]) -> Result<(&[u8], &[u8]), String> {
    expect_tag_and_read(input, 0x30)
}

fn read_length(input: &[u8]) -> Result<(usize, usize), String> {
    if input.is_empty() {
        return Err("Unexpected EOF reading length".into());
    }
    let first = input[0];
    if first < 0x80 {
        Ok((first as usize, 1))
    } else {
        let num_bytes = (first & 0x7f) as usize;
        if num_bytes == 0 || num_bytes > 4 {
            return Err("Unsupported length encoding".into());
        }
        if input.len() < 1 + num_bytes {
            return Err("Unexpected EOF reading multi-byte length".into());
        }
        let mut len = 0usize;
        for i in 0..num_bytes {
            len = (len << 8) | (input[1 + i] as usize);
        }
        Ok((len, 1 + num_bytes))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::cert::DeviceCert;

    #[test]
    fn test_compute_spki_fingerprint_empty() {
        let fp = compute_spki_fingerprint(b"");
        assert_eq!(
            fp,
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        );
    }

    #[test]
    fn test_extract_spki_der_matches_keypair() {
        let dev_cert = DeviceCert::generate("Beside Device").expect("generate failed");
        let extracted_spki = extract_spki_der(&dev_cert.cert_der).expect("extract spki failed");
        assert_eq!(extracted_spki, dev_cert.spki_der.as_slice());
        assert_eq!(
            compute_spki_fingerprint(extracted_spki),
            dev_cert.fingerprint
        );
    }
}
