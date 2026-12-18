//! Tamper-evident, hash-chained audit log for Team / Enterprise deployments.
//!
//! Every event is one JSON line. Each record commits to the previous record's hash
//! (`hash = SHA-256(prev_hash || canonical_body_json)`), so editing, deleting or re-ordering any
//! entry in the middle of the file breaks verification at a precise line number.
//!
//! Note: a chain alone cannot detect *truncation of the newest entries*. Administrators should
//! periodically store `AuditReport::head_hash` / `head_seq` off-box and pass them to
//! [`verify_with_anchor`].
//!
//! Personal users never create an audit log: it is opt-in and only written when the caller opens one.

use crate::error::BesideError;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::io::{BufRead, Write};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

pub const GENESIS_HASH: &str = "0000000000000000000000000000000000000000000000000000000000000000";
const MAX_FIELD_CHARS: usize = 512;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AuditBody {
    pub seq: u64,
    pub ts: u64,
    pub kind: String,
    pub peer_fingerprint: Option<String>,
    pub peer_name: Option<String>,
    pub detail: String,
    pub outcome: String,
    pub prev_hash: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AuditRecord {
    #[serde(flatten)]
    pub body: AuditBody,
    pub hash: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AuditReport {
    pub entries: u64,
    pub head_seq: u64,
    pub head_hash: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AuditTamper {
    pub line: usize,
    pub reason: String,
}

impl std::fmt::Display for AuditTamper {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "audit log integrity failure at line {}: {}", self.line, self.reason)
    }
}

fn clip(s: &str) -> String {
    s.chars()
        .filter(|c| !c.is_control())
        .take(MAX_FIELD_CHARS)
        .collect()
}

fn compute_hash(body: &AuditBody) -> String {
    let json = serde_json::to_vec(body).unwrap_or_default();
    let mut h = Sha256::new();
    h.update(body.prev_hash.as_bytes());
    h.update(&json);
    crate::identity::license::encode_hex(&h.finalize())
}

/// Verifies the whole chain. Returns the head so callers can anchor it externally.
pub fn verify(path: &Path) -> Result<AuditReport, AuditTamper> {
    let file = match std::fs::File::open(path) {
        Ok(f) => f,
        Err(_) => {
            return Ok(AuditReport { entries: 0, head_seq: 0, head_hash: GENESIS_HASH.into() });
        }
    };
    let mut prev = GENESIS_HASH.to_string();
    let mut expected_seq = 1u64;
    for (idx, line) in std::io::BufReader::new(file).lines().enumerate() {
        let line_no = idx + 1;
        let line = line.map_err(|e| AuditTamper { line: line_no, reason: format!("unreadable: {}", e) })?;
        if line.trim().is_empty() {
            return Err(AuditTamper { line: line_no, reason: "blank line inside chain".into() });
        }
        let rec: AuditRecord = serde_json::from_str(&line)
            .map_err(|e| AuditTamper { line: line_no, reason: format!("malformed record: {}", e) })?;
        if rec.body.seq != expected_seq {
            return Err(AuditTamper {
                line: line_no,
                reason: format!("sequence gap: expected {}, found {}", expected_seq, rec.body.seq),
            });
        }
        if rec.body.prev_hash != prev {
            return Err(AuditTamper { line: line_no, reason: "previous-hash link broken".into() });
        }
        if compute_hash(&rec.body) != rec.hash {
            return Err(AuditTamper { line: line_no, reason: "record contents were modified".into() });
        }
        prev = rec.hash;
        expected_seq += 1;
    }
    Ok(AuditReport { entries: expected_seq - 1, head_seq: expected_seq - 1, head_hash: prev })
}

/// Like [`verify`], but additionally proves the log has not been truncated below an anchored head.
pub fn verify_with_anchor(path: &Path, anchor_seq: u64, anchor_hash: &str) -> Result<AuditReport, AuditTamper> {
    let report = verify(path)?;
    if report.head_seq < anchor_seq {
        return Err(AuditTamper {
            line: report.head_seq as usize,
            reason: "log is shorter than the anchored head (truncated)".into(),
        });
    }
    if anchor_seq == 0 {
        return Ok(report);
    }
    let file = std::fs::File::open(path)
        .map_err(|e| AuditTamper { line: 0, reason: format!("cannot open: {}", e) })?;
    for (idx, line) in std::io::BufReader::new(file).lines().enumerate() {
        if (idx as u64) + 1 == anchor_seq {
            let rec: AuditRecord = serde_json::from_str(&line.unwrap_or_default())
                .map_err(|_| AuditTamper { line: idx + 1, reason: "anchor record unreadable".into() })?;
            if !rec.hash.eq_ignore_ascii_case(anchor_hash) {
                return Err(AuditTamper { line: idx + 1, reason: "anchored record hash differs".into() });
            }
            return Ok(report);
        }
    }
    Err(AuditTamper { line: 0, reason: "anchor not found".into() })
}

pub struct AuditLog {
    path: PathBuf,
    state: Mutex<(u64, String)>,
}

impl AuditLog {
    /// Opens (creating if needed) the log. Refuses to open a log whose chain is already broken, so a
    /// tampered file can never be silently "continued".
    pub fn open(path: &Path) -> Result<Self, BesideError> {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let report = verify(path).map_err(|t| BesideError::Transfer(t.to_string()))?;
        Ok(Self { path: path.to_path_buf(), state: Mutex::new((report.head_seq, report.head_hash)) })
    }

    pub fn append(
        &self,
        kind: &str,
        peer_fingerprint: Option<&str>,
        peer_name: Option<&str>,
        detail: &str,
        outcome: &str,
    ) -> Result<AuditRecord, BesideError> {
        let mut st = self.state.lock().unwrap_or_else(|e| e.into_inner());
        let body = AuditBody {
            seq: st.0 + 1,
            ts: crate::policy::now_unix_secs(),
            kind: clip(kind),
            peer_fingerprint: peer_fingerprint.map(clip),
            peer_name: peer_name.map(clip),
            detail: clip(detail),
            outcome: clip(outcome),
            prev_hash: st.1.clone(),
        };
        let hash = compute_hash(&body);
        let rec = AuditRecord { body, hash };
        let mut line = serde_json::to_string(&rec)
            .map_err(|e| BesideError::Transfer(format!("audit serialization: {}", e)))?;
        line.push('\n');
        let mut f = std::fs::OpenOptions::new().create(true).append(true).open(&self.path)?;
        f.write_all(line.as_bytes())?;
        f.sync_data()?;
        *st = (rec.body.seq, rec.hash.clone());
        Ok(rec)
    }

    pub fn head(&self) -> (u64, String) {
        self.state.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }
}

fn csv_cell(s: &str) -> String {
    // Neutralise spreadsheet formula injection (=, +, -, @, TAB, CR) in attacker-controlled text.
    let guarded = match s.chars().next() {
        Some('=') | Some('+') | Some('-') | Some('@') | Some('\t') | Some('\r') => format!("'{}", s),
        _ => s.to_string(),
    };
    format!("\"{}\"", guarded.replace('"', "\"\""))
}

/// Exports a *verified* log as CSV (refuses to export a tampered log).
pub fn export_csv(path: &Path) -> Result<String, BesideError> {
    verify(path).map_err(|t| BesideError::Transfer(t.to_string()))?;
    let mut out = String::from("seq,timestamp_unix,kind,peer_fingerprint,peer_name,detail,outcome,hash\n");
    if let Ok(file) = std::fs::File::open(path) {
        for line in std::io::BufReader::new(file).lines() {
            let rec: AuditRecord = serde_json::from_str(&line?)
                .map_err(|e| BesideError::Transfer(format!("audit parse: {}", e)))?;
            let b = &rec.body;
            out.push_str(&format!(
                "{},{},{},{},{},{},{},{}\n",
                b.seq,
                b.ts,
                csv_cell(&b.kind),
                csv_cell(b.peer_fingerprint.as_deref().unwrap_or("")),
                csv_cell(b.peer_name.as_deref().unwrap_or("")),
                csv_cell(&b.detail),
                csv_cell(&b.outcome),
                rec.hash
            ));
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    fn sample(log: &AuditLog, n: usize) {
        for i in 0..n {
            log.append("file_received", Some("ab12"), Some("Alice's PC"), &format!("report{}.pdf", i), "accepted")
                .unwrap();
        }
    }

    #[test]
    fn chain_verifies_and_survives_reopen() {
        let dir = tempdir().unwrap();
        let p = dir.path().join("audit.jsonl");
        let log = AuditLog::open(&p).unwrap();
        sample(&log, 5);
        let r = verify(&p).unwrap();
        assert_eq!((r.entries, r.head_seq), (5, 5));
        drop(log);
        let log2 = AuditLog::open(&p).unwrap();
        log2.append("transfer_denied", None, None, "policy", "denied").unwrap();
        assert_eq!(verify(&p).unwrap().entries, 6);
    }

    #[test]
    fn modification_deletion_and_reorder_are_detected() {
        let dir = tempdir().unwrap();
        let p = dir.path().join("audit.jsonl");
        let log = AuditLog::open(&p).unwrap();
        sample(&log, 4);
        let original = std::fs::read_to_string(&p).unwrap();
        let lines: Vec<&str> = original.lines().collect();

        // modify entry 2
        std::fs::write(&p, original.replace("report1.pdf", "report9.pdf")).unwrap();
        assert_eq!(verify(&p).unwrap_err().line, 2);

        // delete entry 2
        let deleted = [lines[0], lines[2], lines[3]].join("\n") + "\n";
        std::fs::write(&p, deleted).unwrap();
        assert_eq!(verify(&p).unwrap_err().line, 2);

        // reorder
        let reordered = [lines[0], lines[2], lines[1], lines[3]].join("\n") + "\n";
        std::fs::write(&p, reordered).unwrap();
        assert!(verify(&p).is_err());

        // a tampered log must not be silently continued
        assert!(AuditLog::open(&p).is_err());
    }

    #[test]
    fn truncation_detected_with_anchor() {
        let dir = tempdir().unwrap();
        let p = dir.path().join("audit.jsonl");
        let log = AuditLog::open(&p).unwrap();
        sample(&log, 5);
        let (seq, hash) = log.head();
        assert!(verify_with_anchor(&p, seq, &hash).is_ok());
        let text = std::fs::read_to_string(&p).unwrap();
        let truncated: String = text.lines().take(3).map(|l| format!("{}\n", l)).collect();
        std::fs::write(&p, truncated).unwrap();
        assert!(verify(&p).is_ok(), "plain chain cannot see tail truncation");
        assert!(verify_with_anchor(&p, seq, &hash).is_err());
    }

    #[test]
    fn csv_export_neutralises_formula_injection_and_quotes() {
        let dir = tempdir().unwrap();
        let p = dir.path().join("audit.jsonl");
        let log = AuditLog::open(&p).unwrap();
        log.append("file_received", None, Some("=HYPERLINK(\"http://evil\")"), "a,b\nc", "accepted").unwrap();
        let csv = export_csv(&p).unwrap();
        assert!(csv.contains("\"'=HYPERLINK(\"\"http://evil\"\")\""));
        assert_eq!(csv.lines().count(), 2, "newline in detail must not create a fake row");
    }

    #[test]
    fn concurrent_appends_keep_chain_valid() {
        let dir = tempdir().unwrap();
        let p = dir.path().join("audit.jsonl");
        let log = std::sync::Arc::new(AuditLog::open(&p).unwrap());
        let hs: Vec<_> = (0..8)
            .map(|t| {
                let l = log.clone();
                std::thread::spawn(move || {
                    for i in 0..10 {
                        l.append("evt", None, None, &format!("{}-{}", t, i), "ok").unwrap();
                    }
                })
            })
            .collect();
        for h in hs {
            h.join().unwrap();
        }
        assert_eq!(verify(&p).unwrap().entries, 80);
    }
}
