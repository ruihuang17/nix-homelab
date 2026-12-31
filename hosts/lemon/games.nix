{
  imports = [ ./eden.nix ];

  # 4 GiB compressed swap on the 16 GiB living-room PC.
  zramSwap = {
    enable = true;
    memoryPercent = 25;
  };

  programs.steam.enable = true;

  services.displayManager.defaultSession = "plasma";
  services.displayManager.autoLogin = {
    enable = true;
    user = "rhuang";
  };

  # Start once per desktop session so exiting Steam returns to Plasma.
  systemd.user.services.steam-big-picture = {
    description = "Steam Big Picture";
    unitConfig.ConditionUser = "rhuang";
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    serviceConfig.ExecStart = "/run/current-system/sw/bin/steam -bigpicture";
  };
}
