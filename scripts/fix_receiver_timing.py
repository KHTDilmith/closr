with open("core/src/transfer/receiver.rs", "r", encoding="utf-8") as f:
    content = f.read()

# 1. Clean up line 290
content = content.replace(
    "    // 6. Read FileTransferComplete\n    let t_complete_recv = std::time::Instant::now();\n        let complete_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;",
    "    // 6. Read FileTransferComplete\n    let complete_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;"
)

# 2. Add t_complete_recv before line 1192
target_batch_complete = """        if stream_err {
            part_writer.abort().await?;
            return Err(BesideError::Protocol(ProtocolError::ConnectionClosed));
        }

        let complete_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;"""

replace_batch_complete = """        if stream_err {
            part_writer.abort().await?;
            return Err(BesideError::Protocol(ProtocolError::ConnectionClosed));
        }

        let t_complete_recv = std::time::Instant::now();
        let complete_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;"""

assert target_batch_complete in content, "target_batch_complete not found!"
content = content.replace(target_batch_complete, replace_batch_complete, 1)

with open("core/src/transfer/receiver.rs", "w", encoding="utf-8") as f:
    f.write(content)

print("receiver.rs fixed successfully!")
