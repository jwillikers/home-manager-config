{
  inputs,
}:
{
  efficient-compression-tool = _final: prev: {
    efficient-compression-tool = prev.efficient-compression-tool.overrideAttrs (_prevAttrs: {
      patches = [
        # from https://github.com/fhanau/Efficient-Compression-Tool/issues/145
        ./ect-gcc-15-O3-fix.patch
      ];
    });
  };
  with_pngout = _final: prev: {
    image_optim = prev.image_optim.override { withPngout = true; };
    pdfsizeopt = prev.pdfsizeopt.override { withPngout = true; };
    minuimus = prev.minuimus.override { withPngout = true; };
  };
  gcr = _final: prev: {
    gcr = prev.gcr.overrideAttrs (prevAttrs: {
      mesonFlags = prevAttrs.mesonFlags ++ [ "-Dssh_agent=true" ];
    });
  };
  heroic = _final: prev: {
    heroic = prev.heroic.override {
      extraPkgs = pkgs: [
        pkgs.gamescope
        pkgs.gamemode
      ];
    };
  };
  # On a non-NixOS host with targets.genericLinux.gpu.nvidia, the Vulkan loader finds both the Nix
  # NVIDIA driver in /run/opengl-driver and the host's in /usr/share/vulkan/icd.d.
  # Loading the host's libGLX_nvidia into a Nix process segfaults, which crashes Picard when
  # QtMultimedia's FFmpeg backend probes Vulkan hardware decoding.
  # Skip the host's NVIDIA driver; the Nix one still provides NVIDIA Vulkan.
  picard = _final: prev: {
    picard = prev.picard.overrideAttrs (prevAttrs: {
      makeWrapperArgs = (prevAttrs.makeWrapperArgs or [ ]) ++ [
        "--set-default"
        "VK_LOADER_DRIVERS_DISABLE"
        "nvidia_icd.x86_64.json"
      ];
    });
  };
  # Update to the latest version of Stretchly.
  # https://github.com/NixOS/nixpkgs/pull/474659
  stretchly = _final: prev: {
    stretchly = prev.stretchly.overrideAttrs (_prevAttrs: rec {
      version = "1.22.1";
      src = prev.fetchurl {
        url = "https://github.com/hovancik/stretchly/releases/download/v${version}/stretchly-${version}.tar.xz";
        hash = "sha256-Q5Z6os50E5D5aqBK/k5GBlgo3i1HmpOl3atrhvvPGnI=";
      };
    });
  };
  packages = _final: prev: {
    # opentabletdriver-plugins = prev.lib.recurseIntoAttrs (prev.callPackage ./opentabletdriver-plugins { });
    claude-desktop = prev.callPackage ./claude-desktop/package.nix { };
    systemd-bedtime-timer = prev.callPackage ./systemd-bedtime-timer/package.nix { };
    bedtime-pk = prev.callPackage ./bedtime-pk/package.nix { };
    stretchly-hyprland = prev.callPackage ./stretchly-hyprland/package.nix { };
    stretchly-inhibit = prev.callPackage ./stretchly-inhibit/package.nix { };
    input-idle-monitor = prev.callPackage ./input-idle-monitor/package.nix { };
  };

  # When applied, the unstable nixpkgs set (declared in the flake inputs) will
  # be accessible through 'pkgs.unstable'
  unstablePackages = final: _prev: {
    unstable = import inputs.nixpkgs-unstable {
      inherit (final.stdenv.hostPlatform) system;
      config.allowUnfree = true;
      # overlays = [
      #   # Apply the same rofi-unwrapped modification to unstable packages
      #   (_final: _prev: {
      #     rofi-unwrapped = _prev.rofi-unwrapped.overrideAttrs (oldAttrs: {
      #       postInstall = (oldAttrs.postInstall or "") + ''
      #         rm -f $out/share/applications/rofi.desktop
      #         rm -f $out/share/applications/rofi-theme-selector.desktop
      #       '';
      #     });
      #   })
      # ];
    };
  };

  # Workaround:
  # https://github.com/NixOS/nixpkgs/issues/584492
  vscode = _final: prev: {
    vscode = prev.unstable.vscode;
  };
}
