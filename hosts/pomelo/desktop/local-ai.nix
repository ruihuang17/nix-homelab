{
  config,
  lib,
  pkgs,
  ...
}:
let
  src = ../../../scripts/local-ai;
  models = import (src + "/profiles.nix") {
    data = "${config.users.users.rhuang.home}/.local/share/strata-q4";
  };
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
    '';
  };
in
{
  system.build.local-ai = router;
  system.build.setup-local-ai = setup;
  environment.systemPackages = [ setup ];

  # The router's model IDs and limits, offered to OpenCode as the pomelo provider.
  homelab.opencode.providers.pomelo =
    (builtins.fromJSON (builtins.readFile (src + "/opencode.json"))).providers.pomelo;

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
