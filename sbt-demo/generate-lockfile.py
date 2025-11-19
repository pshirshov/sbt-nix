#!/usr/bin/env python3
"""
Two-phase lockfile generator for sbt projects.

Phase 1: Run sbt with network access to populate caches
Phase 2: Generate lockfile from populated caches with SHA256 hashes
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def log(message: str) -> None:
    """Print message to stderr."""
    print(message, file=sys.stderr)


def run_command(cmd: list[str], env: dict[str, str], check: bool = True) -> subprocess.CompletedProcess:
    """Run a command with the given environment."""
    return subprocess.run(
        cmd,
        env=env,
        capture_output=True,
        text=True,
        check=check,
    )


def compute_sha256(path: Path) -> str:
    """Compute nix-compatible SHA256 hash (base32)."""
    result = subprocess.run(
        ["nix-hash", "--flat", "--type", "sha256", "--base32", str(path)],
        capture_output=True,
        text=True,
        check=True,
    )
    return result.stdout.strip()


def find_coursier_artifacts(cache_dir: Path) -> list[Path]:
    """Find all artifacts in Coursier cache."""
    artifacts = []

    # Coursier uses cache_dir/cache/https/... or cache_dir/https/...
    https_dirs = [
        cache_dir / "cache" / "https",
        cache_dir / "https",
    ]

    for https_dir in https_dirs:
        if not https_dir.exists():
            continue

        for path in https_dir.rglob("*"):
            if path.is_file() and path.suffix in (".jar", ".pom", ".xml"):
                artifacts.append(path)

    return sorted(artifacts)


def find_ivy_artifacts(ivy_cache: Path) -> list[Path]:
    """Find all artifacts in Ivy cache."""
    artifacts = []

    if not ivy_cache.exists():
        return artifacts

    for path in ivy_cache.rglob("*"):
        if path.is_file() and path.suffix in (".jar", ".pom", ".xml"):
            artifacts.append(path)

    return sorted(artifacts)


def path_to_url(path: Path, cache_dir: Path) -> str:
    """Convert cache path to URL."""
    # Path structure: cache_dir/[cache/]https/repo.example.com/path/to/artifact
    relative = path.relative_to(cache_dir)
    parts = relative.parts

    # Find 'https' in path and take everything after it
    try:
        https_idx = parts.index("https")
        url_parts = parts[https_idx + 1:]
        return "https://" + "/".join(url_parts)
    except ValueError:
        raise ValueError(f"Unexpected path structure (no 'https'): {path}")


def generate_lockfile(project_dir: Path) -> dict:
    """Generate lockfile for the sbt project."""

    with tempfile.TemporaryDirectory() as temp_dir:
        temp_home = Path(temp_dir)

        # Set up isolated environment
        coursier_cache = temp_home / ".cache" / "coursier"
        sbt_global = temp_home / ".sbt"
        sbt_boot = sbt_global / "boot"

        coursier_cache.mkdir(parents=True)
        sbt_global.mkdir(parents=True)
        sbt_boot.mkdir(parents=True)

        # Environment for sbt
        env = os.environ.copy()
        env["HOME"] = str(temp_home)
        env["COURSIER_CACHE"] = str(coursier_cache)
        env["SBT_GLOBAL_BASE"] = str(sbt_global)
        env["SBT_BOOT_DIRECTORY"] = str(sbt_boot)
        env["SBT_OPTS"] = f"-Dsbt.boot.directory={sbt_boot} -Dsbt.coursier.home={coursier_cache}"

        log("=== Phase 1: Populating caches ===")
        log(f"Home: {temp_home}")

        # Clean target directories
        log("Cleaning target directory...")
        target_dir = project_dir / "target"
        project_target = project_dir / "project" / "target"
        if target_dir.exists():
            shutil.rmtree(target_dir)
        if project_target.exists():
            shutil.rmtree(project_target)

        # Run sbt compile
        log("Running sbt compile...")
        result = subprocess.run(
            ["sbt", "--batch", "compile"],
            env=env,
            cwd=project_dir,
            capture_output=True,
            text=True,
        )
        # Log launcher messages
        for line in result.stderr.split('\n'):
            if '[launcher]' in line:
                log(f"[info] {line.strip()}")
        if result.returncode != 0:
            log(f"sbt compile failed:\n{result.stdout}\n{result.stderr}")

        # Run sbt assembly
        log("Running sbt assembly...")
        result = subprocess.run(
            ["sbt", "--batch", "assembly"],
            env=env,
            cwd=project_dir,
            capture_output=True,
            text=True,
        )
        for line in result.stderr.split('\n'):
            if '[launcher]' in line:
                log(f"[info] {line.strip()}")
        if result.returncode != 0:
            log(f"sbt assembly failed:\n{result.stdout}\n{result.stderr}")

        log("=== Phase 2: Generating lockfile ===")

        # Find artifacts
        coursier_artifacts = find_coursier_artifacts(coursier_cache)
        ivy_cache = temp_home / ".ivy2" / "cache"
        ivy_artifacts = find_ivy_artifacts(ivy_cache)

        log(f"Found {len(coursier_artifacts)} Coursier artifacts")
        log(f"Found {len(ivy_artifacts)} Ivy artifacts")

        # Process Coursier artifacts
        coursier_entries = []
        for i, path in enumerate(coursier_artifacts, 1):
            url = path_to_url(path, coursier_cache)
            sha256 = compute_sha256(path)
            coursier_entries.append({
                "url": url,
                "sha256": sha256,
            })

            if i % 100 == 0:
                log(f"  Processed {i} Coursier artifacts...")

        # Process Ivy artifacts
        ivy_entries = []
        for i, path in enumerate(ivy_artifacts, 1):
            rel_path = str(path.relative_to(ivy_cache))
            sha256 = compute_sha256(path)
            ivy_entries.append({
                "path": rel_path,
                "sha256": sha256,
            })

            if i % 100 == 0:
                log(f"  Processed {i} Ivy artifacts...")

        log(f"=== Done! Processed {len(coursier_entries)} Coursier + {len(ivy_entries)} Ivy artifacts ===")

        return {
            "version": 1,
            "coursier": coursier_entries,
            "ivy": ivy_entries,
        }


def main() -> None:
    project_dir = Path.cwd()
    lockfile = generate_lockfile(project_dir)

    # Output JSON to stdout
    json.dump(lockfile, sys.stdout, indent=2)
    print()  # Final newline


if __name__ == "__main__":
    main()
