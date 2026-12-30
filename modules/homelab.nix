# Data shared by every host: addresses, users and keys, the storage GID, the
# domain and the dotfiles map. The ssh aliases live in dots/ssh/config, which
# is one of the dotfiles.
#
# This is a plain attrset, not a NixOS module. Import it as
# `let homelab = import ../modules/homelab.nix; in` and read the values you need.
# Nothing here defines options, so a host only gets what it asks for.
let
  # LAN host table. `address` is what other hosts dial; dots/ssh/config holds
  # the matching ssh aliases.
  hosts = {
    homeassistant.address = "10.0.10.74";
    lemon.address = "10.0.10.44";
    lime.address = "10.0.10.73";
    bergamot = {
      # The OVH VPS. networking.hostName stays "mail" (reverse DNS requires it);
      # this is only the repo/flake name. Reached over Tailscale: the VPS only
      # accepts ssh on tailscale0.
      address = "100.91.236.114";
    };
    orange.address = "10.0.10.23";
    pomelo.address = "10.0.10.40";
    satsuma = {
      address = "10.0.10.72";
      # Desktops reach satsuma's kiro-gateway over Tailscale (modules/opencode).
      tailscale = "100.72.25.50";
    };
    tangerine.address = "10.0.10.41";
  };
in
{
  inherit hosts;
  # `homelab.ip "lime"` -> "10.0.10.73"
  ip = name: hosts.${name}.address;
  # `homelab.tag "lime"` -> "lime:<port>" for a scrape target
  endpoint = name: port: "${hosts.${name}.address}:${toString port}";

  lanCidr = "10.0.10.0/24";
  lanGateway = "10.0.10.1";
  domain = "estrogenuinely.ca";

  # uid + ssh key per person account. Hosts decide which of them to create:
  # satsuma and mail get both, pomelo only rhuang, lime manages rhuang itself.
  users = {
    rhuang = {
      uid = 1000;
      keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAq4XsRorOLo7URBB1krIzhJi/ODqjUtD345D/DUrEkH"
      ];
    };
    lena = {
      uid = 1001;
      keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICw7CHZkiNoG7StuF3NBnCHRWvsujJdX4ZTDIhz6YonH"
      ];
    };
  };

  # GID that crosses NFS: satsuma exports media with group `media`, and the
  # clients must use the same number. See docs/NFS.md.
  storageGid = 3000;

  # Dotfiles linked into every user's home. Keys are paths relative to $HOME.
  dotfiles = {
    ".config/starship.toml" = ../dots/starship/starship.toml;
    ".config/kitty/kitty.conf" = ../dots/kitty/kitty.conf;
    ".config/kitty/catppuccin-mocha.conf" = ../dots/kitty/catppuccin-mocha.conf;
    ".vimrc" = ../dots/vim/vimrc;
    # LazyVim, linked file by file: ~/.config/nvim stays a real directory
    # because lazy.nvim writes lazy-lock.json and lazyvim.json into it.
    ".config/nvim/init.lua" = ../dots/nvim/init.lua;
    ".config/nvim/lua/config/autocmds.lua" = ../dots/nvim/lua/config/autocmds.lua;
    ".config/nvim/lua/config/keymaps.lua" = ../dots/nvim/lua/config/keymaps.lua;
    ".config/nvim/lua/config/lazy.lua" = ../dots/nvim/lua/config/lazy.lua;
    ".config/nvim/lua/config/options.lua" = ../dots/nvim/lua/config/options.lua;
    ".config/nvim/lua/plugins/core.lua" = ../dots/nvim/lua/plugins/core.lua;
    ".ssh/config" = ../dots/ssh/config;
  };

  # Thunderbird profile files, used only by hosts that import a thunderbird.nix
  # (pomelo, tangerine). Not in `dotfiles`: the profile directory differs per
  # OS, and profiles.ini must be a writable copy rather than a link.
  thunderbird = {
    userJs = ../dots/thunderbird/user.js;
    profilesIni = ../dots/thunderbird/profiles.ini;
  };
}
