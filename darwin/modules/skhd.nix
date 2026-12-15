{ pkgs, config, lib, ... }:
with lib;

let
  cfg = config.tc.skhd;

  omniwm = config.tc.omniwm.enable;

  # An app is a name, or { name; bundleId; }. tc.omniwm needs the bundle id.
  appType = with types;
    let
      app = submodule {
        options = {
          name = mkOption { type = str; description = "app name, as `open -a` takes it"; };
          bundleId = mkOption {
            type = nullOr str;
            default = null;
            example = "app.zen-browser.zen";
            description = "bundle id; needed with tc.omniwm, which matches windows by it";
          };
        };
      };
    in
    coercedTo str (name: { inherit name; }) app;

  # aero-traffic-control drives aerospace; under OmniWM only the prefix
  # shortcuts stay in skhd, and they just open the app.
  switchToApp = onlySwitchIfOpen: app:
    if omniwm
    then ''open -a "${app.name}"''
    else ''${pkgs.myPkgs.aeroTrafficControl}/bin/aero-traffic-control ${if onlySwitchIfOpen then "--no-open" else ""} "${app.name}"'';
  mkAppShortcut = onlySwitchIfOpen: shortcut: app: "${shortcut} : ${switchToApp onlySwitchIfOpen app}";

  # app shortcuts: skhd chord -> app, and whether to only switch
  appShortcuts =
    [
      { chord = "hyper - b"; app = cfg.browser; onlySwitch = false; }
      { chord = "hyper - t"; app = cfg.terminal; onlySwitch = false; }
      { chord = "hyper - x"; app = { name = "Finder"; bundleId = "com.apple.finder"; }; onlySwitch = false; }
    ]
    ++ mapAttrsToList (chord: app: { inherit chord app; onlySwitch = false; }) cfg.extraAppShortcuts
    ++ mapAttrsToList (chord: app: { inherit chord app; onlySwitch = true; }) cfg.extraAppShortcutsOnlySwitch;

  # "hyper - b" -> "Hyper+B" (OmniWM's Hyper is the same four modifiers)
  toOmniwmChord = chord:
    let
      parts = splitString " - " chord;
      modifierNames = { hyper = "Hyper"; alt = "Option"; shift = "Shift"; cmd = "Command"; ctrl = "Control"; };
      modifiers = map (m: modifierNames.${m} or (throw "tc.skhd: no OmniWM name for modifier '${m}' in '${chord}'"))
        (splitString " + " (head parts));
      key = last parts;
    in
    if length parts != 2 || stringLength key != 1
    then throw "tc.skhd: can't turn '${chord}' into an OmniWM chord"
    else concatStringsSep "+" (modifiers ++ [ (toUpper key) ]);
  mkShortcut = shortcut: cmd: "${shortcut} : ${cmd}";

  mkPrefixShortcut = (prefix: shortcut: command: "${prefix} < ${shortcut} : ${command}");

  mkCfgPrefixAppShortcut = (shortcut: app: (mkPrefixShortcut "cfgprefix" shortcut "skhd -k escape ; ${switchToApp false app}"));
  mkCfgPrefixShortcut = (shortcut: command: (mkPrefixShortcut "cfgprefix" shortcut "skhd -k escape ; ${command}"));
  toCfgPrefixConfig = config:
    if (config.leadingShortcut != null && (config.appShortcuts != { } || config.shortcuts != { }))
    then
      concatStringsSep "\n"
        ([
          "# cfgprefix"
          (":: cfgprefix " + (optionalString (config.commands.on != null) " : ${config.commands.on}"))
          "${config.leadingShortcut} ; cfgprefix"
          "cfgprefix < ${config.leadingShortcut} ; default"
          "cfgprefix < escape ; default"
        ]
        ++ (attrValues (mapAttrs mkCfgPrefixAppShortcut config.appShortcuts))
        ++ (attrValues (mapAttrs mkCfgPrefixShortcut config.shortcuts))
        ++ [ "" ]
        )
    else "";

  scripts = ./skhd;

