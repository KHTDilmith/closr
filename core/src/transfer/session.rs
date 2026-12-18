use crate::error::{BesideError, ProtocolError};
use crate::protocol::frame::{read_frame, write_frame};
use crate::protocol::messages::ControlMessage;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncWrite};

/// Reads a control message from an async stream with a timeout.
pub async fn read_message_with_timeout<R: AsyncRead + Unpin>(
    reader: &mut R,
    timeout_secs: u64,
) -> Result<ControlMessage, BesideError> {
    let frame_res = tokio::time::timeout(Duration::from_secs(timeout_secs), read_frame(reader))
        .await
        .map_err(|_| ProtocolError::Timeout("reading control message"))??;

    let msg = ControlMessage::deserialize(&frame_res)?;
    Ok(msg)
}

/// Writes a control message to an async stream with a write timeout.
pub async fn write_message<W: AsyncWrite + Unpin>(
    writer: &mut W,
    msg: &ControlMessage,
) -> Result<(), BesideError> {
    let payload = msg.serialize()?;
    tokio::time::timeout(
        Duration::from_secs(crate::CONTROL_READ_TIMEOUT_SECS),
        write_frame(writer, &payload),
    )
    .await
    .map_err(|_| ProtocolError::Timeout("writing control message"))??;
    Ok(())
}
