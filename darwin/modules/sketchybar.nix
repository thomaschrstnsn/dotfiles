{ config, pkgs, lib, ... }:

with lib;

let
  cfg = config.tc.sketchybar;

  # sketchybar sets $CONFIG_DIR to the directory of the rc file, which the
  # nix-darwin module writes straight into /nix/store; point it at the copied
  # config directory instead.
  configDir = ./sketchybar;
  nextMeetingApp = "${pkgs.myPkgs.nextMeeting}/Applications/NextMeeting.app";
  sketchybar = "${config.services.sketchybar.package}/bin/sketchybar";

  # Height of the macOS menu bar on a screen without a notch (measured on the
  # work monitor, NSScreen frame vs visibleFrame). At the top, the bar covers
  # the (always shown) menu bar, which macOS already keeps windows out of.
  menuBarHeight = 30;

  # Gap between the bar and tiled windows, same as aerospace's other gaps.
  gap = 2;
in
{
  options.tc.sketchybar = with types; {
    enable = mkEnableOption "sketchybar status bar";
    position = mkOption {
      type = enum [ "top" "bottom" ];
      default = "bottom";
      description = "screen edge the bar sits on; aerospace's gap on that edge follows it";
    };
    height = mkOption {
      type = int;
      default = 30;
      description = "bar height in pixels; aerospace's gap on the bar's edge follows it";
    };
    headset = mkOption {
      type = nullOr str;
      default = null;
      example = "EC:66:D1:C6:F6:C9";
      description = "Bluetooth address of a headset; the bar always shows it and a click connects/disconnects it";
    };
    phoneHotspot = mkOption {
      type = nullOr str;
      default = null;
      example = "My iPhone";
      description = "Wi-Fi name (SSID) of the phone's hotspot; clicking the network item with nothing connected joins it";
    };
  };

  config = mkIf cfg.enable {
    services.sketchybar = {
      enable = true;
      # blueutil: Bluetooth power toggle, and (dis)connecting the headset.
      extraPackages = [ pkgs.blueutil ]
        ++ optionals config.tc.aerospace.enable [ config.services.aerospace.package ];
      config = ''
        #!/bin/bash
        export CONFIG_DIR=${configDir}
        export BAR_HEIGHT=${toString cfg.height}
        export BAR_POSITION=${cfg.position}
        export HEADSET=${optionalString (cfg.headset != null) cfg.headset}
        export PHONE_SSID=${escapeShellArg (optionalString (cfg.phoneHotspot != null) cfg.phoneHotspot)}
        export NEXT_MEETING_APP=${nextMeetingApp}
        source "$CONFIG_DIR/sketchybarrc"
      '';
    };

    # The bar covers the macOS menu bar at the top (tc.aerospace.hideMenuBar
    # off, so hovering never summons it); this shows the menu bar again.
    services.skhd.skhdConfig = mkIf config.tc.skhd.enable ''
      hyper - m : ${sketchybar} --bar hidden=toggle
    '';

    services.aerospace.settings = mkIf config.tc.aerospace.enable {
      gaps.outer = {
        bottom = mkIf (cfg.position == "bottom") (cfg.height + 4);
        # At the top, the bar sits over the menu bar, which macOS already
        # keeps windows out of: the whole notch strip on the built-in screen,
        # menuBarHeight elsewhere. Bar and menu bar are on the main screen
        # only (spans-displays), so other screens need no room.
        top = mkIf (cfg.position == "top") [
          { monitor.built-in = gap; }
          { monitor.main = max 0 (cfg.height - menuBarHeight) + gap; }
          gap
        ];
      };
      exec-on-workspace-change = [
        "/bin/bash"
        "-c"
        "${sketchybar} --trigger aerospace_workspace_change FOCUSED_WORKSPACE=$AEROSPACE_FOCUSED_WORKSPACE"
      ];
    };
  };
}
