#!/usr/bin/env python3
"""
Two-phase lockfile generator for Mill projects.
Phase 1: Run Mill with network access to populate cache
Phase 2: Generate lockfile from populated cache
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def create_temp_directories() -> tuple[Path, Path, Path]:
    """Create temporary directories for isolated Mill execution."""
    temp_cache = Path(tempfile.mkdtemp())
    temp_home = Path(tempfile.mkdtemp())
    temp_mill = Path(tempfile.mkdtemp())
    return temp_cache, temp_home, temp_mill


def cleanup_directories(*dirs: Path) -> None:
    """Remove temporary directories."""
    for directory in dirs:
        shutil.rmtree(directory, ignore_errors=True)


def run_mill_command(command: list[str], env: dict[str, str]) -> None:
    """Run a Mill command and filter output."""
    result = subprocess.run(
        command,
        env=env,
        capture_output=True,
        text=True,
    )
    # Filter and display relevant output
    for line in result.stdout.split("\n") + result.stderr.split("\n"):
        if any(pattern in line for pattern in ["[", "compiling", "done", "Creating"]):
            print(line, file=sys.stderr)


def find_maven_artifacts(directories: list[Path]) -> list[Path]:
    """Find all Maven Central artifacts in the given directories."""
    artifacts: list[Path] = []

    for directory in directories:
        if not directory.exists():
            continue

        for path in directory.rglob("*"):
            if not path.is_file():
                continue
            if path.suffix not in (".jar", ".pom"):
                continue
            if "repo1.maven.org" not in str(path):
                continue
            artifacts.append(path)

    return sorted(set(artifacts))


def extract_url_from_path(path: Path) -> str:
    """Extract the URL from a Coursier cache path."""
    path_str = str(path)
    # Path format: /tmp/.../https/repo1.maven.org/maven2/...
    # or /tmp/.../v1/https/...
    if "/https/" in path_str:
        url_part = path_str.split("/https/", 1)[1]
        return f"https://{url_part}"
    raise ValueError(f"Cannot extract URL from path: {path}")


def compute_sha256(path: Path) -> str:
    """Compute nix-compatible SHA256 hash of a file."""
    result = subprocess.run(
        ["nix-hash", "--flat", "--type", "sha256", "--base32", str(path)],
        capture_output=True,
        text=True,
        check=True,
    )
    return result.stdout.strip()


def generate_lockfile(artifacts: list[Path]) -> dict:
    """Generate the lockfile data structure from artifacts."""
    dependencies: list[dict[str, str]] = []
    total = len(artifacts)

    for i, path in enumerate(artifacts, 1):
        url = extract_url_from_path(path)
        sha256 = compute_sha256(path)
        dependencies.append({"url": url, "sha256": sha256})

        if i % 100 == 0:
            print(f"  Processed {i}/{total}...", file=sys.stderr)

    return {
        "version": 1,
        "dependencies": dependencies,
    }


def main() -> None:
    temp_cache, temp_home, temp_mill = create_temp_directories()

    try:
        env = os.environ.copy()
        env["COURSIER_CACHE"] = str(temp_cache)
        env["HOME"] = str(temp_home)
        env["MILL_HOME"] = str(temp_mill)

        print("=== Phase 1: Populating Coursier cache ===", file=sys.stderr)
        print(f"Cache: {temp_cache}", file=sys.stderr)

        # Clean out directory to force fresh dependency resolution
        print("Cleaning out directory...", file=sys.stderr)
        out_dir = Path("out")
        if out_dir.exists():
            shutil.rmtree(out_dir)

        # Run Mill commands that will trigger all dependency downloads
        print("Running mill example.compile...", file=sys.stderr)
        run_mill_command(["mill", "--no-server", "example.compile"], env)

        print("Running mill example.assembly...", file=sys.stderr)
        run_mill_command(["mill", "--no-server", "example.assembly"], env)

        print("=== Phase 2: Generating lockfile ===", file=sys.stderr)

        # Debug: show what directories exist
        print("Scanning directories:", file=sys.stderr)
        print(f"  TEMP_CACHE: {temp_cache}", file=sys.stderr)
        print(f"  TEMP_HOME: {temp_home}", file=sys.stderr)
        print(f"  TEMP_MILL: {temp_mill}", file=sys.stderr)

        # Find all Maven Central artifacts in all cache locations
        artifacts = find_maven_artifacts([temp_cache, temp_home, temp_mill])
        print(f"Found {len(artifacts)} artifacts", file=sys.stderr)

        # Generate and output lockfile
        lockfile = generate_lockfile(artifacts)
        print(json.dumps(lockfile, indent=2))

        print(f"=== Done! Processed {len(artifacts)} artifacts ===", file=sys.stderr)

    finally:
        cleanup_directories(temp_cache, temp_home, temp_mill)


if __name__ == "__main__":
    main()
