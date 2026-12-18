//! **Smart Inbox** - optional, personal auto-organisation of received files.
//!
//! Disabled by default (zero bloat). When enabled via `smart_inbox.json` in the config directory,
//! files that finished downloading are moved into tidy sub-folders:
//!
//! ```text
//! Downloads/Closr/<Peer name>/<Images|Videos|Documents|...>/<YYYY-MM>/photo.jpg
//! ```
//!
//! Each level (peer / type / month) is independently switchable and users can define their own
//! extension -> folder rules. All folder names pass through the same sanitizer as incoming file names,
//! so a hostile peer name such as `..\..\Windows` can never escape the inbox.

use crate::error::BesideError;
use crate::file_io::rename::finalize_part_file;
use crate::file_io::sanitize::sanitize_filename;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CustomRule {
    pub folder: String,
    pub extensions: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields, default)]
pub struct SmartInboxConfig {
    pub enabled: bool,
    pub by_peer: bool,
    pub by_type: bool,
    pub by_month: bool,
    pub custom_rules: Vec<CustomRule>,
}

impl Default for SmartInboxConfig {
    fn default() -> Self {
        Self { enabled: false, by_peer: false, by_type: true, by_month: false, custom_rules: Vec::new() }
    }
}

const BUILTIN: &[(&str, &[&str])] = &[
    ("Images", &["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "svg", "tiff", "raw", "dng"]),
    ("Videos", &["mp4", "mkv", "mov", "avi", "webm", "m4v", "3gp"]),
    ("Audio", &["mp3", "wav", "flac", "m4a", "aac", "ogg", "opus"]),
    ("Documents", &["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "rtf", "odt", "csv", "epub"]),
    ("Archives", &["zip", "rar", "7z", "tar", "gz", "bz2", "xz", "zst"]),
    ("Code", &["rs", "py", "js", "ts", "java", "kt", "dart", "c", "cpp", "h", "go", "json", "yaml", "yml", "toml", "html", "css", "sh"]),
    ("Installers", &["exe", "msi", "apk", "dmg", "deb", "rpm", "appx"]),
];

fn extension_of(name: &str) -> String {
    match name.rfind('.') {
        Some(i) if i > 0 && i + 1 < name.len() => name[i + 1..].to_ascii_lowercase(),
        _ => String::new(),
    }
}

/// Converts Unix seconds to `(year, month)` (proleptic Gregorian, UTC).
pub fn year_month(unix_secs: u64) -> (i64, u32) {
    let days = (unix_secs / 86_400) as i64;
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let month = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    let year = yoe + era * 400 + if month <= 2 { 1 } else { 0 };
    (year, month)
}

impl SmartInboxConfig {
    pub fn load(config_dir: &Path) -> Self {
        std::fs::read_to_string(config_dir.join("smart_inbox.json"))
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default()
    }

    /// Category folder for `file_name` ("Other" when nothing matches).
    pub fn category_for(&self, file_name: &str) -> String {
        let ext = extension_of(file_name);
        for rule in &self.custom_rules {
            if rule.extensions.iter().any(|e| e.trim().trim_start_matches('.').eq_ignore_ascii_case(&ext)) {
                if let Ok(safe) = sanitize_filename(&rule.folder) {
                    return safe;
                }
            }
        }
        BUILTIN
            .iter()
            .find(|(_, exts)| exts.contains(&ext.as_str()))
            .map(|(c, _)| c.to_string())
            .unwrap_or_else(|| "Other".to_string())
    }

    /// Where a received file should live (pure function; does not touch the disk).
    pub fn destination_dir(&self, base: &Path, file_name: &str, peer_name: &str, unix_secs: u64) -> PathBuf {
        if !self.enabled {
            return base.to_path_buf();
        }
        let mut dir = base.to_path_buf();
        if self.by_peer {
            let peer = sanitize_filename(peer_name.trim()).unwrap_or_else(|_| "Unknown device".into());
            dir.push(peer);
        }
        if self.by_type {
            dir.push(self.category_for(file_name));
        }
        if self.by_month {
            let (y, m) = year_month(unix_secs);
            dir.push(format!("{:04}-{:02}", y, m));
        }
        dir
    }

    /// Moves a completed download into its Smart Inbox folder (never overwrites; collisions get
    /// ` (1)`, ` (2)` ...). Returns the final path. A no-op returning `saved_path` when disabled.
    pub async fn organize(
        &self,
        base: &Path,
        saved_path: &Path,
        peer_name: &str,
        unix_secs: u64,
    ) -> Result<PathBuf, BesideError> {
        if !self.enabled {
            return Ok(saved_path.to_path_buf());
        }
        let name = saved_path
            .file_name()
            .and_then(|n| n.to_str())
            .ok_or_else(|| BesideError::Transfer("saved file has no valid UTF-8 name".into()))?
            .to_string();
        let target_dir = self.destination_dir(base, &name, peer_name, unix_secs);
        if target_dir == saved_path.parent().unwrap_or(base) {
            return Ok(saved_path.to_path_buf());
        }
        Ok(finalize_part_file(saved_path, &target_dir, &name).await?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    fn on() -> SmartInboxConfig {
        SmartInboxConfig { enabled: true, by_peer: true, by_type: true, by_month: true, custom_rules: vec![] }
    }

    #[test]
    fn disabled_by_default_changes_nothing() {
        let cfg = SmartInboxConfig::default();
        let base = Path::new("/dl");
        assert_eq!(cfg.destination_dir(base, "a.jpg", "Phone", 0), base);
    }

    #[test]
    fn categorises_builtin_custom_and_unknown() {
        let mut cfg = on();
        cfg.custom_rules.push(CustomRule { folder: "Invoices".into(), extensions: vec![".PDF".into()] });
        assert_eq!(cfg.category_for("scan.pdf"), "Invoices"); // custom beats built-in
        assert_eq!(cfg.category_for("Photo.JPG"), "Images");
        assert_eq!(cfg.category_for("noext"), "Other");
        assert_eq!(cfg.category_for(".hidden"), "Other");
    }

    #[test]
    fn hostile_peer_name_cannot_escape_inbox() {
        let cfg = on();
        let d = cfg.destination_dir(Path::new("/dl"), "a.png", "../../Windows", 0);
        assert!(d.starts_with("/dl"), "{:?}", d);
        assert!(!d.components().any(|c| c.as_os_str() == ".."));
        let d = cfg.destination_dir(Path::new("/dl"), "a.png", "..\\..\\x", 0);
        assert!(d.starts_with("/dl") && !d.to_string_lossy().contains(".."));
    }

    #[test]
    fn year_month_known_dates() {
        assert_eq!(year_month(0), (1970, 1));
        assert_eq!(year_month(951_782_400), (2000, 2)); // 2000-02-29
        assert_eq!(year_month(1_709_251_200), (2024, 3)); // 2024-03-01
        assert_eq!(year_month(1_709_164_799), (2024, 2));
    }

    #[tokio::test]
    async fn organize_moves_and_never_overwrites() {
        let dir = tempdir().unwrap();
        let base = dir.path();
        let cfg = SmartInboxConfig { enabled: true, by_peer: true, by_type: true, by_month: false, custom_rules: vec![] };

        let f1 = base.join("pic.jpg");
        std::fs::write(&f1, b"one").unwrap();
        let out1 = cfg.organize(base, &f1, "Pixel 8", 0).await.unwrap();
        assert_eq!(out1, base.join("Pixel 8").join("Images").join("pic.jpg"));
        assert!(!f1.exists());

        let f2 = base.join("pic.jpg");
        std::fs::write(&f2, b"two").unwrap();
        let out2 = cfg.organize(base, &f2, "Pixel 8", 0).await.unwrap();
        assert_eq!(out2.file_name().unwrap(), "pic (1).jpg");
        assert_eq!(std::fs::read(&out1).unwrap(), b"one");
    }

    #[test]
    fn config_roundtrip_and_bad_json_falls_back_to_disabled() {
        let dir = tempdir().unwrap();
        assert!(!SmartInboxConfig::load(dir.path()).enabled);
        std::fs::write(dir.path().join("smart_inbox.json"), r#"{"enabled":true,"by_peer":true}"#).unwrap();
        let c = SmartInboxConfig::load(dir.path());
        assert!(c.enabled && c.by_peer && c.by_type);
        std::fs::write(dir.path().join("smart_inbox.json"), "garbage").unwrap();
        assert!(!SmartInboxConfig::load(dir.path()).enabled);
    }
}
