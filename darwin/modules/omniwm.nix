{ config, pkgs, lib, ... }:

with lib;

# OmniWM tiling window manager (https://github.com/OmniNull/OmniWM), set up to
# behave like tc.aerospace: same letter workspaces, alt-based keys and app
# placement, Dwindle (BSP) layout, no workspace bar.
#
# Writes ~/.config/omniwm/init.luau (store symlink) and settings.luau (a
# writable copy, reset on every activation: OmniWM's own saves last until the
# next `just apply`, so make lasting changes here). Docs:
# https://omniwm.app/config/settings-reference/ and /config/init-luau/

let
  cfg = config.tc.omniwm;

  shared = import ./wm-workspaces.nix { inherit lib; };

  # OmniWM workspace names are numbers ("1".."18"); the letter is the display
  # name, which sketchybar shows.
  numbered = imap1 (n: letter: { number = n; inherit letter; }) shared.letters;
  numberOf = listToAttrs (map (w: nameValuePair w.letter w.number) numbered);

  # OmniWM wants a stable UUID per workspace/override row; derive one.
  uuid = seed:
    let h = toUpper (builtins.hashString "sha256" seed);
    in "${substring 0 8 h}-${substring 8 4 h}-4${substring 13 3 h}-8${substring 17 3 h}-${substring 20 12 h}";

  rgb = red: green: blue: { inherit red green blue; alpha = 1.0; };

  # Focused-window border looks (tc.omniwm.borderStyle), merged into
  # settings.borders.
  borderStyles = {
    # solid light grey, the old jankyborders active colour 0xffe1e3e4
    plain = {
      color = rgb 0.8824 0.8902 0.8941;
    };
    # blue-to-green gradient with a soft green glow (picked in OmniWM's
    # Settings window). The gradient replaces the solid colour, which only
    # shows if the gradient is turned off.
    glow = {
      color = rgb 0.948 0.551 0.891;
      gradient = {
        enabled = true;
        direction = "topLeftToBottomRight";
        start = rgb 0.0 0.4 1.0;
        "end" = rgb 0.0 1.0 0.7;
      };
      glow = {
        enabled = true;
        radius = 9.0;
        opacity = 0.3;
        color = rgb 0.0 0.907 0.396;
      };
    };
  };

  settings = {
    general = {
      defaultLayoutType = "dwindle";
      ipcEnabled = true; # omniwmctl, used by sketchybar's workspace plugin
      updateChecksEnabled = false; # updates come through pkgs/omniwm.nix
    };
    focus = {
      # aerospace: on-focus-changed = move-mouse window-lazy-center
      moveMouseToFocusedWindow = true;
      # aerospace: focus --boundaries-action wrap-around-all-monitors
      crossesMonitorAtEdge = true;
    };
    gaps = {
      size = 2;
      outer = {
        left = 2;
        right = 2;
        inherit (cfg.gaps) top bottom;
      };
    };
    borders = borderStyles.${cfg.borderStyle} // {
      enabled = true;
      width = 4.0;
      inactiveWindowDimming = {
        enabled = cfg.dimInactive.enable;
        inherit (cfg.dimInactive) strength;
        direction = "dark";
      };
    };
    workspaceBar.enabled = cfg.workspaceBar;
    statusBar = {
      enabled = true;
      showWorkspaceName = false;
    };
    # A supplied list unassigns every omitted global action, which clears
    # OmniWM's default shortcuts (Option+1-9 would eat #, { and } on the
    # British layout). Undo/redo keep theirs unless listed. All keys are
    # bound in init.luau.
    hotkeys = [
      { id = "undo"; binding = "Unassigned"; }
      { id = "redo"; binding = "Unassigned"; }
    ];
    workspaces = map
      (w: {
        id = uuid "omniwm-workspace-${w.letter}";
        name = toString w.number;
        displayName = w.letter;
        # explicit: OmniWM resolves "default" at startup and saves the result,
        # which fails on the read-only file
        layoutType = "dwindle";
        monitorAssignment.type = "main";
      })
      numbered;
    monitorDwindleOverrides = map
      (d: {
        id = uuid "omniwm-dwindle-${d.uuid}";
        monitorName = d.name;
        monitorDisplayUUID = d.uuid;
        singleWindowFit = d.singleWindowFit;
      } // optionalAttrs (d.splitRatio != null) {
        defaultSplitRatio = d.splitRatio;
      })
      cfg.displayOverrides;
    monitorNiriOverrides = map
      (d: {
        id = uuid "omniwm-niri-${d.uuid}";
        monitorName = d.name;
        monitorDisplayUUID = d.uuid;
        centerFocusedColumn = "always";
        # off: it also centres the whole strip whenever every column fits,
        # which split the unused share between both sides; the master script
        # places the view itself
        alwaysCenterSingleColumn = false;
        defaultContainerPrimarySpan = d.niriColumnSpan;
        singleWindowFit = "container_primary_span";
      })
      niriDisplays;
  };

  niriDisplays = filter (d: d.niri) cfg.displayOverrides;

  lua = generators.toLua { };

  # Layout follows the display: the current workspace becomes Niri on a
  # tc.omniwm.displayOverrides display with niri = true, Dwindle elsewhere.
  # OmniWM only sets the layout of the workspace you're on, so this runs
  # whenever that can change.
  niriSync = optionalString (niriDisplays != [ ]) ''

    ---- layout follows the display: Niri on ${concatMapStringsSep ", " (d: d.name) niriDisplays}
    -- display uuid -> master column width (percent)
    local niriSpans = ${lua (listToAttrs (map (d: nameValuePair d.uuid (d.niriColumnSpan * 100)) niriDisplays))}
    -- the current workspace's row, and its display's master width if that
    -- display uses Niri
    local function currentWorkspace(e)
        local spans = {}
        for _, m in e.monitors or {} do
            if m.uuid and niriSpans[m.uuid] then
                spans[m.id] = niriSpans[m.uuid]
            end
        end
        for _, w in e.workspaces or {} do
            if w.current then
                return w, w.monitor and spans[w.monitor]
            end
        end
        return nil, nil
    end
    local lastMaster = {} -- workspace -> focused column/column count last sized
    local function syncLayout(e)
        local w, span = currentWorkspace(e)
        if not (w and w.monitor and w.layout) then return end
        local want = if span and not wm.store.get("dwindle." .. w.name) then "niri" else "dwindle"
        if w.layout ~= want then
            lastMaster[w.name] = nil -- widths reset with the layout
            wm.dispatch(wm.cmd.setWorkspaceLayout(want))
        end
    end

    -- master follows focus: on a Niri display the focused column gets the
    -- master width and every other column splits the rest evenly between the
    -- two sides (25/50/25), with the focused column centred (the last column
    -- is aligned right instead, so no space is left on the right).
    applyMaster = function(e, force)
        local w, span = currentWorkspace(e)
        if not (w and span and w.layout == "niri") then return end
        local focused = w.focusedWindow or e.windowId or e.id
        local first, order, focusedColumn = {}, {}, nil
        for _, row in e.workspaceWindows or {} do
            if row.column then
                if not first[row.column] then
                    first[row.column] = row.id
                    table.insert(order, row.column)
                end
                if row.id == focused then
                    focusedColumn = row.column
                end
            end
        end
        if not focusedColumn or #order > 64 then return end
        local signature = focusedColumn .. "/" .. #order
        if not force and lastMaster[w.name] == signature then return end
        lastMaster[w.name] = signature
        local side = string.format("%.3f%%", (100 - span) / 2)
        for _, column in order do
            local width = if column == focusedColumn then string.format("%.3f%%", span) else side
            wm.dispatch("window", "set-container-primary-span", first[column], width)
        end
        -- Place the view: centre the master, except that centring the last
        -- column would leave its side's share empty on the right, so that one
        -- is aligned to the right edge. With two windows the unused share is
        -- then always on the left.
        if #order >= 2 and focusedColumn == math.max(table.unpack(order)) then
            wm.dispatch(wm.cmd.alignColumn("right"))
        else
            wm.dispatch(wm.cmd.alignColumn("center"))
        end
    end
    -- layout.changed also catches settings.luau reloads (e.g. `just apply`
    -- resetting it), which put every workspace back to Dwindle
    onEvent({ "workspace.active", "monitor.focused", "monitor.added", "monitor.removed", "workspace.move_to_monitor", "config.reloaded", "layout.changed" }, syncLayout)

    -- Option+Shift+/ on a Niri display: switch this workspace to Dwindle and
    -- keep it there (remembered per workspace), or back to Niri
    toggleNiri = function(ctx)
        local w, span = currentWorkspace(ctx)
        if not (w and span) then return false end
        local key = "dwindle." .. w.name
        lastMaster[w.name] = nil
        if w.layout == "niri" then
            wm.store.set(key, true)
            wm.dispatch(wm.cmd.setWorkspaceLayout("dwindle"))
        else
            wm.store.clear(key)
            wm.dispatch(wm.cmd.setWorkspaceLayout("niri"))
        end
        return true
    end
    onEvent({ "window.active", "workspace.active", "window.open", "window.close", "layout.changed" }, function(e)
        applyMaster(e, false)
    end)
  '';

  settingsFile = pkgs.writeText "omniwm-settings.luau" ''
    -- Generated by darwin/modules/omniwm.nix; edit that instead. OmniWM saves
    -- runtime changes here; `just apply` puts this version back.
    return ${lua settings}
  '';

  workspaceKeys = concatMapStrings
    (w: ''
      wm.keymap.set("Option+${w.letter}", wm.cmd.switchWorkspace(${toString w.number}))
      wm.keymap.set("Option+Shift+${w.letter}", moveAndFollow(${toString w.number}))
    '')
    numbered;

  appRules = concatStrings (mapAttrsToList
    (bundleId: letter: ''
      wm.rule { bundleId = "${bundleId}", assignToWorkspace = "${toString numberOf.${letter}}", assignToWorkspaceForAllWindows = true }
    '')
    shared.appWorkspaces);

  appKeys = concatMapStrings
    (a: ''
      appShortcut(${lua a.chord}, ${lua a.name}, ${lua a.bundleId}, ${lua a.onlySwitch})
    '')
    cfg.appShortcuts;

  workspaceChangeHook = optionalString (cfg.workspaceChangeCommand != [ ]) ''
    -- tell e.g. sketchybar about the new workspace, by letter
    local workspaceChangeCommand = ${lua cfg.workspaceChangeCommand}
    -- with the current workspace's letter and layout (niri/dwindle); runs on
    -- layout.changed too, since the layout can change after the switch
    onEvent({ "workspace.active", "layout.changed", "config.reloaded" }, function(e)
        for _, w in e.workspaces or {} do
            if w.current then
                local argv = table.clone(workspaceChangeCommand)
                table.insert(argv, "FOCUSED_WORKSPACE=" .. (letters[w.name] or w.displayName or w.name))
                table.insert(argv, "WM_LAYOUT=" .. (w.layout or ""))
                wm.launch(argv)
                return
            end
        end
    end)
  '';

  initLua = ''
        -- Generated by darwin/modules/omniwm.nix; edit that instead.
        local wm = omniwm

        -- event handlers, registered once per event at the end (OmniWM's
        -- docs don't say whether an event can have several)
        local handlers = {}
        -- set below when a display uses Niri
        local applyMaster: ((any, boolean) -> ())? = nil
        local toggleNiri: ((any) -> boolean)? = nil
        local function onEvent(events, handler)
            for _, event in events do
                handlers[event] = handlers[event] or {}
                table.insert(handlers[event], handler)
            end
        end

        -- workspace number -> letter
        local letters = ${lua (listToAttrs (map (w: nameValuePair (toString w.number) w.letter) numbered))}

        ---- workspaces: Option+<letter> switches, Option+Shift+<letter> moves the window and follows it
        local function moveAndFollow(n: number)
            return function(ctx)
                wm.dispatch(wm.cmd.moveToWorkspace(n))
                wm.dispatch(wm.cmd.switchWorkspace(n))
            end
        end
        ${workspaceKeys}
        wm.keymap.set("Option+Tab", wm.cmd.switchWorkspace("back-and-forth"))

        ---- focus and move with hjkl
        for key, dir in { H = "left", J = "down", K = "up", L = "right" } do
            wm.keymap.set("Option+" .. key, wm.cmd.focus(dir))
            -- swaps the whole tile; Dwindle's plain move joins tiles into tab groups
            wm.keymap.set("Option+Shift+" .. key, wm.cmd.moveColumn(dir))
        end

        ---- layout
        wm.keymap.set("Option+Slash", wm.cmd.toggleSplit())
        -- accordion: all of the workspace's windows in one Dwindle tab group,
        -- stacked with only the focused one shown (Option+J/K step through them).
        -- Pressing it again moves each window but the first out of the group to
        -- the right, so Dwindle tiles them again. That goes through Dwindle's own
        -- move, which (unlike replacing the tree) tolerates minimum sizes that
        -- don't fit, e.g. Outlook's 930pt next to another window on the laptop.
        local function accordion(ctx)
            local tree = ctx.dwindle
            if not tree then return end
            local members, leaves = {}, 0
            for _, node in tree.nodes do
                if node.kind == "leaf" then
                    leaves += 1
                    for _, id in node.members do
                        table.insert(members, id)
                    end
                end
            end
            if #members < 2 then return end
            if leaves > 1 then
                wm.dispatch("dwindle", "replace", {
                    workspaceId = tree.workspaceId, revision = tree.revision, preselect = tree.preselect,
                    nodes = { { kind = "leaf", members = members, active = table.find(members, ctx.windowId) or 1 } },
                })
                return
            end
            for i = 2, #members do
                wm.dispatch("window", "focus", members[i])
                wm.dispatch(wm.cmd.move("right"))
            end
            if ctx.windowId and table.find(members, ctx.windowId) then
                wm.dispatch("window", "focus", ctx.windowId)
            end
        end

        -- Option+Shift+/: on a Niri display (the ultrawide) switch the
        -- workspace between Niri and Dwindle; elsewhere the accordion
        wm.keymap.set("Option+Shift+Slash", function(ctx)
            if toggleNiri and toggleNiri(ctx) then return end
            accordion(ctx)
        end, { reads = { "dwindle", "workspaces", "monitors", "details" }, label = "Accordion / Niri-Dwindle" })
    ${niriSync}
        ---- service mode: one key, then back to normal (Escape leaves)
        local service = wm.keymap.mode("service", { oneShot = true })
        wm.keymap.set("Option+Shift+Semicolon", service)
        wm.keymap.set("R", wm.cmd.balanceSizes(), { mode = "service" })
        wm.keymap.set("F", wm.cmd.toggleFocusedWindowFloating(), { mode = "service" })
        wm.keymap.set("Delete", function(ctx)
            for _, w in ctx.workspaceWindows or {} do
                if w.id ~= ctx.windowId then
                    wm.dispatch("window", "close", w.id)
                end
            end
        end, { mode = "service", reads = { "workspaceWindows" }, label = "Close other windows" })

        ---- hyper (was skhd + aerospace)
        local function moveWorkspaceToMonitor(dir)
            return function(ctx)
                -- force: every workspace is assigned to the main display
                wm.dispatch("workspace", "move-to-monitor", ctx.workspace, dir, { force = true })
            end
        end
        wm.keymap.set("Hyper+Q", moveWorkspaceToMonitor("left"))
        wm.keymap.set("Hyper+W", moveWorkspaceToMonitor("right"))
        wm.keymap.set("Hyper+F", wm.cmd.toggleFullscreen())
        wm.keymap.set("Hyper+Left Arrow", wm.cmd.resize("horizontal", "shrink"))
        wm.keymap.set("Hyper+Right Arrow", wm.cmd.resize("horizontal", "grow"))

        ---- app shortcuts (was skhd + aero-traffic-control): focus the app's
        ---- first window, cycle its windows when it already has focus, open it
        ---- when it has none (unless onlySwitch)
        local function appShortcut(chord: string, name: string, bundleId: string, onlySwitch: boolean)
            wm.keymap.set(chord, function(ctx)
                local ids = {}
                for _, w in ctx.windows or {} do
                    if w.bundleId == bundleId then
                        table.insert(ids, w.id)
                    end
                end
                if #ids == 0 then
                    if not onlySwitch then
                        wm.openApp(bundleId)
                    end
                    return
                end
                local i = table.find(ids, ctx.windowId)
                wm.dispatch("window", "focus", ids[if i then (i % #ids) + 1 else 1])
            end, { reads = { "windows" }, label = name })
        end
        ${appKeys}
        ---- app -> workspace
        ${appRules}
        ${workspaceChangeHook}
        for event, list in handlers do
            wm.on(event, function(e)
                for _, handler in list do
                    handler(e)
                end
            end, { reads = { "workspaces", "monitors", "workspaceWindows", "columns", "details" } })
        end
  '';
in
{
  options.tc.omniwm = with types; {
    enable = mkEnableOption "OmniWM tiling window manager https://github.com/OmniNull/OmniWM";

    hideMenuBar = mkOption {
      type = bool;
      default = false;
      description = "Hide the menu bar (equivalent to setting _HIHideMenuBar to true)";
    };

    workspaceBar = mkOption {
      type = bool;
      default = false;
      description = "Show OmniWM's own workspace bar";
    };

    borderStyle = mkOption {
      type = enum [ "plain" "glow" ];
      default = "plain";
      description = "look of the focused window's border: plain light grey, or a gradient with a glow";
    };

    dimInactive = {
      enable = mkEnableOption "dimming every window but the focused one";
      strength = mkOption {
        type = float;
        default = 0.1;
        description = "how far inactive windows move toward black, 0 to 1";
      };
    };

    displayOverrides = mkOption {
      description = ''
        Per-display Dwindle settings, e.g. a centred single window on an
        ultrawide. OmniWM matches displays by UUID: see `omniwmctl query
        displays` or Settings > Layouts.
      '';
      default = [ ];
      type = listOf (submodule {
        options = {
          name = mkOption { type = str; description = "display name"; };
          uuid = mkOption { type = str; description = "display UUID"; };
          singleWindowFit = mkOption {
            type = str;
            default = "fill";
            example = "2560x1440";
            description = "size of a window alone on a workspace: fill or WIDTHxHEIGHT";
          };
          splitRatio = mkOption {
            type = nullOr float;
            default = null;
            example = 1.5;
            description = "Dwindle split ratio; above 1.0 makes the first window larger";
          };
          niri = mkOption {
            type = bool;
            default = false;
            description = ''
              Use Niri on this display: a workspace switches to Niri when it
              is shown here and back to Dwindle elsewhere. The focused column
              is the centred master at niriColumnSpan; the others share the
              rest (0.5 gives 25/50/25).
            '';
          };
          niriColumnSpan = mkOption {
            type = float;
            default = 0.5;
            description = "width of the focused (master) Niri column and of a lone window, as a share of the display";
          };
        };
      });
    };

    gaps = {
      # OmniWM measures the top gap from the top of the display and subtracts
      # the menu bar, so 32 is 2 below a 30pt menu bar.
      top = mkOption {
        type = int;
        default = 32;
        description = "outer top gap, from the top edge of the display (menu bar included)";
      };
      bottom = mkOption {
        type = int;
        default = 4;
        description = "outer bottom gap";
      };
    };

    workspaceChangeCommand = mkOption {
      type = listOf str;
      default = [ ];
      internal = true;
      description = "argv run on workspace or layout change, with FOCUSED_WORKSPACE=<letter> and WM_LAYOUT=<niri/dwindle> appended";
    };

    appShortcuts = mkOption {
      internal = true;
      default = [ ];
      description = "app focus/cycle/launch shortcuts, set by tc.skhd";
      type = listOf (submodule {
        options = {
          chord = mkOption { type = str; example = "Hyper+B"; };
          name = mkOption { type = str; };
          bundleId = mkOption { type = str; };
          onlySwitch = mkOption { type = bool; default = false; };
        };
      });
    };
  };

  config = mkIf cfg.enable {
    assertions = [{
      assertion = !config.tc.aerospace.enable;
      message = "tc.omniwm and tc.aerospace can't both be enabled: OmniWM won't manage windows while AeroSpace runs";
    }];

    home-manager.users.${config.tc.user.name} = { config, lib, ... }: {
      programs.omniwm = {
        enable = true;
        package = pkgs.myPkgs.omniwm;
        # settings unset: the module writes the pre-0.9 settings.toml
      };

      # settings.luau is a writable copy, not a store symlink: OmniWM saves
      # runtime changes into it (layout toggles, the Settings window). Every
      # activation resets it to the generated file; OmniWM reloads it live.
      home.activation.omniwmSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        target=${escapeShellArg "${config.xdg.configHome}/omniwm/settings.luau"}
        run mkdir -p "$(dirname "$target")"
        run rm -f "$target"
        run install -m 644 ${settingsFile} "$target"
      '';

      xdg.configFile."omniwm/init.luau".text = initLua;
    };

    system.defaults = {
      NSGlobalDomain._HIHideMenuBar = cfg.hideMenuBar;
      # OmniWM needs "Displays have separate Spaces" on (log out to apply)
      spaces.spans-displays = false;
    };
  };
}
