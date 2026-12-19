{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  tunnelUnit = "satsuma-matrix-dot-tunnel";
  socketUnit = "satsuma-matrix-dot-mcp";
  expiresAt = "2027-01-01 05:21:25 UTC";
  matrixMcp = lib.getExe inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.matrix-mcp;
  reader = "${pkgs.python3}/bin/python3 ${./matrix-dot-mcp.py}";
  beforeExpiry = pkgs.writeShellScript "matrix-dot-before-expiry" ''
    set -e
    now=$(${pkgs.coreutils}/bin/date +%s)
    expires=$(${pkgs.coreutils}/bin/date -d '${expiresAt}' +%s)
    test "$now" -lt "$expires"
  '';

  tunnelRelease = pkgs.fetchurl {
    url = "https://github.com/openai/tunnel-client/releases/download/v0.0.21/tunnel-client-v0.0.21-linux-amd64.zip";
    sha256 = "9e91a539e3ae1c436d499f216a1d7514b3c86cc7779032f41b2a05821d74b03a";
  };
  tunnelClient =
    pkgs.runCommand "openai-tunnel-client-0.0.21" { nativeBuildInputs = [ pkgs.unzip ]; }
      ''
        mkdir -p "$out/bin"
        unzip -p ${tunnelRelease} tunnel-client > "$out/bin/tunnel-client"
        chmod +x "$out/bin/tunnel-client"
      '';
  tunnelConfig = pkgs.writeText "matrix-dot-tunnel.json" (
    builtins.toJSON {
      config_version = 1;
      control_plane = {
        base_url = "https://api.openai.com";
        api_key = "file:/run/credentials/${tunnelUnit}.service/runtime-key";
      };
      health.listen_addr = "127.0.0.1:0";
      admin_ui.open_browser = false;
      log = {
        level = "info";
        format = "json";
      };
      mcp.commands = [
        {
          channel = "main";
          command = "${reader} /run/credentials/${tunnelUnit}.service/room-settings";
        }
      ];
    }
  );
  roomSettings = config.age.secrets.dot-mcp-room-settings.path;
  startTunnel = pkgs.writeShellScript "matrix-dot-start-tunnel" ''
    set -eu
    umask 077
    ${pkgs.jq}/bin/jq -e --slurpfile room "$CREDENTIALS_DIRECTORY/room-settings" \
      '.control_plane.tunnel_id = ($room[0].tunnel_id | strings | select(test("^tunnel_[0-9a-f]+$")))' \
      ${tunnelConfig} > "$RUNTIME_DIRECTORY/tunnel.yaml"
    exec ${tunnelClient}/bin/tunnel-client run --config "$RUNTIME_DIRECTORY/tunnel.yaml"
  '';

in
{
  age.secrets = {
    dot-mcp-runtime-key.file = ../secrets/dot-mcp-runtime-key.age;
    dot-mcp-room-settings.file = ../secrets/dot-mcp-room-settings.age;
  };

  systemd.sockets.${socketUnit} = {
    description = "Local socket for the Matrix room reader";
    socketConfig = {
      ListenStream = "/run/${socketUnit}.sock";
      SocketUser = "rhuang";
      SocketMode = "0600";
      Accept = true;
      RemoveOnStop = true;
      MaxConnections = 2;
    };
  };

  # Only this socket-activated backend uses OpenCode's existing Matrix identity.
  systemd.services."${socketUnit}@" = {
    description = "Read recent messages from the configured Matrix room";
    environment.MATRIX_MCP_EXECUTABLE = matrixMcp;
    serviceConfig = {
      User = "opencode";
      Group = "opencode";
      ExecCondition = beforeExpiry;
      ExecStart = "${reader} --backend";
      LoadCredential = "room-settings:${roomSettings}";
      StandardInput = "socket";
      StandardOutput = "socket";
      StandardError = "null";
      RuntimeMaxSec = 35;
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ "/var/lib/opencode" ];
    };
  };

  systemd.services.${tunnelUnit} = {
    description = "Read-only Matrix MCP tunnel for ChatGPT Dot";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    requires = [ "${socketUnit}.socket" ];
    after = [
      "network-online.target"
      "${socketUnit}.socket"
    ];
    serviceConfig = {
      User = "rhuang";
      ExecCondition = beforeExpiry;
      ExecStart = startTunnel;
      RuntimeDirectory = "matrix-dot-tunnel";
      RuntimeDirectoryMode = "0700";
      LoadCredential = [
        "runtime-key:${config.age.secrets.dot-mcp-runtime-key.path}"
        "room-settings:${roomSettings}"
      ];
      NoNewPrivileges = true;
      Restart = "on-failure";
      RestartSec = 10;
    };
  };

  systemd.services.matrix-dot-mcp-expire = {
    description = "Close the Matrix Dot MCP tunnel at its approved deadline";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.systemd}/bin/systemctl stop ${tunnelUnit}.service ${socketUnit}.socket";
    };
  };

  systemd.timers.matrix-dot-mcp-expire = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = expiresAt;
      AccuracySec = "1s";
      Persistent = true;
    };
  };
}
