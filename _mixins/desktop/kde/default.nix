{
  config,
  lib,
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
  xdg.configFile =
    builtins.listToAttrs (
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
    )
    # Plasma comes from the system on KDE hosts, so the system's portals must be the ones in use.
    # Don't enable xdg.portal here: it installs Nix's xdg-desktop-portal and xdg-desktop-portal-kde,
    # whose desktop file in ~/.nix-profile/share/applications shadows the system one.
    # KWin only offers zkde_screencast_unstable_v1 to a client whose executable matches the Exec of
    # the desktop file granting it, so the system portal is refused and screen sharing fails with
    # "screen sharing is not available on this system".
    # Write the portal preferences directly instead.
    //
      lib.mapAttrs'
        (file: preferred: {
          name = "xdg-desktop-portal/${file}";
          value.text = lib.generators.toINI { } { inherit preferred; };
        })
        {
          "portals.conf" = {
            default = "kde";
            "org.freedesktop.impl.portal.Secret" = "kwallet";
          };
          "kde-portals.conf" = {
            default = "kde";
            "org.freedesktop.impl.portal.Secret" = "kwallet";
          };
        };
  # wayland.systemd.target = "plasma-wayland-session.target";
}
