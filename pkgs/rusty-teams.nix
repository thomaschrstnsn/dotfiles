{ lib, stdenvNoCC, fetchurl, unzip }:

# https://github.com/danieldaeschle/rusty-teams — unofficial native Microsoft Teams client
# in Rust (GPUI).
#
# Uses the upstream release bundle: the repo's flake only builds for linux, and the source
# build links a prebuilt libwebrtc that needs clang 21. Upstream ships an ad-hoc signed
# .app for Apple Silicon only, so this package is aarch64-darwin only. Nothing is patched
# or stripped, so the bundle's signature stays valid.
stdenvNoCC.mkDerivation rec {
  pname = "rusty-teams";
  version = "0.11.0";

  src = fetchurl {
    url = "https://github.com/danieldaeschle/rusty-teams/releases/download/v${version}/rusty-teams-${version}-macos-arm64.zip";
    hash = "sha256-61QEKbSZmNPhZ9GnlunGBhFWzWrot4iz+ZpuDMPwfbw=";
  };

  nativeBuildInputs = [ unzip ];
  sourceRoot = ".";

  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/Applications $out/bin
    cp -R "Rusty Teams.app" $out/Applications/
    ln -s "$out/Applications/Rusty Teams.app/Contents/MacOS/teams" $out/bin/rusty-teams
    runHook postInstall
  '';

  meta = {
    description = "Unofficial native Microsoft Teams client";
    homepage = "https://github.com/danieldaeschle/rusty-teams";
    changelog = "https://github.com/danieldaeschle/rusty-teams/releases/tag/v${version}";
    license = lib.licenses.mit;
    mainProgram = "rusty-teams";
    platforms = [ "aarch64-darwin" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
