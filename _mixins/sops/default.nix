{
  inputs,
  config,
  hostname,
  lib,
  username,
  ...
}:
let
  sopsFolder = builtins.toString inputs.nix-secrets;
  # Only the Precision 5350 has an Immich API key.
  hasImmichKey = hostname == "precision5350";
in
{
  imports = [
    inputs.sops-nix.homeManagerModules.sops
  ];

  sops = {
    defaultSopsFile = "${sopsFolder}/users/${username}.yaml";
    age.keyFile = "${config.xdg.configHome}/sops/age/keys.txt";
    secrets = {
      "${hostname}/nextcloud-ludusavi" = {
        # path = "%r/sops-secrets/nextcloud-ludusavi.txt";
      };
      "${hostname}/gog-username" = { };
    }
    // lib.optionalAttrs hasImmichKey {
      "${hostname}/immich-api-key" = { };
    };
    # Credentials for the Immich CLI, in place of running `immich login`.
    templates = lib.optionalAttrs hasImmichKey {
      "immich-auth.yml" = {
        # Include the /api suffix, otherwise the CLI tries to rewrite this file with the URL it discovers.
        content = ''
          url: https://immich.jwillikers.io/api
          key: ${config.sops.placeholder."${hostname}/immich-api-key"}
        '';
        path = "${config.xdg.configHome}/immich/auth.yml";
      };
    };
  };
  # Stay active after decrypting the secrets.
  # Otherwise, every restart of a unit that requires sops-nix runs it again and can hit the start limit.
  # The sops-nix activation script restarts the unit, so secrets are still decrypted again on each switch.
  systemd.user.services.sops-nix.Service.RemainAfterExit = true;
}
