# NFS (satsuma)

Documented 2026-10-20.

satsuma runs the kernel NFS server (`services.nfs.server.enable = true` in
`hosts/satsuma/hardware-configuration.nix`) and exports five ZFS datasets with the
ZFS `sharenfs` property. `/etc/exports` is empty; ZFS generates the exports and
registers them with `exportfs`.

## Exports

| Dataset | Mountpoint | Allowed clients | `sharenfs` |
| --- | --- | --- | --- |
| `hdd/mediaSrv` | `/hdd/mediaSrv` | LAN `10.0.10.0/24` | `rw=@10.0.10.0/24,no_root_squash,insecure` |
| `hdd/data` | `/hdd/data` | `pomelo` `10.0.10.40/32`, `lemon` `10.0.10.44/32` | `rw=10.0.10.40/32,rw=10.0.10.44/32,no_root_squash,no_all_squash` |
| `hdd/backup` | `/hdd/backup` | `pomelo` `10.0.10.40/32` | `rw=10.0.10.40/32,no_root_squash` |
| `zpool/data` | `/ssd/data` | `pomelo` `10.0.10.40/32` | `rw=10.0.10.40/32,no_root_squash` |
| `zpool/photos` | `/ssd/photos` | `pomelo` `10.0.10.40/32` | `rw=10.0.10.40/32,no_root_squash` |

tangerine is not in `sharenfs`. It needs different options from pomelo, and
`sharenfs` applies one option set to every host, so its entries are in
`/etc/exports` (`services.nfs.server.exports` in `hosts/satsuma/system/storage.nix`).
`exportfs` serves both files. See the tangerine section below.

`zpool/data` and `zpool/photos` are on the NVMe mirror rather than the HDD
pool. `zpool/photos` is the photo library (see `backup/zfs-backup.nix` for its
snapshots and replication to `hdd/backup/photos`). `zpool/data` holds working data that benefits from SSD latency — currently the
`career-ops` checkout at `/ssd/data/career-ops`, moved there from
`/root/career-ops` on 2026-11-06 (the dataset was remounted from `/ssd-data`
to `/ssd/data` on 2026-11-23). It mounts at boot (declared in
`hosts/satsuma/system/storage.nix`, no `nofail`, since it shares `zpool` with `/`),
and `zfs-share.service` is ordered after its `ssd-data.mount` unit (and
`ssd-photos.mount` for the photo library).

`hdd/backup/var` and `hdd/backup/photos` inherit their parent's `sharenfs`,
but they are `canmount=off` and are not separately exported. They are syncoid's
replication targets, not client mounts.

`hdd/data` and `hdd/backup` were previously exported to `10.0.40.20/32`, which
is not on the LAN and was unreachable. They were changed to pomelo's address on
2026-10-20.

## Changing an export

```bash
# Example: allow the whole LAN
sudo zfs set sharenfs='rw=10.0.10.0/24,no_root_squash' hdd/data

# Multiple /32 clients: repeat the rw= option per host (a bare second host
# parses as an unknown option and fails with "invalid options")
sudo zfs set sharenfs='rw=10.0.10.40/32,rw=10.0.10.44/32,no_root_squash,no_all_squash' hdd/data

# Inspect
zfs get sharenfs hdd/data hdd/backup hdd/mediaSrv zpool/data zpool/photos
exportfs -v
showmount -e localhost
```

Setting the property re-shares the dataset immediately if it was already shared.
`zfs share -a` applies every `sharenfs` property; `zfs unshare -a` removes them
all.

> `/proc/fs/nfsd/exports` can show only the header on this host even while
> exports work (nfs-utils 2.8.7 uses the nfsdctl/netlink interface). Use
> `exportfs -v` and an actual mount as the source of truth.

## Clients

### pomelo (desktop, 10.0.10.40)

`hosts/pomelo/system/nfs.nix` mounts all five datasets under `~/NAS`, at the
same path as on satsuma (`/hdd/data` -> `~/NAS/hdd/data`):

