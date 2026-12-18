use ring::aead::{
    Aad, Algorithm, BoundKey, Nonce, NonceSequence, OpeningKey, SealingKey, UnboundKey,
    AES_128_GCM, AES_256_GCM, CHACHA20_POLY1305,
};
use ring::error::Unspecified;
use std::time::Instant;

struct CounterNonceSequence(u64);

impl NonceSequence for CounterNonceSequence {
    fn advance(&mut self) -> Result<Nonce, Unspecified> {
        let mut nonce_bytes = [0u8; 12];
        let bytes = self.0.to_be_bytes();
        nonce_bytes[4..12].copy_from_slice(&bytes);
        self.0 += 1;
        Nonce::try_assume_unique_for_key(&nonce_bytes)
    }
}

fn bench_algorithm(
    name: &str,
    algorithm: &'static Algorithm,
    total_bytes: usize,
    chunk_size: usize,
    iterations: usize,
) {
    println!(
        "=== Benchmark: {} (Total: {} MB, Chunk: {} KB, Iterations: {}) ===",
        name,
        total_bytes / 1024 / 1024,
        chunk_size / 1024,
        iterations
    );

    let key_bytes = vec![0x42u8; algorithm.key_len()];
    let data = vec![0x37u8; chunk_size];
    let num_chunks = total_bytes / chunk_size;

    let mut enc_durations = Vec::new();
    let mut dec_durations = Vec::new();

    for it in 0..iterations {
        // --- Encryption Benchmark ---
        let unbound_key = UnboundKey::new(algorithm, &key_bytes).unwrap();
        let mut sealing_key = SealingKey::new(unbound_key, CounterNonceSequence(0));
        let _tag_len = algorithm.tag_len();

        let mut encrypted_chunks = Vec::with_capacity(num_chunks);
        let start_enc = Instant::now();
        for _ in 0..num_chunks {
            let mut in_out = data.clone();
            sealing_key
                .seal_in_place_append_tag(Aad::empty(), &mut in_out)
                .unwrap();
            encrypted_chunks.push(in_out);
        }
        let enc_elapsed = start_enc.elapsed();
        enc_durations.push(enc_elapsed);

        // --- Decryption Benchmark ---
        let unbound_key_dec = UnboundKey::new(algorithm, &key_bytes).unwrap();
        let mut opening_key = OpeningKey::new(unbound_key_dec, CounterNonceSequence(0));

        let start_dec = Instant::now();
        for mut chunk in encrypted_chunks {
            opening_key.open_in_place(Aad::empty(), &mut chunk).unwrap();
        }
        let dec_elapsed = start_dec.elapsed();
        dec_durations.push(dec_elapsed);

        let enc_ms = enc_elapsed.as_secs_f64() * 1000.0;
        let enc_mbs = (total_bytes as f64 / 1_048_576.0) / enc_elapsed.as_secs_f64();
        println!(
            "  Run {:2}: Encrypt: {:6.2} ms ({:7.2} MB/s) | Decrypt: {:6.2} ms",
            it + 1,
            enc_ms,
            enc_mbs,
            dec_elapsed.as_secs_f64() * 1000.0
        );
    }

    let mut enc_ms_list: Vec<f64> = enc_durations
        .iter()
        .map(|d| d.as_secs_f64() * 1000.0)
        .collect();
    enc_ms_list.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let median_ms = enc_ms_list[iterations / 2];
    let mean_ms: f64 = enc_ms_list.iter().sum::<f64>() / iterations as f64;
    let median_mbs = (total_bytes as f64 / 1_048_576.0) / (median_ms / 1000.0);

    println!("---------------------------------------------------------------");
    println!("  Summary {}: Median Encrypt: {:.2} ms | Median Throughput: {:.2} MB/s | Mean: {:.2} ms (Min: {:.2} ms, Max: {:.2} ms)\n",
        name, median_ms, median_mbs, mean_ms, enc_ms_list[0], enc_ms_list[iterations - 1]);
}

fn main() {
    println!("===============================================================");
    println!("ON-DEVICE HARDWARE CRYPTO BENCHMARK: RING 0.17 (AEAD CIPHERS)");
    println!("===============================================================\n");

    let total_bytes = 10 * 1024 * 1024; // 10 MB
    let chunk_size = 64 * 1024; // 64 KB
    let iterations = 10;

    bench_algorithm(
        "AES-256-GCM (TLS_AES_256_GCM_SHA384)",
        &AES_256_GCM,
        total_bytes,
        chunk_size,
        iterations,
    );
    bench_algorithm(
        "AES-128-GCM (TLS_AES_128_GCM_SHA256)",
        &AES_128_GCM,
        total_bytes,
        chunk_size,
        iterations,
    );
    bench_algorithm(
        "ChaCha20-Poly1305 (TLS_CHACHA20_POLY1305_SHA256)",
        &CHACHA20_POLY1305,
        total_bytes,
        chunk_size,
        iterations,
    );
}
