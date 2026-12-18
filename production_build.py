#!/usr/bin/env python3
"""
Beside — Production Release & Build Runner
Standalone script to build:
  1. Windows Inno Setup installer EXE (Beside-Setup-v<ver>-x64.exe)
  2. Windows Portable ZIP (Beside-v<ver>-Windows-x64.zip)
  3. Android Signed Release APK (Beside-v<ver>-Android-arm64.apk)

Features:
  - Independent version control for Windows and Android
  - Full configuration display card (Update repos, SourceForge pages, release tags)
  - Interactive selection (1=Both, 2=Mobile, 3=Windows) or CLI arguments
  - Clean error handling, zero emoji doctrine compliance
"""

import os
import sys
import subprocess
import pathlib
import argparse
import re
import time
import json

REPO_ROOT = pathlib.Path(__file__).resolve().parent
SCRIPTS_DIR = REPO_ROOT / "scripts"
WINDOWS_BUILD_SCRIPT = SCRIPTS_DIR / "build_windows.py"
ANDROID_BUILD_SCRIPT = SCRIPTS_DIR / "build_android.py"

PUBSPEC_WIN_PATH = REPO_ROOT / "app-windows" / "pubspec.yaml"
PUBSPEC_ANDROID_PATH = REPO_ROOT / "app-android" / "pubspec.yaml"
WIN_MANIFEST_PATH = REPO_ROOT / "release-manifests" / "windows.json"
ANDROID_MANIFEST_PATH = REPO_ROOT / "release-manifests" / "android.json"
LEGACY_RELEASE_JSON_PATH = REPO_ROOT / "release-manifests" / "release.json"

IS_TTY = sys.stdout.isatty() and sys.stdin.isatty()

def colorize(text: str, color_code: str) -> str:
    if not sys.stdout.isatty():
        return text
    return f"\033[{color_code}m{text}\033[0m"

def c_cyan(t: str) -> str: return colorize(t, "36;1")
def c_green(t: str) -> str: return colorize(t, "32;1")
def c_yellow(t: str) -> str: return colorize(t, "33;1")
def c_red(t: str) -> str: return colorize(t, "31;1")
def c_bold(t: str) -> str: return colorize(t, "1")

def get_platform_version(platform: str) -> tuple[str, int]:
    """Retrieve current version and build number / versionCode for a specific platform."""
    if platform == "windows":
        if PUBSPEC_WIN_PATH.exists():
            content = PUBSPEC_WIN_PATH.read_text(encoding="utf-8")
            m = re.search(r"^version:\s*([0-9.]+)\+(\d+)", content, re.M)
            if m:
                return m.group(1), int(m.group(2))
        if WIN_MANIFEST_PATH.exists():
            try:
                rel = json.loads(WIN_MANIFEST_PATH.read_text(encoding="utf-8"))
                return rel.get("version", "0.2.0"), rel.get("buildNumber", 11)
            except Exception:
                pass
        return "0.2.0", 11

    elif platform == "android":
        if PUBSPEC_ANDROID_PATH.exists():
            content = PUBSPEC_ANDROID_PATH.read_text(encoding="utf-8")
            m = re.search(r"^version:\s*([0-9.]+)\+(\d+)", content, re.M)
            if m:
                return m.group(1), int(m.group(2))
        if ANDROID_MANIFEST_PATH.exists():
            try:
                rel = json.loads(ANDROID_MANIFEST_PATH.read_text(encoding="utf-8"))
                return rel.get("version", "0.2.0"), rel.get("versionCode", 11)
            except Exception:
                pass
        return "0.2.0", 11

    return "0.2.0", 11

def compute_bump_versions(current_ver: str) -> tuple[str, str, str]:
    parts = current_ver.split(".")
    major = int(parts[0]) if len(parts) > 0 else 0
    minor = int(parts[1]) if len(parts) > 1 else 0
    patch = int(parts[2]) if len(parts) > 2 else 0

    patch_ver = f"{major}.{minor}.{patch + 1}"
    minor_ver = f"{major}.{minor + 1}.0"
    major_ver = f"{major + 1}.0.0"
    return patch_ver, minor_ver, major_ver

