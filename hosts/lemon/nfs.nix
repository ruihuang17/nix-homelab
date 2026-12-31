{
  ...
}:
# satsuma's NFS exports, mounted like the desktop (hosts/pomelo/system/nfs.nix).
# Kept out of the generated hardware-configuration.nix so a re-scan does not
# lose them. Mount points mirror the server paths: satsuma:/hdd/data ->
# ~/NAS/hdd/data.
#
# hdd/data hosts the Switch game library the sync scripts (NAS
# tools/sync_games_to_lemon.sh, sync_eden_party.sh) read from; server side it
# needs 10.0.10.44/32 in sharenfs (docs/NFS.md). hdd/mediaSrv is LAN-wide
# already (rw=@10.0.10.0/24), so the living-room PC can also serve media.
let
  homelab = import ../../modules/homelab.nix;

  nfsOptions = [
    "noatime"
    "hard"
    "_netdev"
    "nofail"
    "x-systemd.automount"
    "x-systemd.idle-timeout=10min"
    "x-systemd.mount-timeout=30s"
  ];

  mount = path: {
    name = "/home/rhuang/NAS${path}";
    value = {
      device = "${homelab.ip "satsuma"}:${path}";
      fsType = "nfs4";
      options = nfsOptions;
    };
  };
in
{
  fileSystems = builtins.listToAttrs (
    map mount [
      "/hdd/data"
      "/hdd/mediaSrv"
    ]
  );
}
