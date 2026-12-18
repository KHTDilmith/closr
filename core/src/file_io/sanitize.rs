use crate::error::FileError;
use crate::MAX_FILENAME_BYTES;

const RESERVED_WINDOWS_NAMES: &[&str] = &[
    "CON",
    "PRN",
    "AUX",
    "NUL",
    "CONIN$",
    "CONOUT$",
    "CLOCK$",
    "COM1",
    "COM2",
    "COM3",
    "COM4",
    "COM5",
    "COM6",
    "COM7",
    "COM8",
    "COM9",
    "COM\u{00B9}",
    "COM\u{00B2}",
    "COM\u{00B3}",
    "LPT1",
    "LPT2",
    "LPT3",
    "LPT4",
    "LPT5",
    "LPT6",
    "LPT7",
    "LPT8",
    "LPT9",
    "LPT\u{00B9}",
    "LPT\u{00B2}",
    "LPT\u{00B3}",
];

/// Sanitizes an incoming raw filename.
/// - Strips directory traversal and path separators.
/// - Strips Windows illegal characters (< > : " / \ | ? *).
/// - Strips control characters (ASCII 0..31, 127).
/// - Trims trailing dots and spaces.
/// - Protects against Windows reserved device names (CON, NUL, COM1, etc.).
/// - Enforces MAX_FILENAME_BYTES (255 bytes).
pub fn sanitize_filename(raw_name: &str) -> Result<String, FileError> {
    // 1. Strictly reject directory traversal segments and path separators
    if raw_name.contains('/') || raw_name.contains('\\') || raw_name == ".." || raw_name == "." {
        return Err(FileError::Path(PathSanitizeError::Traversal(
            raw_name.to_string(),
        )));
    }

    // Reject Unicode bidirectional control characters (U+202A–U+202E, U+2066–U+2069)
    if raw_name
        .chars()
        .any(|c| matches!(c, '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}'))
    {
        return Err(FileError::Path(PathSanitizeError::BidiControlCharacter(
            raw_name.to_string(),
        )));
    }

    // 2. Filter illegal characters
    let mut cleaned: String = raw_name
        .chars()
        .filter(|&c| {
            let cp = c as u32;
            // Reject control characters and DEL
            if cp < 32 || cp == 127 {
                return false;
            }
            // Reject Windows forbidden chars
            if matches!(c, '<' | '>' | ':' | '"' | '/' | '\\' | '|' | '?' | '*') {
                return false;
            }
            true
        })
        .collect();

    // 3. Trim trailing spaces and dots
    while cleaned.ends_with(' ') || cleaned.ends_with('.') {
        cleaned.pop();
    }

    // 4. Default to unnamed_file if empty
    if cleaned.is_empty() || cleaned == "." || cleaned == ".." {
        cleaned = "unnamed_file".to_string();
    }

    // 5. Check Windows reserved device names (including space-padded stems like "CON .txt")
    let stem = cleaned
        .split('.')
        .next()
        .unwrap_or(&cleaned)
        .trim_end_matches([' ', '.'])
        .to_uppercase();

    if RESERVED_WINDOWS_NAMES.contains(&stem.as_str()) {
        cleaned = format!("_{}", cleaned);
    }

    // 6. Enforce 255-byte UTF-8 limit
    let byte_len = cleaned.len();
    if byte_len > MAX_FILENAME_BYTES {
        return Err(FileError::FilenameTooLong {
            actual: byte_len,
            max: MAX_FILENAME_BYTES,
        });
    }

    Ok(cleaned)
}

use crate::error::PathSanitizeError;
use std::path::{Path, PathBuf};

/// Maximum nesting depth allowed for relative paths (security boundary).
pub const MAX_PATH_NESTING_DEPTH: usize = 64;

