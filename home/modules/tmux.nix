{ pkgs, config, lib, ... }:
with lib;

let
  cfg = config.tc.tmux;
  usercfg = config.tc.user;
  ligEnabled = config.tc.shell.lig.enable;
  remoteConfigFile = "tmux.remote.conf";
  enabledBg = {
    dracula = "#44475a";
    catppuccin = "#1e1e2e";
    rose-pine = "#191724";
    powerkit = "#2a2b3d";
  }."${cfg.theme}";
  defaultDisabled = "#d20f39";
  disabledBg = {
    dracula = defaultDisabled;
    catppuccin = defaultDisabled;
    rose-pine = defaultDisabled;
    powerkit = "#ff6b85";
  }."${cfg.theme}";

  tmuxFilePicker = pkgs.fetchFromGitHub {
    owner = "raine";
    repo = "tmux-file-picker";
    rev = "5eb7493f8f9c27ecea7b204d56aaae720e890c68";
    hash = "sha256-tvN8V9jeYlN5M/Web/KRvIGeGvWlyyn1IqdD67d544E=";
  };

  # https://github.com/mangow314/party-hud — needs python >= 3.10 (macOS system python3 is 3.9)
  partyHud = pkgs.tmuxPlugins.mkTmuxPlugin {
    pluginName = "party-hud";
    version = "unstable-2026-11-17";
    rtpFilePath = "party.tmux";
    src = pkgs.fetchFromGitHub {
      owner = "mangow314";
      repo = "party-hud";
      rev = "231b048113cb2eadff8713803b316ef9394fd475";
      hash = "sha256-gNeI47L09n+o2BN8YsrgFOwfZE/f75RfMWH5o6N00+A=";
    };
    postPatch = ''
      substituteInPlace party.tmux \
        --replace-fail 'party="python3 ' 'party="${pkgs.python3}/bin/python3 '
    '';
  };
  partyCmd = "${pkgs.python3}/bin/python3 ${partyHud}/share/tmux-plugins/party-hud/party.py";
  # toggle the sidebars; when they open, focus the sidebar in the given window ($1).
  # A one-shot hook hands focus back to the previous pane on the first window/session switch,
  # so returning to this window doesn't land in the sidebar.
  partyToggleFocus = pkgs.writeShellScript "party-toggle-focus" ''
    set -e
    ${partyCmd} --toggle
    if [[ "$(tmux show-option -gqv @party_sidebar_on)" == "1" ]]; then
    	pane="$(tmux list-panes -t "$1" -F '#{pane_id} #{@party_sidebar}' | awk '$2 == "1" { print $1; exit }')"
    	prev="$(tmux display-message -p -t "$1" '#{pane_id}')"
    	if [[ -n "$pane" ]]; then
    		tmux select-pane -t "$pane"
    		restore="select-pane -t $prev ; set-hook -gu 'session-window-changed[91]' ; set-hook -gu 'client-session-changed[91]'"
    		tmux set-hook -g 'session-window-changed[91]' "$restore" \; set-hook -g 'client-session-changed[91]' "$restore"
    	fi
    fi
  '';
  # https://github.com/milanglacier/multiplexer-sidebar — single stdlib-only python script
  multiplexerSidebar = pkgs.stdenvNoCC.mkDerivation {
    pname = "multiplexer-sidebar";
    version = "unstable-2026-11-18";
    src = pkgs.fetchFromGitHub {
      owner = "milanglacier";
      repo = "multiplexer-sidebar";
      rev = "3825da165cf99de9e7aa2e48ec10016c0e19978e";
      hash = "sha256-f9SDtPB3nJNItB5ApNN9sjruKW2swHq9eHp1atJzSY4=";
    };
    buildInputs = [ pkgs.python3 ];
    # agents are only looked up in the process tree when the pane's command is an interpreter
    # (node, python, ...). Under lig the pane's command is `lig`, and the nix-wrapped claude
    # shows as `.claude-unwrapp`, so always walk the tree below the pane.
    postPatch = ''
      substituteInPlace multiplexer-dashboard \
        --replace-fail 'if any(is_interpreter(pane.command) for pane in panes):' 'if panes:' \
        --replace-fail 'if not name and procs and is_interpreter(p.command):' 'if not name and procs:'
    '';
    dontBuild = true;
    installPhase = ''
      install -Dm755 multiplexer-dashboard $out/bin/multiplexer-dashboard
      ln -s multiplexer-dashboard $out/bin/multiplexer-sidebar
    '';
  };
  # toggle a multiplexer-sidebar pane on the left of window $1 (focused when opened)
  multiplexerSidebarToggle = pkgs.writeShellScript "multiplexer-sidebar-toggle" ''
    set -e
    pane="$(tmux list-panes -t "$1" -F '#{pane_id} #{@mpx_sidebar}' | awk '$2 == "1" { print $1; exit }')"
    if [[ -n "$pane" ]]; then
    	tmux kill-pane -t "$pane"
    else
    	pane="$(tmux split-window -hbf -l 32 -t "$1" -P -F '#{pane_id}' "${multiplexerSidebar}/bin/multiplexer-sidebar --sidebar")"
    	tmux set -p -t "$pane" @mpx_sidebar 1
    fi
  '';
  # sesh picker with the current session moved to the bottom, so the previous one is preselected
  seshPicker = pkgs.writeShellScript "sesh-picker" ''
    current="$(tmux display-message -p '#S')"
    choice="$(sesh list -i | awk -v cur=" $current" '
    	substr($0, length($0) - length(cur) + 1) == cur { last = last $0 "\n"; next }
    	{ print }
    	END { printf "%s", last }
    ' | ${pkgs.fzf}/bin/fzf --ansi --no-sort --layout reverse --info hidden --no-scrollbar \
    	--ghost 'Pick a sesh' --prompt '⚡ ' --pointer '>' --with-shell '${pkgs.bash}/bin/bash -c' \
    	--bind 'q:transform:[[ -z $FZF_QUERY ]] && echo abort || echo "put(q)"')"
    [[ -n "$choice" ]] && exec sesh connect "$choice"
  '';
  # prompt for /journal-claude args, run it headless and page the result (q closes the popup)
  journalClaude = pkgs.writeShellScript "journal-claude-popup" ''
    set -e
    input="$(${pkgs.gum}/bin/gum input --placeholder "/journal-claude args (empty = today)" --prompt "📓 ")"
    out="$(mktemp)"
    trap 'rm -f "$out"' EXIT
    ${pkgs.gum}/bin/gum spin --title "Running /journal-claude $input..." -- \
    	sh -c 'claude "/journal-claude $1" --print >"$2" 2>&1' _ "$input" "$out" || true
    ${pkgs.less}/bin/less -R "$out"
  '';
  # prefix-r under vtmux: move the server onto the current binary (sessions survive), then
  # reload the config. vtmux-upgrade refuses to run inside a command list or a run-shell job,
  # so detach from the job and let it exit before upgrading. The profile path (not a store
  # path) resolves to the newest vtmux after `just apply`.
  vtmuxUpgradeAndReload = pkgs.writeShellScript "vtmux-upgrade-and-reload" ''
    tmux="${config.home.profileDirectory}/bin/tmux"
    (
    	sleep 0.3
    	if err="$("$tmux" vtmux-upgrade -b "$tmux" 2>&1)"; then
    		msg="upgraded vtmux ($("$tmux" display -p '#{vtmux_version}')), reloaded config"
    	else
    		msg="vtmux-upgrade failed: $err; reloaded config"
    	fi
    	"$tmux" source ~/.config/tmux/tmux.conf
    	"$tmux" display "$msg"
    ) >/dev/null 2>&1 </dev/null &
  '';
  # vtmux runs each pane's programs on a pty of their own behind a proxy, so #{pane_tty} only
  # shows the proxy (named after the pane's start command). Exit 0 if a running vim/fzf
  # descends from the pane pid ($1), using vim-tmux-navigator's name pattern.
  isVimPane = pkgs.writeShellScript "is-vim-pane" ''
    ps -A -o pid=,ppid=,state=,comm= | awk -v root="$1" '
    	{ ppid[$1] = $2; state[$1] = $3; comm[$1] = tolower($4); pids[++n] = $1 }
    	END {
    		for (i = 1; i <= n; i++) {
    			p = pids[i]
    			if (p == root || state[p] ~ /^[TXZ]/) continue
    			if (comm[p] !~ /(^|\/)g?\.?(view|l?n?vim?x?|fzf)(diff)?(-wrapped)?$/) continue
    			q = ppid[p]
    			while (q != "" && q != 0 && q != 1 && q != root) q = ppid[q]
    			if (q == root) exit 0
    		}
    		exit 1
    	}'
  '';
  # toggle-popup starts the popup's client as `exec tmux -S <popup-socket> ... >/dev/null`.
  # tmux's client draws on its terminal, but vtmux's client draws on stdout, so under vtmux
  # the popup only shows a cursor. Drop the redirect there.
  togglePopup =
    if cfg.vtmux.enable then
      pkgs.tmuxPlugins.tmux-toggle-popup.overrideAttrs
        (old: {
          postPatch = (old.postPatch or "") + ''
            substituteInPlace src/toggle.sh --replace-fail '")>/dev/null"' '")"'
          '';
        })
    else pkgs.tmuxPlugins.tmux-toggle-popup;
