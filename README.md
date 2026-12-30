# nix-homelab

One flake for the whole homelab: four NixOS machines, two macOS machines, and
the packages/services that tie them together.

| Host | Config | Platform | Address | Role |
| --- | --- | --- | --- | --- |
| `pomelo` | `hosts/pomelo/` | NixOS (unstable) | `10.0.10.40` | Desktop |
| `lemon` | `hosts/lemon/` | NixOS (unstable) | `10.0.10.44` | Living room gaming PC (KDE Plasma, OpenLogi) |
| `tangerine` | `hosts/tangerine/` | nix-darwin (aarch64) | `10.0.10.41` | MacBook Pro laptop |
| `lime` | `hosts/lime/` | nix-darwin (aarch64) | `10.0.10.73` | Mac mini: iMessage bridge, Jellyfin |
| `satsuma` | `hosts/satsuma/` | NixOS (unstable) | `10.0.10.72` | Main server: storage, nginx, Kanidm, Nextcloud, Matrix, media, monitoring, AI |
| `bergamot` (hostname `mail`) | `hosts/bergamot/` | NixOS (unstable) | `100.91.236.114` (Tailscale) | OVH VPS: Stalwart mail server, offsite backups |


See [docs/Setup Overview.md](docs/Setup%20Overview.md) for hardware and the full
service inventory, and [docs/IP Address.md](docs/IP%20Address.md) for the rest of
the LAN.

## Applying changes

**From GitHub:** Actions → deploy → Run workflow, then tick the hosts (satsuma,
bergamot, pomelo, lime). It runs over Tailscale and nothing deploys on push. See
[docs/CI Deploy.md](docs/CI%20Deploy.md) for setup and limits.

**By hand:** `scripts/deploy.sh` copies this checkout (tracked files, including
uncommitted edits) into each host's Nix store over ssh. Each host then builds
and switches itself with `nixos-rebuild` or `darwin-rebuild`. Hosts run in
parallel, each output line is prefixed with the host name, and the full logs
are saved to a temporary directory. CI uses the same script.

```sh
scripts/deploy.sh                      # all six hosts
scripts/deploy.sh bergamot lime        # a selection
scripts/deploy.sh -b all               # build only, no activation
scripts/deploy.sh -s satsuma           # one at a time, with Nix's progress bar
scripts/deploy.sh -B satsuma bergamot  # build on satsuma, push to bergamot
scripts/deploy.sh -n all               # print the commands without running them
```

The Macs can also be rebuilt locally: `sudo darwin-rebuild switch --flake ~/nix-homelab#lime`.

satsuma auto-upgrades daily at 04:00, commits `flake.lock` and pushes it to
`main`; if you are holding a change back, stop `nixos-upgrade.timer` first.

## Layout

```
.
├── flake.nix              # inputs + the six host configurations
├── modules/
│   ├── homelab.nix        # data: addresses, users/keys, GID, domain, dotfiles
│   ├── nixos.nix          # every NixOS host
│   ├── darwin.nix         # lime + tangerine
│   ├── server.nix         # satsuma + bergamot only
│   └── opencode/          # OpenCode providers for pomelo + tangerine
├── hosts/
│   ├── satsuma/           # one file per service, grouped by function
│   │                      #   (system/ holds kernel, power, storage, upgrades)
│   ├── bergamot/          # nixosConfigurations.bergamot (hostname mail)
│   ├── pomelo/            # desktop, split into system/ and desktop/
│   ├── lemon/             # living room gaming PC
│   ├── lime/              # nix-darwin: Mac mini
│   └── tangerine/         # nix-darwin: laptop
├── pkgs/                  # local derivations (matrix-mcp, mindroom-nio, kiro-gateway)
├── dots/                  # dotfiles linked into the hosts (via modules/homelab.nix)
├── docs/                  # per-topic runbooks (Obsidian vault)
├── scripts/               # deploy.sh, drvpaths.sh; not imported by the flake
└── tofu/                  # OpenTofu for OVHcloud, Cloudflare DNS and AWS SES
```

### Host layout

Use `hosts/<name>/configuration.nix` as the entry point. Keep host identity,
state version and explicit imports there. On NixOS, keep the generated
`hardware-configuration.nix` alongside it.

Start flat. Keep a handful of feature files beside `configuration.nix`, like
Tangerine’s `packages.nix` and Lemon’s `games.nix`. When the host directory
gets crowded, group files by function directly under the host directory.
Pomelo uses `system/` and `desktop/`; Satsuma has groups such as `system/`,
`media/` and `backup/`.

Keep shared defaults in `modules/nixos.nix`, `modules/darwin.nix` or `modules/server.nix`.

## Secrets

Encrypted with [agenix](https://github.com/ryantm/agenix). Each host has a
`secrets/` directory of `.age` files next to its configuration:

```sh
cd hosts/satsuma   # or hosts/bergamot/, hosts/lime/
agenix -e secret.age -i /etc/ssh/ssh_host_ed25519_key
```

Recipients are declared in `hosts/<host>/secrets/secrets.nix`. A secret shared
by several hosts lives with the module that uses it, such as
`modules/opencode/secrets/`. See
[docs/Secrets.md](docs/Secrets.md) for the editing and rekeying workflow.

## Verifying a refactor

`scripts/drvpaths.sh` prints the `system.build.toplevel` store path of every
host. Identical output before and after a change means the build graph did not
move; a difference shows exactly which host changed.

```sh
scripts/drvpaths.sh > /tmp/after
diff scripts/drvpaths.baseline /tmp/after
```

## Docs

| Doc | Topic |
| --- | --- |
| [Setup Overview](docs/Setup%20Overview.md) | Hosts, hardware, services |
| [IP Address](docs/IP%20Address.md) | LAN address table |
| [Secrets](docs/Secrets.md) | agenix workflow |
| [Backup](docs/Backup.md) | satsuma snapshots, replication, offsite |
| [Monitoring](docs/Monitoring.md) | Prometheus, Grafana, alerting |
| [NFS](docs/NFS.md) | Exports and client mounts |
| [Media Stack](docs/Media%20Stack.md) | Arr stack, Immich, Jellyfin |
| [Stalwart](docs/Stalwart.md) | Mail server on `bergamot` |
| [DNS](docs/DNS.md) | Technitium on `orange` |
| [OpenCode](docs/OpenCode.md) | Centralised OpenCode + agents |
| [Vaultwarden CLI](docs/Vaultwarden%20CLI.md) | `rbw` setup and agent rules |
| [Hermes](docs/Hermes.md) | Hermes agent |
| [Tailscale](docs/Tailscale.md) | Tailnet dependencies and migration plan |
| [lime (macOS)](docs/lime%20(macOS).md) | Mac mini specifics |
| [SMS Matrix Bridge](docs/SMS%20Matrix%20Bridge.md) | Pixel SMS bridge |
| [System Mail](docs/System%20Mail%20(Alerts).md) | Alert mail relay |
