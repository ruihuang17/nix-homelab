{ pkgs, inputs, ... }:
{
  programs.steam.enable = true;
  programs.appimage = {
    enable = true;
    binfmt = true; # CurseForge AppImage in ~/bin
  };
  programs.obs-studio = {
    enable = true;
    enableVirtualCamera = true;
  };
  programs.firefox.enable = true;

  environment.systemPackages = with pkgs; [
    # Gaming
    prismlauncher
    mangohud

    # Creative
    inputs.nixpkgs-prusa.legacyPackages.${pkgs.stdenv.hostPlatform.system}.prusa-slicer
    darktable
    alsa-scarlett-gui
    scarlett2 # CLI and 4th-gen firmware files
    guvcview

    # Browsers
    google-chrome

    # Terminal
    kitty

    # Communication
    thunderbird
    element-desktop
    vesktop
    wechat
    nextcloud-client
    spotify
    cider-2
    vlc

    # Security
    bitwarden-desktop
    rbw
    pinentry-qt # rbw is configured with `pinentry = "pinentry"`
    yubioath-flutter

    # Development
    vscode
    sublime4
    opencode
    gh
    git
    btop
    fastfetch
    nmap
    tcpdump
    proxychains-ng
    ethtool
    claude-code
    appimage-run
    chatgpt
    codex
    opencode-desktop

    # Documents
    libreoffice-qt
    typst
    obsidian

    # Utility
    kdePackages.kcalc
  ];
}
