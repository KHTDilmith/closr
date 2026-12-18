import os

with open("core/src/transfer/sender.rs", "r", encoding="utf-8") as f:
    s_content = f.read()

# 1. Add last_file_chunk_flushed before the loop
target_loop_init = "let mut failed_files = Vec::new();"
replace_loop_init = """let mut failed_files = Vec::new();
    let mut last_file_chunk_flushed: Option<std::time::Instant> = None;"""

assert target_loop_init in s_content
s_content = s_content.replace(target_loop_init, replace_loop_init, 1)

# 2. Add header timing
target_hdr = "write_message(stream, &header).await?;"
replace_hdr = """write_message(stream, &header).await?;
        let t_hdr_sent = std::time::Instant::now();
        if let Some(prev_chunk) = last_file_chunk_flushed {
            let sender_prep_ms = t_hdr_sent.duration_since(prev_chunk).as_secs_f64() * 1000.0;
            println!("[GAP_SENDER_PREP] file_idx: {}, sender_prep_ms: {:.3}", file_index, sender_prep_ms);
        }"""

assert target_hdr in s_content
s_content = s_content.replace(target_hdr, replace_hdr, 1)

# 3. Add chunk flush and complete timing
target_ack = """        let complete_msg = ControlMessage::FileTransferComplete {
            version: PROTOCOL_VERSION,
            transfer_id,
            sha256_final,
        };
        write_message(stream, &complete_msg).await?;

        // Await per-file FileTransferAck
        let ack = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;"""

replace_ack = """        let complete_msg = ControlMessage::FileTransferComplete {
            version: PROTOCOL_VERSION,
            transfer_id,
            sha256_final,
        };
        let t_chunk_flushed = std::time::Instant::now();
        write_message(stream, &complete_msg).await?;
        let t_complete_sent = std::time::Instant::now();

        // Await per-file FileTransferAck
        let ack = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
        let t_ack_received = std::time::Instant::now();

        let complete_to_ack_ms = t_ack_received.duration_since(t_complete_sent).as_secs_f64() * 1000.0;
        let flush_to_complete_ms = t_complete_sent.duration_since(t_chunk_flushed).as_secs_f64() * 1000.0;
        println!("[GAP_SENDER_ROUNDTRIP] file_idx: {}, complete_to_ack_ms: {:.3}, flush_to_complete_ms: {:.3}", 
            file_index, complete_to_ack_ms, flush_to_complete_ms);
        last_file_chunk_flushed = Some(t_ack_received);"""

assert target_ack in s_content
s_content = s_content.replace(target_ack, replace_ack, 1)

with open("core/src/transfer/sender.rs", "w", encoding="utf-8") as f:
    f.write(s_content)

print("sender.rs instrumented successfully!")

# Receiver instrumentation
with open("core/src/transfer/receiver.rs", "r", encoding="utf-8") as f:
    r_content = f.read()

target_recv_complete = "let complete_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;"
replace_recv_complete = """let t_complete_recv = std::time::Instant::now();
        let complete_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;"""

assert target_recv_complete in r_content
r_content = r_content.replace(target_recv_complete, replace_recv_complete, 1)

target_recv_ack = """write_message(stream, &ack).await?;
                succeeded_files += 1;"""

replace_recv_ack = """write_message(stream, &ack).await?;
                let t_ack_sent = std::time::Instant::now();
                let recv_proc_ms = t_ack_sent.duration_since(t_complete_recv).as_secs_f64() * 1000.0;
                println!("[GAP_RECEIVER_PROC] file_idx: {}, recv_proc_ms: {:.3}", file_index, recv_proc_ms);
                succeeded_files += 1;"""

assert target_recv_ack in r_content
r_content = r_content.replace(target_recv_ack, replace_recv_ack, 1)

with open("core/src/transfer/receiver.rs", "w", encoding="utf-8") as f:
    f.write(r_content)

print("receiver.rs instrumented successfully!")
