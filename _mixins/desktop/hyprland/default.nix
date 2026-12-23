{
  config,
  hostname,
  lib,
  pkgs,
  ...
}:
# todo tumbler service that runs on Wayblue.
# todo snapshotting tool.
let
  monitors = (import ./monitors.nix { }).${hostname};
in
{
  home = {
    packages = with pkgs; [
      kdePackages.dolphin
      hyprpicker
      hyprsysteminfo
      # grim
      # slurp
    ];
    pointerCursor = {
      enable = true;
      hyprcursor.enable = true;
      # todo Pick out a nicer cursor.
      # name = "dark/default";
      # package = pkgs.phinger-cursors;
      package = pkgs.bibata-cursors;
      name = "Bibata-Modern-Classic";
      size = 32;
      gtk.enable = true;
      x11.enable = true;
    };
    # Workaround issues with the Home Manager module not setting systemd.user.sessionVariables.
    # Setting them here ensures they are available in the shell.
    sessionVariables = {
      _JAVA_AWT_WM_NONREPARENTING = 1;
      # Hint for Electron apps to use Wayland:
      NIXOS_OZONE_WL = 1;
    };
  };
  imports = [
    ../kde/gpg-unlock
    ../kde/ksshaskpass
    ../kde/kwallet
    ./clipse
    ./dunst
    # ./gcr
    # ./gnome-keyring
    ./hardware
    ./hypridle
    ./hyprland-config
    ./hyprland-qt-support
    # ./hyprlock
    ./hyprpaper
    ./hyprpolkitagent
    ./kitty
    ./opentabletdriver
    ./swaylock
    # ./tumbler
    ./waybar
    ./wofi
  ];

  systemd.user = {
    sessionVariables = {
      _JAVA_AWT_WM_NONREPARENTING = "1";

      # Optional, hint Electron apps to use Wayland
      NIXOS_OZONE_WL = "1";
    };
  };

  wayland = {
    systemd.target = "hyprland-session.target";
    windowManager.hyprland = {
      enable = true;
      # todo Remove the following: https://github.com/nix-community/home-manager/pull/7507
      # importantPrefixes = [
      #   "$"
      #   "enabled"
      #   "bezier"
      #   "name"
      #   "output"
      # ];
      settings = {
        inherit (monitors) monitor workspace_rule;

        # Workaround issues with the Hyprland Home Manager module not setting systemd.user.sessionVariables
        # java_awt_wm_nonreparenting = (lib.generators.mkLuaInline "hl.env(\"_JAVA_AWT_WM_NONREPARENTING\", \"1\")");
        # Hint for Electron apps to use Wayland:
        # nixos_ozone_wl = (lib.generators.mkLuaInline "hl.env(\"NIXOS_OZONE_WL\", \"1\")");
        # electron_ozon_platform_hint = (lib.generators.mkLuaInline "hl.env(\"ELECTRON_OZONE_PLATFORM_HINT\", \"auto\")");
        env = [
          {
            _args = [
              "_JAVA_AWT_WM_NONREPARENTING"
              "1"
            ];
          }
          # Hint for Electron apps to use Wayland:
          {
            _args = [
              "NIXOS_OZONE_WL"
              "1"
            ];
          }
          {
            _args = [
              "ELECTRON_OZONE_PLATFORM_HINT"
              "auto"
            ];
          }
          # --enable-features=UseOzonePlatform --ozone-platform=wayland --enable-features=WaylandLinuxDrmSyncobj
        ];

        device = {
          name = "9610:30:Pine64_Pinebook_Pro";
          kb_layout = "us";
          kb_variant = "colemak_dh";
          kb_options = "grp:alt_shift_toggle";
        };

        config = {
          cursor = {
            # default_monitor = "DP-7";
            default_monitor = (builtins.elemAt config.wayland.windowManager.hyprland.settings.monitor 0).output;
            # builtins.elemAt (lib.strings.splitString "," (
            #   builtins.elemAt config.wayland.windowManager.hyprland.settings.monitor 0
            # )) 0;
          };
          input = {
            touchpad = {
              tap_to_click = true;
            };
          };
          misc = {
            # Let Hyprland wake the screens on input itself instead of relying on hypridle's on-resume.
            # When an application releases an idle inhibitor while the screens are off, hypridle recreates its
            # idle notifications, losing the pending resume event, and the screens stay off.
            key_press_enables_dpms = true;
            mouse_move_enables_dpms = true;
            vrr = 3;
          };
          render = {
            direct_scanout = 2;
            # new_render_scheduling = true;
          };
        };

        on = {
          _args = [
            "hyprland.start"
            (lib.generators.mkLuaInline "function()\n  hl.exec_cmd(\"${lib.getExe pkgs.sway-audio-idle-inhibit}\")\n  hl.exec_cmd(\"${lib.getBin pkgs.glib}/bin/gsettings set org.gnome.desktop.interface color-scheme prefer-dark\")\nend")
          ];
        };

        window_rule = [
          # todo Use a variable to set the monitor
          # todo idleinhibit
          {
            match = {
              class = "^(org.kdeconnect.daemon)$";
              # title = "^(Enter name of file to save to…)(.*)$";
            };
            size = "{\"monitor_w\", \"monitor_h\"}";
            float = true;
            no_focus = true;
            no_blur = true;
            no_anim = true;
            no_shadow = true;
            border_size = 0;
            # border = false;
            suppress_event = "fullscreen";
            # plugin = "hyprbars:nobar";
          }

          # "size 100% 100%, ${kdeconnect-pointer}"
          # "float, ${kdeconnect-pointer}"
          # "nofocus, ${kdeconnect-pointer}"
          # "noblur, ${kdeconnect-pointer}"
          # "noanim, ${kdeconnect-pointer}"
          # "noshadow, ${kdeconnect-pointer}"
          # "noborder, ${kdeconnect-pointer}"
          # "plugin:hyprbars:nobar, ${kdeconnect-pointer}"
          # "suppressevent fullscreen, ${kdeconnect-pointer}"

          {
            match = {
              class = "^(firefox)$";
              title = "^(Picture-in-Picture)$";
            };
            size = "{\"monitor_w\", \"monitor_h\"}";
            float = true;
            pin = true;
          }
        ];
        # xwayland = {
        #   force_zero_scaling = true;
        # };
      };
      # System is Hyprland variant of Wayblue, so the system manages the Hyprland session.
      systemd = {
        enableXdgAutostart = true;
        variables = [ "--all" ];
        extraCommands = [
          # Hyprland gives the processes it launches a token for the workspace that was active at launch,
          # and a process's first window opens on that workspace.
          # Exporting the whole environment hands the token for the workspace active at login to every
          # service started by systemd or D-Bus afterwards.
          # Without this, the first window of such a service, like the file chooser portal, opens on that
          # workspace instead of the current one.
          "systemctl --user unset-environment HL_INITIAL_WORKSPACE_TOKEN"
          # The defaults
          "systemctl --user stop hyprland-session.target"
          "systemctl --user start hyprland-session.target"
        ];
      };
      xwayland.enable = true;
    };
  };
  # https://github.com/hyprwm/hyprland-wiki/issues/409
  # https://github.com/nix-community/home-manager/pull/4707
  xdg.portal = {
    config = {
      common = {
        default = [
          "hyprland"
          "gtk"
        ];
      };
    };
    configPackages = [ config.wayland.windowManager.hyprland.package ];
    # enable = lib.mkForce false;
    enable = true;
    extraPortals = [
      pkgs.xdg-desktop-portal
      pkgs.xdg-desktop-portal-gtk
      pkgs.xdg-desktop-portal-hyprland
    ];
    xdgOpenUsePortal = true;
  };
}
