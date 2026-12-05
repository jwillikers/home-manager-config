{
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  autoPatchelfHook,
  cairo,
  # Extra flags for Electron, e.g. --password-store=kwallet6.
  commandLineArgs ? "",
  cups,
  dbus,
  dpkg,
  expat,
  fetchurl,
  glib,
  gtk3,
  lib,
  libcap_ng,
  libdrm,
  libgbm,
  libglvnd,
  libnotify,
  libpulseaudio,
  libseccomp,
  libsecret,
  libuuid,
  libx11,
  libxcb,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxkbfile,
  libxrandr,
  libxshmfence,
  libxtst,
  makeWrapper,
  nspr,
  nss,
  pango,
  pipewire,
  stdenv,
  systemdLibs,
  vulkan-loader,
  wayland,
  wrapGAppsHook3,
  xdg-utils,
}:

# Anthropic's official Debian package, repackaged.
# Running it with the Nix-provided Mesa keeps it in step with Hyprland and the other Nix GUI apps.
# A distrobox with an older Mesa would share ~/.cache/mesa_shader_cache and resize its index, crashing them.
#
# The apt repository isn't a release source nix-update understands, so pass it the version:
#   nix run .#update-packages
# or by hand:
#   nix-update --flake claude-desktop --version <version>
stdenv.mkDerivation (finalAttrs: {
  pname = "claude-desktop";
  version = "18.35363.2";

  src = fetchurl {
    url = "https://downloads.claude.ai/claude-desktop/apt/stable/pool/main/c/claude-desktop/claude-desktop_${finalAttrs.version}_amd64.deb";
    hash = "sha256-Uk8SNfPVtJvNc1FWne91xXRBVdgdtPHC0FxC6U9A6kA=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    makeWrapper
    wrapGAppsHook3
  ];

  buildInputs = [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    cairo
    cups
    dbus
    expat
    glib
    gtk3
    libcap_ng
    libdrm
    libgbm
    libseccomp
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    nspr
    nss
    pango
    pipewire
    stdenv.cc.cc
    systemdLibs
  ];

  # Libraries Electron loads with dlopen at runtime.
  runtimeDependencies = [
    libglvnd
    libgbm
    libnotify
    libpulseaudio
    libsecret
    libuuid
    libxkbfile
    libxshmfence
    libxtst
    (lib.getLib systemdLibs)
    vulkan-loader
    wayland
  ];

  # Placeholder drivers that the app deliberately hides from Chromium.
  autoPatchelfIgnoreMissingDeps = [
    "libGLX_nvidia.so.0"
    "libvulkan_freedreno.so"
  ];

  dontBuild = true;
  dontConfigure = true;
  dontWrapGApps = true;

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb --fsys-tarfile $src | tar --extract --no-same-owner --no-same-permissions
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir --parents $out/bin $out/lib $out/share/mime/packages
    cp --recursive usr/lib/claude-desktop $out/lib/
    cp --recursive usr/share/applications usr/share/icons usr/share/pixmaps $out/share/
    install --mode=0644 usr/lib/claude-desktop/resources/linux-mime/com.anthropic.Claude.xml \
      $out/share/mime/packages/

    if [ -e $out/lib/claude-desktop/resources/bin/ccd ]; then
      ln --symbolic $out/lib/claude-desktop/resources/bin/ccd $out/bin/ccd
    fi

    runHook postInstall
  '';

  postFixup = ''
    makeWrapper $out/lib/claude-desktop/claude-desktop $out/bin/claude-desktop \
      "''${gappsWrapperArgs[@]}" \
      --prefix PATH : ${lib.makeBinPath [ xdg-utils ]} \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath finalAttrs.runtimeDependencies} \
      ${lib.optionalString (commandLineArgs != "") "--add-flags ${lib.escapeShellArg commandLineArgs}"}
  '';

  meta = {
    description = "Desktop application for Claude.ai";
    homepage = "https://claude.ai/download";
    license = lib.licenses.unfree;
    mainProgram = "claude-desktop";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
