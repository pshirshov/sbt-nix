#!/usr/bin/env bash
set -euo pipefail

# Two-phase lockfile generator for sbt projects
# Phase 1: Run sbt with network access to populate caches
# Phase 2: Generate lockfile from populated caches (Ivy + Coursier)

TEMP_HOME=$(mktemp -d)
trap "rm -rf $TEMP_HOME" EXIT

export HOME="$TEMP_HOME"
export COURSIER_CACHE="$TEMP_HOME/.cache/coursier"
export SBT_GLOBAL_BASE="$TEMP_HOME/.sbt"
export SBT_BOOT_DIRECTORY="$TEMP_HOME/.sbt/boot"

mkdir -p "$COURSIER_CACHE" "$SBT_GLOBAL_BASE" "$SBT_BOOT_DIRECTORY"

# Configure sbt launcher to use our temp cache
export SBT_OPTS="-Dsbt.boot.directory=$SBT_BOOT_DIRECTORY -Dsbt.coursier.home=$COURSIER_CACHE"

echo "=== Phase 1: Populating caches ===" >&2
echo "Home: $TEMP_HOME" >&2

# Clean target to force fresh build
echo "Cleaning target directory..." >&2
rm -rf target project/target

# Run sbt commands that will trigger all dependency downloads
echo "Running sbt compile..." >&2
sbt --batch compile 2>&1 | grep -v "^\[info\] loading project" >&2 || true

echo "Running sbt assembly..." >&2
sbt --batch assembly 2>&1 | grep -v "^\[info\] loading project" >&2 || true

echo "=== Phase 2: Generating lockfile ===" >&2

# Debug: show what directories exist
echo "Scanning directories:" >&2
echo "  Ivy cache: $TEMP_HOME/.ivy2" >&2
echo "  Coursier cache: $COURSIER_CACHE" >&2
echo "  SBT base: $SBT_GLOBAL_BASE" >&2

# Find all artifacts in Coursier cache (ALL repositories, not just Maven Central)
# sbt uses: repo1.maven.org, repo.scala-sbt.org, repo.typesafe.com, etc.
COURSIER_FILES=$(find "$COURSIER_CACHE" -type f \( -name "*.jar" -o -name "*.pom" -o -name "ivy.xml" \) 2>/dev/null | grep "/https/" | sort -u || true)

# Find all artifacts in Ivy cache
IVY_FILES=$(find "$TEMP_HOME/.ivy2/cache" -type f \( -name "*.jar" -o -name "*.pom" -o -name "ivy*.xml" \) 2>/dev/null | sort -u || true)

# Also check sbt boot directory for launcher artifacts
SBT_BOOT_FILES=$(find "$TEMP_HOME/.sbt/boot" -type f \( -name "*.jar" -o -name "*.pom" \) 2>/dev/null | sort -u || true)

# Count artifacts
COURSIER_COUNT=$(echo "$COURSIER_FILES" | grep -c . || echo 0)
IVY_COUNT=$(echo "$IVY_FILES" | grep -c . || echo 0)

echo "Found $COURSIER_COUNT Coursier artifacts" >&2
echo "Found $IVY_COUNT Ivy artifacts" >&2

echo "{"
echo '  "version": 1,'
echo '  "coursier": ['

# Process Coursier artifacts
first=true
count=0
if [[ -n "$COURSIER_FILES" ]]; then
  while IFS= read -r path; do
    if [[ -z "$path" ]]; then
      continue
    fi

    # Extract URL from cache path
    url_part=$(echo "$path" | sed 's|.*/https/|https://|')

    # Compute SHA256
    sha256=$(nix-hash --flat --type sha256 --base32 "$path")

    if [[ "$first" == "true" ]]; then
      first=false
    else
      echo ","
    fi

    echo -n "    {\"url\": \"$url_part\", \"sha256\": \"$sha256\"}"

    count=$((count + 1))
    if [[ $((count % 100)) -eq 0 ]]; then
      echo "  Processed $count Coursier artifacts..." >&2
    fi
  done <<< "$COURSIER_FILES"
fi

echo ""
echo "  ],"
echo '  "ivy": ['

# Process Ivy artifacts
first=true
ivy_count=0
if [[ -n "$IVY_FILES" ]]; then
  while IFS= read -r path; do
    if [[ -z "$path" ]]; then
      continue
    fi

    # Extract relative path from Ivy cache
    rel_path=$(echo "$path" | sed "s|$TEMP_HOME/.ivy2/cache/||")

    # Compute SHA256
    sha256=$(nix-hash --flat --type sha256 --base32 "$path")

    if [[ "$first" == "true" ]]; then
      first=false
    else
      echo ","
    fi

    echo -n "    {\"path\": \"$rel_path\", \"sha256\": \"$sha256\"}"

    ivy_count=$((ivy_count + 1))
    if [[ $((ivy_count % 100)) -eq 0 ]]; then
      echo "  Processed $ivy_count Ivy artifacts..." >&2
    fi
  done <<< "$IVY_FILES"
fi

echo ""
echo "  ]"
echo "}"

echo "=== Done! Processed $count Coursier + $ivy_count Ivy artifacts ===" >&2