def prompt_version_interactive(platform_name: str, current_ver: str, current_code: int) -> tuple[str, int]:
    patch_ver, minor_ver, major_ver = compute_bump_versions(current_ver)
    label = "Build Number" if platform_name.lower() == "windows" else "VersionCode"

    print(f"\n{c_bold(f'{platform_name} Version Configuration:')} current {c_green(current_ver)} ({label}: {current_code})")
    print(c_cyan(f"Select target release version for {platform_name}:"))
    print(f"  [1] Keep current   ({current_ver})")
    print(f"  [2] Bump patch     ({patch_ver})")
    print(f"  [3] Bump minor     ({minor_ver})")
    print(f"  [4] Bump major     ({major_ver})")
    print(f"  [5] Custom version input")

    while True:
        try:
            choice = input(f"\nEnter choice [1-5] (default: 1): ").replace("\ufeff", "").strip()
        except (EOFError, KeyboardInterrupt):
            print("\nOperation cancelled.")
            sys.exit(0)

        if not choice or choice == "1":
            return current_ver, current_code
        elif choice == "2":
            return patch_ver, current_code + 1
        elif choice == "3":
            return minor_ver, current_code + 1
        elif choice == "4":
            return major_ver, current_code + 1
        elif choice == "5":
            while True:
                try:
                    custom = input(f"Enter custom {platform_name} version (e.g. 0.2.1): ").strip()
                except (EOFError, KeyboardInterrupt):
                    print("\nOperation cancelled.")
                    sys.exit(0)
                if re.match(r"^\d+\.\d+\.\d+$", custom):
                    new_code = current_code if custom == current_ver else current_code + 1
                    return custom, new_code
                print(c_red("Invalid semver format. Must be X.Y.Z (e.g. 0.2.1)."))
        else:
            print(c_red("Invalid choice. Please enter 1, 2, 3, 4, or 5."))

def prompt_target_interactive() -> str:
    print(f"\n{c_cyan('Select build target:')}")
    print(f"  [1] Both platforms (Windows Desktop + Android APK)")
    print(f"  [2] Mobile only    (Android Release Signed APK)")
    print(f"  [3] Windows only   (Beside.exe, Portable ZIP, Inno Setup Installer)")

    while True:
        try:
            choice = input(f"\nEnter choice [1-3] (default: 1): ").replace("\ufeff", "").strip()
        except (EOFError, KeyboardInterrupt):
            print("\nOperation cancelled.")
            sys.exit(0)

        if not choice or choice == "1":
            return "all"
        elif choice == "2":
            return "android"
        elif choice == "3":
            return "windows"
        else:
            print(c_red("Invalid choice. Please enter 1, 2, or 3."))

def setup_environment():
    """Autodetect Java, Android SDK, and Inno Setup paths to inject into environment."""
    env = os.environ.copy()

    # Java / JBR
    if not env.get("JAVA_HOME"):
        jbr_candidates = [
            pathlib.Path("C:/Softwares/Android/Android Studio/jbr"),
            pathlib.Path("C:/Program Files/Android/Android Studio/jbr"),
            pathlib.Path("C:/Program Files/Java/jdk-17"),
            pathlib.Path("C:/Program Files/Java/jdk-21"),
        ]
        for c in jbr_candidates:
            if (c / "bin" / "java.exe").exists():
                env["JAVA_HOME"] = str(c)
                break

    # Android SDK
    if not env.get("ANDROID_HOME") and not env.get("ANDROID_SDK_ROOT"):
        sdk_candidates = [
            pathlib.Path(os.environ.get("LOCALAPPDATA", "")) / "Android" / "Sdk",
            pathlib.Path("C:/Softwares/Android/Sdk"),
        ]
        for c in sdk_candidates:
            if c.exists() and (c / "platform-tools").exists():
                env["ANDROID_HOME"] = str(c)
                env["ANDROID_SDK_ROOT"] = str(c)
                break

    # Inno Setup
    if not env.get("INNO_SETUP_PATH"):
        inno_candidates = [
            pathlib.Path(os.environ.get("LOCALAPPDATA", "")) / "Programs" / "Inno Setup 6" / "ISCC.exe",
            pathlib.Path("C:/Program Files (x86)/Inno Setup 6/ISCC.exe"),
            pathlib.Path("C:/Program Files/Inno Setup 6/ISCC.exe"),
        ]
        for c in inno_candidates:
            if c.exists() and c.is_file():
                env["INNO_SETUP_PATH"] = str(c)
                break

    return env

