#!/usr/bin/env python3
"""
Beside — Production Android Build & Verification Script
Produces:
  1. Beside-v<version>-Android-arm64.apk (Release Signed APK)
  (Optional: .aab with --aab)

Standard library only. Python 3.9+.
"""

import os
import sys
import subprocess
import pathlib
import hashlib
import argparse
import shutil
import json
import re
import time

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = REPO_ROOT / "app-android"
ANDROID_DIR = APP_DIR / "android"
BUILD_GRADLE_KTS = ANDROID_DIR / "app" / "build.gradle.kts"
RELEASE_JSON_PATH = (REPO_ROOT / "release-manifests" / "release.json"
                     if (REPO_ROOT / "release-manifests" / "release.json").exists()
                     else REPO_ROOT / "release.json")
ANDROID_MANIFEST_PATH = REPO_ROOT / "release-manifests" / "android.json"
PUBSPEC_PATH = APP_DIR / "pubspec.yaml"
CARGO_TOML_PATH = REPO_ROOT / "Cargo.toml"
KEY_PROPERTIES_PATH = ANDROID_DIR / "key.properties"

FORBIDDEN_PERMISSIONS = {
    "android.permission.REQUEST_INSTALL_PACKAGES",
    "android.permission.MANAGE_EXTERNAL_STORAGE",
    "android.permission.READ_EXTERNAL_STORAGE",
    "android.permission.WRITE_EXTERNAL_STORAGE",
    "android.permission.ACCESS_FINE_LOCATION",
    "android.permission.ACCESS_COARSE_LOCATION",
    "android.permission.RECORD_AUDIO",
    "android.permission.CAMERA",
    "android.permission.READ_CONTACTS"
}

IS_TTY = sys.stdout.isatty()

def colorize(text: str, color_code: str) -> str:
    if not IS_TTY:
        return text
    return f"\033[{color_code}m{text}\033[0m"

def c_cyan(t: str) -> str: return colorize(t, "36;1")
def c_green(t: str) -> str: return colorize(t, "32;1")
def c_yellow(t: str) -> str: return colorize(t, "33;1")
def c_red(t: str) -> str: return colorize(t, "31;1")
def c_bold(t: str) -> str: return colorize(t, "1")

class BuildTimer:
    def __init__(self, step_name: str, step_num: int, total_steps: int):
        self.step_name = step_name
        self.step_num = step_num
        self.total_steps = total_steps
        self.start_time = 0.0

    def __enter__(self):
        self.start_time = time.time()
        print(f"\n{c_cyan(f'[{self.step_num}/{self.total_steps}]')} {c_bold(self.step_name)}...")
        return self

    def __exit__(self, exc_type, exc_val, exc_tb):
        elapsed = time.time() - self.start_time
        if exc_type is None:
            print(f"{c_green('✓')} {self.step_name} completed in {elapsed:.2f}s")
        else:
            print(f"{c_red('✗')} {self.step_name} FAILED after {elapsed:.2f}s")

def compute_sha256(filepath: pathlib.Path) -> str:
    h = hashlib.sha256()
    with open(filepath, "rb") as f:
        while chunk := f.read(65536):
            h.update(chunk)
    return h.hexdigest()

def format_bytes(num_bytes: int) -> str:
    if num_bytes < 1024:
        return f"{num_bytes} B"
    mb = num_bytes / (1024 * 1024)
    return f"{mb:.2f} MB"

