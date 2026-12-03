{
  hostname,
  lib,
  ...
}:
let
  # Firefox is a system Flatpak on the Steam Deck and part of the base image everywhere else.
  useFlatpak = hostname == "steamdeck";
  # Launch the Flatpak through Flatpak.
  # --file-forwarding lets the sandbox open local files passed on the command line.
  flatpakRun = "/usr/bin/flatpak run --branch=stable --arch=x86_64 --command=firefox";
  firefoxExec = "${flatpakRun} --file-forwarding org.mozilla.firefox";
  # The Flatpak and Fedora's package both use this desktop file ID.
  desktopEntry = "org.mozilla.firefox.desktop";
  # Claude Desktop's own entry inside the distrobox, then the launcher distrobox-export created on the host
  claudeDesktopEntries = [
    "com.anthropic.Claude.desktop"
    "claude-com.anthropic.Claude.desktop"
  ];
in
# Web browser
{
  # SteamOS ships /usr/share/applications/org.mozilla.firefox.desktop, an "Install Firefox" stub
  # whose Exec only opens appstream://org.mozilla.firefox in Discover.
  # It shares the desktop file ID of the Flatpak's own entry in /var/lib/flatpak/exports/share,
  # and /usr/share comes first in XDG_DATA_DIRS, so the stub shadows the real entry and
  # launching Firefox just opens its store page instead of the browser.
  # $XDG_DATA_HOME is searched before every XDG_DATA_DIRS entry, so writing the same file ID
  # here shadows the stub in turn and restores a working launcher.
  xdg.desktopEntries."org.mozilla.firefox" = lib.mkIf useFlatpak {
    name = "Firefox";
    genericName = "Web Browser";
    exec = "${firefoxExec} @@u %u @@";
    icon = "org.mozilla.firefox";
    terminal = false;
    type = "Application";
    categories = [
      "Network"
      "WebBrowser"
    ];
    mimeType = [
      "application/xhtml+xml"
      "application/xml"
      "text/html"
      "text/xml"
      "x-scheme-handler/http"
      "x-scheme-handler/https"
    ];
    startupNotify = true;
    settings = {
      StartupWMClass = "firefox";
      X-MultipleArgs = "false";
    };
    actions = {
      new-window = {
        name = "New Window";
        exec = "${firefoxExec} --new-window @@u %u @@";
      };
      new-private-window = {
        name = "New Private Window";
        exec = "${firefoxExec} --private-window @@u %u @@";
      };
      open-profile-manager = {
        name = "Open Profile Manager";
        exec = "${flatpakRun} org.mozilla.firefox --ProfileManager";
      };
    };
  };

  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      # Leave application/pdf alone so the system PDF viewer keeps handling documents.
      "application/xhtml+xml" = [ desktopEntry ];
      "application/xml" = [ desktopEntry ];
      "text/html" = [ desktopEntry ];
      "text/xml" = [ desktopEntry ];
      "x-scheme-handler/http" = [ desktopEntry ];
      "x-scheme-handler/https" = [ desktopEntry ];
      # Preserve the handlers that were already registered outside Home Manager.
      "x-scheme-handler/claude-cli" = [ "claude-code-url-handler.desktop" ];
      "x-scheme-handler/heroic" = [ "com.heroicgameslauncher.hgl.desktop" ];
      # Claude Desktop (in the 'claude' distrobox) registers this itself on launch,
      # clobbering this file. Declaring it means the app finds itself already the
      # default and leaves the file alone.
      # The app checks with the container's xdg-mime, which only looks at the first entry, so list its own ID first.
      # That ID only exists inside the container, so the host skips it for the launcher that distrobox-export created.
      "x-scheme-handler/claude" = claudeDesktopEntries;
    };
    associations.added = {
      "x-scheme-handler/claude-cli" = [ "claude-code-url-handler.desktop" ];
      "x-scheme-handler/claude" = claudeDesktopEntries;
    };
  };

  # $BROWSER takes a command, not a desktop file ID.
  home.sessionVariables.BROWSER = lib.mkDefault (
    if useFlatpak then "${flatpakRun} org.mozilla.firefox" else "/usr/bin/firefox"
  );
}
