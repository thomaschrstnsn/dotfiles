{ pkgs, nixpkgs, system, inputs, ... }:
with pkgs;
{
  myPkgs = {
    aeroTrafficControl = inputs.aero-traffic-control.packages.${system}.default;
    appleFonts = import ./apple-fonts { inherit pkgs; };
    hyprfocus = inputs.hyprfocus.packages.${system}.default;
    nextMeeting = callPackage ./next-meeting { };
    omniwm = callPackage ./omniwm.nix { };
    rustyTeams = callPackage ./rusty-teams.nix { };
    pyenv-nix-install = inputs.pyenv-nix-install.packages.${system}.default;
    sarasaTermSC = callPackage ./sarasa.nix { variant = "TermSC"; };
    tack = callPackage ./tack.nix { };
    tmuxPaneBorderType = callPackage ./tmux-pane-border-type.nix { };
    vtmux = inputs.vtmux.packages.${system}.vtmux-as-tmux;
  };
}
