use beside_core::error::ProtocolError;
use beside_core::protocol::frame::{read_frame, write_frame};
use beside_core::MAX_CONTROL_MESSAGE_SIZE;
use proptest::prelude::*;
use std::io::Cursor;
use std::pin::Pin;
use std::task::{Context, Poll};
use tokio::io::{AsyncRead, ReadBuf};

fn proptest_config() -> ProptestConfig {
    let cases = std::env::var("BESIDE_PROPTEST_CASES")
        .or_else(|_| std::env::var("PROPTEST_CASES"))
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(1000);

    ProptestConfig {
        cases,
        failure_persistence: None,
        ..ProptestConfig::default()
    }
}

/// An AsyncRead wrapper that restricts each read to a bounded chunk size,
/// simulating TCP network fragmentation and arbitrary chunk arrivals.
struct ChunkedReader {
    inner: Cursor<Vec<u8>>,
    chunk_sizes: Vec<usize>,
    chunk_idx: usize,
}

impl ChunkedReader {
    fn new(data: Vec<u8>, chunk_sizes: Vec<usize>) -> Self {
        let chunk_sizes = if chunk_sizes.is_empty() {
            vec![1]
        } else {
            chunk_sizes
                .into_iter()
                .map(|s| std::cmp::max(1, s % 64 + 1))
                .collect()
        };
        Self {
            inner: Cursor::new(data),
            chunk_sizes,
            chunk_idx: 0,
        }
    }
}

impl AsyncRead for ChunkedReader {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<std::io::Result<()>> {
        let max_chunk = self.chunk_sizes[self.chunk_idx % self.chunk_sizes.len()];
        self.chunk_idx += 1;

        let remaining = buf.remaining();
        let limit = std::cmp::min(remaining, max_chunk);

        let mut temp_buf = vec![0u8; limit];
        let mut temp_read_buf = ReadBuf::new(&mut temp_buf);

        let res = Pin::new(&mut self.inner).poll_read(cx, &mut temp_read_buf);
        match res {
            Poll::Ready(Ok(())) => {
                buf.put_slice(temp_read_buf.filled());
                Poll::Ready(Ok(()))
            }
            other => other,
        }
    }
}

proptest! {
    #![proptest_config(proptest_config())]

    #[test]
    fn prop_write_and_read_frame_roundtrip(
        payload in prop::collection::vec(any::<u8>(), 1..=4096),
    ) {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("rt");

        rt.block_on(async {
            let mut buf = Vec::new();
            write_frame(&mut buf, &payload).await.expect("write_frame");

            let mut reader = Cursor::new(buf);
            let read_back = read_frame(&mut reader).await.expect("read_frame");
            prop_assert_eq!(read_back, payload);
            Ok(())
        })?;
    }

    #[test]
    fn prop_chunked_stream_reassembly(
        payload in prop::collection::vec(any::<u8>(), 1..=2048),
        chunk_sizes in prop::collection::vec(1usize..128, 1..8),
    ) {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("rt");

        rt.block_on(async {
            let mut wire = Vec::new();
            write_frame(&mut wire, &payload).await.expect("write_frame");

            let mut reader = ChunkedReader::new(wire, chunk_sizes);
            let read_back = read_frame(&mut reader).await.expect("read_frame");
            prop_assert_eq!(read_back, payload);
            Ok(())
        })?;
    }

    #[test]
    fn prop_truncated_frames_clean_error(
        payload in prop::collection::vec(any::<u8>(), 1..=1024),
        cut_percent in 0usize..100,
    ) {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("rt");

        rt.block_on(async {
            let mut wire = Vec::new();
            write_frame(&mut wire, &payload).await.expect("write_frame");

            let total_len = wire.len();
            let cut_len = (total_len * cut_percent) / 100;
            // Ensure cut is strictly less than total wire length
            let cut_len = std::cmp::min(cut_len, total_len.saturating_sub(1));

            let mut reader = Cursor::new(&wire[..cut_len]);
            let res = read_frame(&mut reader).await;
            prop_assert!(
                res.is_err(),
                "Truncated frame unexpectedly succeeded: {:?}",
                res
            );
            Ok(())
        })?;
    }

    #[test]
    fn prop_oversized_frame_length_rejected_without_allocation(
        oversized_len in (MAX_CONTROL_MESSAGE_SIZE as u32 + 1)..=u32::MAX,
    ) {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("rt");

        rt.block_on(async {
            let len_bytes = oversized_len.to_be_bytes();
            // Provide only the 4-byte length prefix (no multi-gigabyte payload in memory)
            let mut reader = Cursor::new(len_bytes.to_vec());
            let res = read_frame(&mut reader).await;

            match res {
                Err(ProtocolError::OversizedMessage { actual, max }) => {
                    prop_assert_eq!(actual, oversized_len as usize);
                    prop_assert_eq!(max, MAX_CONTROL_MESSAGE_SIZE);
                }
                other => {
                    panic!("Expected OversizedMessage, got {:?}", other);
                }
            }
            Ok(())
        })?;
    }

    #[test]
    fn prop_zero_length_frame_rejected(
        _dummy in 0u8..10,
    ) {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("rt");

        rt.block_on(async {
            let len_bytes = 0u32.to_be_bytes();
            let mut reader = Cursor::new(len_bytes.to_vec());
            let res = read_frame(&mut reader).await;

            match res {
                Err(ProtocolError::InvalidFrame(_)) => {}
                other => {
                    panic!("Expected InvalidFrame for zero length, got {:?}", other);
                }
            }
            Ok::<(), TestCaseError>(())
        })?;
    }

    #[test]
    fn prop_consecutive_frames_stream(
        payloads in prop::collection::vec(prop::collection::vec(any::<u8>(), 1..=512), 2..=5),
    ) {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("rt");

        rt.block_on(async {
            let mut wire = Vec::new();
            for p in &payloads {
                write_frame(&mut wire, p).await.expect("write_frame");
            }

            let mut reader = Cursor::new(wire);
            for p in &payloads {
                let frame = read_frame(&mut reader).await.expect("read_frame");
                prop_assert_eq!(&frame, p);
            }
            Ok(())
        })?;
    }

    #[test]
    fn prop_arbitrary_bytes_into_read_frame_never_panics(
        random_bytes in prop::collection::vec(any::<u8>(), 0..1024),
    ) {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("rt");

        rt.block_on(async {
            let mut reader = Cursor::new(random_bytes);
            let _ = read_frame(&mut reader).await;
            Ok::<(), TestCaseError>(())
        })?;
    }
}
