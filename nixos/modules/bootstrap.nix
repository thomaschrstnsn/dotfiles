{ config, pkgs, lib, ... }:

{
  environment.systemPackages = with pkgs; [ ];

  programs = {
    # tack: toml-based nix input pinning (alternative to flake inputs/lock)
    # wrapped to use the gh cli token for GitHub API calls (see pkgs/tack.nix)
    tack = {
      enable = true;
      package = pkgs.myPkgs.tack;
    };

    zsh = {
      enable = true;
      promptInit = "";
    };
  };
}