def display_configuration_card(target: str, win_cfg: dict | None, android_cfg: dict | None, dry_run: bool, skip_tests: bool):
    width = 96
    print("\n" + "=" * width)
    print(c_bold("                        BESIDE PRODUCTION BUILD CONFIGURATION"))
    print("=" * width)
    print(f"Target Selection: {c_cyan(target.upper())} | Dry Run: {dry_run} | Skip Tests: {skip_tests}")
    print("-" * width)

    if win_cfg:
        print(c_bold("  [WINDOWS DESKTOP CONFIGURATION]"))
        print(f"    Target Version:     {c_green(win_cfg['version'])} (Build Number: {win_cfg['code']})")
        print(f"    Update Check Repo:  {c_cyan('thisma-labs/beside-windows-support')}")
        print(f"    Update Manifest:    release-manifests/windows.json")
        print(f"    GitHub Release Tag: windows-v{win_cfg['version']}")
        print(f"    SourceForge Page:   {c_cyan('https://sourceforge.net/projects/beside-windows')}")
        print(f"    Output Artifacts:   Beside-Setup-v{win_cfg['version']}-x64.exe (Inno Setup Installer)")
        print(f"                        Beside-v{win_cfg['version']}-Windows-x64.zip (Portable Package)")

    if win_cfg and android_cfg:
        print("  " + "-" * (width - 4))

    if android_cfg:
        print(c_bold("  [ANDROID MOBILE CONFIGURATION]"))
        print(f"    Target Version:     {c_green(android_cfg['version'])} (VersionCode: {android_cfg['code']})")
        print(f"    Update Check Repo:  {c_cyan('thisma-labs/beside-android-support')}")
        print(f"    Update Manifest:    release-manifests/android.json")
        print(f"    GitHub Release Tag: android-v{android_cfg['version']}")
        print(f"    SourceForge Page:   {c_cyan('https://sourceforge.net/projects/beside-android')}")
        print(f"    Output Artifacts:   Beside-v{android_cfg['version']}-Android-arm64.apk (Signed Release APK)")

    print("=" * width + "\n")

def run_pipeline_command(cmd: list[str], env: dict) -> None:
    print(f"\n{c_cyan('Executing:')} {' '.join(cmd)}\n")
    res = subprocess.run(cmd, cwd=REPO_ROOT, env=env)
    if res.returncode != 0:
        print(f"\n{c_red('Build step failed with exit code ' + str(res.returncode))}", file=sys.stderr)
        sys.exit(res.returncode)