in
{
  options.tc.tmux = with types; {
    enable = mkEnableOption "tmux";
    disableAutoStarting = mkEnableOption "no autostart";
    theme = mkOption {
      type = enum [ "catppuccin" "dracula" "rose-pine" "powerkit" ];
      default = "catppuccin";
      description = "theme for tmux";
    };
    remote = mkEnableOption "is remote machine";
    useUnstable = mkEnableOption "tmux built from master (adds pane-border-type, not yet released)";
    vtmux = {
      enable = mkEnableOption "vtmux (https://github.com/martintrojer/vtmux) as tmux";
      # vtmux-only options, see https://github.com/martintrojer/vtmux/blob/main/docs/PAPERCUTS.md
      paneInactiveBlend = mkOption {
        type = nullOr str;
        default = null;
        example = "fg=bg/25,bg=bg/25";
        description = "`vtmux-pane-inactive-blend`: blend every cell of inactive panes toward these colours. null leaves it unset.";
      };
      paneActiveBlend = mkOption {
        type = nullOr str;
        default = null;
        example = "fg=bg/10,bg=bg/10";
        description = "`vtmux-pane-active-blend`: as paneInactiveBlend, for the active pane. null leaves it unset.";
      };
      kittyKeys = mkEnableOption "`vtmux-kitty-keys`: kitty keyboard protocol for programs that ask (Shift+Enter, C-i vs Tab, Esc vs Alt)";
      notifications = mkEnableOption "`vtmux-notifications`: forward OSC 9/777 desktop notifications to Ghostty clients";
      inbandResize = mkEnableOption "`vtmux-inband-resize`: in-band resize reports (mode 2048) for programs that ask";
      graphics = mkEnableOption "`vtmux-graphics`: kitty graphics for Ghostty clients without allow-passthrough";
      graphicsLimit = mkOption {
        type = nullOr ints.positive;
        default = null;
        example = 512;
        description = "`vtmux-graphics-limit` in MB (vtmux default 256). null leaves it unset.";
      };
    };
    package = mkOption {
      type = nullOr package;
      default =
        if cfg.vtmux.enable then pkgs.myPkgs.vtmux
        else if cfg.useUnstable then pkgs.myPkgs.tmuxPaneBorderType
        else pkgs.tmux;
      defaultText = literalExpression "pkgs.tmux";
      example = literalExpression "pkgs.myPkgs.vtmux";
      description = "tmux package to use";
    };
    paneBorderType = mkOption {
      type = nullOr (enum [ "joined" "separate" "separate-active" ]);
      default = null;
      example = "separate";
      description = ''
        How pane borders are drawn (tmux window option `pane-border-type`).
        Requires a tmux with https://github.com/tmux/tmux/pull/5433, i.e.
        `tc.tmux.useUnstable = true`. null leaves it unset.
      '';
    };
    sidebar = mkOption {
      type = nullOr (enum [ "party-hud" "multiplexer-sidebar" ]);
      default = null;
      description = ''
        Sidebar toggled with `prefix a a` (starts hidden):
        party-hud (https://github.com/mangow314/party-hud) or
        multiplexer-sidebar (https://github.com/milanglacier/multiplexer-sidebar).
      '';
    };
    cliptool = mkOption {
      type = str;
      default = "auto";
      description = "override the extrakto_clip_tool";
    };
  };

  config = mkIf cfg.enable {
    assertions = [{
      assertion = !(cfg.vtmux.enable && cfg.useUnstable);
      message = "tc.tmux: vtmux and useUnstable are mutually exclusive";
    }];

    # install grealpath = coreutils/bin/realpath, needed for tmux-file-picker on macOS
    home.packages = mkIf pkgs.stdenv.hostPlatform.isDarwin (
      let
        grealpath = pkgs.runCommand "grealpath" { } ''
                mkdir -p $out/bin
                cat > $out/bin/grealpath <<EOF
          #!/bin/sh
          exec ${pkgs.coreutils}/bin/realpath "\$@"
          EOF
          chmod +x $out/bin/grealpath
        '';
      in
      [ grealpath ]
    );

    xdg.configFile."tmux/${remoteConfigFile}".text = ''
      # set-option -g status-position bottom
      # c-, seems broken through one tmux session to another
      bind-key "C-k" display-popup -E -w 40% "${seshPicker}"
    '';

    programs.tmux = {
      enable = true;
      package = cfg.package;
      clock24 = true;
      baseIndex = 1;
      keyMode = "vi";
      mouse = true;
      shortcut = "Space";
      extraConfig = ''
        # https://github.com/wez/wezterm/discussions/4680
        set -g default-terminal "tmux-256color"
        set -ag terminal-overrides ",xterm-256color:RGB"

        # forward modifier+Enter (and other extended keys) via CSI u to focused app.
        # NB: `on` (negotiated), not `always` (unconditional). `always` makes tmux
        # rewrite the entire escape stream and mangles Ghostty's XTVERSION DCS reply,
        # leaking "ghostty 1.2.0" into neovim. csi-u format + xterm*-only scope.
        set -s extended-keys on
        set -s extended-keys-format csi-u
        set -as terminal-features 'xterm*:extkeys'

        # image support
        set -gq allow-passthrough on
        set -g visual-activity off

        # undercurls: https://github.com/folke/tokyonight.nvim#fix-undercurls-in-tmux
        set -as terminal-overrides ',*:Smulx=\E[4::%p1%dm'  # undercurl support
        set -as terminal-overrides ',*:Setulc=\E[58::2::%p1%{65536}%/%d::%p1%{256}%/%{255}%&%d::%p1%{255}%&%d%;m'  # underscore colours - needs tmux-3.0

        set-option -g status-position top
        set-option -g set-clipboard on
        set-option -g detach-on-destroy off

        set -g renumber-windows on       # No gaps after closing windows

        ${optionalString ligEnabled ''
        # default format, except lig panes: lig mirrors the app on its inner pty in its argv, but
        # on macOS #{pane_current_command} is the kernel's process name (fixed at exec), so it
        # stays "lig". fish inside lig publishes the running command as @lig_cmd (see below).
        set -g automatic-rename-format '#{?pane_in_mode,[tmux],#{?#{==:#{pane_current_command},lig},#{?@lig_cmd,#{@lig_cmd},lig},#{pane_current_command}}}#{?pane_dead,[dead],}'
        ''}

        ${optionalString (cfg.paneBorderType != null) ''
        # https://github.com/tmux/tmux/pull/5433 — -q so stock tmux ignores it silently
        set -wgq pane-border-type ${cfg.paneBorderType}
        ''}

        ${optionalString cfg.vtmux.enable (
          let
            onOff = b: if b then "on" else "off";
            vt = cfg.vtmux;
          in
          ''
          # vtmux-only options
          set -s vtmux-kitty-keys ${onOff vt.kittyKeys}
          set -s vtmux-notifications ${onOff vt.notifications}
          set -s vtmux-inband-resize ${onOff vt.inbandResize}
          set -s vtmux-graphics ${onOff vt.graphics}
          ${optionalString (vt.graphicsLimit != null) "set -s vtmux-graphics-limit ${toString vt.graphicsLimit}"}
          ${optionalString (vt.paneInactiveBlend != null) "set -g vtmux-pane-inactive-blend '${vt.paneInactiveBlend}'"}
          ${optionalString (vt.paneActiveBlend != null) "set -g vtmux-pane-active-blend '${vt.paneActiveBlend}'"}
          # vtmux defaults popups to bg=themedarkgrey; keep the terminal background instead
          set -g popup-style bg=default
          set -g popup-border-style bg=default
          # vim-tmux-navigator: its `ps -t #{pane_tty}` check misses vim under vtmux, find it by pane pid
          bind -n C-h if-shell "${isVimPane} #{pane_pid}" "send-keys C-h" "select-pane -L"
          bind -n C-j if-shell "${isVimPane} #{pane_pid}" "send-keys C-j" "select-pane -D"
          bind -n C-k if-shell "${isVimPane} #{pane_pid}" "send-keys C-k" "select-pane -U"
          bind -n C-l if-shell "${isVimPane} #{pane_pid}" "send-keys C-l" "select-pane -R"
          ''
        )}

        bind-key x kill-pane # skip "kill-pane 1? (y/n)" prompt

        # https://github.com/samoshkin/tmux-config/blob/af2efd9561f41f30c51c9deeeab9451308c4086b/tmux/yank.sh
        yank="${tmux/yank.sh}"

        # Remap keys which perform copy to pipe copied text to OS clipboard
        bind -T copy-mode-vi Enter send-keys -X copy-pipe-and-cancel "$yank"
        bind -T copy-mode-vi y send-keys -X copy-pipe-and-cancel "$yank"
        bind -T copy-mode-vi Y send-keys -X copy-pipe-and-cancel "$yank; tmux paste-buffer"
        bind -T copy-mode-vi C-j send-keys -X copy-pipe-and-cancel "$yank"
        bind-key -T copy-mode-vi D send-keys -X copy-end-of-line \;\
            run "tmux save-buffer - | $yank"
        bind-key -T copy-mode-vi A send-keys -X append-selection-and-cancel \;\
            run "tmux save-buffer - | $yank"

        set -g @extrakto_clip_tool_run tmux_osc52
        set -g @extrakto_clip_tool ${cfg.cliptool}

        unbind r
        ${if cfg.vtmux.enable
          then "bind r run-shell -b ${vtmuxUpgradeAndReload}"
          else ''bind r 'source ~/.config/tmux/tmux.conf; display "reloaded config"' ''}

        # Vim style pane selection
        bind h select-pane -L
        bind j select-pane -D
        bind k select-pane -U
        bind l select-pane -R
        # previous / next window (ghostty cmd+h / cmd+l); builtin `n` is taken by zk
        bind -r H previous-window
        bind -r L next-window

        # Join marked pane (builtin: prefix m marks, prefix M clears) next to current
        bind J join-pane
        # move window
        bind C-m display-popup -E -w 40% -h 40% -b rounded 'tmux move-window -t "$(tmux list-sessions -F "#{session_name}" | fzf)"'
        # break pane into a new window
        bind C-b break-pane

        bind Space last-window
        bind C-Space last-window

        bind-key -r -T prefix       S-Up              resize-pane -U 5
        bind-key -r -T prefix       S-Down            resize-pane -D 5
        bind-key -r -T prefix       S-Left            resize-pane -L 5
        bind-key -r -T prefix       S-Right           resize-pane -R 5
        bind-key -r -T prefix       Up                resize-pane -U
        bind-key -r -T prefix       Down              resize-pane -D
        bind-key -r -T prefix       Left              resize-pane -L
        bind-key -r -T prefix       Right             resize-pane -R

        bind C-v select-layout main-vertical
        bind C-h select-layout main-horizontal

        bind '"' split-window -v -c "#{pane_current_path}"
        bind % split-window -h -c "#{pane_current_path}"

        # remote / nested session support.
        # inspired by: https://github.com/samoshkin/tmux-config/blob/95efd543846a27cd2127496b74fd4f4da94f4a31/tmux/tmux.conf

        if-shell 'test -n "$SSH_CLIENT"' 'source-file ~/.config/tmux/${remoteConfigFile}'

        bind -T root F12 \
          set prefix None \;\
          set key-table off \;\
          if -F '#{pane_in_mode}' 'send-keys -X cancel' \;\
          set status-bg '${disabledBg}' \;\
          refresh-client -S \;\

        bind -T off F12 \
          set -u prefix \;\
          set -u key-table \;\
          set -u status-style \;\
          set status-bg '${enabledBg}' \;\
          refresh-client -S

        bind-key -T root F11 set-option -g status

        # toggle between two sessions
        bind -T prefix \\ switch-client -l

        # default-command was set to 'reattach-to-user-namespace -l /bin/sh' for some unknown reason
        set -g default-command ""

        bind C-f display-popup -E "${tmuxFilePicker}/tmux-file-picker -g"
        bind C-d display-popup -E "${tmuxFilePicker}/tmux-file-picker -g -d"

        # popup
        set -g  @popup-autostart on
        set -gF @popup-id-format "{popup_name}"
        bind C-p run "#{@popup-toggle} -Ed'#{pane_current_path}' -w90% -h90% --name=process_info btm"

        ${optionalString (cfg.sidebar == "party-hud") ''
        # party-hud: the plugin binds single prefix keys (loaded above); move toggle/next under a `prefix a` table
        unbind C-t
        bind -T party a run-shell -b "${partyToggleFocus} '#{window_id}'"
        bind -T party n run-shell -b "${partyCmd} --next"
        ''}
        ${optionalString (cfg.sidebar == "multiplexer-sidebar") ''
        # multiplexer-sidebar: `prefix a a` toggles the sidebar pane, `prefix a d` opens the dashboard
        set -g focus-events on
        bind -T party a run-shell -b "${multiplexerSidebarToggle} '#{window_id}'"
        bind -T party d display-popup -E -w 80% -h 80% -d '#{pane_current_path}' "${multiplexerSidebar}/bin/multiplexer-sidebar --client '#{client_name}'"
        ''}
        bind a switch-client -T party
        bind -T party j display-popup -E -w 80% -h 80% -T " journal-claude " "${journalClaude}"

        bind-key "C-," display-popup -E -w 40% "${seshPicker}"
      '';
      plugins = with pkgs.tmuxPlugins; [
        togglePopup
        vim-tmux-navigator
        extrakto # https://github.com/laktak/extrakto
        sensible
        (mkIf (cfg.sidebar == "party-hud") {
          plugin = partyHud;
          extraConfig = ''
            set -g @party_key_popup 'C-a'
          '';
        })
        {
          plugin = fuzzback; # https://github.com/roosta/tmux-fuzzback
          extraConfig = ''
            set -g @fuzzback-bind s
            set -g @fuzzback-popup 1
            set -g @fuzzback-popup-size '100%'
            set -g @fuzzback-hide-preview 1
          '';
          # TODO: Look into fzf binds: https://github.com/roosta/tmux-fuzzback?tab=readme-ov-file#finder-bind
          # e.g. copy content, paste into new nvim instance
        }
        (mkIf (cfg.theme == "dracula") {
          plugin = dracula;
          extraConfig = ''
            set -g @dracula-plugins "ssh-session time"
            set -g @dracula-show-powerline true
            set -g @dracula-show-battery false
            set -g @dracula-show-left-icon session
            set -g @dracula-time-format "W%V %Y-%m-%d %H:%M"
          '';
        })
        (mkIf (cfg.theme == "catppuccin")
          (
            let
              modules_right = if cfg.remote then "application session directory user host date_time" else "application session directory date_time";
            in
            {
              plugin = catppuccin;
              extraConfig = ''
                set -g @catppuccin_window_default_text "#W"
                set -g @catppuccin_window_status_enable "yes"
                set -g @catppuccin_window_status_icon_enable "yes"
                set -g @catppuccin_status_modules_right "${modules_right}"
                set -g @catppuccin_date_time "W%V %Y-%m-%d %H:%M"
              '';
            }
          ))
        (mkIf (cfg.theme == "rose-pine")
          (
            let
              remote_lines =
                if cfg.remote then ''
                  set -g @rose_pine_host 'on'
                  set -g @rose_pine_user 'on'
                ''
                else "";
            in
            {
              plugin = rose-pine;
              extraConfig = ''
                set -g @rose_pine_variant 'main'
                set -g @rose_pine_date_time 'W%V %Y-%m-%d %H:%M'
                set -g @rose_pine_date 'on'
                set -g @rose_pine_directory 'on' # Turn on the current folder component in the status bar
                set -g @rose_pine_disable_active_window_menu 'on' # Disables the menu that shows the active window on the left
                set -g @rose_pine_default_window_behavior 'on' # Forces tmux default window list behaviour
                set -g @rose_pine_show_current_program 'on' # Forces tmux to show the current running program as window name
                set -g @rose_pine_show_pane_directory 'on' # Forces tmux to show the current directory as window name

                ${remote_lines}
              '';
            }
          ))
        (mkIf (cfg.theme == "powerkit")
          {
            plugin = mkTmuxPlugin {
              pluginName = "powerkit";
              version = "v7.7.2";
              rtpFilePath = "tmux-powerkit.tmux";
              src = pkgs.fetchFromGitHub {
                owner = "fabioluciano";
                repo = "tmux-powerkit";
                rev = "03dfcab5755c40f2a07a13bcdef8315f8ec7aea2";
                hash = "sha256-dGxDiH5Xs4mmjB3KC86JkHGK1KpCyyEUVAPdIEY3ldo=";
              };
              meta = {
                homepage = "https://github.com/fabioluciano/tmux-powerkit/";
                description = "A powerful, modular tmux status bar framework with 33+ built-in plugins for displaying system information, development tools, security monitoring, and media status. Ships with beautiful themes including Tokyo Night and Kiribyte.";
                license = lib.licenses.mit;
              };
            };
            extraConfig = ''
              # Theme selection
              set -g @powerkit_theme 'kiribyte'

              # Auto-detect OS icon
              set -g @powerkit_session_icon 'auto'

              # Enable plugins
              set -g @powerkit_plugins 'battery,cpu,memory,netspeed,ping,weather,datetime'

              set -g @powerkit_plugin_datetime_format 'W%V %Y-%m-%d %H:%M'
              set -g @powerkit_plugin_datetime_show_week 'false'

              set -g @powerkit_plugin_weather_location '56.1561952,9.5313956'
            '';

          }
        )
      ];
    };

    programs.zsh.initContent = lib.mkOrder 550 (if cfg.disableAutoStarting then "" else ''
      export ZSH_TMUX_AUTOQUIT=false
      export ZSH_TMUX_AUTOSTART=true
      export ZSH_TMUX_UNICODE=true
      export ZSH_TMUX_CONFIG=~/.config/tmux/tmux.conf

      # starting shell from ssh and tmux is not running
      if [[ -n $SSH_CONNECTION && -z "$TMUX" ]]; then
        echo "autostarting tmux"
        export ZSH_TMUX_AUTOQUIT=true
        if [ ! -S ~/.ssh/ssh_auth_sock ] && [ -S "$SSH_AUTH_SOCK" ]; then
          echo "forwarding ssh-agent"
          ln -sf $SSH_AUTH_SOCK /tmp/ssh-agent-${usercfg.username}-tmux
        fi
        export SSH_AUTH_SOCK=/tmp/ssh-agent-${usercfg.username}-tmux
      fi
    '');

    programs.fish = {
      interactiveShellInit = lib.mkMerge [
        # in a lig pane, tmux only sees `lig` (see automatic-rename-format): publish the running
        # command as the pane option @lig_cmd instead
        (mkIf ligEnabled ''
          if set -q TMUX_PANE; and test -n "$LIG_TTY"; and test "$LIG_TTY" = (tty)
            function __lig_tmux_cmd --on-event fish_preexec
              # first word, skipping `VAR=value` prefixes
              set -l cmd (string split -n ' ' -- $argv[1] | string match -rv '^\w+=')[1]
              test -n "$cmd"; or return
              command tmux set -p -t $TMUX_PANE @lig_cmd (path basename -- $cmd) 2>/dev/null
            end
            function __lig_tmux_shell --on-event fish_postexec
              command tmux set -p -t $TMUX_PANE @lig_cmd fish 2>/dev/null
            end
            command tmux set -p -t $TMUX_PANE @lig_cmd fish 2>/dev/null
          end
        '')
        (lib.mkOrder 5000 (if cfg.disableAutoStarting then "" else ''
          # disable the tmux.fish plugin autostart — we handle it ourselves with sesh
          set fish_tmux_autostart false
          set -q fish_tmux_autostarted; or set -gx fish_tmux_autostarted false
          set fish_tmux_autoquit false

          if test -n "$SSH_CONNECTION"; and test -z "$TMUX"
            set fish_tmux_autoquit true

            # ssh agent forwarding
            set fish_tmux_ssh_auth_sock /tmp/ssh-agent-${usercfg.username}-tmux
            if test -S $SSH_AUTH_SOCK
              echo "fish: forwarding ssh agent"
              ln -sf $SSH_AUTH_SOCK $fish_tmux_ssh_auth_sock
            end
            set -gx SSH_AUTH_SOCK $fish_tmux_ssh_auth_sock
          end

          # sesh-integrated tmux autostart
          if test -z "$TMUX" \
              && test -z "$INSIDE_EMACS" && test -z "$EMACS" \
              && test -z "$VIM" && test -z "$NVIM" \
              && test -z "$INTELLIJ_ENVIRONMENT_READER" \
              && test -z "$VSCODE_RESOLVING_ENVIRONMENT" \
              && test "$TERM_PROGRAM" != vscode \
              && test "$TERM_PROGRAM" != zed \
              && test "$TERMINAL_EMULATOR" != JetBrains-JediTerm \
              && test "$fish_tmux_autostarted" != true

            set -gx fish_tmux_autostarted true

            if command tmux list-sessions 2>/dev/null | command grep -q .
              # existing sessions — let user pick via sesh
              set selected (sesh list -i | ${pkgs.fzf}/bin/fzf --ansi --no-sort --layout reverse --height 50 \
                --info hidden --no-scrollbar --ghost 'Pick a sesh' --prompt '⚡ ' --pointer '>' \
                --with-shell '${pkgs.bash}/bin/bash -c' \
                --bind 'q:transform:[[ -z $FZF_QUERY ]] && echo abort || echo "put(q)"')
              if test -n "$selected"
                sesh connect "$selected"
              else
                # user cancelled — create new default session
                command tmux new-session
              end
            else
              # no sessions — create new default session
              command tmux new-session
            end

            if test "$fish_tmux_autoquit" = true
              kill $fish_pid
            end
          end
        ''))
      ];
      plugins = [
        {
          name = "tmux";
          src = pkgs.fetchFromGitHub {
            owner = "budimanjojo";
            repo = "tmux.fish";
            rev = "db0030b7f4f78af4053dc5c032c7512406961ea5";
            sha256 = "sha256-rRibn+FN8VNTSC1HmV05DXEa6+3uOHNx03tprkcjjs8";
          };
        }
      ];


    };

    programs.zsh.oh-my-zsh.plugins = [ "tmux" ];
  };
}