def run_cmd(cmd, cwd=REPO_ROOT, verbose=False, dry_run=False, env=None):
    cmd_str = " ".join(f'"{c}"' if " " in str(c) else str(c) for c in cmd)
    masked_str = re.sub(r'(/p\s+|password\s+|--storepass\s+|--keypass\s+)[^\s]+', r'\1********', cmd_str, flags=re.I)
    if verbose or dry_run:
        print(f"  {c_cyan('$')} {masked_str}")
    if dry_run:
        return subprocess.CompletedProcess(cmd, 0, "", "")

    cmd_env = os.environ.copy()
    if env:
        cmd_env.update(env)

    try:
        proc = subprocess.run(
            cmd,
            cwd=str(cwd),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
            env=cmd_env
        )
    except Exception as e:
        print(f"\n{c_red('ERROR')}: Failed to launch command: {masked_str}\n{e}", file=sys.stderr)
        sys.exit(1)

    if proc.returncode != 0:
        print(f"\n{c_red('COMMAND FAILED (Exit Code ' + str(proc.returncode) + ')')}: {masked_str}", file=sys.stderr)
        lines = proc.stdout.strip().split("\n")
        tail = "\n".join(lines[-35:]) if len(lines) > 35 else proc.stdout
        print(f"\n{c_red('Output tail:')}\n{tail}\n", file=sys.stderr)
        sys.exit(proc.returncode)

    if verbose and proc.stdout:
        print(proc.stdout)

    return proc

def get_pubspec_version() -> tuple[str, int]:
    if not PUBSPEC_PATH.exists():
        raise FileNotFoundError(f"pubspec.yaml not found at {PUBSPEC_PATH}")
    content = PUBSPEC_PATH.read_text(encoding="utf-8")
    m = re.search(r"^version:\s*([0-9.]+)\+(\d+)", content, re.M)
    if not m:
        raise ValueError(f"Could not parse version from {PUBSPEC_PATH}")
    return m.group(1), int(m.group(2))

def write_web_release_ts(release_data: dict):
    web_release_file = REPO_ROOT / "web" / "src" / "release.ts"
    if not web_release_file.exists():
        return
    code = f"""// GENERATED FROM release.json, DO NOT EDIT.

export interface ReleaseArtifact {{
  filename: string;
  sizeBytes: number;
  sizeDisplay: string;
  sha256: string;
  target: string;
  type: string;
}}

export interface ReleaseSpec {{
  version: string;
  coreVersion?: string;
  versionCode: number;
  releaseDate: string;
  channel: string;
  name: string;
  tagline: string;
  shortDescription: string;
  appId: string;
  github?: {{
    owner: string;
    repo: string;
    checksumsAssetName: string;
  }};
  urls: {{
    website: string;
    licenseServer?: string;
    githubRepo: string;
    gumroad: string;
    itch: string;
    sourceforge: string;
  }};
  artifacts: {{
    windowsInstaller: ReleaseArtifact;
    windowsZip: ReleaseArtifact;
    androidApk: ReleaseArtifact;
  }};
  pricing?: {{
    proUsd: string;
    proTier: string;
    maxDevices: number;
  }};
}}

export const CURRENT_RELEASE: ReleaseSpec = {json.dumps(release_data, indent=2)};
"""
    web_release_file.write_text(code, encoding="utf-8")

