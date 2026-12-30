{
  config,
  options,
  lib,
  pkgs,
  ...
}:
# OpenCode for a person's desktop: the CLI, optionally the desktop app, and a
# machine-wide config that every OpenCode run on this host reads. Works on
# NixOS and nix-darwin. Satsuma's servers configure themselves in
# hosts/satsuma/ai/; they share kiro-models.nix with this module.
#
# The machine-wide config overrides user and project config, so it holds only
# what Nix owns: the providers. Preferences stay in ~/.config/opencode.
let
  homelab = import ../homelab.nix;
  cfg = config.homelab.opencode;
  # Platform choice must not come from pkgs: the module's structure would then
  # depend on config and recurse. The darwin-only option tells them apart.
  isDarwin = options ? launchd;

  settings = {
    "$schema" = "https://opencode.ai/config.json";
    providers =
      cfg.providers
      // lib.optionalAttrs cfg.kiro.enable {
        kiro = {
          name = "Kiro Gateway";
          package = "@opencode/ai/providers/anthropic-compatible";
          settings = {
            baseURL = "http://${homelab.hosts.satsuma.tailscale}:${toString cfg.kiro.port}/v1";
            apiKey = "{file:${config.age.secrets.kiro-api-key.path}}";
          };
          models = import ./kiro-models.nix;
        };
      };
  };
  file = pkgs.writeText "opencode.json" (builtins.toJSON settings);
in
{
  options.homelab.opencode = {
    enable = lib.mkEnableOption "OpenCode's machine-wide config, plus the CLI on macOS";

    desktop = lib.mkEnableOption "the OpenCode desktop app";

    kiro = {
      enable = lib.mkEnableOption "the Kiro Gateway provider on satsuma, over Tailscale";

      port = lib.mkOption {
        type = lib.types.port;
        default = 8123;
        description = "Port of satsuma's kiro-gateway.";
      };
    };

    providers = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = { };
      description = "Additional OpenCode providers, keyed by provider ID.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        # The NixOS hosts already get the CLI from modules/nixos.nix.
        environment.systemPackages =
          lib.optional isDarwin pkgs.opencode ++ lib.optional cfg.desktop pkgs.opencode-desktop;

        # Only rhuang runs OpenCode on the desktops, so only rhuang reads the key.
        age.secrets.kiro-api-key = lib.mkIf cfg.kiro.enable {
          file = ./secrets/kiro-api-key.age;
          owner = "rhuang";
          mode = "0400";
        };
      }

      (lib.optionalAttrs (!isDarwin) {
        environment.etc."opencode/opencode.json".source = file;
      })

      # nix-darwin's environment.etc only writes under /etc, and OpenCode reads
      # its macOS system config from Application Support.
      (lib.optionalAttrs isDarwin {
        system.activationScripts.postActivation.text = lib.mkAfter ''
          install -d -m 0755 "/Library/Application Support/opencode"
          install -m 0644 ${file} "/Library/Application Support/opencode/opencode.json"
        '';
      })
    ]
  );
}
