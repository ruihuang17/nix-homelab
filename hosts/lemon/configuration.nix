{
  imports = [
    ./hardware-configuration.nix
    ./games.nix
    ./nfs.nix
    ./packages.nix
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  networking.hostName = "lemon";
  networking.networkmanager.enable = true;
  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  services.xserver.enable = true;
  services.xserver.xkb.layout = "us";
  services.displayManager.sddm.enable = true;
  services.desktopManager.plasma6.enable = true;
  services.printing.enable = true;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # GID 3000 matches satsuma's `storage` group (see docs/NFS.md): NFS maps
  # numerically, so rhuang needs group 3000 to read the NAS game library.
  users.groups.storage.gid = 3000;

  users.users.rhuang = {
    description = "Rui Huang";
    extraGroups = [ "networkmanager" "storage" ];
  };

  system.stateVersion = "26.05";
}
