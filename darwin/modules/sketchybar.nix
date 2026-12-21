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

  # Gap between the bar and tiled windows, same as the window manager's other
  # gaps.
  gap = 2;

  # plugins/workspace.sh shows the workspace this event carries
  workspaceTrigger = [ sketchybar "--trigger" "wm_workspace_change" ];

  health = cfg.health;
  healthUrl = "${health.grafanaUrl}/d/${health.dashboard}?var-environment=${health.environment}";
in
{
  options.tc.sketchybar = with types; {
    enable = mkEnableOption "sketchybar status bar";
    position = mkOption {
      type = enum [ "top" "bottom" ];
      default = "bottom";
      description = "screen edge the bar sits on; the window manager's gap on that edge follows it";
    };
    height = mkOption {
      type = int;
      default = 30;
      description = "bar height in pixels; the window manager's gap on the bar's edge follows it";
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
    health = {
      enable = mkEnableOption "service health item, from a Grafana health dashboard read through gcx (which must be logged in)";
      grafanaUrl = mkOption {
        type = str;
        example = "https://example.grafana.net";
        description = "Grafana instance the dashboard is on; gcx's current context must point at it";
      };
      dashboard = mkOption {
        type = str;
        example = "lt-svc-health";
        description = "uid of the health dashboard; the item runs the queries of its \"Firing rules\" panel";
      };
      environment = mkOption {
        type = str;
        default = "production";
        description = "value for the dashboard's $environment variable";
      };
    };
  };

  config = mkIf cfg.enable {
    services.sketchybar = {
      enable = true;
      # blueutil: Bluetooth power toggle, and (dis)connecting the headset.
      extraPackages = [ pkgs.blueutil ]
        ++ optionals config.tc.aerospace.enable [ config.services.aerospace.package ]
        ++ optionals config.tc.omniwm.enable [ pkgs.myPkgs.omniwm ]
        # gcx reads Grafana, python3 runs helpers/health.py
        ++ optionals health.enable [ pkgs.gcx pkgs.python3 ];
      config = ''
        #!/bin/bash
        export CONFIG_DIR=${configDir}
        export BAR_HEIGHT=${toString cfg.height}
        export BAR_POSITION=${cfg.position}
        export HEADSET=${optionalString (cfg.headset != null) cfg.headset}
        export PHONE_SSID=${escapeShellArg (optionalString (cfg.phoneHotspot != null) cfg.phoneHotspot)}
        export NEXT_MEETING_APP=${nextMeetingApp}
        export HEALTH_DASHBOARD=${optionalString health.enable (escapeShellArg health.dashboard)}
        export HEALTH_ENVIRONMENT=${escapeShellArg health.environment}
        export HEALTH_URL=${optionalString health.enable (escapeShellArg healthUrl)}
        source "$CONFIG_DIR/sketchybarrc"
      '';
    };

    # The bar covers the macOS menu bar at the top (hideMenuBar off in
    # tc.aerospace/tc.omniwm, so hovering never summons it); this shows the
    # menu bar again.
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
        "${escapeShellArgs workspaceTrigger} FOCUSED_WORKSPACE=$AEROSPACE_FOCUSED_WORKSPACE"
      ];
    };

    tc.omniwm = mkIf config.tc.omniwm.enable {
      # OmniWM's top gap counts from the top of the display, menu bar
      # included, so this keeps windows clear of a bar taller than it.
      gaps.top = mkIf (cfg.position == "top") (max cfg.height menuBarHeight + gap);
      gaps.bottom = mkIf (cfg.position == "bottom") (cfg.height + 4);
      workspaceChangeCommand = workspaceTrigger;
    };
  };
}