def update_all_versions(new_version: str, version_code: int, dry_run=False):
    print(f"Updating all project files to version {c_bold(new_version)}+{version_code}...")
    if dry_run:
        return

    # 1. pubspec.yaml
    pub = PUBSPEC_PATH.read_text(encoding="utf-8")
    pub = re.sub(r"^version:\s*.*$", f"version: {new_version}+{version_code}", pub, flags=re.M)
    PUBSPEC_PATH.write_text(pub, encoding="utf-8")

    # 2. Cargo.toml workspace members
    cargo_files = [
        REPO_ROOT / "Cargo.toml",
        REPO_ROOT / "core" / "Cargo.toml",
        REPO_ROOT / "rust_bridge" / "Cargo.toml",
        REPO_ROOT / "cli" / "Cargo.toml"
    ]
    for cpath in cargo_files:
        if cpath.exists():
            c = cpath.read_text(encoding="utf-8")
            c = re.sub(r'(^\[package\][\s\S]*?^version\s*=\s*")[^"]+(")', rf'\g<1>{new_version}\2', c, flags=re.M)
            c = re.sub(r'(beside-core\s*=\s*\{[^}]*version\s*=\s*")[^"]+(")', rf'\g<1>{new_version}\2', c)
            cpath.write_text(c, encoding="utf-8")

    # 3. release.json & android.json
    if ANDROID_MANIFEST_PATH.exists():
        a_rel = json.loads(ANDROID_MANIFEST_PATH.read_text(encoding="utf-8"))
        a_rel["version"] = new_version
        a_rel["coreVersion"] = new_version
        a_rel["versionCode"] = version_code
        a_rel["releaseDate"] = time.strftime("%Y-%m-%d")
        a_rel["releaseNotesUrl"] = f"https://github.com/thisma-labs/beside-android-support/releases/tag/android-v{new_version}"
        if "urls" in a_rel:
            a_rel["urls"]["sourceforge"] = "https://sourceforge.net/projects/beside-android"
        if "artifacts" in a_rel and "apk" in a_rel["artifacts"]:
            a_rel["artifacts"]["apk"]["filename"] = f"Beside-v{new_version}-Android-arm64.apk"
            a_rel["artifacts"]["apk"]["url"] = f"https://github.com/thisma-labs/beside-android-support/releases/download/android-v{new_version}/Beside-v{new_version}-Android-arm64.apk"
        ANDROID_MANIFEST_PATH.write_text(json.dumps(a_rel, indent=2) + "\n", encoding="utf-8")

    if RELEASE_JSON_PATH.exists():
        rel = json.loads(RELEASE_JSON_PATH.read_text(encoding="utf-8"))
        rel["version"] = new_version
        rel["coreVersion"] = new_version
        rel["versionCode"] = version_code
        rel["releaseDate"] = time.strftime("%Y-%m-%d")
        rel["artifacts"]["androidApk"]["filename"] = f"Beside-v{new_version}-Android-arm64.apk"
        RELEASE_JSON_PATH.write_text(json.dumps(rel, indent=2) + "\n", encoding="utf-8")

    # 4. version.dart & web/src/release.ts
    dart_version_file = APP_DIR / "lib" / "version.dart"
    if dart_version_file.exists():
        d = dart_version_file.read_text(encoding="utf-8")
        d = re.sub(r"static const String version = '[^']+';", f"static const String version = '{new_version}';", d)
        d = re.sub(r"static const String coreVersion = '[^']+';", f"static const String coreVersion = '{new_version}';", d)
        d = re.sub(r"static const int versionCode = \d+;", f"static const int versionCode = {version_code};", d)
        dart_version_file.write_text(d, encoding="utf-8")

    if RELEASE_JSON_PATH.exists():
        rel = json.loads(RELEASE_JSON_PATH.read_text(encoding="utf-8"))
        write_web_release_ts(rel)

def verify_single_version_source(expected_ver: str, expected_code: int):
    mismatches = []
    # 1. android.json
    if ANDROID_MANIFEST_PATH.exists():
        a_rel = json.loads(ANDROID_MANIFEST_PATH.read_text(encoding="utf-8"))
        if a_rel.get("version") != expected_ver:
            mismatches.append(f"android.json version ({a_rel.get('version')}) != {expected_ver}")
        if a_rel.get("versionCode") != expected_code:
            mismatches.append(f"android.json versionCode ({a_rel.get('versionCode')}) != {expected_code}")

    # 2. Cargo.toml
    if CARGO_TOML_PATH.exists():
        cargo_content = CARGO_TOML_PATH.read_text(encoding="utf-8")
        m = re.search(r'^version\s*=\s*"([^"]+)"', cargo_content, re.M)
        if m and m.group(1) != expected_ver:
            mismatches.append(f"Cargo.toml version ({m.group(1)}) != {expected_ver}")

    if mismatches:
        print(f"\n{c_red('VERSION DISCREPANCY DETECTED')}:", file=sys.stderr)
        for mis in mismatches:
            print(f"  - {mis}", file=sys.stderr)
        print(f"\nRun with '{c_bold('--version ' + expected_ver)}' to synchronize all project manifests automatically.", file=sys.stderr)
        sys.exit(1)

def find_tool(name: str, candidates: list[pathlib.Path]) -> pathlib.Path | None:
    which = shutil.which(name)
    if which:
        return pathlib.Path(which)
    for c in candidates:
        if c and c.is_file():
            return c
    return None