def print_final_summary(win_cfg: dict | None, android_cfg: dict | None):
    print("\n" + "=" * 96)
    print(c_bold("                        BESIDE PRODUCTION BUILD COMPLETE"))
    print("=" * 96)
    print(f"{'Artifact File':<38} | {'Platform':<10} | {'Size':<10} | {'SHA-256 Checksum'}")
    print("-" * 96)

    if win_cfg:
        win_ver = win_cfg["version"]
        win_dir = REPO_ROOT / "release" / win_ver
        if WIN_MANIFEST_PATH.exists():
            try:
                rel = json.loads(WIN_MANIFEST_PATH.read_text(encoding="utf-8"))
                for item in rel.get("artifacts", {}).values():
                    fn = item.get("filename", "")
                    sz = item.get("sizeDisplay", "")
                    sha = item.get("sha256", "")
                    if fn:
                        print(f"{fn:<38} | {'Windows':<10} | {sz:<10} | {sha}")
            except Exception:
                pass
        print(f"Windows Output Directory:    {c_green(str(win_dir))}")
        print(f"Windows SourceForge Link:    {c_cyan('https://sourceforge.net/projects/beside-windows')}")

    if android_cfg:
        android_ver = android_cfg["version"]
        android_dir = REPO_ROOT / "release" / android_ver
        if ANDROID_MANIFEST_PATH.exists():
            try:
                rel = json.loads(ANDROID_MANIFEST_PATH.read_text(encoding="utf-8"))
                for item in rel.get("artifacts", {}).values():
                    fn = item.get("filename", "")
                    sz = item.get("sizeDisplay", "")
                    sha = item.get("sha256", "")
                    if fn:
                        print(f"{fn:<38} | {'Android':<10} | {sz:<10} | {sha}")
            except Exception:
                pass
        print(f"Android Output Directory:    {c_green(str(android_dir))}")
        print(f"Android SourceForge Link:    {c_cyan('https://sourceforge.net/projects/beside-android')}")

    print("=" * 96 + "\n")

def parse_args():
    parser = argparse.ArgumentParser(description="Beside Production Release Builder")
    parser.add_argument("-t", "--target", choices=["1", "2", "3", "all", "mobile", "android", "windows"],
                        help="Target: 1/all (both), 2/mobile/android, 3/windows")
    parser.add_argument("-v", "--version", type=str, help="Global semver override (applies to selected target)")
    parser.add_argument("-b", "--bump", choices=["patch", "minor", "major"], help="Global semver bump override")
    parser.add_argument("--win-version", type=str, help="Windows specific semver override (e.g. 0.2.1)")
    parser.add_argument("--win-bump", choices=["patch", "minor", "major"], help="Windows semver bump component")
    parser.add_argument("--android-version", type=str, help="Android specific semver override (e.g. 0.2.0)")
    parser.add_argument("--android-bump", choices=["patch", "minor", "major"], help="Android semver bump component")
    parser.add_argument("--skip-clean", action="store_true", help="Skip clean steps for faster rebuilds")
    parser.add_argument("--skip-tests", action="store_true", help="Skip tests for fast builds")
    parser.add_argument("--dry-run", action="store_true", help="Simulate build without compiling")
    parser.add_argument("--verbose", action="store_true", help="Verbose compiler logs")
    parser.add_argument("-y", "--yes", action="store_true", help="Automatically confirm prompts and proceed")
    return parser.parse_args()

