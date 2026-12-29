{ pkgs, ... }:
{
  imports = [ ./hardware-configuration.nix ];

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

  users.users.rhuang = {
    description = "Rui Huang";
    extraGroups = [ "networkmanager" ];
    packages = [ pkgs.kdePackages.kate ];
  };
  environment.systemPackages = [ pkgs.wget ];
  programs.firefox.enable = true;
  programs.openlogi.enable = true;

  system.stateVersion = "26.05";
}
