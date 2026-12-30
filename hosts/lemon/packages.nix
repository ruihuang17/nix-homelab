{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    kitty
    wget
  ];

  users.users.rhuang.packages = [ pkgs.kdePackages.kate ];

  programs.firefox.enable = true;
  programs.openlogi.enable = true;
}
