{ lib, pkgs, ... }:
let
  src = ../../../scripts/local-ai;
  models = import (src + "/profiles.nix");
  router = pkgs.linkFarm "pomelo-strata" (
    {
      "router.py" = src + "/router.py";
    }
    // lib.mapAttrs' (
      id: settings:
      lib.nameValuePair "${id}.json" (pkgs.writeText "${id}.json" (builtins.toJSON settings))
    ) models
  );
  # Strata's CUDA engines expect a Linux FHS layout.
  runtime = pkgs.buildFHSEnv {
    name = "qwen-env";
    targetPkgs =
      p: with p; [
        python312
        uv
        gcc
        zlib
        libGL
        glib
        numactl
        openssl
      ];
    runScript = "env";
  };
  setup = pkgs.writeShellApplication {
    name = "setup-local-ai";
    runtimeInputs = with pkgs; [
      git
      curl
      gnutar
      gzip
      coreutils
    ];
    text = ''
      mkdir -p "$HOME/.local/share/strata-q4"
      ${pkgs.bash}/bin/bash ${src}/fetch-large.sh
      QWEN_ENV=${runtime} ${pkgs.bash}/bin/bash ${src}/setup-strata.sh

      config="$HOME/.config/opencode/opencode.jsonc"
      if [[ ! -e "$config" && ! -e "''${config%c}" ]]; then
        install -Dm600 ${src}/opencode.json "$config"
      elif ! cmp -s ${src}/opencode.json "$config"; then
        echo "Existing OpenCode config preserved. Merge providers.pomelo from ${src}/opencode.json."
      fi
    '';
  };
in
{
  system.build.local-ai = router;
  system.build.setup-local-ai = setup;
  environment.systemPackages = [ setup ];

  systemd.user.services.qwen = {
    description = "Local Strata models for OpenCode";
    wantedBy = [ "default.target" ];
    unitConfig = {
      ConditionUser = "rhuang";
      ConditionPathExists = "%h/.local/share/strata-q4/engine/strata";
    };
    serviceConfig = {
      WorkingDirectory = "%h/.local/share/strata-q4";
      ExecStart = "${runtime}/bin/qwen-env /usr/bin/python3.12 ${router}/router.py";
      Restart = "on-failure";
      RestartSec = 5;
      TimeoutStopSec = 25;
      KillMode = "control-group";
    };
  };
}
