{ pkgs, config, lib, ... }:
with lib;

let
  cfg = config.tc.jj;
  sshConfig = config.tc.ssh;

  preferFishAbbreviations = config.tc.fish.enable;
  abbrevationsAndAliases = {
    jc = "jj git clone";
    jd = "jj diff";
    je = "jj edit";
    jf = "jj git fetch";
    jgc = "jj git clone --colocate";
    jla = "jj log -r ::";
    jp = "jj git push";
    js = "jj st";
    jk = "jjui";
  };

  mkIfList = cond: xs: if cond then xs else [ ];
  alternativeConfigType = with types; submodule {
    options = {
      userName = mkOption {
        description = "Alternative config Name for jj";
        type = nullOr str;
        default = null;
      };

      userEmail = mkOption {
        description = "Alternative config Email for jj";
        type = nullOr str;
        default = null;
      };

      gpgVia1Password.key = mkOption {
        type = nullOr str;
        description = "sshkey from 1password for signing (public)";
        example = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIErz7lXsjPyJcjzRKMWyZodRGzjkbCxWu/Lqk+NpjupZ";
        default = null;
      };

      publicKeyFile = mkOption {
        type = nullOr str;
        description = "Which ssh-key (path to a public key for agent or private key on file) to prefer for connecting with ssh";
        example = "~/.ssh/github-alternative.pub";
        default = null;
      };
    };
  };

  jjPrDiff = pkgs.writeShellApplication {
    name = "jj-pr-diff";
    runtimeInputs = with pkgs; [ jujutsu ];
    text = ''
      if [ $# -ne 2 ]; then
        echo "Usage: jj-pr-diff <revision> <base>"
        echo "<base> can in typical cases be 'trunk()' (i.e. when not merging into another branch)"
        echo "shows the git diff of changes from revision to base"
        exit 1
      fi
      REV=$1
      jj diff --from "heads(::$REV & ::trunk())" --to "$REV" --git
    '';
  };

  jjPr = pkgs.writeShellApplication {
    name = "jj-pr";
    text = readFile ./jj/jj-pr.sh;
  };

in
{
  options.tc.jj = with types; {
    enable = mkEnableOption "jujutsu vcs";

    userName = mkOption {
      description = "Name for jj";
      type = types.str;
      default = "Thomas Christensen";
    };

    userEmail = mkOption {
      description = "Email for jj";
      type = types.str;
      default = "thomas@chrstnsn.dk";
    };

    mergiraf.enable = mkEnableOption "mergiraf support" // { default = true; };

    difftastic.enable = mkEnableOption "Setup difftastic as diff tool (not default tool)" // { default = true; };

    meld.enable = mkEnableOption "Use meld as merge tool";

    gpgVia1Password.enable = mkEnableOption "Use 1Password for GPG signing";

    gpgVia1Password.key = mkOption {
      type = str;
      description = "sshkey from 1password for signing (public)";
    };

    publicKeyFile = mkOption {
      type = nullOr str;
      description = "Which ssh-key (path to a public key file) to prefer for connecting with ssh";
      example = "~/.ssh/github.pub";
      default = null;
    };

    alternativeConfigs = mkOption {
      type = attrsOf alternativeConfigType;
      description = "keyed by paths matching repositories, values are alternative configurations enabled";
      default = { };
    };
  };

  config = mkIf cfg.enable {
    home.packages = with pkgs;
      [
        jjui
        jjPrDiff
        jjPr
      ]
      ++ mkIfList cfg.mergiraf.enable [ mergiraf ]
      ++ mkIfList cfg.difftastic.enable [ difftastic ]
      ++ mkIfList cfg.meld.enable [ meld ];

    programs = {
      tmux.extraConfig = ''
        bind-key "C-j" display-popup -E -w 95% -h 95% jjui
        bind-key "C-l" display-popup -E -x R -h 99% "jj log --color=always | less -R"
        bind-key "l" display-popup -E -x R -h 99% "jj log --color=always -r :: | less -R"
      '';

      jujutsu = mkMerge [{
        enable = true;
        settings =
          {
            user = {
              name = cfg.userName;
              email = cfg.userEmail;
            };
            ui = {
              pager = "delta";
              diff-formatter = ":git";
              default-command = "log-recent";
            };
            aliases = {
              e = [ "edit" ];
              stash = [ "new" "@-" ];
              des = [ "describe" "-m" ];
              log-recent = [ "log" "-r" "default(8) & recent()" ];
              tug = [ "bookmark" "move" "--from" "closest_bookmark(@-)" "--to" "closest_pushable(@-)" ];
              nb = [ "bookmark" "create" "-r" "@-" ];
              pr = [ "util" "exec" "--" "jj-pr" ];
              pr-diff = [ "util" "exec" "--" "jj-pr-diff" ];
            };
            revset-aliases = {
              "recent()" = ''committer_date(after:"3 months ago")'';
              "default(n)" = "present(@) | ancestors(immutable_heads().., n) | present(trunk())";
              "overview()" = ''@ | trunk() | trunk()..(bookmarks() & mutable())'';
              # every branch tip worth showing: unfinished work + bookmarks not yet merged into trunk
              "tips()" = "heads(mutable()) | ((bookmarks() | remote_bookmarks()) ~ ::trunk())";
              # tips of branches containing my work (or @), so teammates' untouched branches are hidden
              "my_tips()" = "tips() & descendants((mine() | @) ~ ::trunk())";
              # all recent tips, but never fewer than the n newest (works in stale repos)
              "relevant_tips(n)" = "latest(my_tips(), n) | (my_tips() & recent())";
              "relevant(n)" = "present(@) | ancestors(present(trunk()), 3) | (ancestors(relevant_tips(n), 32) ~ ::trunk()) | parents(roots(relevant_tips(n) ~ ::trunk()))";
              # for tug: https://github.com/jj-vcs/jj/discussions/5568#discussioncomment-13034102
              "closest_bookmark(to)" = "heads(::to & bookmarks())";
              "closest_pushable(to)" = ''heads(::to & mutable() & ~description(exact:"") & (~empty() | merges()))'';
            };
            remotes.origin = { auto-track-bookmarks = "glob:*"; };
            # https://zerowidth.com/2025/jj-tips-and-tricks/#hunk-wise-style
            merge-tools.gitpatch = {
              program = "sh";
              edit-args = [
                "-c"
                ''
                  set -eu
                  rm -f "$right/JJ-INSTRUCTIONS"
                  git -C "$left" init -q
                  git -C "$left" add -A
                  git -C "$left" commit -q -m baseline --allow-empty
                  mv "$left/.git" "$right"
                  git -C "$right" add --intent-to-add -A
                  git -C "$right" add -p
                  git -C "$right" diff-index --quiet --cached HEAD && { echo "No changes done, aborting split."; exit 1; }
                  git -C "$right" commit -q -m split
                  git -C "$right" restore . # undo changes in modified files
                  git -C "$right" reset .   # undo --intent-to-add
                  git -C "$right" clean -q -df # remove untracked files
                ''
              ];
            };
          };
      }
        (mkIf (sshConfig._1password.enableAgent && cfg.gpgVia1Password.enable)
          {
            settings = {
              revsets.git-sign-on-push = "~signed() & mine()";
              signing = {
                inherit (cfg.gpgVia1Password) key;
                backend = "ssh";
                backends.ssh.program = config.programs.git.settings.gpg.ssh.program;
                behavior = "drop";
              };
            };
          })
        (mkIf cfg.mergiraf.enable
          {
            settings.aliases.mergiraf = [ "resolve" "--tool" "mergiraf" ];
          })
        (mkIf cfg.difftastic.enable
          {
            settings = {
              aliases.dt = [ "diff" "--tool" "difftastic" ];
              merge-tools.difftastic = {
                program = "difft";
                diff-args = [ "--color=always" "$left" "$right" ];
              };
            };
          })
        (mkIf cfg.meld.enable
          {
            settings = {
              aliases.meld = [ "resolve" "--tool" "meld" ];
            };
          })
        (mkIf (cfg.publicKeyFile != null) {
          settings.git.ssh-command = [ "ssh" "-i" cfg.publicKeyFile "-o" "IdentitiesOnly=yes" ];
        })];

      fish.shellAbbrs = mkIf preferFishAbbreviations abbrevationsAndAliases;
    };

    xdg.configFile =
      let
        mkOptionsFromAltCfg = altCfg:
          {
            user.name = altCfg.userName;
            user.email = altCfg.userEmail;
            signing = {
              inherit (altCfg.gpgVia1Password) key;
              backend = if (altCfg.gpgVia1Password.key != null) then "ssh" else "none";
            };
            git.ssh-command = if (altCfg.publicKeyFile != null) then [ "ssh" "-i" altCfg.publicKeyFile "-o" "IdentitiesOnly=yes" ] else [ "ssh" ];
          };

        mkFile = index: path: altCfg:
          let
            deepFilterAttrs = pred: attrs:
              lib.filterAttrs (_: v: true) (
                builtins.mapAttrs
                  (_: v:
                    if builtins.isAttrs v then deepFilterAttrs pred v else v
                  )
                  (lib.filterAttrs pred attrs)
              );
            options = mkOptionsFromAltCfg altCfg;
            nonNullOptions = deepFilterAttrs (_: v: v != null) options;
            nonEmptyOptions = deepFilterAttrs (_: v: !(builtins.isAttrs v && builtins.attrNames v == [ ])) nonNullOptions;
          in
          {
            text = ''--when.repositories = [ "${path}" ]
          '' + (readFile ((pkgs.formats.toml { }).generate "alt-${toString index}.toml" nonEmptyOptions));
          };

        jjuiThemes = pkgs.fetchFromGitHub {
          owner = "vic";
          repo = "tinted-jjui";
          rev = "37903bb0f922b19f067f465af094b076536ce68a";
          sha256 = "sha256-W6+k9rbJ1JrmgeUGjvHpFV/G1g63Wj77Ve+ay60rTiA=";
        };

      in
      mkMerge [
        {
          "jjui/themes/my-theme.toml" = { source = "${jjuiThemes}/themes/base16-rose-pine.toml"; };
        }
        {
          "jjui/config.toml" = {
            source = (pkgs.formats.toml { }).generate "jjui-config.toml" {
              revisions = {
                revset = "relevant(10)";
              };
              ui.theme = "my-theme";
              preview = {
                revision_command = [ "show" "-r" "$change_id" "--tool" "delta" ];
                file_command = [ "diff" "-r" "$change_id" "--tool" "delta" "$file" ];
              };
              actions = [
                {
                  name = "show-diff";
                  lua = ''
                    local out = jj("diff", "--tool", "delta", "-r", context.change_id(), "--color", "always")
                    diff.show(out)
                  '';
                }
                {
                  name = "create-pr";
                  lua = readFile ./jj/jj-pr.lua;
                }
                {
                  name = "resolve-vscode";
                  lua = ''jj_interactive("resolve", "--tool", "vscode")'';
                }
                {
                  name = "tug";
                  lua = ''
                    jj_async("bookmark", "move", "--from", "closest_bookmark(" .. context.change_id() .. ")", "--to", "closest_pushable(" .. context.change_id() .. ")")
                    revisions.refresh()
                  '';
                }
              ];
              bindings = [
                { action = "show-diff"; key = "U"; scope = "revisions"; desc = "show diff"; }
                { action = "create-pr"; key = "O"; scope = "revisions"; desc = "create pr"; }
                { action = "resolve-vscode"; key = "V"; scope = "revisions"; desc = "resolve vscode"; }
                { action = "tug"; key = "t"; scope = "revisions"; desc = "tug"; }
              ];
            };
          };
        }
        # iterate over each alternativeConfig
        (
          listToAttrs (imap0
            (index: key: {
              name = "jj/conf.d/alternative-config-${toString index}.toml";
              value = mkFile index key cfg.alternativeConfigs."${key}";
            })
            (attrNames cfg.alternativeConfigs))
        )
      ];

    home.shellAliases = mkIf (!preferFishAbbreviations) abbrevationsAndAliases;
  };
}
