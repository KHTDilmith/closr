use beside_core::file_io::sanitize::{
    safe_join_under_root, sanitize_filename, sanitize_relative_path,
};
use proptest::prelude::*;
use std::path::Path;
use tempfile::tempdir;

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

fn arbitrary_adversarial_path() -> impl Strategy<Value = String> {
    prop_oneof![
        // Completely arbitrary Unicode string
        ".*",
        // Byte range including null bytes and control chars converted lossily
        prop::collection::vec(any::<u8>(), 0..128)
            .prop_map(|bytes| String::from_utf8_lossy(&bytes).to_string()),
        // Combinations of adversarial segments
        prop::collection::vec(
            prop_oneof![
                Just("..".to_string()),
                Just(".".to_string()),
                Just("...".to_string()),
                Just("CON".to_string()),
                Just("PRN".to_string()),
                Just("AUX".to_string()),
                Just("NUL".to_string()),
                Just("COM1".to_string()),
                Just("COM9".to_string()),
                Just("LPT1".to_string()),
                Just("con.txt".to_string()),
                Just("nul.tar.gz".to_string()),
                Just("C:".to_string()),
                Just("D:".to_string()),
                Just("file:stream".to_string()),
                Just("::$DATA".to_string()),
                Just("trailing_dot.".to_string()),
                Just("trailing_space ".to_string()),
                Just("space in name".to_string()),
                Just("normal_file".to_string()),
                Just("subdir".to_string()),
                Just("".to_string()),
                Just("\0".to_string()),
                Just("\u{202E}reversed.txt".to_string()),
                Just("\u{202A}embedded\u{202C}".to_string()),
                Just("\u{2066}isolate\u{2069}".to_string()),
                Just(r"\\server\share".to_string()),
                Just(r"\\?\C:\test".to_string()),
                Just("/etc/passwd".to_string()),
                "[a-zA-Z0-9_.-]{1,16}",
            ],
            1..8,
        )
        .prop_map(|parts| parts.join("/")),
        // Mixed slash and backslash paths
        prop::collection::vec(
            prop_oneof![
                Just("..".to_string()),
                Just("sub".to_string()),
                Just("file".to_string()),
                Just("C:".to_string()),
                Just("CON".to_string()),
            ],
            1..6,
        )
        .prop_map(|parts| parts.join("\\")),
    ]
}

proptest! {
    #![proptest_config(proptest_config())]

    #[test]
    fn prop_safe_join_under_root_invariants(input in arbitrary_adversarial_path()) {
        let temp = tempdir().expect("tempdir");
        let root = temp.path();

        // 1. Invariant: safe_join_under_root NEVER panics on any input
        let result = safe_join_under_root(root, &input);

        match result {
            Ok(joined) => {
                // 2. Invariant: On Ok(p), p ALWAYS starts with root
                prop_assert!(
                    joined.starts_with(root),
                    "Joined path {:?} does not start with root {:?}",
                    joined,
                    root
                );

                // 3. Invariant: On Ok(p), no parent dir traversal component in the relative part
                let rel = joined.strip_prefix(root).expect("strip_prefix");
                for comp in rel.components() {
                    match comp {
                        std::path::Component::ParentDir => {
                            panic!("ParentDir component found in Ok joined path: {:?}", joined);
                        }
                        std::path::Component::Prefix(_) => {
                            panic!("Prefix component found in Ok joined path: {:?}", joined);
                        }
                        std::path::Component::RootDir => {
                            panic!("RootDir component found in Ok joined path: {:?}", joined);
                        }
                        _ => {}
                    }
                }
            }
            Err(_) => {
                // 4. Invariant: On Err, no filesystem mutation occurs in root
                let entries: Vec<_> = std::fs::read_dir(root)
                    .expect("read_dir")
                    .collect();
                prop_assert_eq!(entries.len(), 0, "Directory mutated on Err");
            }
        }
    }

    #[test]
    fn prop_sanitize_relative_path_invariants(input in arbitrary_adversarial_path()) {
        // 1. Invariant: sanitize_relative_path NEVER panics on any input
        let result = sanitize_relative_path(&input);

        if let Ok(path) = result {
            // 2. Invariant: path string never contains '..'
            let path_str = path.to_string_lossy();
            for comp in path.components() {
                match comp {
                    std::path::Component::ParentDir => {
                        panic!("ParentDir in Ok sanitized path: {:?}", path);
                    }
                    std::path::Component::RootDir => {
                        panic!("RootDir in Ok sanitized path: {:?}", path);
                    }
                    std::path::Component::Prefix(_) => {
                        panic!("Prefix in Ok sanitized path: {:?}", path);
                    }
                    std::path::Component::Normal(os) => {
                        let s = os.to_string_lossy();
                        prop_assert!(!s.is_empty(), "Empty normal component");
                        prop_assert!(!s.ends_with('.'), "Component ends with dot: {:?}", s);
                        prop_assert!(!s.ends_with(' '), "Component ends with space: {:?}", s);
                        prop_assert!(!s.contains(':'), "Component contains colon: {:?}", s);
                        prop_assert!(!s.contains('\0'), "Component contains NUL: {:?}", s);
                        // BiDi characters
                        prop_assert!(
                            !s.chars().any(|c| matches!(c, '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}')),
                            "Component contains BiDi override character: {:?}",
                            s
                        );
                    }
                    _ => {}
                }
            }

            // 3. Invariant: path never starts with slash or backslash
            prop_assert!(!path_str.starts_with('/'), "Starts with '/': {:?}", path_str);
            prop_assert!(!path_str.starts_with('\\'), "Starts with '\\': {:?}", path_str);

            // 4. Invariant: path never contains ':'
            prop_assert!(!path_str.contains(':'), "Contains ':': {:?}", path_str);

            // 5. Invariant: round-trips cleanly through Path
            let roundtrip = Path::new(path_str.as_ref());
            prop_assert_eq!(&path, roundtrip, "Path does not roundtrip");
        }
    }

    #[test]
    fn prop_sanitize_filename_invariants(input in arbitrary_adversarial_path()) {
        // 1. Invariant: sanitize_filename NEVER panics on any input
        let result = sanitize_filename(&input);

        if let Ok(name) = result {
            // 2. Invariant: name is never empty
            prop_assert!(!name.is_empty(), "Empty filename returned on Ok");

            // 3. Invariant: name never contains path separators
            prop_assert!(!name.contains('/'), "Filename contains '/': {:?}", name);
            prop_assert!(!name.contains('\\'), "Filename contains '\\': {:?}", name);

            // 4. Invariant: name is never '.' or '..'
            prop_assert_ne!(&name, ".", "Filename is '.'");
            prop_assert_ne!(&name, "..", "Filename is '..'");

            // 5. Invariant: byte length <= 255
            prop_assert!(name.len() <= 255, "Filename exceeds 255 bytes");

            // 6. Invariant: no Windows forbidden characters (< > : " / \ | ? *)
            prop_assert!(
                !name.chars().any(|c| matches!(c, '<' | '>' | ':' | '"' | '/' | '\\' | '|' | '?' | '*')),
                "Filename contains forbidden Windows characters: {:?}",
                name
            );

            // 7. Invariant: no BiDi control characters
            prop_assert!(
                !name.chars().any(|c| matches!(c, '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}')),
                "Filename contains BiDi control characters: {:?}",
                name
            );

            // 8. Invariant: no control chars (< 32, 127)
            prop_assert!(
                !name.chars().any(|c| (c as u32) < 32 || (c as u32) == 127),
                "Filename contains control characters: {:?}",
                name
            );
        }
    }
}
