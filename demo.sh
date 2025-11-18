#!/usr/bin/env bash
set -euo pipefail

# sbt-nix-lock End-to-End Demo
# This script demonstrates the complete workflow from sbt plugin to Nix build

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

echo "============================================"
echo "  sbt-nix-lock End-to-End Demo"
echo "============================================"
echo ""

# Step 1: Build and publish the sbt plugin locally
echo "[1/5] Building and publishing sbt-nix-lock plugin..."
echo "----------------------------------------------"
cd "$SCRIPT_DIR/sbt-nix-lock"
sbt publishLocal
echo ""

# Step 2: Generate the lockfile for the test project
echo "[2/5] Generating lockfile for test-project..."
echo "----------------------------------------------"
cd "$SCRIPT_DIR/test-project"
sbt nixLock
echo ""

# Show lockfile summary
ARTIFACT_COUNT=$(grep -c '"org":' nix-lock.json || echo "0")
echo "Generated nix-lock.json with $ARTIFACT_COUNT artifacts"
echo ""

# Step 3: Build Maven repository from lockfile
echo "[3/5] Building Maven repository from lockfile..."
echo "----------------------------------------------"
cd "$SCRIPT_DIR"
nix build .#maven-repo --print-build-logs
echo ""
echo "Maven repository built at: $(readlink -f result)"
echo ""

# Step 4: Build the test project with Nix
echo "[4/5] Building test-project with Nix..."
echo "----------------------------------------------"
nix build .#test-project --print-build-logs
echo ""
echo "Project built at: $(readlink -f result)"
echo ""

# Step 5: Run the compiled application
echo "[5/5] Running the compiled application..."
echo "----------------------------------------------"
./result/bin/run
echo ""

echo "============================================"
echo "  Demo Complete!"
echo "============================================"
echo ""
echo "Summary:"
echo "  - sbt plugin: sbt-nix-lock (published locally)"
echo "  - Lockfile: test-project/nix-lock.json"
echo "  - Maven repo: $(readlink -f result)"
echo "  - Executable: ./result/bin/run"
echo ""
echo "To rebuild after dependency changes:"
echo "  1. cd test-project && sbt nixLock"
echo "  2. nix build .#test-project"
echo ""
