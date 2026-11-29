{
  config,
  lib,
  pkgs,
  ...
}:
{
  # Rule for Stretchly breaks timer.
  #
  # KWin and the Window Rules module rewrite kwinrulesrc in place, so it can't be a symlink
  # into the store. Copying it only when the source changed left any rewrite sitting there
  # indefinitely: a hand-edited wmclass stopped matching the break window, breaks lost
  # always-on-top, and nothing ever put the declared rule back. Reconcile on every activation
  # instead, so the committed rule is what actually ends up in the session.
  #
  # Keep kwinrulesrc in the exact form KWin writes back, currently Order= in [General] rather
  # than the older count= and rules= pair. KWin rewrites that section the moment it reloads,
  # so storing the older form makes every activation differ, reinstall, and reload again.
  home = {
    activation.kwinrules = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      # We don't want the cmp command to cause the script to fail.
      set +e
      cmp --silent \
        "${./kwinrulesrc}" \
        "${config.xdg.configHome}/kwinrulesrc"
      exit_status=$?
      set -e
      if [ $exit_status -ne 0 ]; then
        run ${lib.getBin pkgs.coreutils}/bin/install -D --mode=0600 \
          "${./kwinrulesrc}" \
          "${config.xdg.configHome}/kwinrulesrc"
        # KWin isn't running during a switch outside a graphical session,
        # so don't fail the activation when it can't be told to reload.
        run ${lib.getBin pkgs.kdePackages.qttools}/bin/qdbus org.kde.KWin /KWin reconfigure || true
      fi
    '';
  };
}
