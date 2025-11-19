{
  description = "sbt Scala project with Nix build support";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};

        depsLock = builtins.fromJSON (builtins.readFile ./deps.lock.json);

        fetchDep = dep: pkgs.fetchurl {
          url = dep.url;
          sha256 = dep.sha256;
        };

        # Reconstruct Coursier cache from lockfile
        coursierCache = pkgs.runCommand "coursier-cache" {} ''
          mkdir -p $out
          ${builtins.concatStringsSep "\n" (map (dep:
            let
              fetched = fetchDep dep;
              cachePath = builtins.replaceStrings ["://"] ["/"] dep.url;
              cacheDir = builtins.dirOf cachePath;
            in ''
              mkdir -p "$out/${cacheDir}"
              cp ${fetched} "$out/${cachePath}"
            ''
          ) depsLock.coursier)}
        '';

        # Reconstruct Ivy cache from lockfile (if any Ivy artifacts exist)
        ivyCache = pkgs.runCommand "ivy-cache" {} ''
          mkdir -p $out
          ${if builtins.length depsLock.ivy > 0 then
            builtins.concatStringsSep "\n" (map (dep:
              let
                # For Ivy artifacts, we need to fetch from Maven Central
                # Convert ivy path to URL
                parts = builtins.split "/" dep.path;
                org = builtins.elemAt parts 0;
                name = builtins.elemAt parts 1;
              in ''
                mkdir -p "$out/$(dirname "${dep.path}")"
                # Placeholder - Ivy cache reconstruction is complex
                # We'll primarily rely on Coursier
              ''
            ) depsLock.ivy)
          else
            "# No Ivy artifacts"
          }
        '';

        sbtBuild = pkgs.stdenv.mkDerivation {
          pname = "sbt-example";
          version = "0.1.0";
          src = ./.;

          nativeBuildInputs = with pkgs; [
            sbt
            jdk21
            which
          ];

          JAVA_HOME = pkgs.jdk21;

          buildPhase = ''
            export HOME=$(mktemp -d)

            # Set up Coursier cache - sbt launcher looks directly in .cache/coursier/https/...
            mkdir -p $HOME/.cache
            cp -r ${coursierCache} $HOME/.cache/coursier
            chmod -R u+w $HOME/.cache/coursier

            # Set up Ivy cache (if exists)
            mkdir -p $HOME/.ivy2/cache

            # Configure sbt for offline mode
            export COURSIER_MODE=offline
            export COURSIER_CACHE=$HOME/.cache/coursier
            export SBT_OPTS="-Dsbt.offline=true -Dsbt.boot.directory=$HOME/.sbt/boot"

            # Build
            sbt --batch compile
          '';

          installPhase = ''
            mkdir -p $out/lib

            # Copy compiled classes
            if [ -d target/scala-*/classes ]; then
              cp -r target/scala-*/classes $out/lib/
            fi

            # Build and copy assembly jar
            sbt --batch assembly || true
            if [ -f target/scala-*/example.jar ]; then
              cp target/scala-*/example.jar $out/lib/
            fi
          '';
        };
      in
      {
        packages = {
          default = sbtBuild;
          coursierCache = coursierCache;
        };
        devShells.default = pkgs.mkShell {
          buildInputs = with pkgs; [ sbt jdk21 coursier python3 ];
          shellHook = ''
            export JAVA_HOME=${pkgs.jdk21}
          '';
        };
      }
    );
}
