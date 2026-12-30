# Unprivileged OpenCode instance for automation and Discord, replacing the
# Hermes gateway. Runs as `opencode-bot` with no sudo and a read-only view of
# the system; see docs/OpenCode Bot.md.
{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  homelab = import ../../../modules/homelab.nix;
  mcp = import ./opencode-mcp.nix { inherit pkgs inputs; };
  discord-bridge = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.discord-bridge;

  # For scheduled scripts that post to Discord without a model.
  discord-send = pkgs.writeShellApplication {
    name = "discord-send";
    runtimeInputs = with pkgs; [
      curl
      jq
    ];
    text = builtins.readFile ./opencode-bot/discord-send.sh;
  };

  # Ask root to restart the VPN stack (opencode-bot-vpn-restart below) and
  # wait for the result.
  vpn-restart = pkgs.writeShellApplication {
    name = "vpn-restart";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      result=${home}/state/vpn-restart.result
      before=$(stat -c %Y "$result" 2>/dev/null || echo 0)
      : > ${vpnRequest}
      for _ in $(seq 1 150); do
        sleep 5
        now=$(stat -c %Y "$result" 2>/dev/null || echo 0)
        if [ "$now" != "$before" ]; then
          cat "$result"
          grep -q ' ok: ' "$result"
          exit
        fi
      done
      echo "no result after 12.5 minutes; check pia-vpn and qbittorrent" >&2
      exit 1
    '';
  };

  user = "opencode-bot";
  home = "/var/lib/opencode-bot";
  workspace = "${home}/workspace";
  port = 4110;
  mcpPort = 4111;
  host = "opencode-bot.local.estrogenuinely.ca";
  vpnRequest = "${home}/state/vpn-restart.request";

  discord = {
    guild = "1350420778801168425";
    # Numeric IDs; fail-closed when empty.
    allowedUsers = [
      "454892601175441418"
      "606668600451006485"
    ];
    # Guild channels where a mention starts a conversation (#hermes).
    allowedChannels = [ "1563363787090821222" ];
    # Extra channels discord_send may post to. DMs with allowed users are
    # always allowed. 1566488785955594340 is the EB-5 tracker's delivery
    # channel.
    sendChannels = [ "1566488785955594340" ];
  };

  emailSecret = ../secrets/email-mcp-pass.age;
  emailEnabled = builtins.pathExists emailSecret;

  # The bridge needs a Discord bot token. Until the secret exists the
  # instance runs without it (web UI and automations only).
  discordSecret = ../secrets/opencode-bot-discord.age;
  discordEnabled = builtins.pathExists discordSecret;

  # Nobody is around to answer a prompt, so nothing asks. The service
  # sandbox and the unprivileged user are the real boundary.
  botPermissions = [
    {
      action = "*";
      resource = "*";
      effect = "allow";
    }
    {
      action = "question";
      resource = "*";
      effect = "deny";
    }
    {
      action = "browser";
      resource = "*";
      effect = "deny";
    }
  ];

  instanceConfig = {
    "$schema" = "https://opencode.ai/config.json";
    model = "kiro/claude-sonnet-5.5";
    small_model = "kiro/claude-haiku-5.5";
    default_agent = "bot";
    timezone = config.time.timeZone;
    share = "disabled";
    instructions = [ "${./opencode-bot/AGENTS.md}" ];

    agents.bot = {
      description = "Unattended agent for Discord and scheduled jobs";
      mode = "primary";
      permissions = botPermissions;
    };

    # Scheduled jobs run as fresh children of this agent, started by code
    # automations owned by the scheduler session, so runs don't share context.
    agents.cron = {
      description = "Runs one scheduled job from a fresh context";
      # Not hidden: automations cannot start hidden subagents.
      mode = "subagent";
      permissions = botPermissions;
    };

    mcp.servers = {
      # No Matrix: it would need its own device on @rhuang, and nothing the bot
      # does needs it.
      inherit (mcp) mail_uwaterloo mail_hotmail;
    }
    // lib.optionalAttrs discordEnabled {
      discord = {
        type = "remote";
        url = "http://127.0.0.1:${toString mcpPort}/mcp";
        oauth = false;
        headers.Authorization = "Bearer {env:DISCORD_MCP_TOKEN}";
      };
    }
    // lib.optionalAttrs emailEnabled {
      mail_estrogenuinely = mcp.mail_estrogenuinely config.age.secrets.email-mcp-pass-bot.path;
    };
  };

  # Rules shared by the OpenCode and bridge units.
  hardening = {
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectKernelLogs = true;
    ProtectControlGroups = true;
    ProtectClock = true;
    ProtectHostname = true;
    RestrictSUIDSGID = true;
    RestrictRealtime = true;
    RestrictNamespaces = true;
    LockPersonality = true;
    RestrictAddressFamilies = [
      "AF_UNIX"
      "AF_INET"
      "AF_INET6"
      "AF_NETLINK"
    ];
    SystemCallArchitectures = "native";
    CapabilityBoundingSet = "";
    UMask = "0027";
  };
