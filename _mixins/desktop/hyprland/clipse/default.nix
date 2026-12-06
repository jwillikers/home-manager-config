{
  lib,
  pkgs,
  ...
}:
let
  # On Wayland, `clipse -listen` spawns these two detached watchers and exits,
  # while `clipse -listen-shell` only prints a hint and exits.
  # Run the watchers in the foreground and exit when either one dies, so systemd restarts both.
  clipse-listener = pkgs.writeShellApplication {
    name = "clipse-listener";
    runtimeInputs = [
      pkgs.clipse
      pkgs.wl-clipboard
    ];
    text = ''
      wl-paste --type image/png --watch clipse --wl-store &
      wl-paste --type text --watch clipse --wl-store &
      wait -n
      exit 1
    '';
  };
in
{
  services.clipse = {
    enable = true;
    systemdTarget = "hyprland-session.target";
  };
  # The upstream unit is a oneshot that runs `clipse -listen`, which forks a
  # background listener and exits.
  # When the compositor restarts, the listener dies with the old Wayland socket
  # and systemd never notices, leaving the unit "active (exited)" with nothing
  # recording history.
  # Run the listener in the foreground so systemd can supervise and restart it.
  systemd.user.services.clipse = {
    Unit = {
      After = [ "hyprland-session.target" ];
      PartOf = [ "hyprland-session.target" ];
    };
    Service = {
      Type = lib.mkForce "simple";
      RemainAfterExit = lib.mkForce false;
      ExecStart = lib.mkForce (lib.getExe clipse-listener);
      Restart = "always";
      RestartSec = 2;
    };
  };
  wayland.windowManager.hyprland.settings = {
    # exec-once = [
    #   "${lib.getExe pkgs.clipse} -listen"
    # ];
    window_rule = [
      {
        match = {
          class = "^(clipse)$";
        };
        float = true;
        # size = "{\"monitor_w\", \"monitor_h\"}";
        size = "{\"(monitor_w*0.6)\", \"(monitor_h*0.6)\"}";
        # size = "{622, 652}";
      }
    ];
    # "float, class:(clipse)" # ensure you have a floating window class set if you want this behavior
    # "size 622 652, class:(clipse)" # set the size of the window as necessary
    bind = [
      {
        _args = [
          "SUPER + I"
          (lib.generators.mkLuaInline "hl.dsp.exec_cmd(\"${lib.getExe pkgs.kitty} --class clipse -e clipse\")")
        ];
      }
    ];
  };
}
