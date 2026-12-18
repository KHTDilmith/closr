use crate::error::FileError;
use crate::file_io::rename::finalize_part_file;
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use uuid::Uuid;

pub struct PartFileWriter {
    dest_dir: PathBuf,
    sanitized_name: String,
    part_path: PathBuf,
    file: Option<tokio::fs::File>,
    hasher: Sha256,
    bytes_written: u64,
}

impl PartFileWriter {
    pub async fn create(
        dest_dir: &Path,
        sanitized_name: &str,
        transfer_id: Uuid,
    ) -> Result<Self, FileError> {
        tokio::fs::create_dir_all(dest_dir).await?;

        let part_filename = format!("{}.{}.part", sanitized_name, transfer_id);
        let part_path = dest_dir.join(&part_filename);

        let file = tokio::fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .open(&part_path)
            .await?;

        Ok(Self {
            dest_dir: dest_dir.to_path_buf(),
            sanitized_name: sanitized_name.to_string(),
            part_path,
            file: Some(file),
            hasher: Sha256::new(),
            bytes_written: 0,
        })
    }

    pub async fn write_chunk(&mut self, chunk: &[u8]) -> Result<(), FileError> {
        if let Some(file) = &mut self.file {
            use tokio::io::AsyncWriteExt;
            file.write_all(chunk).await?;
            self.hasher.update(chunk);
            self.bytes_written += chunk.len() as u64;
            Ok(())
        } else {
            Err(FileError::Io(std::io::Error::other(
                "Part file already closed",
            )))
        }
    }

    pub fn current_hash(&self) -> String {
        let hasher_clone = self.hasher.clone();
        let result = hasher_clone.finalize();
        let mut hex = String::with_capacity(64);
        for byte in result {
            use std::fmt::Write;
            let _ = write!(&mut hex, "{:02x}", byte);
        }
        hex
    }

    pub async fn finalize(mut self, expected_hash: &str) -> Result<PathBuf, FileError> {
        let t_hash_start = std::time::Instant::now();
        let actual_hash = self.current_hash();
        let expected_lower = expected_hash.trim().to_ascii_lowercase();
        if !crate::crypto::constant_time_eq(actual_hash.as_bytes(), expected_lower.as_bytes()) {
            // Hash mismatch: abort and delete .part
            self.abort().await?;
            return Err(FileError::HashMismatch {
                expected: expected_hash.to_string(),
                actual: actual_hash,
            });
        }
        let hash_ms = t_hash_start.elapsed().as_secs_f64() * 1000.0;

        // Flush and close file before renaming
        let t_fsync1_start = std::time::Instant::now();
        if let Some(mut file) = self.file.take() {
            use tokio::io::AsyncWriteExt;
            file.flush().await?;
            file.sync_all().await?;
            drop(file);
        }
        let fsync1_ms = t_fsync1_start.elapsed().as_secs_f64() * 1000.0;
        println!(
            "[DISK_PART_FLUSH_FSYNC] hash_ms: {:.3}, fsync1_ms: {:.3}",
            hash_ms, fsync1_ms
        );

        // Atomically rename using create_new collision handling
        finalize_part_file(&self.part_path, &self.dest_dir, &self.sanitized_name).await
    }

    pub async fn abort(&mut self) -> Result<(), FileError> {
        if let Some(file) = self.file.take() {
            drop(file);
        }
        if self.part_path.exists() {
            let _ = tokio::fs::remove_file(&self.part_path).await;
        }
        Ok(())
    }
}

impl Drop for PartFileWriter {
    fn drop(&mut self) {
        if self.file.is_some() && self.part_path.exists() {
            // Ensure no leftover partial files
            let _ = std::fs::remove_file(&self.part_path);
        }
    }
}
