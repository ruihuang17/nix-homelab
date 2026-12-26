# OpenCode Bot

Set up 2026-12-26 to replace [[Hermes]]. `opencode-bot` is a second OpenCode
instance on satsuma, without root, that answers on Discord and runs scheduled
jobs. The admin instance in [[OpenCode]] is unchanged.

## At a glance

| Component | Where | Notes |
| --- | --- | --- |
| OpenCode server | `opencode-bot.service`, `127.0.0.1:4110` | user `opencode-bot`, no sudo, sandboxed |
| Web UI | <https://opencode-bot.local.estrogenuinely.ca> | LAN/Tailnet only; `sudo opencode-bot-pair` for a login link |
| Discord bridge | `discord-bridge.service` | `pkgs/discord-bridge`; bot `Hermit 🦀#9744` (the former Hermes bot) |
| `discord_send` MCP | `127.0.0.1:4111/mcp` | served by the bridge, bearer token from agenix |
| State | `/var/lib/opencode-bot` | sessions, automations, `scripts/`, `state/`, `workspace/` |
| Bridge state | `/var/lib/discord-bridge/bridge.sqlite` | Discord thread → OpenCode session map |
| Config | `hosts/satsuma/ai/opencode-bot.nix` | instructions in `hosts/satsuma/ai/opencode-bot/AGENTS.md` |

## Discord

- Mention the bot in `#hermes` (channel `1563363787090821222`, guild
  `1350420778801168425`). It opens a thread, and each thread is one OpenCode
  session. Replies inside a thread it owns need no mention. DMs work without
  a mention.
- Only the numeric user IDs `454892601175441418` and `606668600451006485`
  are accepted. The list is fail-closed.
- `!abort` in a thread stops the running turn; `!new` starts a fresh session
  in the same thread or DM.
- The bridge posts the final assistant text of each turn, split at Discord's
  2000-character limit. Tool progress is not shown.
- The bot agent never asks for permission. If a permission request appears
  anyway, the bridge rejects it after a minute so the turn does not hang.
- Turns are capped at 30 minutes (`TURN_TIMEOUT_SECONDS`), then interrupted.

`discord_send({ channel, thread?, text, files? })` posts as the bot. It accepts
`#hermes`, the EB-5 channel `1566488785955594340`, threads under those, and
DMs with the allowlisted users. An allowlisted user ID as `channel` goes to
that user's DMs. Add channels in `discord.sendChannels` in
`opencode-bot.nix`. Scheduled shell scripts use the `discord-send` wrapper on
the service's PATH instead:

```sh
some-script | discord-send <channel-or-user-id> [thread-id]   # empty input posts nothing
```

### Bot token

`hosts/satsuma/secrets/opencode-bot-discord.age` holds `DISCORD_BOT_TOKEN=...`
(the old Hermes token). Discord delivers every message to every connection
using a token, so nothing else may use it. To rotate: **Reset Token** in the
Developer Portal, then

```sh
printf 'DISCORD_BOT_TOKEN=%s\n' '<token>' | agenix -e hosts/satsuma/secrets/opencode-bot-discord.age
git -C /etc/nixos add hosts/satsuma/secrets/opencode-bot-discord.age
sudo nixos-rebuild switch --flake /etc/nixos#satsuma
sudo systemctl restart discord-bridge
```

## What the bot can do

- **Runs as** `opencode-bot`, groups `opencode-bot` and `systemd-journal`.
  `NoNewPrivileges`, so the sudo wrapper cannot elevate even if misconfigured.
- **Writes:** only `/var/lib/opencode-bot` and `/ssd/data/career-ops`
  (`ProtectSystem=strict`, `ReadWritePaths`). `/etc/nixos` and everything
  else is read-only.
- **Reads:** the journal, `/hdd/mediaSrv/{media,torrent}` (ACL
  `user:opencode-bot:r-x`, set by `opencode-bot-media-acl.service`).
- **Media APIs:** `SONARR_*`, `RADARR_*`, `PROWLARR_*`, `QBITTORRENT_*`,
  `JELLYFIN_*`, `PROMETHEUS_URL`, from `/run/opencode-bot-media/env` (written
  by `opencode-bot-media-keys.service`). These keys can delete media.
- **MCPs:** `discord`, `mail_estrogenuinely`, `mail_hotmail`,
  `mail_uwaterloo`. No Matrix: it would need its own device on `@rhuang`, and
  nothing the bot does needs it. The Stalwart password is its own decrypted
  copy, `/run/agenix/email-mcp-pass-bot`.
- **Model:** `kiro/claude-sonnet-5.5` (small model `claude-haiku-5.5`).

