{
  description = "sbt-nix-lock - SBT plugin for generating Nix-consumable dependency lockfiles";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};

        # Helper to read and parse the lockfile
        readLockfile = lockfilePath: builtins.fromJSON (builtins.readFile lockfilePath);

        # Filter artifacts by target type
        filterByTarget = artifacts: target:
          builtins.filter (a: a.target == target) artifacts;

        # Fetch a single artifact
        fetchArtifact = artifact:
          pkgs.fetchurl {
            url = artifact.url;
            sha256 = artifact.sha256;
            name = builtins.baseNameOf artifact.pathInTarget;
          };

        # Build coursier/maven repository from lockfile
        buildCoursierRepo = lockfilePath:
          let
            lockfile = readLockfile lockfilePath;
            artifacts = filterByTarget (lockfile.artifacts or []) "coursier";

            copyArtifact = artifact:
              let
                jarFile = fetchArtifact artifact;
                dirPath = builtins.dirOf artifact.pathInTarget;
              in ''
                mkdir -p $out/${dirPath}
                cp ${jarFile} $out/${artifact.pathInTarget}
              '';
          in pkgs.runCommand "coursier-repo" {} ''
            mkdir -p $out
            ${builtins.concatStringsSep "\n" (map copyArtifact artifacts)}
          '';

        # Build ivy cache directory from lockfile
        buildIvyCache = lockfilePath:
          let
            lockfile = readLockfile lockfilePath;
            artifacts = filterByTarget (lockfile.artifacts or []) "ivy";

            copyArtifact = artifact:
              let
                jarFile = fetchArtifact artifact;
                dirPath = builtins.dirOf artifact.pathInTarget;
              in ''
                mkdir -p $out/cache/${dirPath}
                cp ${jarFile} $out/cache/${artifact.pathInTarget}
              '';
          in pkgs.runCommand "ivy-cache" {} ''
            mkdir -p $out/cache
            ${builtins.concatStringsSep "\n" (map copyArtifact artifacts)}
          '';

        # Build sbt boot directory from lockfile
        buildSbtBoot = lockfilePath:
          let
            lockfile = readLockfile lockfilePath;
            artifacts = filterByTarget (lockfile.artifacts or []) "sbt-boot";

            copyArtifact = artifact:
              let
                jarFile = fetchArtifact artifact;
                dirPath = builtins.dirOf artifact.pathInTarget;
              in ''
                mkdir -p $out/${dirPath}
                cp ${jarFile} $out/${artifact.pathInTarget}
              '';
          in pkgs.runCommand "sbt-boot" {} ''
            mkdir -p $out
            ${builtins.concatStringsSep "\n" (map copyArtifact artifacts)}
          '';

        # Build a Scala project using sbt with isolated environment
        buildScalaProjectWithSbt = { name, src, lockfile, mainClass ? "Main" }:
          let
            lockfileData = readLockfile lockfile;
            sbtVersion = lockfileData.sbtVersion or "1.10.0";
            scalaVersion = lockfileData.scalaVersion or "3.3.4";

            coursierRepo = buildCoursierRepo lockfile;
            ivyCache = buildIvyCache lockfile;
            sbtBoot = buildSbtBoot lockfile;

            # Build classpath from coursier artifacts for runtime
            coursierArtifacts = filterByTarget (lockfileData.artifacts or []) "coursier";
            classpath = builtins.concatStringsSep ":" (
              map (artifact: "${coursierRepo}/${artifact.pathInTarget}") coursierArtifacts
            );

          in pkgs.stdenv.mkDerivation {
            inherit name src;

            nativeBuildInputs = [ pkgs.sbt pkgs.jdk ];

            buildPhase = ''
              export HOME=$TMPDIR
              export COURSIER_CACHE=$TMPDIR/coursier-cache

              # Copy sbt-boot to writable location (Nix store is read-only, sbt needs to create lock files)
              export SBT_BOOT_WRITABLE=$TMPDIR/sbt-boot
              cp -r ${sbtBoot} $SBT_BOOT_WRITABLE
              chmod -R u+w $SBT_BOOT_WRITABLE

              # Copy ivy cache to writable location
              export SBT_IVY_WRITABLE=$TMPDIR/ivy
              cp -r ${ivyCache} $SBT_IVY_WRITABLE
              chmod -R u+w $SBT_IVY_WRITABLE

              # Create local coursier cache from our pre-fetched artifacts
              mkdir -p $COURSIER_CACHE/v1/https/repo1.maven.org/maven2
              cp -r ${coursierRepo}/* $COURSIER_CACHE/v1/https/repo1.maven.org/maven2/

              # Create output directory for compiled classes
              mkdir -p $TMPDIR/classes

              echo "Compiling with sbt using isolated environment..."

              # Run sbt with isolation options
              sbt \
                --sbt-boot "$SBT_BOOT_WRITABLE" \
                --ivy "$SBT_IVY_WRITABLE" \
                --no-share \
                --sbt-dir "$TMPDIR/sbt-global" \
                -Dsbt.coursier.home="$COURSIER_CACHE" \
                -Dcoursier.cache="$COURSIER_CACHE" \
                -Dsbt.global.base="$TMPDIR/sbt-global" \
                -Dsbt.boot.directory="$SBT_BOOT_WRITABLE" \
                -Dsbt.ivy.home="$SBT_IVY_WRITABLE" \
                -Dsbt.override.build.repos=true \
                -Dsbt.repository.config="$TMPDIR/repositories" \
                --offline \
                compile

              # Copy compiled classes
              cp -r target/scala-*/* $TMPDIR/classes/ || true

              echo "Compilation successful!"
            '';

            installPhase = ''
              mkdir -p $out/classes $out/lib $out/bin

              # Copy compiled classes
              if [ -d "target/scala-3.3.4/classes" ]; then
                cp -r target/scala-3.3.4/classes/* $out/classes/
              elif [ -d "target/scala-3/classes" ]; then
                cp -r target/scala-3/classes/* $out/classes/
              else
                # Fallback: find classes directory
                find target -name "classes" -type d -exec cp -r {}/* $out/classes/ \;
              fi

              # Create a classpath file for running
              echo "${classpath}:$out/classes" > $out/classpath.txt

              # Create a properly wrapped run script
              cat > $out/bin/run <<SCRIPT
              #!${pkgs.bash}/bin/bash
              exec ${pkgs.jdk}/bin/java -cp "${classpath}:$out/classes" ${mainClass}
              SCRIPT
              chmod +x $out/bin/run

              # Also create run.sh for compatibility
              ln -s $out/bin/run $out/run.sh

              echo "Build complete. Run with: $out/bin/run"
            '';
          };

        # Legacy function for backward compatibility - uses scalac directly
        buildScalaProject = { name, src, lockfile, mainClass ? "Main", scalaVersion ? "3.3.4" }:
          let
            coursierRepo = buildCoursierRepo lockfile;
            lockfileData = readLockfile lockfile;

            # Build classpath from coursier artifacts
            coursierArtifacts = filterByTarget (lockfileData.artifacts or []) "coursier";
            classpath = builtins.concatStringsSep ":" (
              map (artifact: "${coursierRepo}/${artifact.pathInTarget}") coursierArtifacts
            );
          in pkgs.stdenv.mkDerivation {
            inherit name src;

            nativeBuildInputs = [ pkgs.scala_3 pkgs.jdk ];

            buildPhase = ''
              export HOME=$TMPDIR

              # Create output directory for compiled classes
              mkdir -p $TMPDIR/classes

              # Find all Scala source files
              SOURCES=$(find src -name "*.scala" -type f)

              # Compile with the pre-fetched classpath
              echo "Compiling with classpath from lockfile..."
              scalac -d $TMPDIR/classes -classpath "${classpath}" $SOURCES

              echo "Compilation successful!"
            '';

            installPhase = ''
              mkdir -p $out/classes $out/lib $out/bin

              # Copy compiled classes
              cp -r $TMPDIR/classes/* $out/classes/

              # Create a classpath file for running
              echo "${classpath}:$out/classes" > $out/classpath.txt

              # Create a properly wrapped run script
              cat > $out/bin/run <<SCRIPT
              #!${pkgs.bash}/bin/bash
              exec ${pkgs.jdk}/bin/java -cp "${classpath}:$out/classes" ${mainClass}
              SCRIPT
              chmod +x $out/bin/run

              # Also create run.sh for compatibility
              ln -s $out/bin/run $out/run.sh

              echo "Build complete. Run with: $out/bin/run"
            '';
          };

      in {
        devShells.default = pkgs.mkShell {
          buildInputs = with pkgs; [
            sbt
            scala_3
            jdk
            coursier
            nix-prefetch
          ];

          shellHook = ''
            echo "sbt-nix-lock development environment"
            echo "Available tools: sbt, scala, java, coursier"
            echo ""
            echo "To build the plugin: cd sbt-nix-lock && sbt publishLocal"
            echo "To test: cd test-project && sbt nixLock"
            echo "To build with Nix (sbt): nix build .#test-project-sbt"
            echo "To build with Nix (scalac): nix build .#test-project"
          '';
        };

        # Export helper functions for use in other flakes
        lib = {
          inherit
            readLockfile
            fetchArtifact
            filterByTarget
            buildCoursierRepo
            buildIvyCache
            buildSbtBoot
            buildScalaProject
            buildScalaProjectWithSbt;
        };

        packages = {
          # Build the coursier/Maven repository from lockfile
          coursier-repo = buildCoursierRepo ./test-project/nix-lock.json;

          # Build the ivy cache from lockfile
          ivy-cache = buildIvyCache ./test-project/nix-lock.json;

          # Build the sbt boot directory from lockfile
          sbt-boot = buildSbtBoot ./test-project/nix-lock.json;

          # Legacy: Build the test project using scalac (for backward compatibility)
          test-project = buildScalaProject {
            name = "test-project";
            src = ./test-project;
            lockfile = ./test-project/nix-lock.json;
            mainClass = "Main";
          };

          # Build the test project using sbt with full isolation
          test-project-sbt = buildScalaProjectWithSbt {
            name = "test-project-sbt";
            src = ./test-project;
            lockfile = ./test-project/nix-lock.json;
            mainClass = "Main";
          };

          # Alias for the sbt build
          default = buildScalaProjectWithSbt {
            name = "test-project-sbt";
            src = ./test-project;
            lockfile = ./test-project/nix-lock.json;
            mainClass = "Main";
          };
        };
      });
}