in
{
  options.tc.skhd = with types; {
    enable = mkEnableOption "simple hotkey deamon";
    browser = mkOption {
      description = "Which app to use as browser shortcut";
      type = appType;
      default = "Safari";
    };
    terminal = mkOption {
      description = "Which app to use as terminal shortcut";
      type = appType;
      default = "iTerm";
    };
    code = mkOption {
      description = "Which app to use for the code shortcut";
      type = str;
      default = "Visual Studio Code";
    };
    extraAppShortcuts = mkOption {
      description = "Extra shortcuts to open apps";
      type = attrsOf appType;
      default = { };
      example = {
        "hyper - z" = "zoom.us";
      };
    };
    extraAppShortcutsOnlySwitch = mkOption {
      description = "Extra shortcuts to only switch to apps (not open them of they are not running)";
      type = attrsOf appType;
      default = { };
      example = {
        "hyper - z" = "zoom.us";
      };
    };
    extraShortcuts = mkOption {
      description = "Extra shortcuts";
      type = attrsOf str;
      default = { };
      example = {
        "ctrl - space" = "open-iterm.sh launcher";
      };
    };
    prefixShortcuts.leadingShortcut = mkOption {
      description = "prefix shortcuts' leading key";
      type = nullOr str;
      default = null;
      example = "hyper - 9";
    };
    prefixShortcuts.appShortcuts = mkOption {
      description = "shortcuts after prefix leading combination";
      type = attrsOf appType;
      default = { };
      example = {
        d = "Microsoft Remote Desktop";
      };
    };
    prefixShortcuts.shortcuts = mkOption {
      description = "non-app shortcuts after prefix leading combination";
      type = attrsOf str;
      default = { };
      example = {
        d = "yabai -m space --toggle show-desktop";
      };
    };
    prefixShortcuts.commands.on = mkOption {
      description = "command to signal prefix mode enabled";
      type = nullOr str;
      default = null;
    };
    prefixShortcuts.commands.off = mkOption {
      description = "command to signal prefix mode disabled";
      type = nullOr str;
      default = null;
    };
  };

  config = mkIf cfg.enable {
    assertions = optionals omniwm (map
      (s: {
        assertion = s.app.bundleId != null;
        message = "tc.skhd: '${s.chord}' (${s.app.name}) needs a bundleId under tc.omniwm";
      })
      appShortcuts);

    tc.omniwm.appShortcuts = mkIf omniwm (map
      (s: {
        chord = toOmniwmChord s.chord;
        inherit (s.app) name;
        bundleId = if s.app.bundleId != null then s.app.bundleId else "";
        inherit (s) onlySwitch;
      })
      appShortcuts);

    environment.systemPackages = with pkgs; [
      jq
      skhd
    ];

    launchd.user.agents.skhd.serviceConfig = {
      StandardErrorPath = "/tmp/skhd.log";
      StandardOutPath = "/tmp/skhd.log";
      # skhd's hotloader misses the /etc/skhdrc symlink swap on activation;
      # a changing plist makes nix-darwin reload the agent instead.
      EnvironmentVariables.SKHD_CONFIG_HASH = builtins.hashString "sha256" config.services.skhd.skhdConfig;
    };

    services.skhd = {
      enable = true;
      # https://github.com/koekeishiya/skhd/issues/1
      skhdConfig =
        ''
          lctrl - up   : skhd -k "pageup"
          lctrl - down : skhd -k "pagedown"

          # zen: next/prev tab (other apps keep ctrl-j/k)
          # process lists must span lines: a command runs to end of line
          ctrl - j [
            "zen" : skhd -k "ctrl - pagedown"
          ]
          ctrl - k [
            "zen" : skhd -k "ctrl - pageup"
          ]

          f13 : osascript ${scripts}/toggle-mute-mic.applescript
        ''
        + concatStringsSep "\n" (attrValues (mapAttrs mkShortcut cfg.extraShortcuts))
        + "\n"
        # app shortcuts (under OmniWM they live in its init.luau)
        + optionalString (!omniwm)
          (concatMapStrings (s: mkAppShortcut s.onlySwitch s.chord s.app + "\n") appShortcuts)
        + toCfgPrefixConfig cfg.prefixShortcuts
      ;
    };
  };
}

