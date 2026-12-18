use crate::error::ProtocolError;
use crate::MAX_CONTROL_MESSAGE_SIZE;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

/// Read a length-prefixed control message frame from the stream.
/// Format: 4-byte big-endian length + JSON payload.
/// Enforces MAX_CONTROL_MESSAGE_SIZE (64 KB).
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

    let mut payload = vec![0u8; length];
    reader.read_exact(&mut payload).await.map_err(|e| {
        if e.kind() == std::io::ErrorKind::UnexpectedEof {
            ProtocolError::ConnectionClosed
        } else {
            ProtocolError::Io(e)
        }
    })?;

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
