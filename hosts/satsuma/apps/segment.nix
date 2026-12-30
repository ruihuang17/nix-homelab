{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
# Segment budgeting app (github:ruihuang17/segment), behind Kanidm through
# oauth2-proxy and limited to the LAN and tailnet. See docs/Segment.md.
let
  homelab = import ../../../modules/homelab.nix;
  host = "segment.local.${homelab.domain}";

  # The app starts once both secrets exist, so a checkout without them
  # still evaluates. See docs/Segment.md for how to create them.
  secretsReady = builtins.all builtins.pathExists [
    ../secrets/segment-plaid-env.age
    ../secrets/segment-token-key.age
    ../secrets/oauth2-proxy-env.age
  ];
in
{
  imports = [ inputs.segment.nixosModules.default ];

  config = lib.mkIf secretsReady {
    systemd.services.segment-rogers = {
      description = "Import Rogers Bank alerts from Hotmail";
      after = [ "segment.service" "email-mcp-oauth-hotmail.service" ];
      requires = [ "segment.service" "email-mcp-oauth-hotmail.service" ];
      startLimitIntervalSec = 600;
      startLimitBurst = 3;
      environment = {
        ROGERS_MAIL_USER = "rui.huang17@hotmail.com";
        ROGERS_MASK = "5947";
        PGUSER = "segment";
      };
      serviceConfig = {
        Type = "oneshot";
        Restart = "on-failure";
        RestartSec = "60s";
        User = "segment";
        Group = "segment";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        TimeoutStartSec = "4min";
      };
      script = let package = config.services.segment.package; in ''
        set -o pipefail
        ${pkgs.python3}/bin/python3 ${package}/lib/segment/rogers.py | ${package}/bin/segment-rogers
      '';
    };
    systemd.timers.segment-rogers = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* *:00/15:00";
        Persistent = true;
      };
    };

    age.secrets.segment-plaid-env = {
      file = ../secrets/segment-plaid-env.age;
      owner = "segment";
      group = "segment";
      mode = "0400";
    };
    age.secrets.segment-token-key = {
      file = ../secrets/segment-token-key.age;
      mode = "0400";
    };
    # OAUTH2_PROXY_CLIENT_SECRET and OAUTH2_PROXY_COOKIE_SECRET.
    age.secrets.oauth2-proxy-env = {
      file = ../secrets/oauth2-proxy-env.age;
      owner = "oauth2-proxy";
      group = "oauth2-proxy";
      mode = "0400";
    };

    services.segment = {
      enable = true;
      hostName = host;
      allowedUser = "rhuang";
      plaid.credentialsFile = config.age.secrets.segment-plaid-env.path;
      tokenKeyFile = config.age.secrets.segment-token-key.path;
      nginx.extraConfig = ''
        allow ${homelab.lanCidr};
        allow 10.0.0.0/8;
        allow 100.64.0.0/10;
        allow 127.0.0.1;
        allow ::1;
        allow fd7a:115c:a1e0::/48;
        deny all;
      '';
    };

    services.nginx.virtualHosts.${host} = {
      useACMEHost = homelab.domain;
      forceSSL = true;

      # oauth2-proxy sets X-User and X-Email here, replacing inherited headers.
      # NixOS only restores the recommended headers automatically for proxyPass.
      locations."/".extraConfig = ''
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-Host $host;
        proxy_set_header X-Forwarded-Server $hostname;
      '';
    };

    # Kanidm OAuth2 client "segment" (see docs/Segment.md). oauth2-proxy only
    # checks that you signed in; the app itself only lets rhuang through.
    services.oauth2-proxy = {
      enable = true;
      provider = "oidc";
      clientID = "segment";
      oidcIssuerUrl = "https://idm.${homelab.domain}/oauth2/openid/segment";
      keyFile = config.age.secrets.oauth2-proxy-env.path;
      redirectURL = "https://${host}/oauth2/callback";
      scope = "openid profile email";
      email.domains = [ "*" ];
      setXauthrequest = true;
      reverseProxy = true;
      trustedProxyIP = [ "127.0.0.1/32" ];
      approvalPrompt = "auto";
      cookie = {
        secure = true;
        expire = "168h0m0s";
        refresh = "1h0m0s";
      };
      extraConfig = {
        code-challenge-method = "S256";
        # The app reads X-Auth-Request-Preferred-Username, which is the short
        # name ("rhuang") once `prefer-short-username` is set on the client.
        oidc-email-claim = "email";
        # Returns the ID token in Authorization so the app can show the
        # Kanidm display name (the `name` claim) instead of the username.
        set-authorization-header = true;
        skip-provider-button = true;
        whitelist-domain = host;
      };
      nginx = {
        domain = host;
        virtualHosts.${host} = { };
      };
    };

    # Prometheus scrape for the sync and bank-login metrics.
    services.prometheus.scrapeConfigs = [
      {
        job_name = "segment";
        scrape_interval = "60s";
        static_configs = [ { targets = [ "127.0.0.1:${toString config.services.segment.metricsPort}" ]; } ];
      }
    ];
  };
}
