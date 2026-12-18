#!/usr/bin/env python3
"""
Beside — Microsoft Store (MSIX) Build & Packaging Script

Reads base semver and buildNumber from app-windows/pubspec.yaml and computes a
4-part MSIX identity version (Major.Minor.Build.0), enforces strict monotonic
increase over packaging/windows-store/last_store_version.json, builds Rust
with `--features rust_bridge/store` and Flutter with
`--dart-define=BESIDE_DISTRIBUTION=store`, then produces:
  (a) Self-signed local test MSIX (+ public .cer for local installation)
  (b) Unsigned Microsoft Store upload MSIX (when --simulate none)

Standard library only. Python 3.9+.
"""

import argparse
import datetime
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import time
from xml.sax.saxutils import escape as xml_escape

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = REPO_ROOT / "app-windows"
PUBSPEC_PATH = APP_DIR / "pubspec.yaml"
WIN_BUILD_RELEASE_DIR = APP_DIR / "build" / "windows" / "x64" / "runner" / "Release"
STORE_PACKAGING_DIR = REPO_ROOT / "packaging" / "windows-store"
CONTEXT_MENU_SRC_DIR = STORE_PACKAGING_DIR / "context_menu"
CONTEXT_MENU_BUILD_DIR = REPO_ROOT / "build" / "context_menu"
MANIFEST_TEMPLATE_PATH = STORE_PACKAGING_DIR / "AppxManifest.xml.template"
STORE_ASSETS_DIR = STORE_PACKAGING_DIR / "Assets"
STORE_CONFIG_PATH = STORE_PACKAGING_DIR / "store_config.json"
STORE_CONFIG_EXAMPLE_PATH = STORE_PACKAGING_DIR / "store_config.example.json"
LAST_STORE_VERSION_PATH = STORE_PACKAGING_DIR / "last_store_version.json"

DEV_CERT_SUBJECT = "CN=TyranoxDev"
DEV_CERT_FRIENDLY = "Closr Store Local Test"
DEV_CERT_PASS = "ClosrLocalTestCert2026"

