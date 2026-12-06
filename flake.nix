{
  description = "Home Manager configuration of jwillikers";

  inputs = {
    chapterz = {
      url = "github:jwillikers/chapterz";
      inputs = {
        flake-utils.follows = "flake-utils";
        nix-update-scripts.follows = "nix-update-scripts";
        nixpkgs.follows = "nixpkgs";
        pre-commit-hooks.follows = "pre-commit-hooks";
        treefmt-nix.follows = "treefmt-nix";
      };
    };
    m4b-tool = {
      url = "github:sandreas/m4b-tool";
      inputs = {
        flake-utils.follows = "flake-utils";
        nixpkgs.follows = "nixpkgs";
      };
    };
    flake-utils.url = "github:numtide/flake-utils";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    media-juggler = {
      url = "github:jwillikers/media-juggler";
      # url = "git+file:///home/jordan/Projects/media-juggler";
      inputs = {
        flake-utils.follows = "flake-utils";
        m4b-tool.follows = "m4b-tool";
        nix-update-scripts.follows = "nix-update-scripts";
        nixpkgs.follows = "nixpkgs";
        nixpkgs-unstable.follows = "nixpkgs-unstable";
        pre-commit-hooks.follows = "pre-commit-hooks";
        treefmt-nix.follows = "treefmt-nix";
      };
    };
    nix-update-scripts = {
      url = "github:jwillikers/nix-update-scripts";
      inputs = {
        flake-utils.follows = "flake-utils";
        nixpkgs.follows = "nixpkgs";
        pre-commit-hooks.follows = "pre-commit-hooks";
        treefmt-nix.follows = "treefmt-nix";
      };
    };
    nix-index-database = {
      url = "github:Mic92/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Secrets repository that uses sops-nix.
    # This is a private repository hosted on my private Forgejo server.
    # It is only available on my local LAN and Tailscale network.
    # Always keep a local copy for backup purposes.
    nix-secrets = {
      url = "git+ssh://git@forgejo.jwillikers.io/jwillikers/nix-secrets.git?shallow=1";
      # If the repository is unavailable for whatever reason, switch to using the local repository with the following line.
      # url = "git+file:///home/jordan/Projects/nix-secrets";
      flake = false;
    };
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # Add nixpkgs-unstable here so that it is part of the generated registries.json file
    nixpkgs-unstable.url = "github:NixOS/nixpkgs";
    pre-commit-hooks = {
      url = "github:cachix/pre-commit-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # This is a private repository hosted on my private Forgejo server.
    # It is only available on my local LAN and Tailscale network.
    private-nixpkgs = {
      url = "git+ssh://git@forgejo.jwillikers.io/jwillikers/private-nixpkgs.git?shallow=1";
      # url = "git+file:///home/jordan/Projects/private-nixpkgs";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        nixpkgs-unstable.follows = "nixpkgs-unstable";
      };
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      # deadnix: skip
      self,
      # deadnix: skip
      chapterz,
      flake-utils,
      home-manager,
      # deadnix: skip
      m4b-tool,
      # deadnix: skip
      media-juggler,
      # deadnix: skip
      nix-index-database,
      # deadnix: skip
      nix-secrets,
      nix-update-scripts,
      nixpkgs,
      # deadnix: skip
      nixpkgs-unstable,
      pre-commit-hooks,
      private-nixpkgs,
      # deadnix: skip
      sops-nix,
      treefmt-nix,
    }@inputs:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        overlays = import ./overlays { inherit inputs; };
        overlaysList = [
          chapterz.overlays.chapterz
          media-juggler.overlays.m4b-tool
          private-nixpkgs.overlays.private-nixpkgs
          # overlays.gcr
          overlays.efficient-compression-tool
          overlays.heroic
          overlays.packages
          overlays.picard
          overlays.stretchly
          overlays.unstablePackages
          overlays.vscode
          overlays.with_pngout
        ];
        pkgs = import nixpkgs {
          inherit system;
          overlays = overlaysList;
          # todo Limit this to specific packages.
          config = {
            allowUnfree = true;
            nvidia.acceptLicense = true;
            permittedInsecurePackages = [ "python-2.7.18.12" ];
          };
        };
        # Packages for the development shell, formatting, and pre-commit hooks.
        # These don't use the overlays, which pull in private inputs that CI can't fetch.
        devPkgs = import nixpkgs { inherit system; };
        pre-commit = pre-commit-hooks.lib.${system}.run (
          import ./pre-commit-hooks.nix {
            inherit treefmtEval;
            pkgs = devPkgs;
          }
        );
        treefmtEval = treefmt-nix.lib.evalModule devPkgs ./treefmt.nix;
        packages = import ./packages { inherit pkgs; };
        homeConfigurations = {
          "jordan@precision5350" = home-manager.lib.homeManagerConfiguration {
            inherit pkgs;

            modules = [
              ./home.nix
            ];

            extraSpecialArgs = {
              inherit inputs packages;
              desktop = "hyprland";
              hostname = "precision5350";
              username = "jordan";
            };
          };
          "deck@steamdeck" = home-manager.lib.homeManagerConfiguration {
            inherit pkgs;

            modules = [
              ./home.nix
            ];

            extraSpecialArgs = {
              inherit inputs packages;
              desktop = "kde";
              hostname = "steamdeck";
              username = "deck";
            };
          };
          "jordan@x1-yoga" = home-manager.lib.homeManagerConfiguration {
            inherit pkgs;

            modules = [
              ./home.nix
            ];

            extraSpecialArgs = {
              inherit inputs packages;
              desktop = "kde";
              hostname = "x1-yoga";
              username = "jordan";
            };
          };
        };
      in
      with pkgs;
      {
        apps = {
          inherit (nix-update-scripts.apps.${system}) update-nix-direnv update-nixos-release;
          update-packages = {
            type = "app";
            program = builtins.toString (
              pkgs.writers.writeNu "update-packages" ''
                ${builtins.concatStringsSep "\n" (
                  builtins.map (
                    package: "${pkgs.lib.getExe pkgs.nix-update} ${package} --build --flake --version branch"
                  ) (builtins.attrNames (removeAttrs packages [ "udev-rules" ]))
                )}
                # nix-update can't find releases in an apt repository, so look up the newest version for it.
                let claude_desktop_version = (
                  http get --raw https://downloads.claude.ai/claude-desktop/apt/stable/dists/stable/main/binary-amd64/Packages
                  | decode utf-8
                  | split row "\n\n"
                  | where ($it | str contains "Package: claude-desktop\n")
                  | parse --regex '(?m)^Version: (?<version>\S+)$'
                  | get version
                  | sort --natural
                  | last
                )
                ${pkgs.lib.getExe pkgs.nix-update} claude-desktop --build --flake --version $claude_desktop_version
                ${pkgs.lib.getExe treefmtEval.config.build.wrapper}
              ''
            );
          };
        };
        # Packages with tests, linting, and type checking in their check phases.
        # Like the development shell, these use plain nixpkgs so that CI can build them.
        checks =
          let
            checkPkgs = devPkgs.extend overlays.packages;
          in
          devPkgs.lib.optionalAttrs devPkgs.stdenv.hostPlatform.isLinux {
            inherit (checkPkgs) input-idle-monitor stretchly-hyprland stretchly-inhibit;
          };
        devShells.default = devPkgs.mkShell {
          inherit (pre-commit) shellHook;
          nativeBuildInputs =
            with devPkgs;
            [
              asciidoctor
              just
              devPkgs.home-manager
              lychee
              nushell
              pyright
              # For editors to resolve the imports of the Python scripts in the overlays.
              (python3.withPackages (ps: [
                ps.evdev
                ps.jeepney
              ]))
              treefmtEval.config.build.wrapper
            ]
            # Make formatters available for IDE's.
            ++ (builtins.attrValues treefmtEval.config.build.programs)
            ++ pre-commit.enabledPackages;
        };
        formatter = treefmtEval.config.build.wrapper;
        # inherit packages;
        packages = {
          default = homeConfigurations."jordan@5350precision".activationPackage;
          inherit homeConfigurations;
        }
        # Exposed so that nix-update can update it with --flake.
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") { inherit (pkgs) claude-desktop; }
        // packages;
      }
    );
}
