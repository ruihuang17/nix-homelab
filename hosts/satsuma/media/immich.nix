{ config, pkgs, ... }:
{
  services.immich = {
    enable = true;
    package = pkgs.immich;
    environment.IMMICH_LOG_LEVEL = "warn";
    mediaLocation = "/var/lib/immich";
    database.createDB = false; # Declared in postgres.nix
  };

  # /ssd/photos is added in the Immich UI as an External Library owned by
  # rhuang. A user ACL plus a default ACL gives immich read access, including
  # to files added over NFS later, without adding it to the media group.
  # ReadOnlyPaths keeps the library read-only even if permissions drift.
  systemd.services.immich-photos-acl = {
    description = "Grant Immich read-only access to the photo library";
    wantedBy = [ "multi-user.target" ];
    before = [ "immich-server.service" ];
    unitConfig.RequiresMountsFor = [ "/ssd/photos" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -eu
      ${pkgs.acl}/bin/setfacl -R -m u:immich:rX /ssd/photos
      ${pkgs.acl}/bin/setfacl -R -d -m u:immich:rX /ssd/photos
    '';
  };

  systemd.services.immich-server = {
    wants = [ "immich-photos-acl.service" ];
    after = [ "immich-photos-acl.service" ];
    unitConfig.RequiresMountsFor = [ "/ssd/photos" ];
    serviceConfig.ReadOnlyPaths = [ "/ssd/photos" ];
  };
}
