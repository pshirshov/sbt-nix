# Mill + Nix Integration Experiment Findings

## Goal
Explore building Scala Mill projects in Nix without fixed-output derivations (FODs) by using a lockfile-based approach.

## What We Tried

1. Created a simple Mill project with dependencies (os-lib, upickle)
2. Extracted dependency information from Mill's resolved classpaths
3. Generated SHA256 hashes for each artifact
4. Created a Nix flake that:
   - Fetches dependencies using `builtins.fetchurl`
   - Reconstructs the Coursier cache structure
   - Runs Mill in offline mode

## Challenges Discovered

### 1. Maven Resolution Complexity
Maven dependency resolution requires not just the artifact JARs and POMs, but the entire parent POM chain. Each POM can have a parent, and those parents can have grandparents, etc. All these need to be present for Coursier to resolve dependencies.

### 2. Mill's Dynamic Dependency Loading
Mill dynamically determines what dependencies to load based on:
- The project's Scala version
- What Mill modules are used (ScalaModule, JavaModule, etc.)
- Plugins and extensions

Key dependencies discovered during the experiment:
- `mill-runner-daemon_3` - Mill's launcher runtime
- `mill-libs_3` - Core Mill libraries
- `scalac-mill-moduledefs-plugin_3.x.x` - Scalac plugin for Mill

### 3. Artifact Count
A simple project with 2 dependencies requires ~400-500 Maven artifacts when including:
- Direct dependencies
- Transitive dependencies
- Mill runtime dependencies
- Parent POMs

### 4. Mill's Runtime Requirements
Mill needs several tools at runtime:
- `which` command (to find Java)
- Writable home directory (for Zinc compilation cache)
- Writable Coursier cache (for `.checked` files)

## What Works

1. **Generating SHA256 hashes** - We can extract URLs and compute hashes from Coursier cache
2. **Reconstructing cache structure** - Nix can create the Coursier cache directory structure
3. **Offline mode** - Mill supports `COURSIER_MODE=offline`

## What Doesn't Work (Yet)

1. **Complete dependency discovery** - Hard to know all needed artifacts ahead of time
2. **Parent POM chains** - Need to follow and include all parent POMs
3. **Dynamic Mill plugins** - Mill loads plugins based on project configuration

## Proposed Solutions

### Option 1: Two-Phase Build
1. First phase: Run Mill with network access, capture complete Coursier cache
2. Generate lockfile from populated cache
3. Second phase: Build in Nix using lockfile

### Option 2: Use Coursier CLI
Instead of running Mill, use `cs fetch` to resolve all dependencies:
```bash
cs fetch <all-coordinates> --artifact-type jar,pom
```
Then scan the populated cache.

### Option 3: Hybrid Approach
- Use FOD for initial dependency fetch
- Use regular derivations for actual build
- This gives network isolation during build while still being reproducible

### Option 4: Direct scalac Usage
- Bypass Mill entirely during Nix build
- Pre-compute classpath using Mill outside Nix
- Use scalac directly in the derivation

## Lockfile Format

The lockfile we created:
```json
{
  "version": 1,
  "dependencies": [
    {
      "url": "https://repo1.maven.org/maven2/org/scala-lang/scala-library/2.13.12/scala-library-2.13.12.jar",
      "sha256": "1l8x2dcl5165c6q4z4qwbmbbphncx8rjlm384qbgcq1sjzj7ka66"
    },
    ...
  ]
}
```

## Files Created

- `build.mill` - Mill build definition
- `example/src/Main.scala` - Example Scala code
- `flake.nix` - Nix flake with build derivation
- `deps.lock.json` - Dependency lockfile
- `generate-lockfile.sh` - Script to generate lockfile

## Conclusion

Building Mill projects in Nix without FODs is **technically feasible** but requires significant tooling to:
1. Discover all required artifacts (including parent POMs)
2. Handle Mill's dynamic plugin loading
3. Manage the large number of dependencies

The approach is similar to how tools like pnpm or yarn work with lockfiles, but Maven's resolution model makes it more complex than npm packages.

## Next Steps

1. Create a more robust lockfile generator that runs Mill with network access first
2. Add support for multiple repositories (not just Maven Central)
3. Consider creating a Mill plugin to export complete dependency information
4. Explore using sbt-derivation approach from nixpkgs as inspiration
