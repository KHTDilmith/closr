#!/usr/bin/env python3
"""
Beside — Unified Production Release & Build Runner
Orchestrates:
  1. Interactive or automated version selection & manifest synchronization
  2. Windows build (Beside.exe, portable ZIP, Inno Setup installer)
  3. Android build (signed release APK)
  4. Post-build integrity verification (scripts/check-release.js)
  5. Final unified artifact digest summary

Standard library only. Python 3.9+.
"""

import os
import sys
import subprocess
import pathlib
import argparse
import re
import time
import json

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
PUBSPEC_WIN_PATH = REPO_ROOT / "app-windows" / "pubspec.yaml"
PUBSPEC_ANDROID_PATH = REPO_ROOT / "app-android" / "pubspec.yaml"
RELEASE_JSON_PATH = (REPO_ROOT / "release-manifests" / "release.json"
                     if (REPO_ROOT / "release-manifests" / "release.json").exists()
                     else REPO_ROOT / "release.json")
SCRIPTS_DIR = REPO_ROOT / "scripts"
WINDOWS_BUILD_SCRIPT = SCRIPTS_DIR / "build_windows.py"
ANDROID_BUILD_SCRIPT = SCRIPTS_DIR / "build_android.py"
CHECK_RELEASE_SCRIPT = SCRIPTS_DIR / "check-release.js"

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

def get_current_version() -> tuple[str, int]:
    for p in (PUBSPEC_WIN_PATH, PUBSPEC_ANDROID_PATH):
        if p.exists():
            content = p.read_text(encoding="utf-8")
            m = re.search(r"^version:\s*([0-9.]+)\+(\d+)", content, re.M)
            if m:
                return m.group(1), int(m.group(2))
    if RELEASE_JSON_PATH.exists():
        try:
            rel = json.loads(RELEASE_JSON_PATH.read_text(encoding="utf-8"))
            return rel.get("version", "0.2.0"), rel.get("buildNumber", 11)
        except Exception:
            pass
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

def prompt_version_interactive(current_ver: str, current_code: int) -> tuple[str, int]:
    patch_ver, minor_ver, major_ver = compute_bump_versions(current_ver)

    print(f"\n{c_bold('Current Version:')} {c_green(current_ver)} (build {current_code})")
    print(c_cyan("Select target release version:"))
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
                    custom = input("Enter custom version (e.g. 0.2.1): ").strip()
                except (EOFError, KeyboardInterrupt):
                    print("\nOperation cancelled.")
                    sys.exit(0)
                if re.match(r"^\d+\.\d+\.\d+$", custom):
                    new_code = current_code if custom == current_ver else current_code + 1
                    return custom, new_code
                print(c_red("Invalid semver format. Must be X.Y.Z (e.g. 0.2.0)."))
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

def parse_args():
    parser = argparse.ArgumentParser(description="Beside Master Unified Build & Release Pipeline")
    parser.add_argument("--version", type=str, help="Release version (e.g. 0.1.0). If omitted, an interactive prompt will ask.")
    parser.add_argument("--target", choices=["all", "windows", "android"], help="Target platform to build. If omitted in interactive mode, prompts for choice.")
    parser.add_argument("--skip-clean", action="store_true", help="Skip clean steps for faster rebuilds")
    parser.add_argument("--skip-tests", action="store_true", help="Skip cargo/flutter test quality gates")
    parser.add_argument("--split-abi", action="store_true", help="Build per-ABI split APKs on Android")
    parser.add_argument("--aab", action="store_true", help="Also build Android App Bundle (.aab)")
    parser.add_argument("--dry-run", action="store_true", help="Print actions without executing builds")
    parser.add_argument("--verbose", action="store_true", help="Show full verbose compiler output")
    return parser.parse_args()

def run_pipeline_command(cmd: list[str]) -> None:
    print(f"\n{c_cyan('Executing:')} {' '.join(cmd)}\n")
    res = subprocess.run(cmd, cwd=REPO_ROOT)
    if res.returncode != 0:
        print(f"\n{c_red('Pipeline failed with exit code ' + str(res.returncode))}", file=sys.stderr)
        sys.exit(res.returncode)

