#!/usr/bin/env bash
set -euo pipefail

# End-to-end demo: Building sbt projects in Nix without fixed-output derivations
# This script demonstrates the two-phase lockfile approach for reproducible builds

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

echo "============================================================"
echo "  sbt + Nix: Building without Fixed-Output Derivations"
echo "============================================================"
echo ""
echo "This demo shows how to build sbt projects in a Nix sandbox"
echo "using content-addressed dependencies (no FODs needed)."
echo ""

# Step 1: Show project structure
echo "=== Step 1: Project Structure ==="
echo ""
echo "build.sbt:"
cat build.sbt
echo ""
echo "project/plugins.sbt:"
cat project/plugins.sbt
echo ""
echo "src/main/scala/Main.scala:"
head -18 src/main/scala/Main.scala
echo ""

# Step 2: Generate lockfile
echo "=== Step 2: Generating Lockfile (two-phase approach) ==="
echo ""
echo "This is the key innovation: we run sbt with network access to"
echo "discover all dependencies, then generate a lockfile with SHA256 hashes."
echo ""
echo "Phase 1: Running sbt with network access to populate Coursier cache"
echo "Phase 2: Scanning cache and computing SHA256 hashes"
echo ""

# Run lockfile generator (requires nix environment)
# stdout (JSON) → deps.lock.json
# stderr (progress) → /tmp/sbt-lockfile-gen.log
if command -v sbt &> /dev/null && command -v python3 &> /dev/null; then
  ./generate-lockfile.py lockfile-config.json 2>/tmp/sbt-lockfile-gen.log > deps.lock.json
else
  direnv exec . ./generate-lockfile.py lockfile-config.json 2>/tmp/sbt-lockfile-gen.log > deps.lock.json
fi

# Show filtered progress
grep -E "^===|Found|Processed|Done|launcher" /tmp/sbt-lockfile-gen.log || true

ARTIFACT_COUNT=$(grep -c '"url":' deps.lock.json)
echo ""
echo "Lockfile generated: deps.lock.json"
echo "Total artifacts: $ARTIFACT_COUNT"
echo ""

# Step 3: Show lockfile sample
echo "=== Step 3: Lockfile Format ==="
echo ""
echo "Sample entries from deps.lock.json:"
head -8 deps.lock.json
echo "    ..."
echo ""
echo "sbt runtime:"
grep "sbt/1.11.7" deps.lock.json | head -1
echo ""
echo "Plugins (sbt-assembly, sbt-native-packager):"
grep -E "sbt-assembly|sbt-native-packager" deps.lock.json | head -2
echo "    ..."
echo ""

# Step 4: Build in Nix sandbox
echo "=== Step 4: Building in Nix Sandbox ==="
echo ""
echo "Running: nix build .#default"
echo ""
echo "This will:"
echo "  1. Fetch all dependencies using content-addressed hashes"
echo "  2. Reconstruct Coursier cache structure"
echo "  3. Run sbt in offline mode"
echo "  4. Produce the assembly JAR"
echo ""

# Clean previous result
rm -f result

# Build with output
nix build .#default -L 2>&1 | tee /tmp/sbt-demo-build.log | grep -E "sbt-example>|building '/nix|Built:" || true

if [[ -L result ]]; then
    echo ""
    echo "Build successful!"
else
    echo ""
    echo "Build failed. Check /tmp/sbt-demo-build.log for details."
    exit 1
fi
echo ""

# Step 5: Show results
echo "=== Step 5: Build Results ==="
echo ""
echo "Output directory:"
ls -la result/lib/
echo ""

# Step 6: Run the JAR
echo "=== Step 6: Running the Application ==="
echo ""
if command -v java &> /dev/null; then
  java -jar result/lib/example.jar
else
  direnv exec . java -jar result/lib/example.jar
fi
echo ""

# Summary
echo "============================================================"
echo "  Demo Complete!"
echo "============================================================"
echo ""
echo "Key points:"
echo "  - No fixed-output derivations used"
echo "  - All $ARTIFACT_COUNT dependencies have content-addressed hashes"
echo "  - Build is fully reproducible in Nix sandbox"
echo "  - sbt runs in offline mode with pre-populated cache"
echo "  - Plugins (sbt-assembly, sbt-native-packager) work correctly"
echo ""
echo "Files:"
echo "  - generate-lockfile.sh  : Two-phase lockfile generator"
echo "  - deps.lock.json        : Dependency lockfile with SHA256 hashes"
echo "  - flake.nix             : Nix flake with build derivation"
echo "  - result/lib/example.jar: Built application"
echo ""