```
10.0.10.72:/hdd/backup    /home/rhuang/NAS/hdd/backup    nfs4  rw,noatime,hard,_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=10min,x-systemd.mount-timeout=30s  0 0
10.0.10.72:/hdd/data      /home/rhuang/NAS/hdd/data      nfs4  rw,noatime,hard,_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=10min,x-systemd.mount-timeout=30s  0 0
10.0.10.72:/hdd/mediaSrv  /home/rhuang/NAS/hdd/mediaSrv  nfs4  rw,noatime,hard,_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=10min,x-systemd.mount-timeout=30s  0 0
10.0.10.72:/ssd/data      /home/rhuang/NAS/ssd/data      nfs4  rw,noatime,hard,_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=10min,x-systemd.mount-timeout=30s  0 0
10.0.10.72:/ssd/photos    /home/rhuang/NAS/ssd/photos    nfs4  rw,noatime,hard,_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=10min,x-systemd.mount-timeout=30s  0 0
```

The layout changed on 2026-11-23 from `~/NAS/{backup,data,media,ssd}`.

On pomelo, the previous fstab is backed up at `/etc/fstab.bak-20261020-nfs`.
`x-systemd.automount` mounts on first access and unmounts after 10 minutes idle,
so a satsuma outage does not block boot.

**Tailscale caveat:** satsuma advertises `10.0.10.0/24` as a Tailscale subnet
route. pomelo is on that subnet, so it must not accept routes:

```bash
sudo tailscale set --accept-routes=false
ip route get 10.0.10.72   # must be: dev enp9s0 ... src 10.0.10.40
```

If pomelo accepts the route, NFS traffic goes over `tailscale0` with source
`100.127.87.100`, which no export allows, and mounts fail with
`access denied by server`.

### lemon (living-room PC, 10.0.10.44)

`hosts/lemon/nfs.nix` mounts at the same path convention as pomelo:

```
10.0.10.72:/hdd/data      /home/rhuang/NAS/hdd/data      nfs4  rw,noatime,hard,_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=10min,x-systemd.mount-timeout=30s  0 0
10.0.10.72:/hdd/mediaSrv  /home/rhuang/NAS/hdd/mediaSrv  nfs4  rw,noatime,hard,_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=10min,x-systemd.mount-timeout=30s  0 0
```

`hdd/data` carries the Switch game library (server side: the repeated-`rw=`
sharenfs above, added 2026-12-30 when the Eden setup moved to lemon);
`hdd/mediaSrv` is LAN-wide already, so media needs no server change.

**Ownership gotcha (2026-12-30)**: lemon's rhuang (uid 1000, primary gid
100 `users`) could traverse the mount as root but not as a user — the
server-side check honored only primary/owner bits for lemon's credentials
(supplementary gid 3000 worked via `sg storage` but not in a normal
session; pomelo's supplementary gids are honored; both clients run the same
6.18.71 kernel, satsuma 7.2.12 — mechanism unresolved). Tree was
`root:3000 0770` at `hdd/data` and `uid3000:3000 2770` at
`SwitchPirates/` + `games/`, so group-3000 traversal was required.
Fixed server-side with owner bits (gid-mechanism-independent):

```
chown 1000:3000 /hdd/data /hdd/data/SwitchPirates
chown -R 1000:3000 /hdd/data/SwitchPirates/games
```

