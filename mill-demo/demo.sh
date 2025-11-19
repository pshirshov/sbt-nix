#!/usr/bin/env bash
set -euo pipefail

# Demo script showing how to build Mill projects with Nix flakes
# This demonstrates the reproducible, offline-capable build approach

echo "========================================"
echo "Mill + Nix Flake Build Demo"
echo "========================================"
echo ""

echo "This demo shows how to build Scala/Mill projects reproducibly with Nix."
echo ""
echo "The approach has two phases:"
echo "  1. Generate a lockfile with all Maven dependencies and their hashes"
echo "  2. Build with Nix using the lockfile for reproducible, offline builds"
echo ""

echo "========================================"
echo "Step 1: Project Structure"
echo "========================================"
echo ""
echo "build.mill - Mill build definition:"
cat build.mill
echo ""

echo "========================================"
echo "Step 2: Dependency Lockfile"
echo "========================================"
echo ""
echo "The lockfile (deps.lock.json) contains all dependencies with SHA256 hashes."
echo "Generate it with: ./generate-lockfile.py > deps.lock.json"
echo ""
echo "Lockfile stats:"
DEPS_COUNT=$(jq '.dependencies | length' deps.lock.json)
echo "  - Total dependencies: $DEPS_COUNT"
echo "  - File size: $(du -h deps.lock.json | cut -f1)"
echo ""
echo "Sample entries:"
jq '.dependencies[:3]' deps.lock.json
echo ""

echo "========================================"
echo "Step 3: Nix Build"
echo "========================================"
echo ""
echo "The flake.nix:"
echo "  - Reads deps.lock.json"
echo "  - Fetches each dependency with fetchurl (verified by hash)"
echo "  - Creates a Coursier cache structure"
echo "  - Runs Mill in offline mode with the pre-populated cache"
echo ""
echo "Building the project..."
echo ""

nix build --print-build-logs

echo ""
echo "========================================"
echo "Step 4: Build Results"
echo "========================================"
echo ""
echo "Build output in ./result:"
ls -la result/lib/
echo ""

if [[ -f result/lib/example.jar ]]; then
    echo "JAR file info:"
    echo "  - Size: $(du -h result/lib/example.jar | cut -f1)"
    echo "  - SHA256: $(sha256sum result/lib/example.jar | cut -d' ' -f1)"
    echo ""
    echo "Running the JAR:"
    java -jar result/lib/example.jar || echo "(No main class defined)"
fi

echo ""
echo "========================================"
echo "Summary"
echo "========================================"
echo ""
echo "Key benefits of this approach:"
echo "  - Reproducible: All dependencies pinned by hash"
echo "  - Offline-capable: No network access during build"
echo "  - Cacheable: Nix caches both dependencies and build results"
echo "  - Auditable: deps.lock.json shows exactly what's included"
echo ""
echo "To update dependencies:"
echo "  1. Modify build.mill"
echo "  2. Run: ./generate-lockfile.py > deps.lock.json"
echo "  3. Commit both files"
echo ""
echo "Demo complete!"
