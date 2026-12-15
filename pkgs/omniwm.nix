{ omniwm, fetchurl }:

# https://github.com/OmniNull/OmniWM: nixpkgs' recipe (signed release .app,
# unpacked with bsdtar so the signature stays valid) at a newer release.
# darwin/modules/omniwm.nix needs >= 0.9 (settings.luau/init.luau); the pinned
# nixpkgs has 0.8.0, which only reads settings.toml. Drop this once nixpkgs
# catches up.
omniwm.overrideAttrs (finalAttrs: _: {
  version = "0.9.5";

  src = fetchurl {
    url = "https://github.com/OmniNull/OmniWM/releases/download/v${finalAttrs.version}/OmniWM-v${finalAttrs.version}.zip";
    hash = "sha256-f7HbyJ6BhFk+6u7UY2YZU7uaQ2Gq/Kvq+9B3i5IZJC4=";
  };
})