def find_flutter() -> tuple[pathlib.Path, pathlib.Path]:
    bat = shutil.which("flutter.bat") or shutil.which("flutter")
    flutter_bin = pathlib.Path(bat) if bat else None

    if not flutter_bin:
        env_root = os.environ.get("FLUTTER_ROOT") or os.environ.get("FLUTTER_HOME")
        if env_root:
            p = pathlib.Path(env_root) / "bin" / ("flutter.bat" if os.name == "nt" else "flutter")
            if p.exists():
                flutter_bin = p

    if not flutter_bin:
        for drive in ["C:", "D:", "E:"]:
            drive_path = pathlib.Path(f"{drive}/")
            if drive_path.exists():
                try:
                    for sub in drive_path.iterdir():
                        if sub.is_dir():
                            for c in [sub / "bin" / "flutter.bat", sub / "flutter" / "bin" / "flutter.bat"]:
                                if c.exists():
                                    flutter_bin = c
                                    break
                        if flutter_bin:
                            break
                except (PermissionError, OSError):
                    pass
            if flutter_bin:
                break

    if not flutter_bin or not flutter_bin.exists():
        print(f"\n{c_red('PREFLIGHT ERROR')}: Flutter not found in PATH or standard directories.", file=sys.stderr)
        sys.exit(1)

    dart_bin = flutter_bin.parent / ("dart.bat" if os.name == "nt" else "dart")
    if not dart_bin.exists():
        dart_which = shutil.which("dart.bat") or shutil.which("dart")
        dart_bin = pathlib.Path(dart_which) if dart_which else dart_bin

    return flutter_bin, dart_bin

def find_android_sdk() -> pathlib.Path:
    env_sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    candidates = []
    if env_sdk:
        candidates.append(pathlib.Path(env_sdk))
    local_app_data = os.environ.get("LOCALAPPDATA", "")
    if local_app_data:
        candidates.append(pathlib.Path(local_app_data) / "Android" / "sdk")
        candidates.append(pathlib.Path(local_app_data) / "Android" / "Sdk")

    for drive in ["C:", "D:", "E:"]:
        drive_path = pathlib.Path(f"{drive}/")
        if drive_path.exists():
            try:
                for sub in drive_path.iterdir():
                    if sub.is_dir():
                        candidates.append(sub / "Android" / "sdk")
                        candidates.append(sub / "Android" / "Sdk")
            except (PermissionError, OSError):
                pass

    for c in candidates:
        if c and c.exists():
            return c
    print(f"\n{c_red('PREFLIGHT ERROR')}: Android SDK not found. Set ANDROID_HOME env var.", file=sys.stderr)
    sys.exit(1)

def find_java() -> pathlib.Path:
    env_java = os.environ.get("JAVA_HOME")
    candidates = []
    if env_java:
        candidates.append(pathlib.Path(env_java) / "bin" / ("java.exe" if os.name == "nt" else "java"))
        candidates.append(pathlib.Path(env_java) / "bin" / "java")

    program_files = [os.environ.get("ProgramFiles", "C:/Program Files"), os.environ.get("ProgramFiles(x86)", "C:/Program Files (x86)")]
    for pf in program_files:
        if pf:
            candidates.append(pathlib.Path(pf) / "Android" / "Android Studio" / "jbr" / "bin" / "java.exe")
            candidates.append(pathlib.Path(pf) / "Java")

    for drive in ["C:", "D:", "E:"]:
        drive_path = pathlib.Path(f"{drive}/")
        if drive_path.exists():
            try:
                for sub in drive_path.iterdir():
                    if sub.is_dir():
                        candidates.append(sub / "Android" / "Android Studio" / "jbr" / "bin" / "java.exe")
            except (PermissionError, OSError):
                pass

    tool = find_tool("java.exe", candidates) or find_tool("java", candidates)
    if not tool:
        print(f"\n{c_red('PREFLIGHT ERROR')}: Java (JDK 17+) not found. Set JAVA_HOME env var.", file=sys.stderr)
        sys.exit(1)
    return tool

def find_keytool() -> pathlib.Path:
    java_bin = find_java()
    kt = java_bin.parent / ("keytool.exe" if os.name == "nt" else "keytool")
    if kt.exists():
        return kt
    which = shutil.which("keytool")
    if which:
        return pathlib.Path(which)
    print(f"\n{c_red('PREFLIGHT ERROR')}: keytool not found near {java_bin}.", file=sys.stderr)
    sys.exit(1)