FORBIDDEN_EXTENSIONS = {".pdb", ".ilk", ".exp", ".lib", ".log", ".dart", ".rs", ".cpp", ".cc", ".h"}
FORBIDDEN_FILENAMES = {
    "app.exe",
    "log.txt",
    ".env",
    ".env.local",
    ".env.production",
    "appxmanifest.xml",
    "dartjni.dll",
    "vcruntime140.dll",
    "vcruntime140_1.dll",
    "msvcp140.dll",
    "msvcp140_1.dll",
    "msvcp140_2.dll",
    "vccorlib140.dll",
    "concrt140.dll",
    "gumroad.png",
    "itchio.png",
    "sourceforge.png",
}
FORBIDDEN_UPLOAD_SIMULATE_MARKERS = (
    b"simulated-pro",
    b"CLOSR_STORE_SIMULATE=free",
    b"CLOSR_STORE_SIMULATE=pro",
    b"BESIDE_STORE_SIMULATE=free",
    b"BESIDE_STORE_SIMULATE=pro",
    b"Simulated Free mode active",
)
REQUIRED_STORE_KEYS = (
    "identityName",
    "publisher",
    "publisherDisplayName",
    "storeAppId",
    "storeProProductId",
)
DEFAULT_FIREWALL_PROFILE = "domainAndPrivate"
ALLOWED_FIREWALL_PROFILES = ("domain", "private", "domainAndPrivate", "public", "all")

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
    masked = re.sub(r'(/p\s+|password\s+)[^\s]+', r'\1********', cmd_str, flags=re.I)
    if verbose or dry_run:
        print(f"  {c_cyan('$')} {masked}")
    if dry_run:
        return subprocess.CompletedProcess(cmd, 0, "", "")

    cmd_env = os.environ.copy()
    cmd_env.pop("CLOSR_STORE_SIMULATE", None)
    cmd_env.pop("BESIDE_STORE_SIMULATE", None)
    if env:
        cmd_env.update(env)

    proc = subprocess.run(
        cmd,
        cwd=str(cwd),
        env=cmd_env,
        stdout=None if verbose else subprocess.PIPE,
        stderr=None if verbose else subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if proc.returncode != 0:
        if not verbose and proc.stdout:
            print(proc.stdout)
        raise RuntimeError(f"Command failed with exit code {proc.returncode}: {masked}")
    return proc


def pubspec_version_to_msix(major: int, minor: int, patch: int, build_num: int) -> tuple[str, int, str]:
    """Map pubspec X.Y.Z+B to Store-only MSIX quad (X+1).Y.B.0 while keeping semver X.Y.Z."""
    semver = f"{major}.{minor}.{patch}"
    msix_version = f"{major + 1}.{minor}.{build_num}.0"
    parse_msix_quad(msix_version)
    return semver, build_num, msix_version


def parse_pubspec_version_text(content: str, source: str = "pubspec.yaml") -> tuple[str, int, str]:
    m = re.search(r"^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)", content, re.M)
    if not m:
        raise RuntimeError(f"Could not parse version: X.Y.Z+B from {source}")
    major, minor, patch, build_num = int(m.group(1)), int(m.group(2)), int(m.group(3)), int(m.group(4))
    return pubspec_version_to_msix(major, minor, patch, build_num)


def parse_pubspec_msix_version() -> tuple[str, int, str]:
    return parse_pubspec_version_text(PUBSPEC_PATH.read_text(encoding="utf-8"), str(PUBSPEC_PATH))


def parse_msix_quad(ver_str: str, *, allow_zero_major: bool = False) -> tuple[int, int, int, int]:
    parts = ver_str.strip().split(".")
    if len(parts) != 4 or not all(p.isdigit() for p in parts):
        raise ValueError(f"Invalid 4-part MSIX version '{ver_str}' (expected A.B.C.0)")
    nums = tuple(int(p) for p in parts)
    for n in nums:
        if n < 0 or n > 65535:
            raise ValueError(f"MSIX version component out of 0..65535 range in '{ver_str}'")
    if not allow_zero_major and nums[0] < 1:
        raise ValueError(f"Microsoft Store requires the 1st MSIX version part (Major) to be >= 1 (got '{ver_str}')")
    if nums[3] != 0:
        raise ValueError(f"Microsoft Store requires the 4th MSIX version part to be 0 (got '{ver_str}')")
    return nums  # type: ignore[return-value]


def verify_monotonic_store_version(msix_version: str, record_version: bool, dry_run: bool):
    computed_quad = parse_msix_quad(msix_version)
    if not LAST_STORE_VERSION_PATH.exists():
        raise FileNotFoundError(f"Missing tracked Store version floor file: {LAST_STORE_VERSION_PATH}")

    floor_data = json.loads(LAST_STORE_VERSION_PATH.read_text(encoding="utf-8"))
    last_ver_str = floor_data.get("lastStoreVersion", "").strip()
    last_quad = parse_msix_quad(last_ver_str, allow_zero_major=True)

    if computed_quad <= last_quad:
        raise RuntimeError(
            f"Computed MSIX version {msix_version} is not strictly greater than "
            f"last recorded Store version {last_ver_str} in {LAST_STORE_VERSION_PATH}. "
            f"Increment +{computed_quad[2]} in app-windows/pubspec.yaml."
        )

    print(f"  Store version check: {c_green(msix_version)} > last recorded {last_ver_str} (OK)")

    if record_version and not dry_run:
        floor_data["lastStoreVersion"] = msix_version
        floor_data["updatedAt"] = datetime.date.today().isoformat()
        LAST_STORE_VERSION_PATH.write_text(json.dumps(floor_data, indent=2) + "\n", encoding="utf-8")
        print(f"  Recorded {msix_version} in {LAST_STORE_VERSION_PATH}")


def load_store_config() -> tuple[dict, bool]:
    using_example = False
    if STORE_CONFIG_PATH.exists():
        cfg = json.loads(STORE_CONFIG_PATH.read_text(encoding="utf-8"))
    elif STORE_CONFIG_EXAMPLE_PATH.exists():
        cfg = json.loads(STORE_CONFIG_EXAMPLE_PATH.read_text(encoding="utf-8"))
        using_example = True
    else:
        raise FileNotFoundError("Neither store_config.json nor store_config.example.json exists.")

    env_overrides = {
        "identityName": os.environ.get("CLOSR_STORE_IDENTITY_NAME"),
        "publisher": os.environ.get("CLOSR_STORE_PUBLISHER"),
        "publisherDisplayName": os.environ.get("CLOSR_STORE_PUBLISHER_DISPLAY_NAME"),
        "storeAppId": os.environ.get("CLOSR_STORE_APP_ID"),
        "storeProProductId": os.environ.get("CLOSR_STORE_PRO_ID"),
    }
    for k, v in env_overrides.items():
        if v and v.strip():
            cfg[k] = v.strip()
            using_example = False

    fw_profile = (
        os.environ.get("CLOSR_STORE_FIREWALL_PROFILE")
        or str(cfg.get("firewallProfile", ""))
        or DEFAULT_FIREWALL_PROFILE
    ).strip()
    if fw_profile not in ALLOWED_FIREWALL_PROFILES:
        raise ValueError(
            f"Invalid firewallProfile {fw_profile!r}; expected one of {ALLOWED_FIREWALL_PROFILES}"
        )
    cfg["firewallProfile"] = fw_profile

    return cfg, using_example


def is_placeholder_store_value(key: str, val: str, example_cfg: dict) -> bool:
    cleaned = (val or "").strip()
    if not cleaned:
        return True
    example_val = str(example_cfg.get(key, "")).strip()
    if example_val and cleaned == example_val:
        return True
    lower = cleaned.lower()
    return any(tok in lower for tok in ("placeholder", "todo", "changeme", "00000000"))


def validate_store_config(cfg: dict, simulate: str):
    example_cfg = {}
    if STORE_CONFIG_EXAMPLE_PATH.exists():
        example_cfg = json.loads(STORE_CONFIG_EXAMPLE_PATH.read_text(encoding="utf-8"))

    invalid = [
        k for k in REQUIRED_STORE_KEYS
        if is_placeholder_store_value(k, str(cfg.get(k, "")), example_cfg)
    ]
    if invalid and simulate == "none":
        keys_str = ", ".join(invalid)
        raise RuntimeError(
            f"Store build (--simulate none) requires non-placeholder Partner Center values "
            f"for: {keys_str}. Fill in packaging/windows-store/store_config.json (or set "
            f"CLOSR_STORE_* environment variables), or pass --simulate free|pro for local test builds."
        )


def find_sdk_tool(exe_name: str) -> pathlib.Path:
    which = shutil.which(exe_name)
    if which:
        return pathlib.Path(which)

    sdk_roots = [
        pathlib.Path("C:/Program Files (x86)/Windows Kits/10/bin"),
        pathlib.Path("C:/Program Files/Windows Kits/10/bin"),
    ]
    candidates = []
    for root in sdk_roots:
        if root.exists():
            candidates.extend(sorted(root.glob(f"*/x64/{exe_name}"), reverse=True))
    for c in candidates:
        if c.is_file():
            return c
    raise FileNotFoundError(f"{exe_name} not found in PATH or Windows Kits 10 bin/*/x64")


def find_flutter() -> pathlib.Path:
    bat = shutil.which("flutter.bat") or shutil.which("flutter")
    if bat and pathlib.Path(bat).exists():
        return pathlib.Path(bat)
    env_root = os.environ.get("FLUTTER_ROOT") or os.environ.get("FLUTTER_HOME")
    if env_root:
        cand = pathlib.Path(env_root) / "bin" / "flutter.bat"
        if cand.exists():
            return cand
    cand_default = pathlib.Path("C:/Softwares/flutter/bin/flutter.bat")
    if cand_default.exists():
        return cand_default
    raise FileNotFoundError("flutter.bat not found in PATH, FLUTTER_ROOT, or C:/Softwares/flutter/bin")


def render_manifest(
    dest_path: pathlib.Path,
    identity_name: str,
    publisher: str,
    publisher_display_name: str,
    msix_version: str,
    firewall_profile: str = DEFAULT_FIREWALL_PROFILE,
):
    tpl = MANIFEST_TEMPLATE_PATH.read_text(encoding="utf-8")
    rendered = (
        tpl.replace("__STORE_IDENTITY_NAME__", xml_escape(identity_name))
        .replace("__STORE_PUBLISHER__", xml_escape(publisher))
        .replace("__STORE_PUBLISHER_DISPLAY_NAME__", xml_escape(publisher_display_name))
        .replace("__MSIX_VERSION__", xml_escape(msix_version))
        .replace("__STORE_FIREWALL_PROFILE__", xml_escape(firewall_profile))
    )
    dest_path.write_text(rendered, encoding="utf-8")


def ensure_dev_test_cert(pfx_path: pathlib.Path, cer_path: pathlib.Path, verbose: bool, dry_run: bool):
    if dry_run:
        return
    pfx_path.parent.mkdir(parents=True, exist_ok=True)
    cer_path.parent.mkdir(parents=True, exist_ok=True)

    if pfx_path.exists() and cer_path.exists():
        return

    ps_script = f"""
$ErrorActionPreference = 'Stop'
$existing = Get-ChildItem Cert:\\CurrentUser\\My | Where-Object {{
    $_.Subject -eq '{DEV_CERT_SUBJECT}' -and $_.FriendlyName -eq '{DEV_CERT_FRIENDLY}' -and $_.HasPrivateKey
}} | Sort-Object NotAfter -Descending | Select-Object -First 1
if (-not $existing) {{
    $existing = New-SelfSignedCertificate `
        -Type Custom `
        -Subject '{DEV_CERT_SUBJECT}' `
        -KeyUsage DigitalSignature `
        -FriendlyName '{DEV_CERT_FRIENDLY}' `
        -CertStoreLocation 'Cert:\\CurrentUser\\My' `
        -TextExtension @('2.5.29.37={{text}}1.3.6.1.5.5.7.3.3', '2.5.29.19={{text}}')
}}
$pwd = ConvertTo-SecureString -String '{DEV_CERT_PASS}' -Force -AsPlainText
Export-PfxCertificate -Cert $existing -FilePath '{str(pfx_path)}' -Password $pwd | Out-Null
Export-Certificate -Cert $existing -FilePath '{str(cer_path)}' -Type CERT | Out-Null
"""
    run_cmd(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_script],
            verbose=verbose, dry_run=dry_run)


