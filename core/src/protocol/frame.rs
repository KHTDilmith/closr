use crate::error::ProtocolError;
use crate::MAX_CONTROL_MESSAGE_SIZE;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

/// Read a length-prefixed control message frame from the stream.
/// Format: 4-byte big-endian length + JSON payload.
/// Enforces MAX_CONTROL_MESSAGE_SIZE (4 MB). The payload buffer grows with the bytes that actually
/// arrive, so a peer that announces a huge length but sends nothing cannot force a large allocation.
pub async fn read_frame<R: AsyncRead + Unpin>(reader: &mut R) -> Result<Vec<u8>, ProtocolError> {
    let mut len_buf = [0u8; 4];
    match reader.read_exact(&mut len_buf).await {
        Ok(_) => {}
        Err(e) if e.kind() == std::io::ErrorKind::UnexpectedEof => {
            return Err(ProtocolError::ConnectionClosed);
        }
        Err(e) => return Err(ProtocolError::Io(e)),
    }

    let length = u32::from_be_bytes(len_buf) as usize;
    if length == 0 {
        return Err(ProtocolError::InvalidFrame("Length is zero".to_string()));
    }
    if length > MAX_CONTROL_MESSAGE_SIZE {
        return Err(ProtocolError::OversizedMessage {
            actual: length,
            max: MAX_CONTROL_MESSAGE_SIZE,
        });
    }

    let mut payload = Vec::with_capacity(length.min(64 * 1024));
    let read = (&mut *reader)
        .take(length as u64)
        .read_to_end(&mut payload)
        .await
        .map_err(ProtocolError::Io)?;
    if read != length {
        return Err(ProtocolError::ConnectionClosed);
    }

    Ok(payload)
}

/// Write a length-prefixed control message frame to the stream.
pub async fn write_frame<W: AsyncWrite + Unpin>(
    writer: &mut W,
    payload: &[u8],
) -> Result<(), ProtocolError> {
    let length = payload.len();
    if length > MAX_CONTROL_MESSAGE_SIZE {
        return Err(ProtocolError::OversizedMessage {
            actual: length,
            max: MAX_CONTROL_MESSAGE_SIZE,
        });
    }

    let len_bytes = (length as u32).to_be_bytes();
    writer.write_all(&len_bytes).await?;
    writer.write_all(payload).await?;
    writer.flush().await?;

    Ok(())
}

#[cfg(test)]
mod hardening_tests {
    use super::*;

    #[tokio::test]
    async fn truncated_payload_is_connection_closed_not_panic() {
        let mut data = 1000u32.to_be_bytes().to_vec();
        data.extend_from_slice(b"short");
        let mut cur = std::io::Cursor::new(data);
        assert!(matches!(
            read_frame(&mut cur).await,
            Err(ProtocolError::ConnectionClosed)
        ));
    }

    #[tokio::test]
    async fn roundtrip_and_oversize_rejected() {
        let mut buf = Vec::new();
        write_frame(&mut buf, b"{\"a\":1}").await.unwrap();
        let mut cur = std::io::Cursor::new(buf);
        assert_eq!(read_frame(&mut cur).await.unwrap(), b"{\"a\":1}");

        let big = ((MAX_CONTROL_MESSAGE_SIZE + 1) as u32).to_be_bytes().to_vec();
        let mut cur = std::io::Cursor::new(big);
        assert!(matches!(
            read_frame(&mut cur).await,
            Err(ProtocolError::OversizedMessage { .. })
        ));
    }
}
