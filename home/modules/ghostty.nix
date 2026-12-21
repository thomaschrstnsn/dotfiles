{ pkgs, config, lib, ... }:
with lib;

let
  cfg = config.tc.ghostty;

  shaders = {
    cursor_blaze = ./ghostty/shaders/cursor_blaze.glsl;
    cursor_blaze_tapered = ./ghostty/shaders/cursor_blaze_tapered.glsl;
    # https://github.com/AlexArrufat/ghostty-lantern-cursor @ f024a6c (v1.1.2), needs ghostty >= 1.4
    lantern_cursor =
      if pkgs.stdenv.hostPlatform.isDarwin
      then ./ghostty/shaders/lantern_cursor.glsl
      else ./ghostty/shaders/lantern_cursor_linux.glsl;
    mnoise = ./ghostty/shaders/mnoise.glsl;
    underwater = ./ghostty/shaders/underwater.glsl;
    underwater_moving = ./ghostty/shaders/underwater_moving.glsl;
  };
in
{
  options.tc.ghostty = with types; {
    enable = mkEnableOption "ghostty (terminal emulator)";

    font = {
      size = mkOption {
        type = number;
        description = "fontsize in terminal";
        default = 15.2;
      };
      family = mkOption {
        type = nullOr str;
        description = ''
          font-family in terminal. Installed system fonts include
          "Maple Mono NF" and "Sarasa Term SC" (see pkgs/sarasa.nix to
          add other Sarasa variants).
        '';
        default = null;
        example = "Sarasa Term SC";
      };
    };

    package = mkOption {
      type = nullOr package;
      default = pkgs.ghostty;
      defaultText = literalExpression "pkgs.ghostty";
      description = "The ghostty package to install.";
    };

    windowBackgroundOpacity = mkOption {
      type = number;
      description = "background opacity";
      default = 1.0;
      example = 0.7;
    };

    lightAndDarkMode.enable = mkEnableOption "Support both light and dark mode" // { default = true; };

    shaders = mkOption {
      type = listOf (enum [ "cursor_blaze" "cursor_blaze_tapered" "lantern_cursor" "mnoise" "underwater" "underwater_moving" ]);
      description = "shaders to enable";
      default = [ "cursor_blaze_tapered" "underwater" "mnoise" ];
    };

    maximized = mkEnableOption "start maximized" // { default = true; };
  };

  config = mkIf cfg.enable {
    programs.ghostty = {
      enable = true;
      inherit (cfg) package;
      installBatSyntax = cfg.package != null;
      settings = mkMerge [
        {
          keybind = [
            # "shift+enter=csi:13;2u"
            "ctrl+enter=unbind" # fullscreen on linux
            "ctrl+,=unbind" # edit config on linux
            "super+,=ignore" # edit config on macos (swallow the key)
            "super+t=unbind" # new tab (cmd+t on macos)
            # cmd+k: tmux session picker = prefix (C-Space, NUL) + C-, (csi-u encoded)
            ''super+k=text:\x00\x1b[44;5u''
            # cmd+j: jjui popup = prefix (C-Space, NUL) + C-j (LF)
            ''super+j=text:\x00\x0a''
            # cmd+h / cmd+l: previous / next tmux window = prefix + H / L
            ''super+h=text:\x00H''
            ''super+l=text:\x00L''
            # cmd+n: zk zoom = prefix + C-n (SO)
            ''super+n=text:\x00\x0e''
            # cmd+shift+n: zk toggle = prefix + n
            ''super+shift+n=text:\x00n''
            # cmd+a: agent sidebar toggle = prefix + a a
            ''super+a=text:\x00aa''
            # cmd+p: process info (btm) popup = prefix + C-p (DLE)
            ''super+p=text:\x00\x10''
          ];
          background-blur = true;
          background-opacity = cfg.windowBackgroundOpacity;
          cursor-style-blink = true;
          font-size = cfg.font.size;
          initial-window = true;
          maximize = cfg.maximized;
          macos-titlebar-style = "hidden";
          macos-window-shadow = false;
          minimum-contrast = 1.1;
          mouse-hide-while-typing = true;
          app-notifications = "no-clipboard-copy";
          theme =
            if cfg.lightAndDarkMode.enable
            then "light:Rose Pine Dawn,dark:Rose Pine"
            else "Rose Pine";
          window-decoration = if pkgs.stdenv.hostPlatform.isDarwin then "auto" else "none"; # needs to be auto on macos for rounded corners
          window-padding-color = "extend";
        }
        (mkIf pkgs.stdenv.hostPlatform.isDarwin {
          # homebrew skips the cask (auto_updates true), so let ghostty update itself
          auto-update = "download";
        })
        (mkIf (cfg.font.family != null)
          { font-family = cfg.font.family; })
        (mkIf (cfg.shaders != [ ]) {
          custom-shader = map (s: "${shaders."${s}"}") cfg.shaders;
        })
        # lantern draws trail/glow/embers in the cursor color: use cursor_blaze's amber
        (mkIf (elem "lantern_cursor" cfg.shaders) {
          cursor-color = "#ffb929";
          cursor-text = "#191724";
        })
      ];
    };
  };
}
