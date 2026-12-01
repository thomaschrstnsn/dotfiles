{ config, pkgs, lib, ... }:

{
  environment.systemPackages = with pkgs; [ ];

  programs = {
    # tack: toml-based nix input pinning (alternative to flake inputs/lock)
    tack.enable = true;

    zsh = {
      enable = true;
      promptInit = "";
    };
  };
}
