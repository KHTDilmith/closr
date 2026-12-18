#!/usr/bin/env python3
"""
Beside — Production Windows Build & Packaging Script
Produces:
  1. Beside-v<version>-Windows-x64.zip (Portable ZIP)
  2. Beside-Setup-v<version>-x64.exe (Inno Setup Installer)

Standard library only. Python 3.9+.
"""

import os
import sys
import subprocess
import pathlib
import hashlib
import zipfile
import argparse
import shutil
import json
import re
import time

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = REPO_ROOT / "app-windows"
WIN_RUNNER_DIR = APP_DIR / "windows" / "runner"
WIN_BUILD_RELEASE_DIR = APP_DIR / "build" / "windows" / "x64" / "runner" / "Release"
RELEASE_JSON_PATH = (REPO_ROOT / "release-manifests" / "release.json"
                     if (REPO_ROOT / "release-manifests" / "release.json").exists()
                     else REPO_ROOT / "release.json")
WIN_MANIFEST_PATH = REPO_ROOT / "release-manifests" / "windows.json"
PACKAGING_ISS_PATH = REPO_ROOT / "packaging" / "windows" / "closr.iss"
PUBSPEC_PATH = APP_DIR / "pubspec.yaml"
CARGO_TOML_PATH = REPO_ROOT / "Cargo.toml"
RUNNER_RC_PATH = WIN_RUNNER_DIR / "Runner.rc"

FORBIDDEN_EXTENSIONS = {".pdb", ".ilk", ".exp", ".lib", ".log", ".dart", ".rs", ".cpp", ".cc", ".h"}
FORBIDDEN_FILENAMES = {"app.exe", "log.txt", ".env", ".env.local", ".env.production"}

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
    # Mask passwords if any
    masked_str = re.sub(r'(/p\s+|password\s+)[^\s]+', r'\1********', cmd_str, flags=re.I)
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

    # 3. release.json & windows.json
    if WIN_MANIFEST_PATH.exists():
        w_rel = json.loads(WIN_MANIFEST_PATH.read_text(encoding="utf-8"))
        w_rel["version"] = new_version
        w_rel["coreVersion"] = new_version
        w_rel["buildNumber"] = version_code
        w_rel["releaseDate"] = time.strftime("%Y-%m-%d")
        w_rel["releaseNotesUrl"] = f"https://github.com/thisma-labs/beside-windows-support/releases/tag/windows-v{new_version}"
        if "urls" in w_rel:
            w_rel["urls"]["sourceforge"] = "https://sourceforge.net/projects/beside-windows"
        if "artifacts" in w_rel:
            if "installer" in w_rel["artifacts"]:
                w_rel["artifacts"]["installer"]["filename"] = f"Beside-Setup-v{new_version}-x64.exe"
                w_rel["artifacts"]["installer"]["url"] = f"https://github.com/thisma-labs/beside-windows-support/releases/download/windows-v{new_version}/Beside-Setup-v{new_version}-x64.exe"
            if "portable" in w_rel["artifacts"]:
                w_rel["artifacts"]["portable"]["filename"] = f"Beside-v{new_version}-Windows-x64.zip"
                w_rel["artifacts"]["portable"]["url"] = f"https://github.com/thisma-labs/beside-windows-support/releases/download/windows-v{new_version}/Beside-v{new_version}-Windows-x64.zip"
        WIN_MANIFEST_PATH.write_text(json.dumps(w_rel, indent=2) + "\n", encoding="utf-8")

    if RELEASE_JSON_PATH.exists():
        rel = json.loads(RELEASE_JSON_PATH.read_text(encoding="utf-8"))
        rel["version"] = new_version
        rel["coreVersion"] = new_version
        rel["versionCode"] = version_code
        rel["releaseDate"] = time.strftime("%Y-%m-%d")
        rel["artifacts"]["windowsInstaller"]["filename"] = f"Beside-Setup-v{new_version}-x64.exe"
        rel["artifacts"]["windowsZip"]["filename"] = f"Beside-v{new_version}-Windows-x64.zip"
        RELEASE_JSON_PATH.write_text(json.dumps(rel, indent=2) + "\n", encoding="utf-8")

    # 4. Runner.rc
    if RUNNER_RC_PATH.exists():
        parts = [int(p) for p in new_version.split(".")]
        comma_ver = f"{parts[0]},{parts[1]},{parts[2]},{version_code}"
        rc = RUNNER_RC_PATH.read_text(encoding="utf-8")
        rc = re.sub(r"#define VERSION_AS_NUMBER\s+\d+,\d+,\d+,\d+", f"#define VERSION_AS_NUMBER {comma_ver}", rc)
        rc = re.sub(r'#define VERSION_AS_STRING\s+"[^"]+"', f'#define VERSION_AS_STRING "{new_version}"', rc)
        RUNNER_RC_PATH.write_text(rc, encoding="utf-8")

    # 5. beside.iss
    if PACKAGING_ISS_PATH.exists():
        iss = PACKAGING_ISS_PATH.read_text(encoding="utf-8")
        iss = re.sub(r'#define MyAppVersion\s+".*"', f'#define MyAppVersion "{new_version}"', iss)
        PACKAGING_ISS_PATH.write_text(iss, encoding="utf-8")

    # 6. version.dart & web/src/release.ts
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
    # 1. windows.json
    if WIN_MANIFEST_PATH.exists():
        w_rel = json.loads(WIN_MANIFEST_PATH.read_text(encoding="utf-8"))
        if w_rel.get("version") != expected_ver:
            mismatches.append(f"windows.json version ({w_rel.get('version')}) != {expected_ver}")
        if w_rel.get("buildNumber") != expected_code:
            mismatches.append(f"windows.json buildNumber ({w_rel.get('buildNumber')}) != {expected_code}")

    # 2. Cargo.toml
    if CARGO_TOML_PATH.exists():
        cargo_content = CARGO_TOML_PATH.read_text(encoding="utf-8")
        m = re.search(r'^version\s*=\s*"([^"]+)"', cargo_content, re.M)
        if m and m.group(1) != expected_ver:
            mismatches.append(f"Cargo.toml version ({m.group(1)}) != {expected_ver}")

    # 3. Runner.rc
    if RUNNER_RC_PATH.exists():
        rc_content = RUNNER_RC_PATH.read_text(encoding="utf-8")
        m_str = re.search(r'#define VERSION_AS_STRING\s+"([^"]+)"', rc_content)
        if m_str and m_str.group(1) != expected_ver:
            mismatches.append(f"Runner.rc VERSION_AS_STRING ({m_str.group(1)}) != {expected_ver}")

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