Verified from a regular lemon session. Note satsuma's gid 3000 is named
`media` (no `storage` group exists in satsuma's group DB) — gids travel as
numbers on the wire; names are local to each host.

### lime

`~/NAS/mediaSrv` is an autofs mount of `/hdd/mediaSrv`. The map uses NFSv3
with explicit ports because this macOS client cannot negotiate NFSv4 with
satsuma:

```
/Users/rhuang/NAS/mediaSrv  -fstype=nfs,nfsvers=3,proto=tcp,port=2049,mountport=20048,resvport,rw,nolocks,hard,timeo=14  10.0.10.72:/hdd/mediaSrv
```

`com.apple.automountd` must be enabled, and satsuma's firewall must allow
TCP/UDP 111 and 20048. If automountd is disabled, access fails with
`Connection reset by peer` even though a manual NFSv3 mount works.

`nolocks` is required because the NFSv3 lock-manager (NLM) ports are not
opened; without it, Jellyfin can open a media file but hang on the first read.
The Mac only reads media, so local locking is not needed.

### tangerine (laptop, 10.0.10.41 / Tailscale 100.86.214.60)

Mounted on demand from Finder, not automatically. Go → Connect to Server:

| Share | URL |
| --- | --- |
| data | `nfs://100.72.25.50/hdd/data` |
| backup | `nfs://100.72.25.50/hdd/backup` |
| media | `nfs://100.72.25.50/hdd/mediaSrv` |
| ssd | `nfs://100.72.25.50/ssd/data` |
| photos | `nfs://100.72.25.50/ssd/photos` |

`100.72.25.50` is satsuma's Tailscale address and works at home and away. On
the LAN `10.0.10.72` works too.

Exports for tangerine are in `/etc/exports`, for both its LAN and Tailscale
addresses (traffic to `10.0.10.72` can go through the tunnel, because satsuma
advertises the LAN as a subnet route):

```
<path>  10.0.10.41/32(rw,insecure,root_squash,...) 100.86.214.60/32(rw,insecure,root_squash,...)
```

- **`insecure` is required for Finder.** Finder mounts as the logged-in user,
  and macOS only lets root bind a reserved port. With `resvport` the mount
  fails on the Mac with "Operation not permitted" before anything reaches
  satsuma; without it a `secure` export rejects the client. Do not put
  `nfs.client.mount.options = resvport` in the laptop's `/etc/nfs.conf`.
- **The cost:** any program on the laptop can send any uid/gid, and so has the
  `media` group's access to these datasets. `root_squash` only maps uid 0.
- tangerine's `rhuang` is uid 501, not a satsuma user, so access comes from
  the `storage` group (GID 3000). Files it creates are owned by `501:20` on
  satsuma.
- If tangerine's Tailscale address changes, update `storage.nix`.

From Terminal:

```bash
mkdir -p ~/NAS/data
mount_nfs -o vers=3,noresvport,nolocks,soft 100.72.25.50:/hdd/data ~/NAS/data
```

## Permissions

- `rhuang` is uid 1000 on satsuma, pomelo, and the Mac mini.
- satsuma group `media`, pomelo group `storage`, and the Mac mini group `storage`
  are all GID 3000, so numeric GID mapping works without idmapd configuration.
- The dataset roots are `root:media` mode `770` (`2770` on shared subdirectories); `rhuang` has group access.
- `no_root_squash` is set on all three exports.

## Verification

From pomelo:

```bash
showmount -e 10.0.10.72
findmnt -T ~/NAS/hdd/backup
findmnt -T ~/NAS/hdd/data
findmnt -T ~/NAS/hdd/mediaSrv
findmnt -T ~/NAS/ssd/data
findmnt -T ~/NAS/ssd/photos
touch ~/NAS/hdd/data/.write-test && rm ~/NAS/hdd/data/.write-test
```

From lime:

```bash
findmnt -T ~/NAS/mediaSrv
ls ~/NAS/mediaSrv
```

From satsuma:

```bash
exportfs -v
zfs get sharenfs hdd/data hdd/backup hdd/mediaSrv
systemctl status nfs-server
```

## Troubleshooting

- `access denied by server`: the client's source IP is not in the dataset's
  `sharenfs` ACL. Check `ip route get 10.0.10.72` on the client.
- `No such file or directory` from `mount.nfs`: the export exists but is hidden
  from that client (exportfs returns ENOENT for unauthorized clients).
- `nfsdctl: Error: Invalid argument` in `nfs-server` logs on start is currently
  benign; NFS still works.
- `Connection reset by peer` on the Mac mini: enable/load
  `com.apple.automountd` and confirm the autofs map uses NFSv3 with
  `mountport=20048`.
- If exports are empty after a reboot or `nixos-rebuild switch`, run
  `sudo zfs share -a` to repopulate them. Root cause: `zfs-share.service` runs
  `zfs share -a`, which only exports datasets that are already mounted. Because
  `/hdd/backup` is a separate fstab-generated mount unit, a switch that restarts
  both units at once could run `zfs share -a` first and rewrite
  `/etc/exports.d/zfs.exports` as empty. `hosts/satsuma/configuration.nix` now orders
  `zfs-share.service` after `hdd-backup.mount` to prevent this.
