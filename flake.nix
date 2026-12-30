{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";
    # Temporary: PrusaSlicer 2.9.8 fails to compile AABBTreeLines.hpp with Clang 23.
    nixpkgs-prusa.url = "github:nixos/nixpkgs/082643466abda56ec087bdb1279e1e1777d9c5ca";
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    hermes-agent.url = "github:NousResearch/hermes-agent";
    # Grove dashboard and Prometheus exporter. Only its NixOS module and the
    # exporter script are used here, so it is taken as a plain source tree.
    grove = {
      url = "github:ruihuang17/grove";
      flake = false;
    };
    # Budgeting app (private repo). Exports a package and services.segment.
    segment = {
      url = "git+ssh://git@github.com/ruihuang17/segment";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # macOS host (lime). `master` corresponds to nixpkgs-unstable; nix-darwin
    # refuses to evaluate against a mismatched release branch.
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      agenix,
      nix-darwin,
      ...
    }:
    let
      groveShell =
        pkgs:
        pkgs.mkShell {
          # macOS supplies nc. Use a local browser there for Playwright.
          packages =
            with pkgs;
            [
              nodejs_24
              git
              openssh
              rsync
              curl
            ]
            ++ lib.optionals stdenv.hostPlatform.isLinux [
              netcat-openbsd
              chromium
            ];

          shellHook = ''
            ${
              if pkgs.stdenv.hostPlatform.isDarwin then
                ''
                  if [ -z "''${CHROMIUM_PATH:-}" ]; then
                    for browser in "Chromium" "Google Chrome"; do
                      if [ -x "/Applications/$browser.app/Contents/MacOS/$browser" ]; then
                        export CHROMIUM_PATH="/Applications/$browser.app/Contents/MacOS/$browser"
                        break
                      fi
                    done
                  fi
                ''
              else
                ''export CHROMIUM_PATH="${pkgs.chromium}/bin/chromium"''
            }
            export PROM_URL="''${PROM_URL:-http://127.0.0.1:9090}"
            echo "Grove dev shell: Node $(node --version), npm $(npm --version)"
            echo "  npm install   install dependencies"
            echo "  npm run dev   start Vite against Prometheus (PROM_URL override)"
            echo "  npm run qa    run the Playwright checks"
          '';
        };

      # opencode 2.1.1 ends its generated fish completion file with a stray
      # "c" and no trailing newline, so fish tries to run `c` while sourcing
      # it. Drop that byte; keep the check so this becomes a no-op once
      # upstream fixes the generator.
      opencodeCompletionFix = _final: prev: {
        opencode = prev.opencode.overrideAttrs (old: {
          postInstall = (old.postInstall or "") + ''
            completion="$out/share/fish/vendor_completions.d/opencode.fish"
            if [ -f "$completion" ] && [ "$(tail -c 1 "$completion")" = c ]; then
              truncate -s -1 "$completion"
            fi
          '';
        });
      };

      # Sphinx resolves CPython's search scorer from the build directory,
      # while nixpkgs runs sphinx-build from the parent of Doc/.
      pythonDocsFix = _final: prev: {
        python3 = prev.python3 // {
          doc = prev.python3.doc.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace Doc/conf.py \
                --replace-quiet 'html_search_scorer = "tools/static/search_scorer.js"' \
                  'html_search_scorer = "Doc/tools/static/search_scorer.js"'
            '';
          });
        };
      };

      # Tail module shared by every NixOS host.
      nixosBase = {
        nixpkgs.overlays = [
          opencodeCompletionFix
          pythonDocsFix
        ];
      };
    in
    {
      packages = nixpkgs.lib.genAttrs [ "x86_64-linux" ] (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          mindroom-nio = pkgs.callPackage ./pkgs/mindroom-nio { };
        in
        {
          inherit mindroom-nio;
          discord-bridge = pkgs.callPackage ./pkgs/discord-bridge { };
          email-mcp = pkgs.callPackage ./pkgs/email-mcp { };
          opencode-web = pkgs.callPackage ./pkgs/opencode-web { };
          matrix-mcp = pkgs.callPackage ./pkgs/matrix-mcp { inherit mindroom-nio; };
        }
      );

      devShells = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-darwin" ] (system: {
        default = groveShell nixpkgs.legacyPackages.${system};
        grove = groveShell nixpkgs.legacyPackages.${system};
      });

      nixosConfigurations.satsuma = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/satsuma/configuration.nix
          ./modules/server.nix
          ./modules/nixos.nix
          agenix.nixosModules.default
          nixosBase
        ];
      };

      nixosConfigurations.bergamot = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/bergamot/configuration.nix
          ./modules/server.nix
          ./modules/nixos.nix
          agenix.nixosModules.default
          nixosBase
        ];
      };

      nixosConfigurations.lemon = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/lemon/configuration.nix
          ./modules/nixos.nix
          nixosBase
        ];
      };

      nixosConfigurations.pomelo = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/pomelo/configuration.nix
          ./modules/nixos.nix
          ./modules/opencode
          agenix.nixosModules.default
          nixosBase
        ];
      };

      darwinConfigurations.lime = nix-darwin.lib.darwinSystem {
        system = "aarch64-darwin";
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/lime/configuration.nix
          ./modules/darwin.nix
          agenix.darwinModules.default
        ];
      };

      darwinConfigurations.tangerine = nix-darwin.lib.darwinSystem {
        system = "aarch64-darwin";
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/tangerine/configuration.nix
          ./modules/darwin.nix
          ./modules/opencode
          agenix.darwinModules.default
        ];
      };
    };
}
