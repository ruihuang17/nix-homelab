{ pkgs, ... }:
let
  hud = pkgs.writeText "eden-MangoHud.conf" ''
    no_display=1
    toggle_hud=Shift_R+F12
    position=top-left
    font_size=24
    font_scale=1.25
    text_outline=1
    background_alpha=0.4
    height=180
    fps=1
    frame_timing=1
    engine_version=1
    cpu_temp=1
    gpu_temp=1
    vram=1
    ram=1
  '';

  # Share the launcher between Plasma, the shell and Steam. Keep Vulkan
  # discovery local to Eden, even when started outside a login session.
  launcher = pkgs.writeShellScriptBin "eden" ''
    export QT_QPA_PLATFORM=xcb QT_LINUX_ACCESSIBILITY_ALWAYS_ON=1 QT_ACCESSIBILITY=1
    export MANGOHUD=1 MANGOHUD_CONFIGFILE=${hud}
    export XDG_DATA_DIRS="/run/opengl-driver/share:${pkgs.mangohud}/share:''${XDG_DATA_DIRS:-/run/current-system/sw/share}"
    export SDL_GAMECONTROLLERCONFIG='03000000c82d00000631000014010000,8BitDo Ultimate 2C Wireless (dongle),a:b0,b:b1,back:b10,guide:b12,start:b11,leftshoulder:b6,rightshoulder:b7,leftstick:b13,rightstick:b14,leftx:a0,lefty:a1,lefttrigger:a2,righttrigger:a5,dpleft:h0.8,dpright:h0.2,dpup:h0.1,dpdown:h0.4,paddle1:b2,paddle2:b5,misc1:b26'
    exec ${pkgs.eden}/bin/eden -f "$@"
  '';

  eden = pkgs.symlinkJoin {
    name = "eden-living-room";
    paths = [
      launcher
      pkgs.eden
    ];
    postBuild = ''
      desktop=share/applications/dev.eden_emu.eden.desktop
      rm "$out/$desktop"
      substitute ${pkgs.eden}/"$desktop" "$out/$desktop" \
        --replace-fail 'Exec=eden' "Exec=$out/bin/eden"
    '';
  };
  python = pkgs.python3.withPackages (ps: [ ps.vdf ]);
in
{
  environment.systemPackages = [ eden ];

  # xpad polls the receiver only while an input client holds the node open.
  systemd.user.services."8bitdo-keepalive" = {
    description = "Keep the 8BitDo Ultimate 2C receiver connected";
    unitConfig.ConditionUser = "rhuang";
    wantedBy = [ "default.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.python3}/bin/python3 ${./keepalive.py}";
      Restart = "always";
      RestartSec = 2;
    };
  };

  # Steam owns shortcuts.vdf while running. A failed merge must not block login.
  systemd.user.services.eden-shortcuts = {
    description = "Merge local Eden games into Steam shortcuts";
    unitConfig.ConditionUser = "rhuang";
    wantedBy = [ "steam-big-picture.service" ];
    before = [ "steam-big-picture.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${python}/bin/python3 ${./shortcuts.py}";
    };
  };
}