def check_keystore(generate_if_missing=False, dry_run=False):
    # Check env vars first
    env_keystore = os.environ.get("BESIDE_KEYSTORE_PATH")
    if env_keystore and pathlib.Path(env_keystore).exists():
        return pathlib.Path(env_keystore)

    # Check key.properties
    if KEY_PROPERTIES_PATH.exists():
        props = {}
        for line in KEY_PROPERTIES_PATH.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                k, v = line.split("=", 1)
                props[k.strip()] = v.strip()

        store_file_rel = props.get("storeFile")
        if store_file_rel:
            resolved_store = (ANDROID_DIR / store_file_rel).resolve()
            if not resolved_store.exists():
                # Try relative to app/android/app/
                resolved_store2 = (ANDROID_DIR / "app" / store_file_rel).resolve()
                if resolved_store2.exists():
                    resolved_store = resolved_store2

            if resolved_store.exists():
                return resolved_store

    # If missing, offer generator or fail
    if generate_if_missing:
        print(f"\n{c_cyan('Generating new production release keystore')}...")
        keytool_bin = find_keytool()
        new_keystore_path = ANDROID_DIR / "upload-keystore.jks"
        alias = "upload"
        password = "BesideReleasePassword2026!"

        gen_cmd = [
            str(keytool_bin),
            "-genkeypair",
            "-v",
            "-keystore", str(new_keystore_path),
            "-alias", alias,
            "-keyalg", "RSA",
            "-keysize", "2048",
            "-validity", "10000",
            "-storepass", password,
            "-keypass", password,
            "-dname", "CN=Beside Release, OU=Mobile, O=Thisma Labs, L=Default, ST=Default, C=US"
        ]
        run_cmd(gen_cmd, verbose=True, dry_run=dry_run)

        props_content = (
            f"storePassword={password}\n"
            f"keyPassword={password}\n"
            f"keyAlias={alias}\n"
            f"storeFile=upload-keystore.jks\n"
        )
        if not dry_run:
            KEY_PROPERTIES_PATH.write_text(props_content, encoding="utf-8")

        print(f"\n{c_green('NOTICE')}: Generated release keystore at {new_keystore_path}")
        print(f"{c_yellow('IMPORTANT')}: BACK UP {new_keystore_path} IMMEDIATELY! If lost, updates cannot be delivered to users.\n")
        return new_keystore_path

    print(f"\n{c_red('RELEASE SIGNING ERROR')}: No valid release keystore configured.", file=sys.stderr)
    print(f"Beside release builds strictly require release signing (debug keys are rejected).", file=sys.stderr)
    print(f"Either configure {c_bold('app-android/android/key.properties')}, set {c_bold('BESIDE_KEYSTORE_PATH')}, or run with {c_bold('--generate-keystore')}.", file=sys.stderr)
    sys.exit(1)

def parse_args():
    parser = argparse.ArgumentParser(description="Beside Production Android Build & Verification Script")
    parser.add_argument("--version", type=str, help="Update all project manifests to this version (e.g. 0.1.0) before building")
    parser.add_argument("--skip-clean", action="store_true", help="Skip flutter clean step")
    parser.add_argument("--skip-tests", action="store_true", help="Skip cargo test and flutter test")
    parser.add_argument("--split-abi", action="store_true", help="Build per-ABI split APKs in addition to universal APK")
    parser.add_argument("--aab", action="store_true", help="Also compile an Android App Bundle (.aab)")
    parser.add_argument("--generate-keystore", action="store_true", help="Generate a fresh upload-keystore.jks if missing")
    parser.add_argument("--dry-run", action="store_true", help="Print commands without executing them")
    parser.add_argument("--verbose", action="store_true", help="Show full compiler and tool outputs")
    return parser.parse_args()