def find_inno_setup() -> pathlib.Path:
    env_inno = os.environ.get("INNO_SETUP_PATH")
    candidates = []
    if env_inno:
        candidates.append(pathlib.Path(env_inno))
        candidates.append(pathlib.Path(env_inno) / "ISCC.exe")

    local_app_data = os.environ.get("LOCALAPPDATA", "")
    if local_app_data:
        candidates.append(pathlib.Path(local_app_data) / "Programs" / "Inno Setup 6" / "ISCC.exe")

    candidates.extend([
        pathlib.Path("C:/Program Files (x86)/Inno Setup 6/ISCC.exe"),
        pathlib.Path("C:/Program Files/Inno Setup 6/ISCC.exe"),
    ])

    tool = find_tool("ISCC.exe", candidates)
    if not tool:
        print(f"\n{c_red('PREFLIGHT ERROR')}: Inno Setup 6 compiler (ISCC.exe) not found.", file=sys.stderr)
        print("Install Inno Setup 6 from https://jrsoftware.org/isdl.php or set INNO_SETUP_PATH env var.", file=sys.stderr)
        sys.exit(1)
    return tool

def find_signtool() -> pathlib.Path | None:
    sdk_roots = [
        pathlib.Path("C:/Program Files (x86)/Windows Kits/10/bin"),
        pathlib.Path("C:/Program Files/Windows Kits/10/bin")
    ]
    candidates = []
    for root in sdk_roots:
        if root.exists():
            candidates.extend(sorted(root.glob("*/x64/signtool.exe"), reverse=True))

    return find_tool("signtool.exe", candidates)

