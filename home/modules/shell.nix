{ pkgs, config, options, lib, ... }:
with lib;

let
  cfg = config.tc.shell;
  mkIfList = cond: xs: if cond then xs else [ ];
in
{
  options.tc.shell = with types; {
    enable = (mkEnableOption "default shell env") // { default = true; };

    editor = mkOption {
      description = "Set $EDITOR (for cmdline git etc)";
      type = str;
      default = "nvim";
    };

    bat.theme = mkOption {
      description = "Theme for sharkdp/bat";
      type = enum [ "tokyo-night" "rose-pine" "rose-pine-dawn" "rose-pine-moon" ];
      default = "rose-pine";
    };

    starship.theme = mkOption {
      type = enum [ "default" "jetpack" ];
      description = "starship.rs theme to use";
      default = "default";
    };

    lig = {
      enable = mkEnableOption "lig - IDE-style autocomplete for the terminal";
      settings = mkOption {
        description = "lig settings, written to ~/.config/lig/config.toml (`lig config` lists options)";
        type = attrs;
        default = { };
      };
    };
  };

  config = mkIf cfg.enable {

    programs.starship =
      let
        settings = {
          default = {
            aws = {
              format = "on $symbol ($profile) ($style)";
              symbol = "";
            };
            directory = {
              truncation_symbol = "…/";
            };
          };
          jetpack = builtins.fromTOML (builtins.readFile starship/jetpack.toml);
        }."${cfg.starship.theme}";
      in
      {
        enable = true;
        inherit settings;
      };

    home.packages = with pkgs; [
      bottom
      detect
      dust
      dua # disk usage analyzer - `$ dua i`
      dysk
      lazydocker
      fd
      file
      jq
      just
      wget
    ];

    home.shellAliases = { tree = "eza --tree"; };

    programs.fish.shellAbbrs = { df = "dysk"; };

    programs.eza = {
      enable = true;
      icons = "auto";
    };

    programs.bat = {
      enable = true;
      extraPackages = with pkgs.bat-extras; [ batman ];
      config.theme = {
        "tokyo-night" = "enki-tokyo-night";
      }.${cfg.bat.theme} or cfg.bat.theme;

      themes =
        let
          rose-pine-src = pkgs.fetchFromGitHub {
            owner = "rose-pine";
            repo = "tm-theme";
            rev = "6d556734541ccb04172e81fd58de4a35fff72d19";
            sha256 = "sha256-5+fG21KbB7bdPvszkz9Ftl6fCDGs17fJNTAXFRFWZGo=";
          };
        in
        {
          # enki: https://github.com/enkia/enki-theme
          enki-tokyo-night = {
            src = pkgs.fetchFromGitHub {
              owner = "enkia";
              repo = "enki-theme"; # Bat uses sublime syntax for its themes
              rev = "0b629142733a27ba3a6a7d4eac04f81744bc714f";
              sha256 = "sha256-Q+sac7xBdLhjfCjmlvfQwGS6KUzt+2fu+crG4NdNr4w=";
            };
            file = "scheme/Enki-Tokyo-Night.tmTheme";
          };
          rose-pine-moon = {
            src = rose-pine-src;
            file = "dist/rose-pine-moon.tmTheme";
          };
          rose-pine-dawn = {
            src = rose-pine-src;
            file = "dist/rose-pine-dawn.tmTheme";
          };
          rose-pine = {
            src = rose-pine-src;
            file = "dist/rose-pine.tmTheme";
          };
        };
    };

    programs.fzf = {
      enable = true;
      fileWidget.command = "fd --type f --type d --type symlink";
      defaultCommand = "fd --type f";
      changeDirWidget.command = "fd --type d";
      historyWidget.command = "";
    };

    programs.nh = {
      enable = true;
      clean = {
        enable = true;
      };
    };

    programs.lig = mkIf cfg.lig.enable {
      enable = true;
      # upstream test `detects_tty_descriptors` needs a real tty, unavailable in the nix sandbox
      package = options.programs.lig.package.default.overrideAttrs (old: {
        doCheck = false;
        # the "shell" completer runs `fish --no-config`, which leaves $fish_complete_path empty, so
        # fish only knows its built-in completions; add back ~/.config/fish/completions and the
        # vendor_completions.d of $XDG_DATA_DIRS (where nix packages install theirs)
        postPatch = (old.postPatch or "") + ''
          substituteInPlace src/engine.rs --replace-fail \
            '"complete -C $argv[1]"' \
            '"set -p fish_complete_path $__fish_config_dir/completions (string split -n : -- $XDG_DATA_DIRS)/fish/vendor_completions.d; complete -C $argv[1]"'
          # script generators only get $PATH; also hand them the line's tokens (newline-separated,
          # the word under the cursor last) as $LIG_TOKENS, so they can depend on earlier args
          # (lig-specs/eg.json lists the containers of the ctx typed before)
          substituteInPlace src/engine.rs --replace-fail \
            'let out = exec::run(cmd, &cx.env.cwd, &vars, timeout, cx.env.remote.as_deref());' \
            'let mut vars = vars; vars.push(("LIG_TOKENS".into(), cx.tokens.join("\n"))); let out = exec::run(cmd, &cx.env.cwd, &vars, timeout, cx.env.remote.as_deref());'
        '';
      });
      # "shell": for commands without a lig spec, ask fish's own completions before parsing --help
      settings = recursiveUpdate { behavior.completers = [ "shell" ]; } cfg.lig.settings;
    };

    # hand-curated specs; start a new one with `lig specs new <cmd>` and move it here
    xdg.configFile."lig/specs" = mkIf cfg.lig.enable {
      source = ./lig-specs;
      recursive = true;
    };

    programs.htop.enable = true;

    programs.btop = {
      enable = true;
    };

    programs.home-manager.enable = true;
    xdg.enable = true;

    home.sessionVariables = {
      EDITOR = cfg.editor;
      # XDG_CONFIG_HOME = "${config.home}/.config";
    };

    programs.atuin = {
      enable = true;
      # https://docs.atuin.sh/configuration/config/
      settings = {
        filter_mode_shell_up_key_binding = "session";
        filter_mode = "global";
        search_mode_shell_up_key_binding = "fuzzy";
        search_mode = "fuzzy";
        style = "compact";
        tmux = {
          enabled = true;
        };
      };
    };
  };
}
