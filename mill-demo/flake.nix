{
  description = "Mill Scala project with Nix build support";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};

        # Read the lockfile
        depsLock = builtins.fromJSON (builtins.readFile ./deps.lock.json);

        # Fetch each dependency
        fetchDep = dep: pkgs.fetchurl {
          url = dep.url;
          sha256 = dep.sha256;
        };

        # Create the Coursier cache structure
        coursierCache = pkgs.runCommand "coursier-cache" {} ''
          mkdir -p $out
          ${builtins.concatStringsSep "\n" (map (dep:
            let
              fetched = fetchDep dep;
              # Convert URL to cache path: https://repo1.maven.org/maven2/... -> https/repo1.maven.org/maven2/...
              cachePath = builtins.replaceStrings ["://"] ["/"] dep.url;
              cacheDir = builtins.dirOf cachePath;
            in ''
              mkdir -p "$out/${cacheDir}"
              cp ${fetched} "$out/${cachePath}"
            ''
          ) depsLock.dependencies)}
        '';

        # Build the Mill project
        millBuild = pkgs.stdenv.mkDerivation {
          pname = "mill-example";
          version = "0.1.0";

          src = ./.;

          nativeBuildInputs = with pkgs; [
            mill
            jdk21
            which
          ];

          # Set up environment for Mill
          JAVA_HOME = pkgs.jdk21;
          COURSIER_CACHE = coursierCache;

          buildPhase = ''
            # Create a writable home directory for Mill
            export HOME=$(mktemp -d)

            # Copy the pre-populated Coursier cache to writable location
            mkdir -p $HOME/.cache/coursier
            cp -r ${coursierCache} $HOME/.cache/coursier/v1
            chmod -R u+w $HOME/.cache/coursier

            # Set Coursier to offline mode
            export COURSIER_MODE=offline

            # Run Mill compile
            mill --no-server example.compile
          '';

          installPhase = ''
            mkdir -p $out/lib
            cp -r out/example/compile.dest/classes $out/lib/

            # Also create a runnable JAR
            mill --no-server example.assembly
            cp out/example/assembly.dest/out.jar $out/lib/example.jar || true
          '';
        };

      in
      {
        packages = {
          default = millBuild;
          coursierCache = coursierCache;
        };

        devShells.default = pkgs.mkShell {
          buildInputs = with pkgs; [
            mill
            jdk21
            coursier
          ];

          shellHook = ''
            export JAVA_HOME=${pkgs.jdk21}
          '';
        };
      }
    );
}