def kill_running_instances():
    if os.name == "nt":
        for exe_name in ["Beside.exe", "app.exe"]:
            try:
                subprocess.run(["taskkill", "/F", "/IM", exe_name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except Exception:
                pass
        time.sleep(0.5)

def parse_args():
    parser = argparse.ArgumentParser(description="Beside Production Windows Build & Packaging Script")
    parser.add_argument("--version", type=str, help="Update all project manifests to this version (e.g. 0.1.0) before building")
    parser.add_argument("--skip-clean", action="store_true", help="Skip flutter clean / target clean steps")
    parser.add_argument("--skip-tests", action="store_true", help="Skip cargo test and flutter test")
    parser.add_argument("--dry-run", action="store_true", help="Print commands without executing them")
    parser.add_argument("--verbose", action="store_true", help="Show full compiler and tool outputs")
    return parser.parse_args()

def main():
    args = parse_args()
    total_steps = 7

    kill_running_instances()

    print("=" * 64)
    print(c_bold("Beside Windows Production Build & Packaging Pipeline"))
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
        print(f"Target Release Version: {c_green(current_ver)} (build {current_code})")

    # Step 2: Preflight Checks
    with BuildTimer("Preflight Toolchain Audits", 2, total_steps):
        flutter_bin, dart_bin = find_flutter()
        cargo_bin = find_tool("cargo.exe", []) or find_tool("cargo", [])
        git_bin = find_tool("git.exe", []) or find_tool("git", [])
        iscc_bin = find_inno_setup()
        signtool_bin = find_signtool()

        if not cargo_bin:
            print(f"{c_red('ERROR')}: Cargo (Rust) not found in PATH.", file=sys.stderr)
            sys.exit(1)

        # Verify x86_64-pc-windows-msvc
        res = run_cmd(["rustup", "target", "list", "--installed"], verbose=args.verbose, dry_run=args.dry_run)
        if not args.dry_run and "x86_64-pc-windows-msvc" not in res.stdout:
            print(f"{c_red('ERROR')}: Target x86_64-pc-windows-msvc not installed in rustup.", file=sys.stderr)
            sys.exit(1)

        print(f"  Flutter:    {flutter_bin}")
        print(f"  Dart:       {dart_bin}")
        print(f"  Cargo:      {cargo_bin}")
        print(f"  Inno Setup: {iscc_bin}")
        print(f"  SignTool:   {signtool_bin or 'Not found (unsigned builds only)'}")

    # Step 3: Clean & Test
    with BuildTimer("Testing & Quality Gate", 3, total_steps):
        if not args.skip_clean:
            kill_running_instances()
            print("  Running clean tasks...")
            run_cmd([str(flutter_bin), "clean"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run)
            run_cmd([str(flutter_bin), "pub", "get"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run)

        if not args.skip_tests:
            print("  Executing Rust workspace tests...")
            run_cmd(["cargo", "test", "--workspace"], cwd=REPO_ROOT, verbose=args.verbose, dry_run=args.dry_run)
            print("  Executing Flutter analysis...")
            run_cmd([str(flutter_bin), "analyze"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run)
            print("  Executing Flutter unit & widget tests...")
            run_cmd([str(flutter_bin), "test"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run)
        else:
            print("  [SKIP] Quality tests skipped via --skip-tests")

    # Step 4: Production Compilations
    with BuildTimer("Compiling Rust Core & Windows Desktop App", 4, total_steps):
        kill_running_instances()

        print("  Building Rust core (release)...")
        run_cmd(["cargo", "build", "--package", "beside-core", "--package", "rust_bridge", "--release"], cwd=REPO_ROOT, verbose=args.verbose, dry_run=args.dry_run)

        symbols_dir = REPO_ROOT / "release" / "symbols" / current_ver / "windows"
        symbols_dir.mkdir(parents=True, exist_ok=True)

        print("  Building Flutter Windows Desktop (release, obfuscated)...")
        flutter_build_cmd = [
            str(flutter_bin),
            "build",
            "windows",
            "--release",
            "--obfuscate",
            f"--split-debug-info={symbols_dir}"
        ]
        run_cmd(flutter_build_cmd, cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run)

        # Audit build output directory
        if not args.dry_run:
            if not WIN_BUILD_RELEASE_DIR.exists():
                raise FileNotFoundError(f"Build output directory does not exist: {WIN_BUILD_RELEASE_DIR}")

            closr_exe = WIN_BUILD_RELEASE_DIR / "Closr.exe"
            if not closr_exe.exists():
                raise FileNotFoundError(f"Closr.exe was not created in {WIN_BUILD_RELEASE_DIR}")

            # Check for any stray app.exe
            stray_app_exe = WIN_BUILD_RELEASE_DIR / "app.exe"
            if stray_app_exe.exists():
                print(f"{c_yellow('WARNING')}: Found stray app.exe. Removing...")
                stray_app_exe.unlink()

            exes = list(WIN_BUILD_RELEASE_DIR.glob("*.exe"))
            if len(exes) != 1 or exes[0].name.lower() != "closr.exe":
                raise RuntimeError(f"Expected exactly 1 executable (Closr.exe), found: {[e.name for e in exes]}")

    # Step 5: Staging & Code Signing
    stage_dir = REPO_ROOT / "build" / "stage_windows"
    with BuildTimer("Staging & Code Signing", 5, total_steps):
        if stage_dir.exists():
            shutil.rmtree(stage_dir, ignore_errors=True)
        stage_dir.mkdir(parents=True, exist_ok=True)

        if not args.dry_run:
            # Copy Closr.exe
            shutil.copy2(WIN_BUILD_RELEASE_DIR / "Closr.exe", stage_dir / "Closr.exe")

            # Copy DLLs
            for dll in WIN_BUILD_RELEASE_DIR.glob("*.dll"):
                shutil.copy2(dll, stage_dir / dll.name)

            # Copy native_assets.json if present
            native_assets = WIN_BUILD_RELEASE_DIR / "native_assets.json"
            if native_assets.exists():
                shutil.copy2(native_assets, stage_dir / "native_assets.json")

            # Copy data directory (filtered)
            src_data = WIN_BUILD_RELEASE_DIR / "data"
            dest_data = stage_dir / "data"
            dest_data.mkdir(parents=True, exist_ok=True)
            for root, dirs, files in os.walk(src_data):
                rel_path = pathlib.Path(root).relative_to(src_data)
                target_dir = dest_data / rel_path
                target_dir.mkdir(parents=True, exist_ok=True)
                for f in files:
                    ext = pathlib.Path(f).suffix.lower()
                    if ext in FORBIDDEN_EXTENSIONS or f.lower() in FORBIDDEN_FILENAMES:
                        continue
                    shutil.copy2(pathlib.Path(root) / f, target_dir / f)

            # Copy LICENSE and README from public-repo
            pub_license = REPO_ROOT / "public-repo" / "LICENSE"
            if pub_license.exists():
                shutil.copy2(pub_license, stage_dir / "LICENSE.txt")
            pub_readme = REPO_ROOT / "public-repo" / "README.md"
            if pub_readme.exists():
                shutil.copy2(pub_readme, stage_dir / "README.md")

        # Code Signing
        sign_pfx = os.environ.get("CLOSR_SIGN_PFX") or os.environ.get("BESIDE_SIGN_PFX")
        sign_pass = os.environ.get("CLOSR_SIGN_PASSWORD") or os.environ.get("BESIDE_SIGN_PASSWORD")
        sign_thumbprint = os.environ.get("CLOSR_SIGN_THUMBPRINT") or os.environ.get("BESIDE_SIGN_THUMBPRINT")

        if signtool_bin and (sign_pfx or sign_thumbprint):
            print("  Signing staged binaries with signtool...")
            sign_cmd = [str(signtool_bin), "sign", "/fd", "sha256", "/tr", "http://timestamp.digicert.com", "/td", "sha256"]
            if sign_pfx:
                sign_cmd.extend(["/f", sign_pfx])
                if sign_pass:
                    sign_cmd.extend(["/p", sign_pass])
            elif sign_thumbprint:
                sign_cmd.extend(["/sha1", sign_thumbprint])

            # Sign DLLs and Beside.exe
            for target_bin in stage_dir.glob("*.exe"):
                run_cmd(sign_cmd + [str(target_bin)], verbose=args.verbose, dry_run=args.dry_run)
            for target_bin in stage_dir.glob("*.dll"):
                run_cmd(sign_cmd + [str(target_bin)], verbose=args.verbose, dry_run=args.dry_run)
        else:
            print(f"  {c_yellow('NOTICE')}: {c_bold('UNSIGNED BUILD')} (no signing certificate configured). Continuing.")

    # Step 6: Packaging Portable ZIP & Inno Setup Installer
    release_out_dir = REPO_ROOT / "release" / current_ver
    release_out_dir.mkdir(parents=True, exist_ok=True)
    temp_pack_dir = REPO_ROOT / "build" / "temp_packaging"
    if temp_pack_dir.exists():
        shutil.rmtree(temp_pack_dir, ignore_errors=True)
    temp_pack_dir.mkdir(parents=True, exist_ok=True)

    zip_filename = f"Closr-v{current_ver}-Windows-x64.zip"
    installer_filename = f"Closr-Setup-v{current_ver}-x64.exe"
    temp_zip_path = temp_pack_dir / zip_filename
    temp_installer_path = temp_pack_dir / installer_filename

    with BuildTimer("Packaging Portable ZIP & Inno Setup Installer", 6, total_steps):
        # 1. Create Portable ZIP
        print(f"  Creating {zip_filename}...")
        if not args.dry_run:
            with zipfile.ZipFile(temp_zip_path, "w", zipfile.ZIP_DEFLATED) as zf:
                for root, dirs, files in os.walk(stage_dir):
                    for file in files:
                        full_f = pathlib.Path(root) / file
                        arcname = full_f.relative_to(stage_dir)
                        zf.write(full_f, arcname)

        # 2. Compile Inno Setup Installer
        print(f"  Compiling {installer_filename} via Inno Setup...")
        iscc_cmd = [
            str(iscc_bin),
            "/Q",
            f"/DMyAppVersion={current_ver}",
            f"/DMyAppSourceDir={stage_dir}",
            f"/DOutputDir={temp_pack_dir}",
            str(PACKAGING_ISS_PATH)
        ]
        run_cmd(iscc_cmd, verbose=args.verbose, dry_run=args.dry_run)

        # Sign the installer if configured
        if not args.dry_run and signtool_bin and (sign_pfx or sign_thumbprint) and temp_installer_path.exists():
            print("  Signing installer executable...")
            sign_cmd = [str(signtool_bin), "sign", "/fd", "sha256", "/tr", "http://timestamp.digicert.com", "/td", "sha256"]
            if sign_pfx:
                sign_cmd.extend(["/f", sign_pfx])
                if sign_pass:
                    sign_cmd.extend(["/p", sign_pass])
            elif sign_thumbprint:
                sign_cmd.extend(["/sha1", sign_thumbprint])
            run_cmd(sign_cmd + [str(temp_installer_path)], verbose=args.verbose, dry_run=args.dry_run)

        # Atomic move to release/<version>/
        if not args.dry_run:
            final_zip = release_out_dir / zip_filename
            final_installer = release_out_dir / installer_filename
            if final_zip.exists(): final_zip.unlink()
            if final_installer.exists(): final_installer.unlink()
            shutil.move(str(temp_zip_path), str(final_zip))
            shutil.move(str(temp_installer_path), str(final_installer))

            # Also mirror to dist/ for compatibility with existing deployment scripts
            dist_dir = REPO_ROOT / "dist"
            dist_dir.mkdir(parents=True, exist_ok=True)
            shutil.copy2(final_zip, dist_dir / zip_filename)
            shutil.copy2(final_installer, dist_dir / installer_filename)

    # Step 7: Verification, Smoke Test & Checksums
    with BuildTimer("Verification, Smoke Test & Checksum Registration", 7, total_steps):
        if not args.dry_run:
            final_zip = release_out_dir / zip_filename
            final_installer = release_out_dir / installer_filename

            # 1. Audit ZIP contents
            with zipfile.ZipFile(final_zip, "r") as zf:
                names = zf.namelist()
                if "Closr.exe" not in names:
                    raise RuntimeError("Closr.exe missing from portable ZIP package")
                forbidden_in_zip = [n for n in names if any(n.lower().endswith(ext) for ext in FORBIDDEN_EXTENSIONS)]
                if forbidden_in_zip:
                    raise RuntimeError(f"Forbidden files found in portable ZIP: {forbidden_in_zip}")

            # 2. Smoke Test staged Closr.exe
            staged_exe = stage_dir / "Closr.exe"
            print("  Running smoke test on staged Closr.exe --minimized...")
            smoke_proc = subprocess.Popen([str(staged_exe), "--minimized"], cwd=str(stage_dir))
            time.sleep(1.8)
            poll = smoke_proc.poll()
            if poll is not None and poll != 0:
                raise RuntimeError(f"Smoke test failed: Closr.exe exited prematurely with code {poll}")
            smoke_proc.terminate()
            try:
                smoke_proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                smoke_proc.kill()
            print("  Smoke test: Closr.exe started and terminated cleanly.")

            # 3. Compute Hashes
            installer_size = final_installer.stat().st_size
            installer_hash = compute_sha256(final_installer)
            zip_size = final_zip.stat().st_size
            zip_hash = compute_sha256(final_zip)

            # Update release/<version>/SHA256SUMS.txt
            sums_path = release_out_dir / "SHA256SUMS.txt"
            existing_lines = {}
            if sums_path.exists():
                for line in sums_path.read_text(encoding="utf-8").splitlines():
                    parts = line.strip().split()
                    if len(parts) == 2:
                        existing_lines[parts[1]] = parts[0]

            existing_lines[installer_filename] = installer_hash
            existing_lines[zip_filename] = zip_hash

            sums_content = "\n".join(f"{h}  {fn}" for fn, h in sorted(existing_lines.items())) + "\n"
            sums_path.write_text(sums_content, encoding="utf-8")

            # Mirror SHA256SUMS.txt to dist/
            (REPO_ROOT / "dist" / "SHA256SUMS.txt").write_text(sums_content, encoding="utf-8")

            # Update release-manifests/windows.json
            if WIN_MANIFEST_PATH.exists():
                w_rel = json.loads(WIN_MANIFEST_PATH.read_text(encoding="utf-8"))
                if "artifacts" in w_rel:
                    if "installer" in w_rel["artifacts"]:
                        w_rel["artifacts"]["installer"]["filename"] = installer_filename
                        w_rel["artifacts"]["installer"]["sizeBytes"] = installer_size
                        w_rel["artifacts"]["installer"]["sizeDisplay"] = format_bytes(installer_size)
                        w_rel["artifacts"]["installer"]["sha256"] = installer_hash
                    if "portable" in w_rel["artifacts"]:
                        w_rel["artifacts"]["portable"]["filename"] = zip_filename
                        w_rel["artifacts"]["portable"]["sizeBytes"] = zip_size
                        w_rel["artifacts"]["portable"]["sizeDisplay"] = format_bytes(zip_size)
                        w_rel["artifacts"]["portable"]["sha256"] = zip_hash
                WIN_MANIFEST_PATH.write_text(json.dumps(w_rel, indent=2) + "\n", encoding="utf-8")

            # Update release.json
            if RELEASE_JSON_PATH.exists():
                rel = json.loads(RELEASE_JSON_PATH.read_text(encoding="utf-8"))
                rel["artifacts"]["windowsInstaller"]["filename"] = installer_filename
                rel["artifacts"]["windowsInstaller"]["sizeBytes"] = installer_size
                rel["artifacts"]["windowsInstaller"]["sizeDisplay"] = format_bytes(installer_size)
                rel["artifacts"]["windowsInstaller"]["sha256"] = installer_hash

                rel["artifacts"]["windowsZip"]["filename"] = zip_filename
                rel["artifacts"]["windowsZip"]["sizeBytes"] = zip_size
                rel["artifacts"]["windowsZip"]["sizeDisplay"] = format_bytes(zip_size)
                rel["artifacts"]["windowsZip"]["sha256"] = zip_hash

                RELEASE_JSON_PATH.write_text(json.dumps(rel, indent=2) + "\n", encoding="utf-8")

                # Re-sync worker and dart files
                write_web_release_ts(rel)

    # Clean up stage dirs
    if stage_dir.exists():
        shutil.rmtree(stage_dir, ignore_errors=True)
    if temp_pack_dir.exists():
        shutil.rmtree(temp_pack_dir, ignore_errors=True)

    # Summary Table
    print("\n" + "=" * 80)
    print(c_bold("PRODUCTION WINDOWS BUILD SUMMARY"))
    print("=" * 80)
    print(f"{'Artifact File':<36} | {'Size':<10} | {'SHA-256 Checksum':<64}")
    print("-" * 116)
    if not args.dry_run:
        final_inst = release_out_dir / installer_filename
        final_zp = release_out_dir / zip_filename
        print(f"{installer_filename:<36} | {format_bytes(final_inst.stat().st_size):<10} | {compute_sha256(final_inst)}")
        print(f"{zip_filename:<36} | {format_bytes(final_zp.stat().st_size):<10} | {compute_sha256(final_zp)}")
    else:
        print(f"{installer_filename:<36} | {'(dry run)':<10} | {'-' * 64}")
        print(f"{zip_filename:<36} | {'(dry run)':<10} | {'-' * 64}")
    print("=" * 80)
    print(f"Output directory: {c_green(str(release_out_dir))}\n")

if __name__ == "__main__":
    main()
