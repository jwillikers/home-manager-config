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
    # Requires signing in to GOG with comet-login or in Heroic.
    text = ''
      auth_config="$HOME/.config/heroic/gog_store/auth.json"
      if [ ! -e "$auth_config" ]; then
        echo "No GOG tokens found. Run comet-login to log in to GOG." >&2
        exit 1
      fi
      # gogdl refreshes the tokens if they have expired.
      # It prints the tokens, which must be kept out of the journal, and prints null when the refresh fails.
      # Run comet regardless, since it can still record achievements while offline.
      if ! gogdl --auth-config-path "$auth_config" auth | jq --exit-status 'type == "object" and has("access_token")' >/dev/null; then
        echo "Failed to refresh the GOG tokens. If this persists while online, run comet-login to log in to GOG again." >&2
      fi
      username=$(<${config.sops.secrets."${hostname}/gog-username".path})
      if [ -n "''${NOTIFY_SOCKET+x}" ]; then
        systemd-notify --ready --status="Running comet with Heroic integration"
      fi
      comet --from-heroic --username "$username"
    '';
  };
  comet-login = pkgs.writeShellApplication {
    # Log in to GOG in a web browser and save the tokens where comet looks for Heroic's.
    name = "comet-login";
    runtimeInputs = with pkgs; [
      coreutils
      gogdl
      jq
      procps
      systemdMinimal
      util-linux
    ];
    text = ''
      auth_config="$HOME/.config/heroic/gog_store/auth.json"
      # The client ID and redirect must match the ones gogdl uses to exchange the code for tokens.
      login_url="https://auth.gog.com/auth?client_id=46899977096215655&redirect_uri=https%3A%2F%2Fembed.gog.com%2Fon_login_success%3Forigin%3Dclient&response_type=code&layout=galaxy"

      echo "Log in to GOG in the web browser. If it doesn't open, go to this address:"
      echo "$login_url"
      # Use the host's xdg-open so that the default browser is respected.
      if command -v xdg-open >/dev/null; then
        # Detach it, since xdg-open doesn't return until the browser exits when it has to start the browser itself.
        # The PID is also the ID of the new session, which identifies a browser started here.
        setsid xdg-open "$login_url" </dev/null >/dev/null 2>&1 &
        browser_session=$!
      fi
      echo "After logging in, copy the address of the blank page, which contains the code."
      read -r -p "Address or code: " code
      # Accept either the whole address or only the code.
      code="''${code##*[?&]code=}"
      code="''${code%%[&#]*}"
      if [[ ! "$code" =~ ^[A-Za-z0-9._~-]+$ ]]; then
        echo "That doesn't contain a valid code." >&2
        exit 1
      fi

      # Keep the tokens private.
      umask 077
      mkdir --parents "$(dirname "$auth_config")"
      # gogdl prints the tokens, which must be kept off the screen, and leaves any existing tokens alone when the login fails.
      if ! gogdl --auth-config-path "$auth_config" auth --code "$code" | jq --exit-status 'type == "object" and has("access_token")' >/dev/null; then
        echo "Failed to log in to GOG. The code expires quickly, so try again with a new one." >&2
        exit 1
      fi
      chmod 600 "$auth_config"
      echo "Logged in to GOG."

      # Close Firefox only if it was started here.
      # When it was already running, the login page opened in that instance, which isn't part of the session.
      if [ -n "''${browser_session:-}" ]; then
        pkill --oldest --session "$browser_session" '^firefox' || true
      fi

      # Clear the start limit, which the service reaches when there are no tokens.
      systemctl --user reset-failed comet.service 2>/dev/null || true
      systemctl --user restart comet.service
      echo "Restarted comet."
    '';
  };
in
lib.mkIf (lib.elem hostname installOn) {
  home.packages = with pkgs; [
    comet-gog
    comet-login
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
        # Give up after repeated failures, such as when there are no GOG tokens, instead of restarting forever.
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
