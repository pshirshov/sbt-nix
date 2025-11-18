#!/usr/bin/env bash
set -euo pipefail

# sbt-nix-lock End-to-End Demo
# This script demonstrates the complete workflow from sbt plugin to Nix build

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Create isolated directories for sbt to avoid pulling in artifacts from other projects
ISOLATED_DIR="$SCRIPT_DIR/.sbt-isolated"
ISOLATED_BOOT="$ISOLATED_DIR/boot"
ISOLATED_IVY="$ISOLATED_DIR/ivy"
ISOLATED_GLOBAL="$ISOLATED_DIR/global"
ISOLATED_COURSIER="$ISOLATED_DIR/coursier"

echo "============================================"
echo "  sbt-nix-lock End-to-End Demo"
echo "============================================"
echo ""
echo "Using isolated sbt directories at: $ISOLATED_DIR"
echo ""

# Clean up previous isolated directory for a fresh start
rm -rf "$ISOLATED_DIR"
mkdir -p "$ISOLATED_BOOT" "$ISOLATED_IVY" "$ISOLATED_GLOBAL" "$ISOLATED_COURSIER"

# Common sbt options for isolation
SBT_ISOLATED_OPTS=(
  --sbt-boot "$ISOLATED_BOOT"
  --ivy "$ISOLATED_IVY"
  --sbt-dir "$ISOLATED_GLOBAL"
  --no-share
  -Dsbt.boot.directory="$ISOLATED_BOOT"
  -Dsbt.ivy.home="$ISOLATED_IVY"
  -Dsbt.global.base="$ISOLATED_GLOBAL"
  -Dsbt.coursier.home="$ISOLATED_COURSIER"
  -Dcoursier.cache="$ISOLATED_COURSIER"
)

# Step 1: Build and publish the sbt plugin locally
echo "[1/6] Building and publishing sbt-nix-lock plugin..."
echo "----------------------------------------------"
cd "$SCRIPT_DIR/sbt-nix-lock"
sbt "${SBT_ISOLATED_OPTS[@]}" publishLocal
echo ""

# Step 2: Generate the lockfile for the test project
echo "[2/6] Generating lockfile for test-project..."
echo "----------------------------------------------"
cd "$SCRIPT_DIR/test-project"
sbt "${SBT_ISOLATED_OPTS[@]}" nixLock
echo ""

# Show lockfile summary
ARTIFACT_COUNT=$(grep -c '"target":' nix-lock.json || echo "0")
COURSIER_COUNT=$(grep -c '"target": "coursier"' nix-lock.json || echo "0")
IVY_COUNT=$(grep -c '"target": "ivy"' nix-lock.json || echo "0")
BOOT_COUNT=$(grep -c '"target": "sbt-boot"' nix-lock.json || echo "0")
SBT_VERSION=$(grep '"sbtVersion":' nix-lock.json | sed 's/.*: "\([^"]*\)".*/\1/' || echo "unknown")
echo "Generated nix-lock.json (version 2) with:"
echo "  - Total artifacts: $ARTIFACT_COUNT"
echo "  - Coursier: $COURSIER_COUNT"
echo "  - Ivy cache: $IVY_COUNT"
echo "  - Sbt boot: $BOOT_COUNT"
echo "  - Sbt version: $SBT_VERSION"
echo ""

# Step 3: Build dependency directories from lockfile
echo "[3/6] Building dependency directories from lockfile..."
echo "----------------------------------------------"
cd "$SCRIPT_DIR"
echo "Building coursier repository..."
nix build .#coursier-repo --print-build-logs
echo "Coursier repo built at: $(readlink -f result)"

echo "Building ivy cache..."
nix build .#ivy-cache --print-build-logs
echo "Ivy cache built at: $(readlink -f result)"

echo "Building sbt boot..."
nix build .#sbt-boot --print-build-logs
echo "Sbt boot built at: $(readlink -f result)"
echo ""

# Step 4: Build the test project with Nix using sbt
echo "[4/6] Building test-project with Nix (using sbt)..."
echo "----------------------------------------------"
nix build .#test-project-sbt --print-build-logs
echo ""
echo "Project built at: $(readlink -f result)"
echo ""

# Step 5: Run the compiled application
echo "[5/6] Running the compiled application..."
echo "----------------------------------------------"
./result/bin/run
echo ""

# Step 6: (Optional) Also demonstrate legacy scalac build
echo "[6/6] Building with legacy scalac method (for comparison)..."
echo "----------------------------------------------"
nix build .#test-project --print-build-logs
./result/bin/run
echo ""

echo "============================================"
echo "  Demo Complete!"
echo "============================================"
echo ""
echo "Summary:"
echo "  - sbt plugin: sbt-nix-lock (published locally)"
echo "  - Lockfile: test-project/nix-lock.json (v2 format)"
echo "  - Sbt version: $SBT_VERSION"
echo "  - Isolated dir: $ISOLATED_DIR"
echo "  - Executable: ./result/bin/run"
echo ""
echo "Available packages:"
echo "  - .#coursier-repo   - Maven artifacts for project dependencies"
echo "  - .#ivy-cache       - Ivy cache for sbt plugins"
echo "  - .#sbt-boot        - Sbt bootstrap jars"
echo "  - .#test-project-sbt - Project built with sbt (isolated)"
echo "  - .#test-project    - Project built with scalac (legacy)"
echo ""
echo "To rebuild after dependency changes:"
echo "  1. cd test-project && sbt nixLock"
echo "  2. nix build .#test-project-sbt"
echo ""