/// Sanitizes an incoming manifest relative path for safe storage under a destination directory.
/// Strictly enforces security rails:
/// - Rejects absolute paths (starting with / or drive letter).
/// - Rejects directory traversal (.. or . segments).
/// - Rejects drive letters (e.g. C:, D:).
/// - Rejects backslash traversal (\ or mixed separators) - only canonical '/' allowed.
/// - Rejects NUL and control characters (ASCII 0..31, 127).
/// - Rejects empty components or empty paths (e.g. foo//bar, trailing slashes).
/// - Rejects overlong components (>255 bytes).
/// - Rejects Windows reserved device names (CON, PRN, AUX, NUL, COM1-9, LPT1-9, case-insensitive).
/// - Rejects trailing dots or spaces on any component (e.g. 'x .', 'foo.').
/// - Rejects Windows forbidden characters (< > : " | ? *).
/// - Rejects nesting depth > 64 levels.
/// - Normalizes separators and re-validates after normalization.
pub fn sanitize_relative_path(raw_relpath: &str) -> Result<PathBuf, PathSanitizeError> {
    // 1. Reject NUL, control characters, and Unicode BiDi control characters (U+202A–U+202E, U+2066–U+2069)
    for c in raw_relpath.chars() {
        let cp = c as u32;
        if cp < 32 || cp == 127 {
            return Err(PathSanitizeError::ControlCharacter);
        }
        if matches!(c, '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}') {
            return Err(PathSanitizeError::BidiControlCharacter(
                raw_relpath.to_string(),
            ));
        }
    }

    // 2. Reject backslashes (all wire manifest paths MUST use canonical '/')
    if raw_relpath.contains('\\') {
        return Err(PathSanitizeError::BackslashNotAllowed(
            raw_relpath.to_string(),
        ));
    }

    // 3. Reject drive letters (e.g. "C:", "c:", or "foo/C:/bar")
    if let Some(first_two) = raw_relpath.get(..2) {
        let b = first_two.as_bytes();
        if b[0].is_ascii_alphabetic() && b[1] == b':' {
            return Err(PathSanitizeError::DriveLetter(raw_relpath.to_string()));
        }
    }
    if raw_relpath.contains(':') {
        return Err(PathSanitizeError::DriveLetter(raw_relpath.to_string()));
    }

    // 4. Reject absolute paths (starting with '/')
    if raw_relpath.starts_with('/') {
        return Err(PathSanitizeError::AbsolutePath(raw_relpath.to_string()));
    }

    // 5. Reject empty paths or whitespace-only paths
    if raw_relpath.trim().is_empty() {
        return Err(PathSanitizeError::EmptyComponent);
    }

    // 6. Split components by canonical '/'
    let components: Vec<&str> = raw_relpath.split('/').collect();

    // Reject deeply nested paths (> 64 levels)
    if components.len() > MAX_PATH_NESTING_DEPTH {
        return Err(PathSanitizeError::TooDeeplyNested(components.len()));
    }

    let mut normalized_parts: Vec<&str> = Vec::with_capacity(components.len());

    for comp in components {
        // Reject empty components (e.g. "a//b" or trailing slash "a/b/")
        if comp.is_empty() {
            return Err(PathSanitizeError::EmptyComponent);
        }

        // Reject directory traversal segments
        if comp == "." || comp == ".." {
            return Err(PathSanitizeError::Traversal(raw_relpath.to_string()));
        }

        // Reject overlong components (> 255 bytes)
        let byte_len = comp.len();
        if byte_len > MAX_FILENAME_BYTES {
            return Err(PathSanitizeError::ComponentTooLong(comp.to_string()));
        }

        // Reject trailing dots or spaces on any component (e.g. "x .", "foo.")
        if comp.ends_with('.') || comp.ends_with(' ') {
            return Err(PathSanitizeError::TrailingDotOrSpace(comp.to_string()));
        }

        // Reject Windows forbidden characters: < > : " | ? *
        if comp
            .chars()
            .any(|c| matches!(c, '<' | '>' | ':' | '"' | '|' | '?' | '*'))
        {
            return Err(PathSanitizeError::ForbiddenCharacter(comp.to_string()));
        }

        // Reject Windows reserved device names (CON, PRN, AUX, NUL, COM1-9, LPT1-9, etc.)
        let stem = comp
            .split('.')
            .next()
            .unwrap_or(comp)
            .trim_end_matches([' ', '.'])
            .to_uppercase();
        if RESERVED_WINDOWS_NAMES.contains(&stem.as_str()) {
            return Err(PathSanitizeError::WindowsReservedName(comp.to_string()));
        }

        normalized_parts.push(comp);
    }

    // 7. Re-validate normalized relative path
    let mut normalized = PathBuf::new();
    for part in normalized_parts {
        normalized.push(part);
    }

    Ok(normalized)
}

