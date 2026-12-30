# OpenCode on the desktops

`modules/opencode` gives a desktop host OpenCode with providers managed by Nix.
Pomelo and tangerine import it from `flake.nix`; satsuma's two servers keep
their own config in `hosts/satsuma/ai/` and share only `kiro-models.nix`.

```nix
homelab.opencode = {
  enable = true;      # machine-wide config, plus the CLI on macOS
  desktop = true;     # OpenCode Desktop from nixpkgs
  kiro.enable = true; # satsuma's Kiro gateway over Tailscale
};
```

Other modules add providers through `homelab.opencode.providers`. Pomelo's
`hosts/pomelo/desktop/local-ai.nix` adds the `pomelo` provider for its Strata
models.

## Where the config goes

| OS | Path |
| --- | --- |
| NixOS | `/etc/opencode/opencode.json` |
| macOS | `/Library/Application Support/opencode/opencode.json`, copied by the activation script |

This config overrides user and project config, so it holds only the providers.
Keep preferences and MCP servers in `~/.config/opencode/opencode.jsonc`. Remove
any hand-written `kiro` or `pomelo` provider from that file after the first
switch, together with any key file it pointed to.

## Kiro

The provider calls `http://<satsuma Tailscale IP>:8123/v1`. The address is
`homelab.hosts.satsuma.tailscale`. Tailscale encrypts the traffic. Satsuma's
firewall opens the gateway port on its LAN interface, and `tailscale0` is
trusted.

The client key is `secrets/kiro-api-key.age`, decrypted to
`/run/agenix/kiro-api-key` (owner `rhuang`, mode `0400`). It holds the same
value as `KIRO_GATEWAY_API_KEY` in satsuma's `kiro-gateway-env.age`. The models
are the three Claude 5.5 models in `kiro-models.nix`.

To give another host the provider, add its host key to `secrets/secrets.nix`,
re-encrypt, then set `kiro.enable`:

```sh
cd modules/opencode/secrets
agenix -r -i ~/.ssh/general
```

Tangerine is not a recipient yet. Its Kiro provider stays off until then.

## Satsuma servers

There is no declarative way to set OpenCode Desktop's server list. Add the
servers once in Desktop, with the password from Bitwarden:

- `https://opencode.local.estrogenuinely.ca`
- `https://opencode-bot.local.estrogenuinely.ca`

From a terminal, use `opencode --server <url>`.
