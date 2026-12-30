{ ... }:
# pomelo: Rui's desktop (ASRock X870, Ryzen 7 7700X, RTX 4080), migrated from Fedora 44.
# It imports modules/nixos.nix but not modules/server.nix: the server file adds Lena, root's
# ssh keys and a subnet-router Tailscale, none of which belong on a desktop.
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos.nix

    ./system/boot.nix
    ./system/nvidia.nix
    ./system/users.nix
    ./system/networking.nix
    ./system/nfs.nix
    ./system/services.nix

    ./desktop/desktop.nix
    ./desktop/local-ai.nix
    ./desktop/peripherals.nix
    ./desktop/packages.nix
    ./desktop/thunderbird.nix
  ];

  homelab.opencode = {
    enable = true;
    desktop = true;
    kiro.enable = true;
  };

  system.stateVersion = "26.05"; # the release this machine was first installed with

  networking.hostName = "pomelo";
  time.timeZone = "America/Toronto";
  time.hardwareClockInLocalTime = true; # shared clock with the Windows install
  i18n.defaultLocale = "en_CA.UTF-8";
  services.xserver.xkb = {
    layout = "ca";
    variant = "eng";
  };
  console.useXkbConfig = true;
}
