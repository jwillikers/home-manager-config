{
  config,
  desktop,
  lib,
  pkgs,
  ...
}:
let
  name = builtins.baseNameOf (builtins.toString ./.);
  shellApplication = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = with pkgs; [
      coreutils-full
      gawk
      gnupg
      kdePackages.kwallet
    ];
    text = builtins.readFile ./${name}.sh;
  };
in
{
  home = {
    file = {
      # gpg-agent refuses a preset with "not supported" unless this is set,
      # so gpg-unlock can't seed the passphrase cache without it.
      "${config.home.homeDirectory}/.gnupg/gpg-agent.conf".text = ''
        allow-preset-passphrase
      '';
    };
    packages = [ shellApplication ];
  };

  systemd.user.services.${name} = {
    Unit = {
      Description = "Unlock the GPG key from the passphrase stored in kwallet";
      # Only order after the kwallet handoff, never pull it in.
      # pam_kwallet_init's socket works once per login, so a Wants or Requires here would
      # start it again on every restart of this unit and fail on the spent socket.
      After = [
        "graphical-session.target"
        "gpg-agent.socket"
      ]
      ++ lib.optionals (desktop == "kde") [
        "plasma-kwallet-pam.service"
        "plasma-polkit-agent.service"
      ]
      ++ lib.optionals (desktop == "hyprland") [
        "plasma-kwallet-pam.service"
      ];
      Requires = [
        "graphical-session.target"
        "gpg-agent.socket"
      ];
    };

    Service = {
      Type = "oneshot";
      # Reading from the wallet fails until kwalletd has finished opening it,
      # the same race ksshaskpass waits out before adding the SSH key.
      ExecStartPre = "${lib.getBin pkgs.coreutils}/bin/sleep 15";
      ExecStart = lib.getExe shellApplication;
      # Hold the unit active so the preset isn't repeated by anything pulling it in again.
      RemainAfterExit = true;
      Slice = "background.slice";
    };

    Install = {
      WantedBy =
        if desktop == "kde" then [ "plasma-workspace.target" ] else [ config.wayland.systemd.target ];
    };
  };
}
