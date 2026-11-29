{
  config,
  lib,
  pkgs,
  hostname,
  ...
}:
{
  imports = [
    ./gpg-unlock
    ./ksshaskpass
    ./kwallet
    ./kwin
  ];

  home = {
    file = {
      "${config.xdg.dataHome}/konsole/Default.profile".text = ''
        [Appearance]
        ColorScheme=Solarized

        [General]
        Name=Default
        Parent=FALLBACK/
      '';
    };
  };
  systemd.user = {
    tmpfiles.rules = lib.mkIf (hostname == "steamdeck") [
      # Mask broken systemd units on the Steam Deck.
      #
      # app-firewall has a dependency problem with PyQt5
      # I don't know why the other two fail.
      "L+ ${config.xdg.configHome}/systemd/user/app-defaultbrightness@autostart.service - - - - /dev/null"
      "L+ ${config.xdg.configHome}/systemd/user/app-firewall\\x2dapplet@autostart.service - - - - /dev/null"
      "L+ ${config.xdg.configHome}/systemd/user/app-ibus@autostart.service - - - - /dev/null"
    ];
  };
  # Plasma reaches graphical-session.target before it starts the Wayland compositor, so these
  # generated autostart units race kwin and dump core with
  # "Failed to create wl_display (No such file or directory)".
  # xdg-desktop-autostart.target is itself ordered after plasma-workspace.target, but the units
  # it wants are not, and WantedBy doesn't order anything, so each one needs its own drop-in.
  xdg.configFile = builtins.listToAttrs (
    map
      (unit: {
        name = "systemd/user/${unit}.d/after-plasma-workspace.conf";
        value.text = ''
          [Unit]
          After=plasma-workspace.target
        '';
      })
      [
        "app-org.kde.discover.notifier@autostart.service"
        "app-org.kde.kalendarac@autostart.service"
        "app-org.kde.kdeconnect.daemon@autostart.service"
        "app-org.kde.plasma\\x2dfallback\\x2dsession\\x2drestore@autostart.service"
      ]
  );
  # wayland.systemd.target = "plasma-wayland-session.target";
  xdg.portal = {
    config = {
      common = {
        default = [ "kde" ];
      };
      kde = {
        default = [ "kde" ];
        "org.freedesktop.impl.portal.Secret" = [ "kwallet" ];
      };
    };
    enable = true;
    extraPortals = [
      pkgs.kdePackages.xdg-desktop-portal-kde
    ];
  };
}
