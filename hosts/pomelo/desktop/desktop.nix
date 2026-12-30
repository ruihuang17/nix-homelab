{ lib, pkgs, ... }:
let
  yubikeyBioSettings = {
    cue = lib.mkForce true;
    origin = lib.mkForce "pam://pomelo";
    pinverification = 0;
    userverification = 1;
  };
in
{
  services.desktopManager.plasma6.enable = true;
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };
  services.displayManager.defaultSession = "plasma";

  # Use Plasma's explicit Security Key option so only one PAM worker uses the key.
  security.pam.services.kde-u2f = {
    unixAuth = false;
    u2f.enable = true;
    rules.auth.u2f.settings = yubikeyBioSettings // {
      authfile = lib.mkForce ".config/Yubico/plasma-unlock";
    };
  };
  security.pam.services.polkit-1 = {
    u2f.enable = true;
    u2f.control = "sufficient";
    rules.auth.u2f.settings = yubikeyBioSettings // {
      authfile = lib.mkForce "/etc/polkit-1/yubikey-bio";
      authpending_file = "";
    };
  };

  # Polkit reads a root-owned mapping and only needs access to the YubiKey.
  systemd.services."polkit-agent-helper@".serviceConfig = {
    ProtectHome = lib.mkForce true;
    DeviceAllow = lib.mkForce [
      "/dev/urandom r"
      "/dev/input/by-id/usb-Yubico_YubiKey_FIDO-fido rw"
    ];
  };

  environment.etc."xdg/kscreenlockerrc".text = ''
    [Authenticators]
    Universal2Factor=true
  '';
  environment.systemPackages = [ pkgs.pam_u2f ];

  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5 = {
      waylandFrontend = true;
      addons = with pkgs; [
        qt6Packages.fcitx5-chinese-addons
        fcitx5-gtk
        kdePackages.fcitx5-configtool
      ];
    };
  };

  fonts.packages = with pkgs; [
    noto-fonts
    noto-fonts-cjk-sans
    noto-fonts-cjk-serif
    noto-fonts-color-emoji
    nerd-fonts.jetbrains-mono
  ];

  environment.sessionVariables.NIXOS_OZONE_WL = "1";
}