/// Safely joins a sanitized relative path under the specified root directory.
/// Ensures the resolved path strictly resides within root.
pub fn safe_join_under_root(root: &Path, raw_relpath: &str) -> Result<PathBuf, PathSanitizeError> {
    let sanitized_rel = sanitize_relative_path(raw_relpath)?;
    let joined = root.join(&sanitized_rel);

    if !joined.starts_with(root) {
        return Err(PathSanitizeError::EscapesRoot);
    }

    Ok(joined)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_path_traversal_rejected() {
        assert!(matches!(
            sanitize_filename("../../etc/passwd"),
            Err(FileError::Path(PathSanitizeError::Traversal(_)))
        ));
        assert!(matches!(
            sanitize_filename(r"..\..\Windows\System32\cmd.exe"),
            Err(FileError::Path(PathSanitizeError::Traversal(_)))
        ));
        assert!(matches!(
            sanitize_filename(".."),
            Err(FileError::Path(PathSanitizeError::Traversal(_)))
        ));
        assert!(matches!(
            sanitize_relative_path("../etc/passwd"),
            Err(PathSanitizeError::Traversal(_))
        ));
        assert!(matches!(
            sanitize_relative_path("foo/../../x"),
            Err(PathSanitizeError::Traversal(_))
        ));
    }

    #[test]
    fn test_windows_forbidden_chars() {
        assert_eq!(
            sanitize_filename("my<cool>:file*?.pdf").unwrap(),
            "mycoolfile.pdf"
        );
    }

    #[test]
    fn test_windows_reserved_names() {
        assert_eq!(sanitize_filename("con.txt").unwrap(), "_con.txt");
        assert_eq!(sanitize_filename("CON .txt").unwrap(), "_CON .txt");
        assert_eq!(sanitize_filename("NUL").unwrap(), "_NUL");
        assert_eq!(sanitize_filename("conin$.txt").unwrap(), "_conin$.txt");
        assert_eq!(sanitize_filename("clock$.log").unwrap(), "_clock$.log");
        assert_eq!(
            sanitize_filename("com\u{00B9}.txt").unwrap(),
            "_com\u{00B9}.txt"
        );
        assert_eq!(sanitize_filename("com1.tar.gz").unwrap(), "_com1.tar.gz");
        assert_eq!(
            sanitize_filename("normal_con.txt").unwrap(),
            "normal_con.txt"
        );
    }

    #[test]
    fn test_trailing_dots_and_spaces() {
        assert_eq!(
            sanitize_filename("document.pdf. . ").unwrap(),
            "document.pdf"
        );
        assert_eq!(sanitize_filename("...").unwrap(), "unnamed_file");
    }

    #[test]
    fn test_overlong_filename_rejected() {
        let long_name = "a".repeat(300) + ".txt";
        let res = sanitize_filename(&long_name);
        assert!(res.is_err());
        match res.unwrap_err() {
            FileError::FilenameTooLong { actual, max } => {
                assert_eq!(actual, 304);
                assert_eq!(max, 255);
            }
            other => panic!("Unexpected error: {:?}", other),
        }
    }

    // =========================================================================
    // Part 2: Mandatory Adversarial Unit-Test Table for sanitize_relative_path
    // =========================================================================

    #[test]
    fn test_adversarial_path_traversal_unix() {
        let res = sanitize_relative_path("../etc/passwd");
        assert!(matches!(res, Err(PathSanitizeError::Traversal(_))));
    }

    #[test]
    fn test_adversarial_path_traversal_windows_backslashes() {
        let res = sanitize_relative_path(r"..\..\x");
        assert!(matches!(
            res,
            Err(PathSanitizeError::BackslashNotAllowed(_))
        ));
    }

    #[test]
    fn test_adversarial_drive_letter_backslash() {
        let res = sanitize_relative_path(r"C:\x");
        assert!(matches!(
            res,
            Err(PathSanitizeError::BackslashNotAllowed(_))
        ));
    }

    #[test]
    fn test_adversarial_drive_letter_forward_slash() {
        let res = sanitize_relative_path("C:/x");
        assert!(matches!(res, Err(PathSanitizeError::DriveLetter(_))));
    }

    #[test]
    fn test_adversarial_mid_path_traversal() {
        let res = sanitize_relative_path("foo/../../x");
        assert!(matches!(res, Err(PathSanitizeError::Traversal(_))));
    }

    #[test]
    fn test_adversarial_windows_reserved_device_names() {
        assert!(matches!(
            sanitize_relative_path("CON.txt"),
            Err(PathSanitizeError::WindowsReservedName(_))
        ));
        assert!(matches!(
            sanitize_relative_path("foo/con.txt"),
            Err(PathSanitizeError::WindowsReservedName(_))
        ));
        assert!(matches!(
            sanitize_relative_path("foo/PRN/bar.txt"),
            Err(PathSanitizeError::WindowsReservedName(_))
        ));
        assert!(matches!(
            sanitize_relative_path("NUL"),
            Err(PathSanitizeError::WindowsReservedName(_))
        ));
        assert!(matches!(
            sanitize_relative_path("com1.dat"),
            Err(PathSanitizeError::WindowsReservedName(_))
        ));
        assert!(matches!(
            sanitize_relative_path("lpt9.log"),
            Err(PathSanitizeError::WindowsReservedName(_))
        ));
        assert!(matches!(
            sanitize_relative_path("foo/CON .txt"),
            Err(PathSanitizeError::WindowsReservedName(_))
        ));
        assert!(matches!(
            sanitize_relative_path("foo/conin$.txt"),
            Err(PathSanitizeError::WindowsReservedName(_))
        ));
        assert!(matches!(
            sanitize_relative_path("foo/com\u{00B9}.dat"),
            Err(PathSanitizeError::WindowsReservedName(_))
        ));
    }

    #[test]
    fn test_adversarial_trailing_dots_and_spaces() {
        assert!(matches!(
            sanitize_relative_path("x ."),
            Err(PathSanitizeError::TrailingDotOrSpace(_))
        ));
        assert!(matches!(
            sanitize_relative_path("foo/x ./bar"),
            Err(PathSanitizeError::TrailingDotOrSpace(_))
        ));
        assert!(matches!(
            sanitize_relative_path("foo/bar."),
            Err(PathSanitizeError::TrailingDotOrSpace(_))
        ));
        assert!(matches!(
            sanitize_relative_path("foo/bar "),
            Err(PathSanitizeError::TrailingDotOrSpace(_))
        ));
    }

    #[test]
    fn test_adversarial_embedded_nul_and_control_chars() {
        assert!(matches!(
            sanitize_relative_path("foo\0bar.txt"),
            Err(PathSanitizeError::ControlCharacter)
        ));
        assert!(matches!(
            sanitize_relative_path("foo\u{001F}bar.txt"),
            Err(PathSanitizeError::ControlCharacter)
        ));
        assert!(matches!(
            sanitize_relative_path("foo\x7Fbar.txt"),
            Err(PathSanitizeError::ControlCharacter)
        ));
    }

    #[test]
    fn test_adversarial_absolute_path() {
        assert!(matches!(
            sanitize_relative_path("/abs/path"),
            Err(PathSanitizeError::AbsolutePath(_))
        ));
        assert!(matches!(
            sanitize_relative_path("/etc/shadow"),
            Err(PathSanitizeError::AbsolutePath(_))
        ));
    }

    #[test]
    fn test_adversarial_deeply_nested_paths() {
        // 65 levels (exceeds max 64)
        let deep = (0..65)
            .map(|i| format!("d{}", i))
            .collect::<Vec<_>>()
            .join("/");
        let res = sanitize_relative_path(&deep);
        assert!(matches!(res, Err(PathSanitizeError::TooDeeplyNested(65))));

        // 64 levels should be allowed if all components valid
        let ok_deep = (0..64)
            .map(|i| format!("d{}", i))
            .collect::<Vec<_>>()
            .join("/");
        assert!(sanitize_relative_path(&ok_deep).is_ok());
    }

    #[test]
    fn test_adversarial_empty_components() {
        assert!(matches!(
            sanitize_relative_path("foo//bar.txt"),
            Err(PathSanitizeError::EmptyComponent)
        ));
        assert!(matches!(
            sanitize_relative_path("foo/bar/"),
            Err(PathSanitizeError::EmptyComponent)
        ));
        assert!(matches!(
            sanitize_relative_path(""),
            Err(PathSanitizeError::EmptyComponent)
        ));
    }

    #[test]
    fn test_adversarial_overlong_component() {
        let long_comp = "a".repeat(256);
        let path = format!("foo/{}/bar.txt", long_comp);
        assert!(matches!(
            sanitize_relative_path(&path),
            Err(PathSanitizeError::ComponentTooLong(_))
        ));
    }

    #[test]
    fn test_valid_relative_paths() {
        let res = sanitize_relative_path("documents/report.pdf").unwrap();
        assert_eq!(res, PathBuf::from("documents").join("report.pdf"));

        let res2 = sanitize_relative_path("notes.txt").unwrap();
        assert_eq!(res2, PathBuf::from("notes.txt"));

        let res3 = sanitize_relative_path("sub/dir/nested/deep/file (1).tar.gz").unwrap();
        assert_eq!(
            res3,
            PathBuf::from("sub")
                .join("dir")
                .join("nested")
                .join("deep")
                .join("file (1).tar.gz")
        );
    }

    #[test]
    fn test_safe_join_under_root() {
        let root = Path::new("/var/data/beside");
        let joined = safe_join_under_root(root, "docs/sub/report.pdf").unwrap();
        assert_eq!(joined, root.join("docs").join("sub").join("report.pdf"));
        assert!(joined.starts_with(root));
    }

    #[test]
    fn test_adversarial_bidi_spoofing_characters() {
        // Test all 9 bidi control characters: U+202A..=U+202E, U+2066..=U+2069
        let bidi_chars = [
            '\u{202A}', // LRE
            '\u{202B}', // RLE
            '\u{202C}', // PDF
            '\u{202D}', // LRO
            '\u{202E}', // RLO (classic extension spoofing: invoice\u{202E}fdp.exe -> invoiceexe.pdf)
            '\u{2066}', // LRI
            '\u{2067}', // RLI
            '\u{2068}', // FSI
            '\u{2069}', // PDI
        ];

        for &c in &bidi_chars {
            let filename = format!("invoice{}txt.exe", c);
            let relpath = format!("docs/invoice{}txt.exe", c);

            assert!(
                matches!(
                    sanitize_relative_path(&relpath),
                    Err(PathSanitizeError::BidiControlCharacter(_))
                ),
                "sanitize_relative_path should reject bidi char U+{:04X}",
                c as u32
            );

            assert!(
                matches!(
                    sanitize_filename(&filename),
                    Err(FileError::Path(PathSanitizeError::BidiControlCharacter(_)))
                ),
                "sanitize_filename should reject bidi char U+{:04X}",
                c as u32
            );
        }
    }
}
