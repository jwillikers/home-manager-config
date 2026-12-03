{
  config,
  hostname,
  lib,
  pkgs,
  ...
}:
let
  installOn = [
    "precision5350"
    "steamdeck"
    "x1-yoga"
  ];
  comet-service-script = pkgs.writeShellApplication {
    # Simple script to refresh Heroic's GOG tokens, obtain the GOG username from the secrets file, and run comet.
    name = "comet.sh";
    runtimeInputs = with pkgs; [
      comet-gog
      gogdl
      jq
      systemdMinimal
    ];
    # Requires signing in to GOG in Heroic.
    text = ''
      auth_config="$HOME/.config/heroic/gog_store/auth.json"
      if [ ! -e "$auth_config" ]; then
        echo "No GOG tokens found. Log in to GOG in Heroic." >&2
        exit 1
      fi
      # gogdl refreshes the tokens if they have expired.
      # It prints the tokens, which must be kept out of the journal, and prints null when the refresh fails.
      # Run comet regardless, since it can still record achievements while offline.
      if ! gogdl --auth-config-path "$auth_config" auth | jq --exit-status 'type == "object" and has("access_token")' >/dev/null; then
        echo "Failed to refresh the GOG tokens. If this persists while online, log in to GOG in Heroic again." >&2
      fi
      username=$(<${config.sops.secrets."${hostname}/gog-username".path})
      if [ -n "''${NOTIFY_SOCKET+x}" ]; then
        systemd-notify --ready --status="Running comet with Heroic integration"
      fi
      comet --from-heroic --username "$username"
    '';
  };
in
lib.mkIf (lib.elem hostname installOn) {
  home.packages = with pkgs; [
    comet-gog
    comet-service-script
  ];

  systemd.user.services = {
    "comet" = {
      Unit = {
        Description = "Run Comet GOG integration service";
        After = [
          "default.target"
          "sops-nix.service"
        ];
        Requires = [ "sops-nix.service" ];
        # Give up after repeated failures, such as when Heroic has no GOG tokens, instead of restarting forever.
        StartLimitIntervalSec = "5min";
        StartLimitBurst = 5;
      };

      Service = {
        Type = "notify";
        ExecStart = "${comet-service-script}/bin/comet.sh";
        Restart = "on-failure";
        RestartSec = "30s";
        NotifyAccess = "all";
        Slice = "background.slice";
      };

      Install = {
        WantedBy = [ "default.target" ];
      };
    };
  };
}
