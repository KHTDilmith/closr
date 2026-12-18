# Open decisions
The agent must not guess these. Use the default, say so in PROGRESS.md, and ask me before changing it.

| # | Decision | Default until decided | Status |
|---|---|---|---|
| 1 | Final product name (Beside is a working name; a company named Beside exists at beside.com; no trademark/store/domain check complete) | Use "Beside" as a display string in one constant so renaming is trivial | [OPEN] |
| 2 | Trusted auto-accept in v1 | Do NOT build; per-transfer approval only | [OPEN] |
| 3 | Text size cap | ~1 MB; larger becomes a file | [OPEN] |
| 4 | Minimum Android version | Decide after checking Redmi Note 11 and Note 15 versions; until then target a recent API level and note it | [OPEN] |
| 5 | Android storage: fixed Downloads folder vs system file picker (SAF) | Fixed app Downloads folder (simpler) | [OPEN] |
| 6 | Font bundling (Inter, JetBrains Mono) | Bundle open-source fonts in the Flutter app | [OPEN] |
| 7 | Tablet layout | Phone layout scaled | [OPEN] |
| 8 | Default theme | Follow system | [OPEN] |
| 9 | Framework final choice (Flutter + Rust vs pure Dart fallback) | Flutter + Rust; fall back to Dart only if the Rust-on-Android build fails after reasonable attempts | Decided pending spike |