in
{
  users.groups.${user} = { };
  users.users.${user} = {
    isSystemUser = true;
    group = user;
    inherit home;
    createHome = false;
    shell = pkgs.bashInteractive;
    # Read-only journal.
    extraGroups = [ "systemd-journal" ];
  };

  # The bot's own decrypted copy of the Stalwart MCP password, so the admin
  # instance's copy keeps its group (a running service only gains new
  # supplementary groups on restart).
  # SerpApi key for the Japan fare watch (fare-watch.py), stored without a
  # trailing newline. Only the bot uses it.
  age.secrets.serpapi-key-bot = lib.mkIf (builtins.pathExists ../secrets/serpapi-key.age) {
    file = ../secrets/serpapi-key.age;
    mode = "0440";
    owner = "root";
    group = user;
  };

  age.secrets.email-mcp-pass-bot = lib.mkIf emailEnabled {
    file = emailSecret;
    mode = "0440";
    owner = "root";
    group = user;
  };

  # OPENCODE_PASSWORD=..., for the server, the bridge and the web UI.
  age.secrets.opencode-bot-password = {
    file = ../secrets/opencode-bot-password.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  # DISCORD_MCP_TOKEN=..., shared by the bridge (server) and OpenCode (client)
  # so other local users cannot post as the bot.
  age.secrets.opencode-bot-mcp-token = {
    file = ../secrets/opencode-bot-mcp-token.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  # DISCORD_BOT_TOKEN=... Until cutover this is a separate test application;
  # at cutover it is replaced with the contents of hermes-discord.age.
  age.secrets.opencode-bot-discord = lib.mkIf discordEnabled {
    file = discordSecret;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  environment.etc."opencode-instances/${user}/opencode.json".text = builtins.toJSON instanceConfig;

  systemd.tmpfiles.rules = [
    "d ${home} 0750 ${user} ${user} -"
    "d ${home}/.config 0750 ${user} ${user} -"
    "d ${home}/.config/opencode 0750 ${user} ${user} -"
    "L+ ${home}/.config/opencode/opencode.json - - - - /etc/opencode-instances/${user}/opencode.json"
    "d ${home}/scripts 0750 ${user} ${user} -"
    "d ${home}/state 0750 ${user} ${user} -"
    "d ${workspace} 0750 ${user} ${user} -"
    "L+ ${workspace}/career-ops - - - - /ssd/data/career-ops"
  ];

  # Media library and downloader access: read-only ACLs on the media tree,
  # API keys in a root-only env file. Same scope Hermes had.
  systemd.services.opencode-bot-media-acl = {
    description = "Grant opencode-bot read-only access to the media library";
    wantedBy = [ "multi-user.target" ];
    before = [ "opencode-bot.service" ];
    unitConfig.RequiresMountsFor = [ "/hdd/mediaSrv" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -eu
      ${pkgs.zfs}/bin/zfs set acltype=posixacl hdd/mediaSrv
      ${pkgs.acl}/bin/setfacl -m u:${user}:r-x /hdd/mediaSrv
      ${pkgs.acl}/bin/setfacl -m u:${user}:r-x /hdd/mediaSrv/media
      ${pkgs.acl}/bin/setfacl -m u:${user}:r-x /hdd/mediaSrv/torrent
    '';
  };

  # career-ops is on the /ssd/data dataset (also NFS-mounted on pomelo). The
  # default ACL covers files rhuang creates there later.
  systemd.services.opencode-bot-career-ops-acl = {
    description = "Grant opencode-bot read-write access to the career-ops checkout";
    wantedBy = [ "multi-user.target" ];
    before = [ "opencode-bot.service" ];
    unitConfig.RequiresMountsFor = [ "/ssd/data" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -eu
      ${pkgs.acl}/bin/setfacl -R -m u:${user}:rwX /ssd/data/career-ops
      ${pkgs.acl}/bin/setfacl -R -d -m u:${user}:rwX /ssd/data/career-ops
    '';
  };

  systemd.services.opencode-bot-media-keys = {
    description = "Provision opencode-bot media API credentials";
    wantedBy = [ "multi-user.target" ];
    before = [ "opencode-bot.service" ];
    requires = [ "grove-arr-keys.service" ];
    after = [ "grove-arr-keys.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "opencode-bot-media";
      RuntimeDirectoryMode = "0700";
      UMask = "0077";
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
      ReadOnlyPaths = [
        "/run/agenix"
        "/run/grove-exporter"
      ];
      ReadWritePaths = [ "/run/opencode-bot-media" ];
    };
    script = ''
      set -eu
      out=/run/opencode-bot-media/env
      tmp=/run/opencode-bot-media/env.tmp
      : > "$tmp"
      printf 'SONARR_API_KEY=%s\n' "$(cat /run/grove-exporter/sonarr.key)" >> "$tmp"
      printf 'RADARR_API_KEY=%s\n' "$(cat /run/grove-exporter/radarr.key)" >> "$tmp"
      printf 'PROWLARR_API_KEY=%s\n' "$(cat /run/grove-exporter/prowlarr.key)" >> "$tmp"
      printf 'QBITTORRENT_PASSWORD=%s\n' "$(cat ${config.age.secrets.qbittorrent-password.path})" >> "$tmp"
      printf 'JELLYFIN_API_KEY=%s\n' "$(cat ${config.age.secrets.jellyfin-api-key.path})" >> "$tmp"
      chmod 0400 "$tmp"
      mv "$tmp" "$out"
    '';
  };

  # The one root action the bot may trigger: restart the PIA VPN namespace and
  # what runs in it, for when the tunnel is "active" but dead (qBittorrent at
  # 0 DHT nodes; pia-stack-watchdog only starts units that are down). The bot
  # touches the request file; root restarts the stack and writes the result.
  # The sandbox stays intact, and the request carries no arguments.
  systemd.paths.opencode-bot-vpn-restart = {
    description = "Watch for opencode-bot VPN restart requests";
    wantedBy = [ "paths.target" ];
    pathConfig = {
      PathExists = vpnRequest;
      # Back-to-back requests while a restart is running coalesce into one.
      TriggerLimitIntervalSec = "10min";
      TriggerLimitBurst = 3;
    };
  };

  systemd.services.opencode-bot-vpn-restart = {
    description = "Restart the PIA VPN stack on behalf of opencode-bot";
    unitConfig.RequiresMountsFor = [ home ];
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "12min";
    };
    path = with pkgs; [
      coreutils
      systemd
    ];
    script = ''
      set -u
      result=${home}/state/vpn-restart.result
      # Consume the request first so the path unit does not re-fire, and
      # refuse anything that is not a plain file the bot made.
      if [ -L ${vpnRequest} ] || [ ! -f ${vpnRequest} ]; then
        rm -f ${vpnRequest}
        exit 0
      fi
      rm -f ${vpnRequest}

      # At most one restart per 30 minutes, whatever the bot asks.
      stamp=/run/opencode-bot-vpn-restart.last
      now=$(date +%s)
      if [ -f "$stamp" ] && [ $((now - $(cat "$stamp"))) -lt 1800 ]; then
        echo "$(date -Is) refused: last restart was less than 30 minutes ago" > "$result.tmp"
      else
        echo "$now" > "$stamp"
        # pia-vpn's stop tears down the namespace qBittorrent lives in, so
        # restart in dependency order. pia-wg-config re-runs via Requires=.
        if systemctl restart pia-vpn.service \
          && systemctl restart qbittorrent.service \
          && systemctl restart pia-port-forwarder.service; then
          echo "$(date -Is) ok: restarted pia-vpn, qbittorrent, pia-port-forwarder" > "$result.tmp"
        else
          echo "$(date -Is) failed: $(systemctl is-active pia-vpn qbittorrent pia-port-forwarder | tr '\n' ' ')" > "$result.tmp"
        fi
      fi
      chown ${user}:${user} "$result.tmp"
      chmod 0640 "$result.tmp"
      mv -f "$result.tmp" "$result"
    '';
  };

  systemd.services.opencode-bot = {
    description = "OpenCode server for automation and Discord (unprivileged)";
    wantedBy = [ "multi-user.target" ];
    wants = [
      "network-online.target"
      "opencode-bot-media-acl.service"
      "opencode-bot-media-keys.service"
      "opencode-bot-career-ops-acl.service"
    ];
    after = [
      "network-online.target"
      "opencode-bot-media-acl.service"
      "opencode-bot-media-keys.service"
      "opencode-bot-career-ops-acl.service"
      "kiro-gateway.service"
      "email-mcp-oauth.service"
      "email-mcp-oauth-hotmail.service"
    ];
    # Unlike the admin instance, nothing runs a rebuild from inside this
    # unit, so a switch may restart it to pick up config changes.
    restartTriggers = [ config.environment.etc."opencode-instances/${user}/opencode.json".source ];

    path = [
      discord-send
      vpn-restart
    ]
    ++ (with pkgs; [
      bash
      coreutils
      findutils
      gnugrep
      gnused
      gawk
      jq
      curl
      git
      ripgrep
      python3
      nodejs
      nix
      procps
      util-linux
      systemd
      acl
    ]);

    environment = {
      HOME = home;
      XDG_CONFIG_HOME = "${home}/.config";
      XDG_DATA_HOME = "${home}/.local/share";
      XDG_STATE_HOME = "${home}/.local/state";
      XDG_CACHE_HOME = "${home}/.cache";
      OPENCODE_LOG_LEVEL = "info";
      OPENCODE_DISABLE_AUTOUPDATE = "1";
      OPENCODE_DISABLE_CLAUDE_CODE = "1";
      OPENCODE_WEB_DIR = "${inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.opencode-web}";

      SONARR_URL = "http://127.0.0.1:8989";
      RADARR_URL = "http://127.0.0.1:7878";
      PROWLARR_URL = "http://127.0.0.1:9696";
      QBITTORRENT_URL = "http://10.200.200.2:8080";
      QBITTORRENT_USERNAME = "admin";
      JELLYFIN_URL = "http://${homelab.ip "lime"}:8096";
      PROMETHEUS_URL = "http://127.0.0.1:9090";
      HOMELAB_CVE_STATE = "${home}/state/homelab-cve-seen.json";
    };

    serviceConfig = hardening // {
      Type = "simple";
      User = user;
      Group = user;
      WorkingDirectory = workspace;
      ExecStart = "${pkgs.opencode}/bin/opencode serve --hostname 127.0.0.1 --port ${toString port}";
      EnvironmentFile = [
        config.age.secrets.opencode-bot-password.path
        config.age.secrets.opencode-bot-mcp-token.path
        "-/run/opencode-bot-media/env"
      ]
      ++ lib.optional config.services.kiro-gateway.enable config.age.secrets.kiro-gateway-env.path;
      ReadWritePaths = [
        home
        "/ssd/data/career-ops"
      ];
      # /hdd/mediaSrv stays read-only under ProtectSystem=strict; the ACLs
      # above decide what is visible.
      Restart = "always";
      RestartSec = 3;
      TimeoutStopSec = 20;
      # Nix builds go through the daemon socket; MemoryMax keeps a runaway
      # agent from starving the host.
      MemoryMax = "6G";
      TasksMax = 2048;
    };
  };

  systemd.services.discord-bridge = lib.mkIf discordEnabled {
    description = "Discord bridge for the opencode-bot instance";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [
      "network-online.target"
      "opencode-bot.service"
    ];
    bindsTo = [ "opencode-bot.service" ];

    environment = {
      OPENCODE_URL = "http://127.0.0.1:${toString port}";
      OPENCODE_DIRECTORY = workspace;
      OPENCODE_AGENT = "bot";
      DISCORD_ALLOWED_USERS = lib.concatStringsSep "," discord.allowedUsers;
      DISCORD_ALLOWED_CHANNELS = lib.concatStringsSep "," discord.allowedChannels;
      DISCORD_SEND_CHANNELS = lib.concatStringsSep "," discord.sendChannels;
      DISCORD_MCP_PORT = toString mcpPort;
    };

    serviceConfig = hardening // {
      Type = "simple";
      User = user;
      Group = user;
      ExecStart = lib.getExe discord-bridge;
      EnvironmentFile = [
        config.age.secrets.opencode-bot-password.path
        config.age.secrets.opencode-bot-mcp-token.path
        config.age.secrets.opencode-bot-discord.path
      ];
      StateDirectory = "discord-bridge";
      StateDirectoryMode = "0700";
      # discord_send attaches files the agent wrote under its home.
      ReadOnlyPaths = [ home ];
      Restart = "always";
      RestartSec = 5;
      MemoryMax = "512M";
    };
  };

  services.nginx.virtualHosts.${host} = {
    useACMEHost = "estrogenuinely.ca";
    forceSSL = true;
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      proxyWebsockets = true;
      extraConfig = ''
        allow 127.0.0.1;
        allow ::1;
        allow ${homelab.lanCidr};
        allow 100.64.0.0/10;
        allow fd7a:115c:a1e0::/48;
        deny all;

        proxy_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        client_max_body_size 100m;
      '';
    };
  };

  environment.systemPackages = [
    # sudo opencode-bot-pair -> one-time login URL for the bot's web UI.
    (pkgs.writeShellScriptBin "opencode-bot-pair" ''
      set -euo pipefail
      if [ "$(id -u)" -ne 0 ]; then
        echo "run as root: sudo opencode-bot-pair" >&2
        exit 1
      fi
      password=$(sed -n 's/^OPENCODE_PASSWORD=//p' ${config.age.secrets.opencode-bot-password.path})
      code=$(${pkgs.curl}/bin/curl -fsS -u "opencode:$password" \
        -X POST -H 'content-type: application/json' -d '{}' \
        http://127.0.0.1:${toString port}/api/pair | ${pkgs.jq}/bin/jq -r .code)
      echo "https://${host}/auth/connect/$code"
    '')

    # Run the opencode CLI against the bot instance, as the bot user:
    #   sudo opencode-bot api get /api/experimental/automation
    (pkgs.writeShellScriptBin "opencode-bot" ''
      set -euo pipefail
      if [ "$(id -u)" -ne 0 ]; then
        echo "run as root: sudo opencode-bot <opencode args>" >&2
        exit 1
      fi
      set -a
      . ${config.age.secrets.opencode-bot-password.path}
      set +a
      exec ${lib.getExe' pkgs.util-linux "runuser"} -u ${user} -- \
        ${pkgs.coreutils}/bin/env HOME=${home} XDG_CONFIG_HOME=${home}/.config \
          XDG_DATA_HOME=${home}/.local/share XDG_STATE_HOME=${home}/.local/state \
          OPENCODE_PASSWORD="$OPENCODE_PASSWORD" \
        ${pkgs.opencode}/bin/opencode --server http://127.0.0.1:${toString port} "$@"
    '')
  ];
}