def print_final_summary(version: str):
    release_dir = REPO_ROOT / "release" / version
    release_json = REPO_ROOT / "release.json"

    print("\n" + "=" * 80)
    print(c_bold("BESIDE UNIFIED PRODUCTION RELEASE SUMMARY"))
    print("=" * 80)
    print(f"{'Artifact File':<36} | {'Target':<14} | {'Size':<10} | {'SHA-256 Checksum'}")
    print("-" * 110)

    if release_json.exists():
        try:
            rel = json.loads(release_json.read_text(encoding="utf-8"))
            artifacts = rel.get("artifacts", {})
            for key, item in artifacts.items():
                fn = item.get("filename", "")
                target = item.get("target", "")
                sz = item.get("sizeDisplay", "")
                sha = item.get("sha256", "")
                print(f"{fn:<36} | {target:<14} | {sz:<10} | {sha}")
        except Exception:
            pass

    print("=" * 80)
    print(f"Output Directory: {c_green(str(release_dir))}")
    sums_file = release_dir / "SHA256SUMS.txt"
    if sums_file.exists():
        print(f"Checksums File:   {c_cyan(str(sums_file))}")
    print()

def main():
    args = parse_args()
    current_ver, current_code = get_current_version()

    print("=" * 64)
    print(c_bold("Beside Master Unified Release Pipeline"))
    print("=" * 64)

    # 1. Determine Target Version
    if args.version:
        target_version = args.version
    else:
        try:
            target_version, _ = prompt_version_interactive(current_ver, current_code)
        except (EOFError, KeyboardInterrupt):
            target_version = current_ver
            print(f"\nNon-interactive session: Using current version {c_green(target_version)}")

    # 2. Determine Build Target
    if args.target:
        build_target = args.target
    else:
        try:
            build_target = prompt_target_interactive()
        except (EOFError, KeyboardInterrupt):
            build_target = "all"
            print(f"Non-interactive session: Building all targets ({build_target})")

    print(f"\n{c_bold('Pipeline Configuration:')}")
    print(f"  Release Version: {c_green(target_version)}")
    print(f"  Target Platform: {c_cyan(build_target.upper())}")
    print(f"  Skip Clean:      {args.skip_clean}")
    print(f"  Skip Tests:      {args.skip_tests}")
    print(f"  Dry Run:         {args.dry_run}")
    print()

    base_args = [f"--version={target_version}"]
    if args.skip_clean:
        base_args.append("--skip-clean")
    if args.skip_tests:
        base_args.append("--skip-tests")
    if args.dry_run:
        base_args.append("--dry-run")
    if args.verbose:
        base_args.append("--verbose")

    # 3. Execute Windows Build
    if build_target in ("all", "windows"):
        print("\n" + "#" * 64)
        print(c_bold("PHASE 1: WINDOWS PRODUCTION RELEASE BUILD"))
        print("#" * 64)
        cmd_win = [sys.executable, str(WINDOWS_BUILD_SCRIPT)] + base_args
        run_pipeline_command(cmd_win)

    # 4. Execute Android Build
    if build_target in ("all", "android"):
        print("\n" + "#" * 64)
        print(c_bold("PHASE 2: ANDROID PRODUCTION RELEASE BUILD"))
        print("#" * 64)
        android_args = list(base_args)
        if args.split_abi:
            android_args.append("--split-abi")
        if args.aab:
            android_args.append("--aab")
        cmd_android = [sys.executable, str(ANDROID_BUILD_SCRIPT)] + android_args
        run_pipeline_command(cmd_android)

    # 5. Post-Build Specification Check (if Node.js is present)
    if not args.dry_run and CHECK_RELEASE_SCRIPT.exists():
        print("\n" + "#" * 64)
        print(c_bold("PHASE 3: POST-BUILD RELEASE & SECURITY AUDIT"))
        print("#" * 64)
        try:
            res_node = subprocess.run(["node", str(CHECK_RELEASE_SCRIPT)], cwd=REPO_ROOT)
            if res_node.returncode != 0:
                print(c_red("\nWARNING: check-release.js reported issues above!"), file=sys.stderr)
        except FileNotFoundError:
            pass

    # 6. Print Final Summary Table
    if not args.dry_run:
        print_final_summary(target_version)

if __name__ == "__main__":
    main()