def kill_running_instances():
    if os.name == "nt":
        for exe_name in ["Beside.exe", "app.exe"]:
            subprocess.run(["taskkill", "/F", "/IM", exe_name],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(0.3)


def generate_store_pri(makepri_bin: pathlib.Path, stage_dir: pathlib.Path, *, verbose: bool, dry_run: bool) -> None:
    """Compile resources.pri so Windows resolves altform-unplated taskbar icons without a colored tile plate."""
    pri_config = REPO_ROOT / "build" / "priconfig.xml"
    pri_out = stage_dir / "resources.pri"
    if not dry_run:
        pri_config.parent.mkdir(parents=True, exist_ok=True)
        if pri_config.exists():
            pri_config.unlink()
        if pri_out.exists():
            pri_out.unlink()
    run_cmd([str(makepri_bin), "createconfig", "/cf", str(pri_config), "/dq", "en-US", "/o"],
            verbose=verbose, dry_run=dry_run)
    run_cmd([str(makepri_bin), "new", "/pr", str(stage_dir), "/cf", str(pri_config), "/mn", str(stage_dir / "AppxManifest.xml"), "/of", str(pri_out), "/o"],
            verbose=verbose, dry_run=dry_run)


def verify_no_simulate_in_upload_stage(stage_dir: pathlib.Path):
    matches: list[tuple[str, str]] = []
    for root, _, files in os.walk(stage_dir):
        for fn in files:
            fpath = pathlib.Path(root) / fn
            try:
                raw = fpath.read_bytes()
            except OSError:
                continue
            for marker in FORBIDDEN_UPLOAD_SIMULATE_MARKERS:
                if marker in raw:
                    rel = str(fpath.relative_to(stage_dir))
                    matches.append((rel, marker.decode("ascii", errors="replace")))
    if matches:
        details = ", ".join(f"{rel} ({m})" for rel, m in matches)
        raise RuntimeError(
            "Refusing Store-upload MSIX: simulated licensing marker(s) found in staged upload output: "
            + details
        )
    print("  Upload stage scan: zero BESIDE_STORE_SIMULATE markers found (OK).")


def ensure_no_simulate_env_var():
    for var_name in ("CLOSR_STORE_SIMULATE", "BESIDE_STORE_SIMULATE"):
        raw_env = os.environ.get(var_name, "").strip()
        if raw_env:
            raise RuntimeError(
                f"Refusing to run while {var_name}={raw_env!r} is set in the environment. "
                f"Unset {var_name} for Store upload builds, or pass --simulate free|pro explicitly for local test MSIX builds."
            )


def parse_args():
    parser = argparse.ArgumentParser(description="Beside Microsoft Store (MSIX) Build & Packaging Pipeline")
    parser.add_argument("--simulate", choices=["none", "free", "pro"], default="none",
                        help="Compile with BESIDE_STORE_SIMULATE=free|pro (test MSIX only; disables Store-upload MSIX)")
    parser.add_argument("--skip-tests", action="store_true", help="Skip Rust and Flutter test suites")
    parser.add_argument("--skip-clean", action="store_true", help="Skip flutter clean / pub get")
    parser.add_argument("--keep-stage", action="store_true",
                        help="Keep build/stage_windows_store after packing the MSIX (deleted by default)")
    parser.add_argument("--record-version", action="store_true",
                        help="Persist the new MSIX version to packaging/windows-store/last_store_version.json on success")
    parser.add_argument("--dry-run", action="store_true", help="Print steps without executing builds")
    parser.add_argument("--verbose", action="store_true", help="Print full compiler output")
    return parser.parse_args()


def main():
    ensure_no_simulate_env_var()
    args = parse_args()
    total_steps = 7
    kill_running_instances()

    print("=" * 68)
    print(c_bold("Beside Microsoft Store (MSIX) Build & Packaging Pipeline"))
    print("=" * 68)

    # Step 1: Version & Monotonic Check
    with BuildTimer("Store Version Computation & Monotonic Guard", 1, total_steps):
        semver, build_num, msix_version = parse_pubspec_msix_version()
        print(f"  pubspec.yaml: {semver}+{build_num} -> MSIX Version: {c_green(msix_version)}")
        verify_monotonic_store_version(msix_version, record_version=False, dry_run=args.dry_run)

    # Step 2: Store Config & Preflight Tool Audit
    with BuildTimer("Store Config & Preflight Toolchain Audit", 2, total_steps):
        store_cfg, using_example = load_store_config()
        validate_store_config(store_cfg, args.simulate)
        if using_example:
            print(f"  {c_yellow('NOTICE')}: Using placeholder Partner Center values from store_config.example.json (--simulate={args.simulate}).")

        flutter_bin = find_flutter()
        cargo_bin = shutil.which("cargo.exe") or shutil.which("cargo")
        if not cargo_bin:
            raise FileNotFoundError("cargo not found in PATH")
        makeappx_bin = find_sdk_tool("makeappx.exe")
        makepri_bin = find_sdk_tool("makepri.exe")
        signtool_bin = find_sdk_tool("signtool.exe")

        for asset_name in ("Square44x44Logo.png", "Square150x150Logo.png", "StoreLogo.png", "Wide310x150Logo.png"):
            if not (STORE_ASSETS_DIR / asset_name).is_file():
                raise FileNotFoundError(f"Missing Store logo asset: {STORE_ASSETS_DIR / asset_name}")

        if not MANIFEST_TEMPLATE_PATH.is_file():
            raise FileNotFoundError(f"Missing AppxManifest template: {MANIFEST_TEMPLATE_PATH}")

        print(f"  Flutter:  {flutter_bin}")
        print(f"  Cargo:    {cargo_bin}")
        print(f"  MakeAppx: {makeappx_bin}")
        print(f"  SignTool: {signtool_bin}")
        print(f"  Simulate: {args.simulate}")

    # Step 3: Quality & Test Gate
    with BuildTimer("Rust Store-Feature & Flutter Test Gate", 3, total_steps):
        if not args.skip_clean:
            run_cmd([str(flutter_bin), "clean"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run)
            run_cmd([str(flutter_bin), "pub", "get"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run)

        if not args.skip_tests:
            print("  Running Rust workspace tests (default direct features)...")
            run_cmd(["cargo", "test", "--workspace"], cwd=REPO_ROOT, verbose=args.verbose, dry_run=args.dry_run)
            print("  Running Rust workspace tests (--features beside-core/store,rust_bridge/store)...")
            run_cmd(["cargo", "test", "--workspace", "--features", "beside-core/store,rust_bridge/store"],
                    cwd=REPO_ROOT, verbose=args.verbose, dry_run=args.dry_run)
            print("  Running Flutter analyze...")
            run_cmd([str(flutter_bin), "analyze"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run)
            print("  Running Flutter widget & unit tests...")
            run_cmd([str(flutter_bin), "test"], cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run)
        else:
            print("  [SKIP] Test suites skipped via --skip-tests")

    # Step 4: Compile Rust (feature=store) & Flutter Windows Release (BESIDE_DISTRIBUTION=store)
    with BuildTimer("Compiling Store Rust Core & Flutter Windows Release", 4, total_steps):
        kill_running_instances()
        print("  Building beside-core + rust_bridge (release, --features rust_bridge/store)...")
        run_cmd(["cargo", "build", "--package", "beside-core", "--package", "rust_bridge",
                 "--release", "--features", "rust_bridge/store"],
                cwd=REPO_ROOT, verbose=args.verbose, dry_run=args.dry_run)

        symbols_dir = REPO_ROOT / "release" / "symbols" / f"{semver}-store" / "windows"
        symbols_dir.mkdir(parents=True, exist_ok=True)

        flutter_cmd = [
            str(flutter_bin),
            "build",
            "windows",
            "--release",
            "--obfuscate",
            f"--split-debug-info={symbols_dir}",
            "--dart-define=CLOSR_DISTRIBUTION=store",
            f"--dart-define=CLOSR_STORE_APP_ID={store_cfg.get('storeAppId', '')}",
            f"--dart-define=CLOSR_STORE_PRO_ID={store_cfg.get('storeProProductId', '')}",
        ]
        if args.simulate != "none":
            flutter_cmd.append(f"--dart-define=CLOSR_STORE_SIMULATE={args.simulate}")

        print("  Building Flutter Windows Desktop (Store flavor)...")
        run_cmd(flutter_cmd, cwd=APP_DIR, verbose=args.verbose, dry_run=args.dry_run)

        print("  Building ClosrContextMenu.dll (Store IExplorerCommand COM surrogate)...")
        cmake_bin = shutil.which("cmake")
        if not cmake_bin:
            vs_cmake = pathlib.Path(r"C:\Program Files\Microsoft Visual Studio\2022\Community\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe")
            if vs_cmake.is_file():
                cmake_bin = str(vs_cmake)
        if not cmake_bin and not args.dry_run:
            raise FileNotFoundError("cmake.exe not found on PATH or in VS 2022 CMake extension.")
        cmake_exe = cmake_bin or "cmake"
        run_cmd([cmake_exe, "-S", str(CONTEXT_MENU_SRC_DIR), "-B", str(CONTEXT_MENU_BUILD_DIR), "-A", "x64"],
                cwd=REPO_ROOT, verbose=args.verbose, dry_run=args.dry_run)
        run_cmd([cmake_exe, "--build", str(CONTEXT_MENU_BUILD_DIR), "--config", "Release"],
                cwd=REPO_ROOT, verbose=args.verbose, dry_run=args.dry_run)

    # Step 5: Staging & Smoke Test
    stage_dir = REPO_ROOT / "build" / "stage_windows_store"
    with BuildTimer("Staging Store Bundle & Smoke Verification", 5, total_steps):
        if stage_dir.exists():
            shutil.rmtree(stage_dir, ignore_errors=True)
        stage_dir.mkdir(parents=True, exist_ok=True)

        if not args.dry_run:
            if not (WIN_BUILD_RELEASE_DIR / "Closr.exe").is_file():
                raise FileNotFoundError(f"Closr.exe missing from {WIN_BUILD_RELEASE_DIR}")

            shutil.copy2(WIN_BUILD_RELEASE_DIR / "Closr.exe", stage_dir / "Closr.exe")
            context_menu_dll = CONTEXT_MENU_BUILD_DIR / "Release" / "ClosrContextMenu.dll"
            if not context_menu_dll.is_file():
                raise FileNotFoundError(f"ClosrContextMenu.dll missing from {context_menu_dll}")
            shutil.copy2(context_menu_dll, stage_dir / "ClosrContextMenu.dll")
            for dll in WIN_BUILD_RELEASE_DIR.glob("*.dll"):
                if dll.name.lower() not in FORBIDDEN_FILENAMES:
                    shutil.copy2(dll, stage_dir / dll.name)

            native_assets = WIN_BUILD_RELEASE_DIR / "native_assets.json"
            if native_assets.is_file():
                shutil.copy2(native_assets, stage_dir / "native_assets.json")

            src_data = WIN_BUILD_RELEASE_DIR / "data"
            dest_data = stage_dir / "data"
            dest_data.mkdir(parents=True, exist_ok=True)
            for root, _, files in os.walk(src_data):
                rel = pathlib.Path(root).relative_to(src_data)
                target_dir = dest_data / rel
                target_dir.mkdir(parents=True, exist_ok=True)
                for fn in files:
                    ext = pathlib.Path(fn).suffix.lower()
                    if ext in FORBIDDEN_EXTENSIONS or fn.lower() in FORBIDDEN_FILENAMES:
                        continue
                    shutil.copy2(pathlib.Path(root) / fn, target_dir / fn)

            shutil.copytree(STORE_ASSETS_DIR, stage_dir / "Assets", dirs_exist_ok=True)
            public_license = REPO_ROOT / "public-repo" / "LICENSE"
            if public_license.is_file():
                shutil.copy2(public_license, stage_dir / "LICENSE.txt")

            leaked_forbidden = []
            for root, _, files in os.walk(stage_dir):
                for fn in files:
                    if fn.lower() in FORBIDDEN_FILENAMES:
                        leaked_forbidden.append(
                            str((pathlib.Path(root) / fn).relative_to(stage_dir))
                        )
            if leaked_forbidden:
                raise RuntimeError(
                    f"Forbidden files found in staged Store bundle: {leaked_forbidden}"
                )

            if args.simulate == "none":
                verify_no_simulate_in_upload_stage(stage_dir)

            print("  Running smoke test on staged Closr.exe --minimized...")
            smoke_proc = subprocess.Popen([str(stage_dir / "Closr.exe"), "--minimized"], cwd=str(stage_dir))
            time.sleep(1.8)
            poll = smoke_proc.poll()
            if poll is not None and poll != 0:
                raise RuntimeError(f"Smoke test failed: Closr.exe exited prematurely with code {poll}")
            smoke_proc.terminate()
            try:
                smoke_proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                smoke_proc.kill()
            print("  Smoke test passed.")

    # Step 6: Package Self-Signed Test MSIX + Unsigned Store Upload MSIX
    release_store_dir = REPO_ROOT / "release" / "store" / msix_version
    release_store_dir.mkdir(parents=True, exist_ok=True)
    sim_tag = f"-Sim{args.simulate.capitalize()}" if args.simulate != "none" else ""
    test_msix_name = f"Closr-Store-Test{sim_tag}-v{msix_version}-x64.msix"
    test_cer_name = f"Closr-Store-Test-v{msix_version}-x64.cer"
    upload_msix_name = f"Closr-Store-Upload-v{msix_version}-x64.msix"

    test_msix_path = release_store_dir / test_msix_name
    test_cer_path = release_store_dir / test_cer_name
    upload_msix_path = release_store_dir / upload_msix_name
    pfx_path = REPO_ROOT / "build" / "store_dev_cert.pfx"
    manifest_staged_path = stage_dir / "AppxManifest.xml"

    produced = []
    with BuildTimer("Packing & Signing MSIX Deliverables", 6, total_steps):
        # (a) Local self-signed test MSIX
        ensure_dev_test_cert(pfx_path, test_cer_path, verbose=args.verbose, dry_run=args.dry_run)
        base_id = str(store_cfg.get("identityName", "Tyranox.Closr")).strip()
        if args.simulate != "none" and (not base_id or "placeholder" in base_id.lower()):
            base_id = "Tyranox.Closr"
        test_identity_name = f"{base_id}.DevTest"
        if not args.dry_run:
            render_manifest(
                manifest_staged_path,
                identity_name=test_identity_name,
                publisher=DEV_CERT_SUBJECT,
                publisher_display_name="Tyranox (Local Test)",
                msix_version=msix_version,
                firewall_profile=store_cfg["firewallProfile"],
            )
            if test_msix_path.exists():
                test_msix_path.unlink()
        generate_store_pri(makepri_bin, stage_dir, verbose=args.verbose, dry_run=args.dry_run)
        print(f"  Packing local test MSIX: {test_msix_name}...")
        run_cmd([str(makeappx_bin), "pack", "/d", str(stage_dir), "/p", str(test_msix_path), "/o"],
                verbose=args.verbose, dry_run=args.dry_run)
        print(f"  Signing local test MSIX with self-signed cert...")
        run_cmd([str(signtool_bin), "sign", "/fd", "sha256", "/f", str(pfx_path), "/p", DEV_CERT_PASS,
                 str(test_msix_path)], verbose=args.verbose, dry_run=args.dry_run)
        if not args.dry_run:
            produced.append(test_msix_path)
            produced.append(test_cer_path)

        # (b) Unsigned Store-upload MSIX (only when --simulate none)
        if args.simulate == "none":
            if not args.dry_run:
                render_manifest(
                    manifest_staged_path,
                    identity_name=store_cfg["identityName"],
                    publisher=store_cfg["publisher"],
                    publisher_display_name=store_cfg["publisherDisplayName"],
                    msix_version=msix_version,
                    firewall_profile=store_cfg["firewallProfile"],
                )
                verify_no_simulate_in_upload_stage(stage_dir)
                if upload_msix_path.exists():
                    upload_msix_path.unlink()
            generate_store_pri(makepri_bin, stage_dir, verbose=args.verbose, dry_run=args.dry_run)
            print(f"  Packing unsigned Store-upload MSIX: {upload_msix_name}...")
            run_cmd([str(makeappx_bin), "pack", "/d", str(stage_dir), "/p", str(upload_msix_path), "/o"],
                    verbose=args.verbose, dry_run=args.dry_run)
            if not args.dry_run:
                produced.append(upload_msix_path)
        else:
            print(f"  {c_yellow('NOTICE')}: Skipping Store-upload MSIX because --simulate={args.simulate} is active.")
            print(f"  {c_red('WARNING')}: DO NOT UPLOAD {test_msix_name} TO MICROSOFT STORE / PARTNER CENTER (SIMULATED LICENSING BUILD FOR LOCAL TESTING ONLY).")

        if not args.dry_run and not args.keep_stage and stage_dir.exists():
            shutil.rmtree(stage_dir, ignore_errors=True)
            print(f"  Cleaned staging directory: {stage_dir}")

    # Step 7: Final Verification & Summary
    with BuildTimer("Checksum Generation & Summary", 7, total_steps):
        if args.record_version:
            verify_monotonic_store_version(msix_version, record_version=True, dry_run=args.dry_run)
        if not args.dry_run and produced:
            sums_path = release_store_dir / "SHA256SUMS.txt"
            sums_lines = [f"{compute_sha256(p)}  {p.name}" for p in produced if p.exists()]
            sums_path.write_text("\n".join(sums_lines) + "\n", encoding="utf-8")

    print("\n" + "=" * 84)
    print(c_bold("MICROSOFT STORE MSIX BUILD SUMMARY"))
    print("=" * 84)
    print(f"{'Artifact File':<42} | {'Size':<10} | {'SHA-256 Checksum':<64}")
    print("-" * 122)
    if not args.dry_run:
        for p in produced:
            print(f"{p.name:<42} | {format_bytes(p.stat().st_size):<10} | {compute_sha256(p)}")
    else:
        print(f"{test_msix_name:<42} | {'(dry run)':<10} | {'-' * 64}")
        if args.simulate == "none":
            print(f"{upload_msix_name:<42} | {'(dry run)':<10} | {'-' * 64}")
    print("=" * 122)
    if args.simulate != "none":
        print(c_red(
            f"WARNING: DO NOT UPLOAD {test_msix_name} TO MICROSOFT STORE / PARTNER CENTER — "
            f"compiled with BESIDE_STORE_SIMULATE={args.simulate} for local testing only."
        ))
    print(f"Output directory: {c_green(str(release_store_dir))}\n")


if __name__ == "__main__":
    main()
