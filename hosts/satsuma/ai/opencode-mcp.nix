# MCP server definitions shared by the OpenCode instances on satsuma. Each
# instance picks the servers it should have; see opencode.nix and
# opencode-bot.nix. Not a module: import it with
#   import ./opencode-mcp.nix { inherit pkgs inputs; }
{ pkgs, inputs }:
let
  system = pkgs.stdenv.hostPlatform.system;
  matrix-mcp = inputs.self.packages.${system}.matrix-mcp;
  email-mcp = inputs.self.packages.${system}.email-mcp;
in
{
  inherit matrix-mcp email-mcp;

  # matrix-mcp keeps its credentials and E2EE store under the service user's
  # ~/.config/matrix-mcp, so each instance has its own Matrix device.
  matrix = {
    type = "local";
    command = [
      "${matrix-mcp}/bin/matrix-mcp"
      "serve"
    ];
  };

  # UWaterloo's tenant blocks Microsoft Graph apps, but the university's
  # Thunderbird setup uses IMAP + OAuth2 with Thunderbird's public client.
  # The local OAuth proxy (opencode.nix) holds the token; this config has none.
  mail_uwaterloo = {
    type = "local";
    command = [
      "${email-mcp}/bin/email-mcp"
      "stdio"
    ];
    environment = {
      XDG_CONFIG_HOME = "/etc/email-mcp-uw";
    };
  };

  # Personal Hotmail mailbox: same IMAP + OAuth2 flow as `mail_uwaterloo`,
  # against the consumers tenant.
  mail_hotmail = {
    type = "local";
    command = [
      "${email-mcp}/bin/email-mcp"
      "stdio"
    ];
    environment = {
      XDG_CONFIG_HOME = "/etc/email-mcp-hotmail";
    };
  };

  # Self-hosted Stalwart mailbox. `passwordFile` must be readable by the
  # instance's service user.
  mail_estrogenuinely = passwordFile: {
    type = "local";
    command = [
      "${email-mcp}/bin/email-mcp"
      "stdio"
    ];
    environment = {
      MCP_EMAIL_ACCOUNT_NAME = "estrogenuinely";
      MCP_EMAIL_FULL_NAME = "Rui Huang";
      MCP_EMAIL_ADDRESS = "rui@estrogenuinely.ca";
      # Stalwart resolves IMAP/SMTP logins against the kanidm name, not
      # the mail address (the homelab-svc service account behaves the
      # same way). The address above is still the From/envelope sender.
      MCP_EMAIL_USERNAME = "rhuang";
      MCP_EMAIL_PASSWORD = "{file:${passwordFile}}";

      MCP_EMAIL_IMAP_HOST = "mail.estrogenuinely.ca";
      MCP_EMAIL_IMAP_PORT = "993";
      MCP_EMAIL_IMAP_TLS = "true";
      MCP_EMAIL_IMAP_VERIFY_SSL = "true";

      MCP_EMAIL_SMTP_HOST = "mail.estrogenuinely.ca";
      MCP_EMAIL_SMTP_PORT = "587";
      MCP_EMAIL_SMTP_TLS = "false";
      MCP_EMAIL_SMTP_STARTTLS = "true";
      MCP_EMAIL_SMTP_VERIFY_SSL = "true";
      MCP_EMAIL_SEND_SAVE_TO_SENT = "true";
      MCP_EMAIL_READ_ONLY = "false";
    };
  };
}
