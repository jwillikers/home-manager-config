{
  hostname,
  lib,
  pkgs,
  ...
}:
let
  installOn = [
    "precision5350"
  ];
  desktopEntry = "com.anthropic.Claude.desktop";
in
lib.mkIf (lib.elem hostname installOn) {
  home.packages = [
    # Chromium only picks a password store on desktops it recognizes, and Hyprland isn't one.
    # Without one, Electron's safeStorage falls back to plain text and the sign-in doesn't persist.
    # Use KWallet, which already runs in the session.
    (pkgs.claude-desktop.override { commandLineArgs = "--password-store=kwallet6"; })
  ];

  # Claude Desktop registers itself for claude:// links on launch by rewriting mimeapps.list,
  # which Home Manager owns. Declaring it here means the app finds itself already the default
  # and leaves the file alone.
  xdg.mimeApps = {
    associations.added."x-scheme-handler/claude" = [ desktopEntry ];
    defaultApplications."x-scheme-handler/claude" = [ desktopEntry ];
  };
}