def main():
    args = parse_args()
    env = setup_environment()

    print("=" * 80)
    print(c_bold("Beside Production Release Builder"))
    print("=" * 80)

    # 1. Target Resolution (1=Both, 2=Mobile, 3=Windows)
    raw_target = args.target
    if not raw_target:
        if IS_TTY:
            raw_target = prompt_target_interactive()
        else:
            raw_target = "all"

    if raw_target in ("1", "all", "both"):
        build_target = "all"
    elif raw_target in ("2", "mobile", "android"):
        build_target = "android"
    elif raw_target in ("3", "windows"):
        build_target = "windows"
    else:
        build_target = "all"

    # 2. Windows Version Resolution (if applicable)
    win_cfg = None
    if build_target in ("all", "windows"):
        curr_win_v, curr_win_code = get_platform_version("windows")
        if args.win_version:
            target_win_v = args.win_version
            target_win_code = curr_win_code if target_win_v == curr_win_v else curr_win_code + 1
        elif args.win_bump or (build_target == "windows" and args.bump):
            bump_choice = args.win_bump or args.bump
            pv, mv, mjv = compute_bump_versions(curr_win_v)
            target_win_v = pv if bump_choice == "patch" else (mv if bump_choice == "minor" else mjv)
            target_win_code = curr_win_code + 1
        elif args.version and build_target == "windows":
            target_win_v = args.version
            target_win_code = curr_win_code if target_win_v == curr_win_v else curr_win_code + 1
        elif IS_TTY and not args.yes:
            target_win_v, target_win_code = prompt_version_interactive("Windows", curr_win_v, curr_win_code)
        else:
            target_win_v, target_win_code = curr_win_v, curr_win_code

        win_cfg = {"version": target_win_v, "code": target_win_code}

    # 3. Android Version Resolution (if applicable)
    android_cfg = None
    if build_target in ("all", "android"):
        curr_and_v, curr_and_code = get_platform_version("android")
        if args.android_version:
            target_and_v = args.android_version
            target_and_code = curr_and_code if target_and_v == curr_and_v else curr_and_code + 1
        elif args.android_bump or (build_target == "android" and args.bump):
            bump_choice = args.android_bump or args.bump
            pv, mv, mjv = compute_bump_versions(curr_and_v)
            target_and_v = pv if bump_choice == "patch" else (mv if bump_choice == "minor" else mjv)
            target_and_code = curr_and_code + 1
        elif args.version and build_target == "android":
            target_and_v = args.version
            target_and_code = curr_and_code if target_and_v == curr_and_v else curr_and_code + 1
        elif IS_TTY and not args.yes:
            target_and_v, target_and_code = prompt_version_interactive("Android", curr_and_v, curr_and_code)
        else:
            target_and_v, target_and_code = curr_and_v, curr_and_code

        android_cfg = {"version": target_and_v, "code": target_and_code}

    # 4. Display Configuration Card
    display_configuration_card(build_target, win_cfg, android_cfg, args.dry_run, args.skip_tests)

    # 5. Confirmation Prompt in Interactive Mode
    if IS_TTY and not args.yes and not args.dry_run:
        try:
            confirm = input(c_bold("Proceed with production build? [Y/n]: ")).strip().lower()
            if confirm and confirm != "y" and confirm != "yes":
                print("Build aborted by user.")
                sys.exit(0)
        except (EOFError, KeyboardInterrupt):
            print("\nBuild aborted.")
            sys.exit(0)

    # 6. Build Windows Desktop (if selected)
    if win_cfg:
        print("\n" + "#" * 80)
        print(c_bold(f"BUILDING WINDOWS DESKTOP v{win_cfg['version']} (Beside.exe + Inno Setup EXE + Portable ZIP)"))
        print("#" * 80)
        cmd_win = [sys.executable, str(WINDOWS_BUILD_SCRIPT), f"--version={win_cfg['version']}"]
        if args.skip_clean: cmd_win.append("--skip-clean")
        if args.skip_tests: cmd_win.append("--skip-tests")
        if args.dry_run: cmd_win.append("--dry-run")
        if args.verbose: cmd_win.append("--verbose")
        run_pipeline_command(cmd_win, env)

    # 7. Build Android Mobile (if selected)
    if android_cfg:
        print("\n" + "#" * 80)
        print(c_bold(f"BUILDING ANDROID MOBILE v{android_cfg['version']} (Beside-v{android_cfg['version']}-Android-arm64.apk)"))
        print("#" * 80)
        cmd_android = [sys.executable, str(ANDROID_BUILD_SCRIPT), f"--version={android_cfg['version']}"]
        if args.skip_clean: cmd_android.append("--skip-clean")
        if args.skip_tests: cmd_android.append("--skip-tests")
        if args.dry_run: cmd_android.append("--dry-run")
        if args.verbose: cmd_android.append("--verbose")
        run_pipeline_command(cmd_android, env)

    # 8. Output Final Summary
    if not args.dry_run:
        print_final_summary(win_cfg, android_cfg)
    else:
        print(f"\n{c_green('Dry-run build checks completed successfully.')}\n")

if __name__ == "__main__":
    main()
