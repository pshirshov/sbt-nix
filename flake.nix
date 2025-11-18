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

        # Fetch a single dependency using URL from lockfile
        fetchArtifact = artifact:
          let
            classifier = if artifact.classifier == null then "" else "-${artifact.classifier}";
            filename = "${artifact.name}-${artifact.version}${classifier}.${artifact.artifactType}";
          in pkgs.fetchurl {
            url = artifact.url;
            sha256 = artifact.sha256;
            name = filename;
          };

        # Build a local Maven repository from lockfile
        buildMavenRepoFromLockfile = lockfilePath:
          let
            lockfile = readLockfile lockfilePath;
            artifacts = lockfile.artifacts or [];

            copyArtifact = artifact:
              let
                orgPath = builtins.replaceStrings ["."] ["/"] artifact.org;
                classifier = if artifact.classifier == null then "" else "-${artifact.classifier}";
                filename = "${artifact.name}-${artifact.version}${classifier}.${artifact.artifactType}";
                jarFile = fetchArtifact artifact;
              in ''
                mkdir -p $out/${orgPath}/${artifact.name}/${artifact.version}
                cp ${jarFile} $out/${orgPath}/${artifact.name}/${artifact.version}/${filename}
              '';
          in pkgs.runCommand "maven-repo" {} ''
            mkdir -p $out
            ${builtins.concatStringsSep "\n" (map copyArtifact artifacts)}
          '';

        # Build a Scala project using the lockfile with coursier
        buildScalaProject = { name, src, lockfile, mainClass ? "Main", scalaVersion ? "3.3.4" }:
          let
            mavenRepo = buildMavenRepoFromLockfile lockfile;
            lockfileData = readLockfile lockfile;

            # Build classpath from artifacts
            classpath = builtins.concatStringsSep ":" (
              map (artifact:
                let
                  orgPath = builtins.replaceStrings ["."] ["/"] artifact.org;
                  classifier = if artifact.classifier == null then "" else "-${artifact.classifier}";
                  filename = "${artifact.name}-${artifact.version}${classifier}.${artifact.artifactType}";
                in "${mavenRepo}/${orgPath}/${artifact.name}/${artifact.version}/${filename}"
              ) lockfileData.artifacts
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
            echo "To build with Nix: nix build .#test-project"
          '';
        };

        # Export helper functions for use in other flakes
        lib = {
          inherit readLockfile fetchArtifact buildMavenRepoFromLockfile buildScalaProject;
        };

        packages = {
          # Build the Maven repository from lockfile
          maven-repo = buildMavenRepoFromLockfile ./test-project/nix-lock.json;

          # Build the test project using pre-fetched dependencies
          test-project = buildScalaProject {
            name = "test-project";
            src = ./test-project;
            lockfile = ./test-project/nix-lock.json;
            mainClass = "Main";
          };
        };
      });
}
