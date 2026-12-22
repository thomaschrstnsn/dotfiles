{ pkgs, config, lib, ... }:
with lib;

let
  cfg = config.tc.lazyvim;

  mkIfList = cond: xs: if cond then xs else [ ];

  # `review <number|github PR url>` opens nvim straight into the PR review flow:
  # :ReviewPr (zdiff + remark) when enabled, else :OctoReviewPr
  reviewCommand = if cfg.extras.remark.enable then "ReviewPr" else "OctoReviewPr";
  review = pkgs.writeShellApplication {
    name = "review";
    text = ''
      if [[ $# -ne 1 ]]; then
        >&2 echo "Usage: review <number|github PR url>"
        exit 1
      fi
      # the splash names buffer 1 so the snacks dashboard is skipped, and shows
      # progress; wait for VeryLazy so the LazyVim UI is set up before the review opens
      REVIEW_PR="$1" exec nvim \
        -c "lua require('tc.jj_pr').splash(vim.env.REVIEW_PR)" \
        -c "autocmd User VeryLazy ++once execute '${reviewCommand} ' .. \$REVIEW_PR"
    '';
  };

  reviewEnabled = cfg.extras.octo.enable || cfg.extras.remark.enable;

  colorschemes = {
    lua = {
      everforest = readFile ./lazy/themes/everforest.lua;
      kanagawa = readFile ./lazy/themes/kanagawa.lua;
      rose-pine = readFile ./lazy/themes/rose-pine.lua;
      tokyonight = readFile ./lazy/themes/tokyonight.lua;
    };
  };
in
{
  options.tc.lazyvim = with types; {
    enable = mkEnableOption "lazyvim";
    copilot.enable = mkEnableOption "copilot";
    gh.enable = mkEnableOption "gh (github cli) integation";
    extras = {
      claudecode.enable = mkEnableOption "claudecode.nvim agent integration";
      octo.enable = mkEnableOption "octo.nvim GitHub PR reviews (jj-aware :OctoReviewPr)";
      remark.enable = mkEnableOption "zdiff.nvim + remark.nvim PR reviews (jj-aware :ReviewPr)";
    };
    lang = {
      docker.enable = mkEnableOption "docker" // { default = true; };
      dotnet = {
        enable = mkEnableOption "C# (.NET): roslyn LSP, netcoredbg debugging, vstest";
        # both pull a full nix dotnet-sdk (~1.2 GiB) into the closure
        csharpier.enable = mkEnableOption "csharpier formatter (otherwise roslyn formats per .editorconfig)";
        fsharp.enable = mkEnableOption "F# (fsautocomplete + fantomas)";
      };
      json.enable = mkEnableOption "json" // { default = true; };
      markdown.enable = mkEnableOption "markdown" // { default = true; };
      markdown.zk = {
        enable = mkEnableOption "Full markdown notes taking with zk";
      };
      python.enable = mkEnableOption "python";
      typescript.enable = mkEnableOption "typescript";
    };
    util.rest.enable = mkEnableOption "rest client" // { default = true; };
    colorscheme = mkOption {
      type = enum [
        "everforest"
        "kanagawa"
        "rose-pine"
        "tokyonight"
      ];
      description = "colorscheme to apply";
      default = "rose-pine";
    };
  };

  config = mkIf cfg.enable {
    programs = {
      lazyvim = {
        enable = true;
        installCoreDependencies = false;
        # "latest" rebuilds blink.cmp from source without its rust fuzzy lib:
        # lazyvim-nix compares nixpkgs' src.rev ("refs/tags/vX") with the tag ("vX")
        # and never matches. "nixpkgs" only changes plugins LazyVim pins as
        # version = "*" (LazyVim, lazy.nvim, blink.cmp) to use nixpkgs' builds.
        pluginSource = "nixpkgs";
        treesitterParsers = with pkgs.vimPlugins.nvim-treesitter-parsers; concatLists [
          [
            graphql
            http
          ]
          # the octo extra imports LazyVim's lang.git extra
          (mkIfList cfg.extras.octo.enable [
            git_config
            gitcommit
            git_rebase
            gitignore
            gitattributes
          ])
        ];
        extras = {
          ai = {
            copilot.enable = cfg.copilot.enable;
            copilot-chat.enable = cfg.copilot.enable;
            claudecode.enable = cfg.extras.claudecode.enable;
          };
          coding = {
            blink.enable = true;
            mini-surround.enable = true;
          };
          dap = { core.enable = true; };
          editor = {
            inc-rename.enable = true;
            refactoring.enable = true;
            snacks-picker.enable = true;
          };
          formatting = {
            prettier.enable = cfg.lang.typescript.enable;
          };
          linting = {
            eslint.enable = cfg.lang.typescript.enable;
          };
          lang = {
            docker = {
              enable = cfg.lang.docker.enable;
              installDependencies = true;
            };
            # tools are picked in extraPackages; the extra's set drags in two nix SDKs
            dotnet.enable = cfg.lang.dotnet.enable;
            json = {
              enable = cfg.lang.json.enable;
              installDependencies = true;
            };
            nix.enable = true;
            markdown = {
              enable = cfg.lang.markdown.enable;
              installDependencies = true;
            };
            python = {
              enable = cfg.lang.python.enable;
              installDependencies = true;
            };
            rust.enable = true;
            toml = {
              enable = true;
              installDependencies = true;
            };
            # the extra's only tool is js-debug-adapter, which lazyvim-nix can't map
            # to nixpkgs (and warns about); it comes from extraPackages instead
            typescript = {
              enable = cfg.lang.typescript.enable;
              vtsls = {
                enable = cfg.lang.typescript.enable;
                installDependencies = true;
              };
            };
            yaml.enable = true;
          };
          lsp = { none-ls.enable = true; };
          test = { core.enable = true; };
          ui = { treesitter-context.enable = true; };
          util = {
            octo.enable = cfg.extras.octo.enable;
            rest.enable = cfg.util.rest.enable;
          };
        };
        configFiles = ./lazy/lua;
        plugins = mkMerge [
          { colorscheme = colorschemes.lua."${cfg.colorscheme}"; }
          (mkIf cfg.lang.markdown.zk.enable { "zk" = readFile ./lazy/optional_plugins/zk.lua; })
          (mkIf cfg.extras.claudecode.enable { "claudecode" = readFile ./lazy/optional_plugins/claudecode.lua; })
          (mkIf cfg.extras.octo.enable { "octo" = readFile ./lazy/optional_plugins/octo.lua; })
          (mkIf cfg.extras.remark.enable { "remark" = readFile ./lazy/optional_plugins/remark.lua; })
          (mkIf cfg.lang.dotnet.enable { "dotnet" = readFile ./lazy/optional_plugins/dotnet.lua; })
        ];

        extraPackages = with pkgs; concatLists [
          [
            lua-language-server
            nil
            nixpkgs-fmt
            shfmt
            shellcheck
            statix
            stylua
            tree-sitter
          ]
          (mkIfList cfg.lang.markdown.enable [ marksman ])
          # lazyvim-nix only installs ruff for lang.python; LazyVim's python LSP is pyright
          (mkIfList cfg.lang.python.enable [ pyright ])
          (mkIfList cfg.lang.markdown.zk.enable [ imagemagick mermaid-cli ])
          (mkIfList (cfg.lang.markdown.zk.enable && pkgs.stdenv.hostPlatform.isDarwin) [ pngpaste ])
          (mkIfList cfg.lang.typescript.enable [
            prettier
            # nixpkgs names the binary js-debug; LazyVim runs mason's js-debug-adapter
            (writeShellScriptBin "js-debug-adapter" ''exec ${getExe vscode-js-debug} "$@"'')
          ])
          # roslyn.nvim runs roslyn-ls instead of LazyVim's default OmniSharp
          (mkIfList cfg.lang.dotnet.enable [ roslyn-ls netcoredbg ])
          (mkIfList (cfg.lang.dotnet.enable && cfg.lang.dotnet.csharpier.enable) [ csharpier ])
          (mkIfList (cfg.lang.dotnet.enable && cfg.lang.dotnet.fsharp.enable) [ fsautocomplete fantomas ])
        ];

      };
    };

    # roslyn-ls, netcoredbg and neotest-vstest need a .NET SDK on PATH to load projects
    tc.dotnet.enable = mkIf cfg.lang.dotnet.enable (mkDefault true);

    xdg.configFile = {
      "nvim/ftplugin/jjdescription.lua".source = ./lazy/ftplugin/jjdescription.lua;
      # jj PR checkout shared by the octo and remark review flows
      "nvim/lua/tc/jj_pr.lua" = mkIf reviewEnabled { source = ./lazy/shared/tc/jj_pr.lua; };
    };

    home = {
      # vim.loader keys its bytecode cache on path + size + mtime, and every nix store
      # file has the same mtime, so a same-size edit to a config file keeps running
      # stale code. Only ~/.config/nvim paths are affected: /nix/store paths change
      # with their content, so their entries can never be stale and are kept.
      # Delete file by file: `rm -rf` on the dir races running nvim instances
      # writing new entries ("Directory not empty").
      activation.clearNvimLuaCache = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        luac="${config.xdg.cacheHome}/nvim/luac"
        if [[ -d "$luac" ]]; then
          run find "$luac" -maxdepth 1 -type f \
            -name '${replaceStrings [ "/" ] [ "%2f" ] "${config.xdg.configHome}/nvim/"}*' \
            -exec rm -f {} +
        fi
      '';

      packages = with pkgs; concatLists [
        [
          figlet
          lazygit
          lolcat
          ripgrep
          fzf
        ]
        (mkIfList (cfg.gh.enable || reviewEnabled) [
          gh
        ])
        (mkIfList reviewEnabled [ review ])
      ];

      shellAliases = {
        vim = "nvim";
        pv = ''nvim -c 'enew' -c 'setlocal buftype=nofile bufhidden=wipe nobuflisted noswapfile' -c 'call setline(1, split(getreg("+"), "\n"))' '';
      };
    };
  };
}