- **One root action:** `vpn-restart` restarts `pia-vpn`, `qbittorrent` and
  `pia-port-forwarder` in that order, for when the tunnel is up as far as
  systemd knows but carries no traffic (`pia-stack-watchdog` only starts
  units that are down). The bot touches `~/state/vpn-restart.request`;
  `opencode-bot-vpn-restart.path` runs the root oneshot of the same name,
  which deletes the request, refuses symlinks and anything within 30 minutes
  of the last restart, and writes `~/state/vpn-restart.result`. The request
  carries no arguments, so the bot cannot pick units or commands. The bot's
  sandbox and lack of sudo are unchanged. History:
  `journalctl -u opencode-bot-vpn-restart`.

Anyone on the Discord allowlist, and anyone with the bot's web UI password,
can do everything above. Treat both like shell access to those paths and APIs.

## Scheduled jobs

Jobs are OpenCode automations, stored in the bot's database (not in Nix). All
are owned by the session **"Scheduler (owns cron automations; do not
delete)"**: OpenCode only lets an automation start work from an owning
session. Deleting that session deletes the jobs.

| Job | Cron (America/Toronto) | Action | Delivers to |
| --- | --- | --- | --- |
| `homelab-cve-watch` | `15 8 * * *` | shell: `~/scripts/homelab-cve-watch.py` | `#hermes` thread `1574276004170698884`; silent when empty |
| `career-ops-weekly-scan` | `0 8 * * 1` | shell: `~/scripts/career-ops-scan.sh` | nothing; `#hermes` on failure |
| `media-server-health` | `0 9 * * 1,5` | agent; may run `vpn-restart` once | `#hermes` thread `1563366080548966404` |
| `career-ops-weekly-triage` | `0 10 * * 1` | agent | `#hermes` thread `1574462414894923989` |
| `eb5-china-monthly` | `0 9 * * 3` | agent; the script lets only the 4th Wednesday through | DM to `454892601175441418` |
| `japan-fare-watch-booked` | `0 9 * * *` | shell: `fare-watch.py booked` (1 SerpApi search) | DM `1566488785955594340`, only on a price move or error |
| `japan-fare-watch-business` | `30 9 * * 1,4` | shell: `fare-watch.py business` (4 searches) | same |

Agent jobs are code automations that start a fresh child session of the
`cron` subagent each run, so runs do not share context. The job's prompt is
the automation's `args.prompt`. It is the Hermes prompt, with the script step
and the `discord_send` delivery written in.

Scripts and their state:

- `~/scripts/` holds the four scripts copied from `/var/lib/hermes/.hermes/scripts`
  with paths updated. `HOMELAB_CVE_STATE` points the CVE watch at
  `~/state/homelab-cve-seen.json`.
- `~/workspace/eb5-china-tracker` is a copy of the Hermes workspace.
- `~/workspace/career-ops` links to `/ssd/data/career-ops`.
- The Japan fare watch runs `hosts/satsuma/ai/fare-watch.py` straight from
  `/etc/nixos`, so edits there apply on the next run without copying. It
  reads the SerpApi key from `/run/agenix/serpapi-key-bot` and keeps prices
  in `~/state/fare-watch.json`. It moved from the admin instance on
  2026-12-26; that instance's state is archived in
  `/var/lib/opencode/archives/fare-watch-state-20261226.tgz`, and the Matrix
  `#homelab-alerts` copy of each alert was dropped.

### Managing jobs

```sh
sudo opencode-bot api get /api/experimental/automation           # list, next run, last output
sudo opencode-bot api post /api/experimental/automation/<id>/pause
sudo opencode-bot api post /api/experimental/automation/<id>/resume
sudo opencode-bot api delete /api/experimental/automation/<id>
```

To change or add a job, ask the bot in Discord or in its web UI from the
scheduler session. Over HTTP, `POST /api/experimental/automation` with
`sessionID` set to the scheduler session. The automation API is marked
experimental upstream.

## Operations

- Status: `systemctl status opencode-bot discord-bridge`,
  `journalctl -u opencode-bot -u discord-bridge -f`.
- Logs: `/var/lib/opencode-bot/.local/share/opencode/log/opencode.log`.
- Config changes: `nixos-rebuild switch` restarts `opencode-bot` (and the
  bridge, which `bindsTo` it). Unlike the admin instance, nothing runs a
  rebuild from inside this unit.
- CLI as the bot: `sudo opencode-bot <args>`, for example
  `sudo opencode-bot api get /api/mcp`.
- Backups: `/var/lib/opencode-bot` and `/var/lib/discord-bridge` are under
  restic's `/var` path.

## Gotchas

- The bridge reads session messages over the V2 API. That API rejects
  `order` together with a pagination `cursor`, and returns a `next` cursor
  even on the last page.
- Automations cannot start hidden subagents, and a prompt or shell automation
  needs an owning session.
- `/etc/opencode/opencode.json` applies to both instances and overrides user
  config. Put per-instance settings in `opencode-mcp.nix` /
  `opencode-bot.nix`, not there.
