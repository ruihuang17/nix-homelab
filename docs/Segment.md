# Segment

Personal budgeting app at `https://segment.local.estrogenuinely.ca`.
Code: [ruihuang17/segment](https://github.com/ruihuang17/segment) (private),
pulled in as the `segment` flake input. Host config:
`hosts/satsuma/apps/segment.nix`.

```
browser ─▶ nginx (LAN/tailnet allow list)
             │ auth_request ─▶ oauth2-proxy :4180 ─OIDC─▶ Kanidm (client "segment")
             ├─ /        static UI from the segment package
             └─ /api/    ─▶ /run/segment/http.sock (segment.service, user segment)
segment-sync.timer (06:30 daily) ─▶ Plaid /transactions/sync ─▶ Postgres "segment"
```

- **Data sources:** Plaid (Trial plan) for Wealthsimple, BMO and Amex.
  Rogers Bank isn't on Plaid; it's a manual account filled by CSV import on
  the Accounts page.
- **Access:** oauth2-proxy accepts any Kanidm login; the app then only
  accepts `rhuang` (`services.segment.allowedUser`). The API socket is
  `0660 segment:segment` in a `0750` directory, and only nginx is in the
  group, so other local processes can't skip the login.
- **Database:** `segment` in the shared Postgres, peer auth. It's in
  `ensureDatabases`, so `postgres-backup.nix` dumps it nightly to bergamot and
  OVH.
- **Plaid access tokens** are stored AES-256-GCM encrypted with
  `segment-token-key.age`. A database dump alone can't reach the banks.
  Losing the key means re-linking every bank.
- **Metrics/alerts:** `127.0.0.1:9189/metrics` (Prometheus job `segment`).
  Grafana alerts in `monitoring.nix`: a bank needs login, a bank sync is
  failing, the daily sync hasn't finished in 36 h.

## Secrets (`hosts/satsuma/secrets/`)

The app only turns on once all three exist (`secretsReady` in `segment.nix`).

| File | Contents |
| --- | --- |
| `segment-token-key.age` | 64 hex chars. Already created. |
| `segment-plaid-env.age` | `PLAID_CLIENT_ID=...` and `PLAID_SECRET=...` (Production secret) |
| `oauth2-proxy-env.age` | `OAUTH2_PROXY_CLIENT_SECRET=...` and `OAUTH2_PROXY_COOKIE_SECRET=...` |

## Kanidm client

```sh
kanidm login -D idm_admin
kanidm system oauth2 create segment "Segment" https://segment.local.estrogenuinely.ca -D idm_admin
kanidm system oauth2 add-redirect-url segment https://segment.local.estrogenuinely.ca/oauth2/callback -D idm_admin
kanidm system oauth2 update-scope-map segment homelab_user openid profile email -D idm_admin
kanidm system oauth2 prefer-short-username segment -D idm_admin
kanidm system oauth2 show-basic-secret segment -D idm_admin
```

`prefer-short-username` makes `preferred_username` `rhuang` instead of
`rhuang@idm.estrogenuinely.ca`; the app's allow check depends on it.

## Plaid Dashboard

- Developers → API → Allowed redirect URIs: add
  `https://segment.local.estrogenuinely.ca/link/return`. Banks that log you in
  on their own site (OAuth) send you back there.
- Trial plan: 10 Items (bank logins). Check Usage after the first week of
  daily syncs; one third-party review mentions a cap of about 200 calls per
  product.

## Operations

```sh
systemctl status segment segment-sync.timer oauth2-proxy
journalctl -u segment-sync -n 50       # last sync, one line per bank
systemctl start segment-sync           # sync now (or "Sync now" in the UI)
sudo -u segment psql segment           # database
```

A bank that needs a fresh login shows an orange card on the Accounts page with
a "Log in to …" button. That reuses the same Plaid Item, so it doesn't use up
another of the 10.

## Updating the app

```sh
cd /srv/opencode/workspace/segment   # or any checkout
git push
cd /etc/nixos
GIT_SSH_COMMAND="ssh -i /root/.ssh/general -o IdentitiesOnly=yes" nix flake update segment
scripts/deploy.sh satsuma
```

The input is a private `git+ssh` URL, so the daily `nixos-upgrade` flake
update needs root's GitHub key (it already sets `GIT_SSH_COMMAND`).
