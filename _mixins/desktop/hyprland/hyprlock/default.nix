{
  pkgs,
  ...
}:
{
  programs.hyprlock = {
    enable = true;
    # Hyprlock must be installed on the system, which Wayblue does.
    # Mixing /etc/pam.d/login from Fedora with PAM modules from Nix breaks things.
    # PAM unable to dlopen(/nix/store/.../lib/security/pam_fprintd.so)
    package = pkgs.runCommandLocal "empty" { } "mkdir $out";
    settings = {
      general = {
        hide_cursor = true;
        immediate_render = true;
      };
      animations = {
        enabled = true;
        bezier = [
          "easeout,0.5, 1, 0.9, 1"
          "easeoutback,0.34,1.22,0.65,1"
        ];
        animation = [
          "fade, 1, 3, easeout"
          "inputField, 1, 1, easeoutback"
        ];
      };
      # Leave the monitor empty to show widgets on every monitor.
      # Otherwise, there's no password field when the external monitor is disconnected.
      background = {
        monitor = "";
        path = "/usr/share/backgrounds/default-dark.jxl";
        blur_passes = 4;
      };
      input-field = {
        monitor = "";

        position = "0, 20%";
        halign = "center";
        valign = "bottom";

        # Hide outline and filling
        outline_thickness = 0;
        inner_color = "rgba(00000000)";
        check_color = "rgba(00000000)";
        fail_color = "rgba(00000000)";
        # The default is black, which is unreadable without the filling.
        font_color = "rgb(ffffff)";
        fade_on_empty = false;
      };
      label = {
        monitor = "";
        text = "$TIME";
        font_size = "180";

        position = "0, 0";
        halign = "center";
        valign = "center";
      };
    };
  };
}