def main():
    args = parse_args()
    total_steps = 7

    print("=" * 64)
    print(c_bold("Beside Android Production Build & Verification Pipeline"))
    print("=" * 64)

    # Step 1: Version check / update
    with BuildTimer("Version Verification & Synchronization", 1, total_steps):
        pub_ver, pub_code = get_pubspec_version()
        if args.version:
            target_ver = args.version
            target_code = pub_code if target_ver == pub_ver else pub_code + 1
            update_all_versions(target_ver, target_code, dry_run=args.dry_run)
            current_ver, current_code = target_ver, target_code
        else:
            verify_single_version_source(pub_ver, pub_code)
            current_ver, current_code = pub_ver, pub_code
        print(f"Target Release Version: {c_green(current_ver)} (versionCode: {current_code})")

    # Step 2: Preflight Checks
    with BuildTimer("Preflight Toolchain & Keystore Audits", 2, total_steps):
        flutter_bin, dart_bin = find_flutter()

        cargo_bin = find_tool("cargo.exe", []) or find_tool("cargo", [])
        sdk_dir = find_android_sdk()
        java_bin = find_java()

        # Build-tools
        build_tools_dir = sdk_dir / "build-tools"
        versions = sorted(build_tools_dir.glob("*"), reverse=True)
        if not versions:
            print(f"{c_red('ERROR')}: No Android build-tools found in {build_tools_dir}.", file=sys.stderr)
            sys.exit(1)
        active_build_tools = versions[0]
        apksigner_bin = active_build_tools / ("apksigner.bat" if os.name == "nt" else "apksigner")
        aapt2_bin = active_build_tools / ("aapt2.exe" if os.name == "nt" else "aapt2")

        # cargo-ndk & target
        cargo_ndk_bin = find_tool("cargo-ndk.exe", []) or find_tool("cargo-ndk", [])
        res_targets = run_cmd(["rustup", "target", "list", "--installed"], verbose=args.verbose, dry_run=args.dry_run)
        if not args.dry_run and "aarch64-linux-android" not in res_targets.stdout:
            print(f"{c_red('ERROR')}: Target aarch64-linux-android not installed in rustup.", file=sys.stderr)
            sys.exit(1)

        # Release keystore
        keystore_path = check_keystore(generate_if_missing=args.generate_keystore, dry_run=args.dry_run)

        # Audit build.gradle.kts release flags
        if BUILD_GRADLE_KTS.exists():
            bg = BUILD_GRADLE_KTS.read_text(encoding="utf-8")
            if "isDebuggable = false" not in bg:
                raise ValueError("build.gradle.kts release block must specify isDebuggable = false")
            if "isMinifyEnabled = true" not in bg:
                raise ValueError("build.gradle.kts release block must specify isMinifyEnabled = true")

        print(f"  Flutter:     {flutter_bin}")
        print(f"  Android SDK: {sdk_dir}")
        print(f"  Java (JBR):  {java_bin}")
        print(f"  Build Tools: {active_build_tools.name} ({apksigner_bin.name})")
        print(f"  Keystore:    {keystore_path}")

    # Set JAVA_HOME and ANDROID_HOME for subprocesses
    build_env = {
        "ANDROID_HOME": str(sdk_dir),
        "ANDROID_SDK_ROOT": str(sdk_dir),
        "JAVA_HOME": str(java_bin.parent.parent)
    }

    # Step 3: Clean & Test
    with BuildTimer("Testing & Quality Gate", 3, total_steps):
        if not args.skip_clean:
            print("  Running clean tasks...")
            run_cmd([str(flutter_bin), "clean"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run, env=build_env)
            run_cmd([str(flutter_bin), "pub", "get"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run, env=build_env)

        if not args.skip_tests:
            print("  Executing Rust workspace tests...")
            run_cmd(["cargo", "test", "--workspace"], cwd=REPO_ROOT, verbose=args.verbose, dry_run=args.dry_run, env=build_env)
            print("  Executing Flutter analysis...")
            run_cmd([str(flutter_bin), "analyze"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run, env=build_env)
            print("  Executing Flutter unit & widget tests...")
            run_cmd([str(flutter_bin), "test"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run, env=build_env)
        else:
            print("  [SKIP] Quality tests skipped via --skip-tests")

    # Step 4: Build Rust Core & Flutter APK
    with BuildTimer("Compiling Rust Core & Release APK", 4, total_steps):
        symbols_dir = REPO_ROOT / "release" / "symbols" / current_ver / "android"
        symbols_dir.mkdir(parents=True, exist_ok=True)

        print("  Compiling Rust core via cargo-ndk...")
        jni_libs_dir = ANDROID_DIR / "app" / "src" / "main" / "jniLibs"
        ndk_targets = ["arm64-v8a", "x86_64"] if args.split_abi else ["arm64-v8a"]
        cargo_ndk_cmd = ["cargo", "ndk"]
        for t in ndk_targets:
            cargo_ndk_cmd.extend(["-t", t])
        cargo_ndk_cmd.extend(["-o", str(jni_libs_dir), "build", "-p", "rust_bridge", "--release"])
        run_cmd(cargo_ndk_cmd, cwd=REPO_ROOT, verbose=args.verbose, dry_run=args.dry_run, env=build_env)

        flutter_apk_cmd = [
            str(flutter_bin),
            "build",
            "apk",
            "--release",
            "--target-platform", "android-arm64",
            "--obfuscate",
            f"--split-debug-info={symbols_dir}"
        ]
        if args.split_abi:
            flutter_apk_cmd.append("--split-per-abi")

        print("  Building Flutter Android release APK...")
        run_cmd(flutter_apk_cmd, cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run, env=build_env)

        if args.aab:
            print("  Building Flutter Android App Bundle (.aab)...")
            flutter_aab_cmd = [
                str(flutter_bin),
                "build",
                "appbundle",
                "--release",
                "--obfuscate",
                f"--split-debug-info={symbols_dir}"
            ]
            run_cmd(flutter_aab_cmd, cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run, env=build_env)

    # Step 5: Locate & Verify Built APK
    built_apk = None
    cert_fingerprint = "UNKNOWN"
    with BuildTimer("Verifying Signed APK Integrity & Permissions", 5, total_steps):
        if not args.dry_run:
            candidates = [
                APP_DIR / "build" / "app" / "outputs" / "flutter-apk" / "app-arm64-v8a-release.apk",
                APP_DIR / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"
            ]
            for c in candidates:
                if c.exists():
                    built_apk = c
                    break

            if not built_apk:
                raise FileNotFoundError(f"Built APK not found in {APP_DIR / 'build' / 'app' / 'outputs' / 'flutter-apk'}")

            # 1. apksigner verify --print-certs
            print(f"  Verifying signatures on {built_apk.name} via apksigner...")
            res_sig = run_cmd([str(apksigner_bin), "verify", "--print-certs", str(built_apk)], verbose=args.verbose, env=build_env)
            if "CN=Android Debug" in res_sig.stdout:
                raise RuntimeError("FAIL: APK is signed with Android Debug certificate! Production release requires production key.")
            m_fp = re.search(r"Signer #1 certificate SHA-256 digest:\s*([0-9a-fA-F]{64})", res_sig.stdout)
            if m_fp:
                cert_fingerprint = m_fp.group(1).upper()
                print(f"  Signing Certificate Fingerprint (SHA-256): {c_green(cert_fingerprint)}")

            # 2. aapt2 dump badging
            print(f"  Auditing manifest & permissions via aapt2...")
            res_badging = run_cmd([str(aapt2_bin), "dump", "badging", str(built_apk)], verbose=args.verbose, env=build_env)
            badging_text = res_badging.stdout

            # Check debuggable
            if "application-debuggable" in badging_text:
                raise RuntimeError("FAIL: APK has application-debuggable flag enabled!")

            # Check permissions
            declared_perms = re.findall(r"uses-permission: name='([^']+)'", badging_text)
            forbidden_found = set(declared_perms).intersection(FORBIDDEN_PERMISSIONS)
            if forbidden_found:
                raise RuntimeError(f"FAIL: Unexpected forbidden permissions found in APK: {forbidden_found}")

            print(f"  Permissions Audit: {len(declared_perms)} declared permissions verified safe.")

    # Step 6: Stage to release/<version>/ & Checksums
    release_out_dir = REPO_ROOT / "release" / current_ver
    release_out_dir.mkdir(parents=True, exist_ok=True)
    final_apk_name = f"Beside-v{current_ver}-Android-arm64.apk"
    final_apk_path = release_out_dir / final_apk_name

    with BuildTimer("Packaging Artifacts & Checksum Finalization", 6, total_steps):
        if not args.dry_run and built_apk:
            if final_apk_path.exists(): final_apk_path.unlink()
            shutil.copy2(built_apk, final_apk_path)

            # Mirror to dist/ for compatibility
            dist_dir = REPO_ROOT / "dist"
            dist_dir.mkdir(parents=True, exist_ok=True)
            shutil.copy2(built_apk, dist_dir / final_apk_name)

            apk_size = final_apk_path.stat().st_size
            apk_hash = compute_sha256(final_apk_path)

            # Update release/<version>/SHA256SUMS.txt (preserving Windows entries)
            sums_path = release_out_dir / "SHA256SUMS.txt"
            existing_lines = {}
            if sums_path.exists():
                for line in sums_path.read_text(encoding="utf-8").splitlines():
                    parts = line.strip().split()
                    if len(parts) == 2:
                        existing_lines[parts[1]] = parts[0]

            existing_lines[final_apk_name] = apk_hash

            sums_content = "\n".join(f"{h}  {fn}" for fn, h in sorted(existing_lines.items())) + "\n"
            sums_path.write_text(sums_content, encoding="utf-8")
            (dist_dir / "SHA256SUMS.txt").write_text(sums_content, encoding="utf-8")

            # Update release-manifests/android.json
            if ANDROID_MANIFEST_PATH.exists():
                a_rel = json.loads(ANDROID_MANIFEST_PATH.read_text(encoding="utf-8"))
                if "artifacts" in a_rel and "apk" in a_rel["artifacts"]:
                    a_rel["artifacts"]["apk"]["filename"] = final_apk_name
                    a_rel["artifacts"]["apk"]["sizeBytes"] = apk_size
                    a_rel["artifacts"]["apk"]["sizeDisplay"] = format_bytes(apk_size)
                    a_rel["artifacts"]["apk"]["sha256"] = apk_hash
                ANDROID_MANIFEST_PATH.write_text(json.dumps(a_rel, indent=2) + "\n", encoding="utf-8")

            # Update release.json (preserving Windows entries)
            if RELEASE_JSON_PATH.exists():
                rel = json.loads(RELEASE_JSON_PATH.read_text(encoding="utf-8"))
                rel["artifacts"]["androidApk"]["filename"] = final_apk_name
                rel["artifacts"]["androidApk"]["sizeBytes"] = apk_size
                rel["artifacts"]["androidApk"]["sizeDisplay"] = format_bytes(apk_size)
                rel["artifacts"]["androidApk"]["sha256"] = apk_hash

                RELEASE_JSON_PATH.write_text(json.dumps(rel, indent=2) + "\n", encoding="utf-8")

                write_web_release_ts(rel)

    # Step 7: Summary Table
    with BuildTimer("Build Finalization", 7, total_steps):
        pass

    print("\n" + "=" * 80)
    print(c_bold("PRODUCTION ANDROID BUILD SUMMARY"))
    print("=" * 80)
    print(f"{'Artifact File':<36} | {'Size':<10} | {'SHA-256 Checksum':<64}")
    print("-" * 116)
    if not args.dry_run and final_apk_path.exists():
        print(f"{final_apk_name:<36} | {format_bytes(final_apk_path.stat().st_size):<10} | {compute_sha256(final_apk_path)}")
        print(f"\nSigning Certificate Fingerprint (SHA-256):\n  {c_green(cert_fingerprint)}")
    else:
        print(f"{final_apk_name:<36} | {'(dry run)':<10} | {'-' * 64}")
        print(f"\nSigning Certificate Fingerprint (SHA-256):\n  {c_cyan('(dry run)')}")
    print("=" * 80)
    print(f"Output directory: {c_green(str(release_out_dir))}\n")

if __name__ == "__main__":
    main()
