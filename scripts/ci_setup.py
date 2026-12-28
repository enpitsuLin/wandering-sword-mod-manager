#!/usr/bin/env python3
"""CI helper script for ModManagerCore (Windows MSVC/Ninja setup & cache mtime normalization)."""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path


def run_capture(cmd: list[str], cwd: Path | None = None) -> str:
    return subprocess.check_output(cmd, cwd=cwd, text=True).strip()


def setup_msvc() -> None:
    program_files_x86 = os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")
    vswhere = Path(program_files_x86) / "Microsoft Visual Studio" / "Installer" / "vswhere.exe"
    if not vswhere.is_file():
        raise RuntimeError(f"vswhere.exe not found at {vswhere}")

    vs_path_str = run_capture([
        str(vswhere),
        "-latest",
        "-products", "*",
        "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
        "-property", "installationPath",
    ])
    if not vs_path_str:
        raise RuntimeError("No Visual Studio installation with x64 C++ tools found")

    vs_path = Path(vs_path_str)
    vcvarsall = vs_path / "VC" / "Auxiliary" / "Build" / "vcvarsall.bat"
    if not vcvarsall.is_file():
        raise RuntimeError(f"vcvarsall.bat not found at {vcvarsall}")

    print(f"Using Visual Studio at: {vs_path}")

    # Invoke vcvarsall.bat in a subshell and dump the resulting environment.
    cmd_line = f'cmd.exe /d /s /c "call "{vcvarsall}" x64 >nul && set"'
    env_output = subprocess.check_output(cmd_line, text=True, encoding="utf-8", errors="replace")

    current_env_upper = {k.upper(): v for k, v in os.environ.items()}
    new_env_pairs: list[tuple[str, str]] = []
    new_paths: list[str] = []

    for line in env_output.splitlines():
        if not line or line.startswith("=") or "=" not in line:
            continue
        key, val = line.split("=", 1)
        if key.upper() == "PATH":
            existing_entries = {p.rstrip("\\/").lower() for p in current_env_upper.get("PATH", "").split(";") if p}
            for entry in val.split(";"):
                cleaned = entry.strip()
                if cleaned and cleaned.rstrip("\\/").lower() not in existing_entries:
                    new_paths.append(cleaned)
                    existing_entries.add(cleaned.rstrip("\\/").lower())
        elif current_env_upper.get(key.upper()) != val:
            new_env_pairs.append((key, val))

    # Add VS-bundled Ninja directory so no third-party setup-ninja action is required.
    ninja_dir = vs_path / "Common7" / "IDE" / "CommonExtensions" / "Microsoft" / "CMake" / "Ninja"
    if (ninja_dir / "ninja.exe").is_file():
        print(f"Found bundled Ninja at: {ninja_dir}")
        new_paths.insert(0, str(ninja_dir))
    elif shutil.which("ninja"):
        print(f"Found Ninja in PATH: {shutil.which('ninja')}")
    else:
        raise RuntimeError("Ninja executable not found in Visual Studio installation or PATH")

    github_env = os.environ.get("GITHUB_ENV")
    if github_env:
        with open(github_env, "a", encoding="utf-8") as fh:
            for key, val in new_env_pairs:
                fh.write(f"{key}<<__MODCORE_EOF__\n{val}\n__MODCORE_EOF__\n")

    github_path = os.environ.get("GITHUB_PATH")
    if github_path:
        with open(github_path, "a", encoding="utf-8") as fh:
            for entry in new_paths:
                fh.write(f"{entry}\n")

    print(f"Exported {len(new_env_pairs)} MSVC environment variables and {len(new_paths)} PATH entries.")


def set_tree_mtime(root: Path, timestamp: int) -> int:
    count = 0
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d != ".git"]
        for fname in filenames:
            fpath = Path(dirpath) / fname
            try:
                os.utime(fpath, (timestamp, timestamp))
                count += 1
            except OSError:
                pass
    return count


def normalize_mtime(repo_root: Path) -> None:
    ue4ss_dir = repo_root / "deps" / "RE-UE4SS"
    ue4ss_sha = run_capture(["git", "-C", str(ue4ss_dir), "rev-parse", "HEAD"])
    ue4ss_ts = int(run_capture(["git", "-C", str(ue4ss_dir), "log", "-1", "--format=%ct"]))

    updated = set_tree_mtime(ue4ss_dir, ue4ss_ts)
    print(f"Normalized mtime for {updated} files under deps/RE-UE4SS to {ue4ss_ts} (commit {ue4ss_sha[:12]})")

    for rel in ("CMakeLists.txt", ".gitmodules"):
        fpath = repo_root / rel
        if fpath.is_file():
            os.utime(fpath, (ue4ss_ts, ue4ss_ts))

    github_output = os.environ.get("GITHUB_OUTPUT")
    if github_output:
        with open(github_output, "a", encoding="utf-8") as fh:
            fh.write(f"ue4ss_sha={ue4ss_sha}\n")


def main() -> int:
    parser = argparse.ArgumentParser(description="ModManagerCore CI helper")
    parser.add_argument("--setup-msvc", action="store_true", help="Export MSVC x64 + Ninja env to GitHub Actions")
    parser.add_argument("--normalize-mtime", action="store_true", help="Pin deps/RE-UE4SS mtime for incremental Ninja cache")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    if args.setup_msvc:
        setup_msvc()
    if args.normalize_mtime:
        normalize_mtime(repo_root)
    return 0


if __name__ == "__main__":
    sys.exit(main())
