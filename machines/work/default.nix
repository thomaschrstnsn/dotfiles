{ sshKeys, inputs, ... }:
let
  username = "tfc";
  system = "aarch64-darwin";
  personal = {
    userEmail = "thomas@chrstnsn.dk";
    userName = "Thomas Christensen";
    gpgVia1Password.key = sshKeys.personal.signing.publicKey;
    publicKeyFile = "~/.ssh/github-personal.pub";
  };
  zkPersonal = {
    publicKeyFile = "~/.ssh/zk.personal-deploy-key_ed25519";
  };
  vcs = {
    primaryConfig = {
      userName = "Thomas Fisker Christensen";
      userEmail = "tfc@mft-energy.com";
      gpgVia1Password.enable = true;
      gpgVia1Password.key = sshKeys.mft.signing.publicKey;
      publicKeyFile = "~/.ssh/github-mft.pub";
    };
    alternativeConfigs = {
      "~/dotfiles/" = personal;
      "~/personal/" = personal;
      "~/zk.personal/" = zkPersonal;
    };
  };
in
{
  home = [{
    user = {
      inherit username;
      homedir = "/Users/${username}";
    };
    azure.enable = true;
    direnv.enable = true;
    dotnet = {
      enable = true; # disabled per an update that built the world for 22 mins...
      sdks = [ ]; # empty to install outside nix
    };
    fish.enable = true;
    nodejs.enable = true;
    git = {
      enable = true;
      mergiraf.enable = true;
    } // { inherit (vcs) alternativeConfigs; } // vcs.primaryConfig;
    ghostty = {
      enable = true;
      font.size = 17;
      font.family = "Sarasa Term SC";
      windowBackgroundOpacity = 0.90;
      package = null;
      shaders = [ "lantern_cursor" ];
    };
    launchServices.pruneStale = true;
    jj = {
      enable = true;
      meld.enable = true;
    } // { inherit (vcs) alternativeConfigs; } // vcs.primaryConfig;
    rancher.enable = true;
    ssh = {
      enable = true;
      _1password = {
        enableAgent = true;
        keys = [
          sshKeys.mft.access._1passwordId
          sshKeys.mft.signing._1passwordId
          sshKeys.personal.access._1passwordId
          sshKeys.personal.signing._1passwordId
        ];
      };
      hosts = [ "rpi4" "cyrus" "enix" "rsync.net" "mft-az" ];
      includes = [ "personal_config" ];
      publicKeys = {
        "github-mft.pub" = sshKeys.mft.access.publicKey;
        "github-personal.pub" = sshKeys.personal.access.publicKey;
      };
    };
    python.enable = true;
    rust = {
      enable = true;
      openssl.enable = true;
    };
    shell.lig.enable = true;
    lazyvim = {
      colorscheme = "rose-pine";
      enable = true;
      copilot.enable = true;
      gh.enable = true;
      extras = {
        claudecode.enable = true;
        remark.enable = true;
      };
      lang = {
        dotnet.enable = true;
        python.enable = true;
        markdown.enable = true;
        markdown.zk.enable = true;
        typescript.enable = true;
      };
    };
    ideavim.enable = true;
    tmux = {
      enable = true;
      theme = "rose-pine";
      vtmux = {
        enable = true;
        paneInactiveBlend = "fg=bg/25,bg=bg/25";
        kittyKeys = true;
        notifications = true;
        inbandResize = true;
        graphics = true;
      };
      sidebar = "multiplexer-sidebar";
    };
    tuicr = {
      enable = true;
      package = inputs.tuicr.packages.${system}.default;
    };
    zen = {
      enable = true;
      profilePath = "ihhi1o44.Default (release)";
    };
  }];

  darwin = {
    nix.daemon.enable = false; # determinate nix provides its own
    aerospace.enable = false; # trying OmniWM instead
    omniwm = {
      enable = true;
      hideMenuBar = false; # sketchybar covers it (top position), hyper-m shows it
      borderStyle = "glow";
      dimInactive.enable = true;
      # a lone window on the ultrawides, centred instead of filling 32:9;
      # uuid: `omniwmctl query displays` while docked. Visible height is
      # 1410 under the menu bar, so 1400 rather than 1440.
      displayOverrides = [
        {
          name = "49M2C8900";
          uuid = "663B7EB9-A2F3-41ED-B88E-04D65882A8D3";
          singleWindowFit = "2560x1400";
          splitRatio = 1.5;
          niri = true; # master follows focus, 25/50/25; Option+Shift+/ switches to Dwindle and back
        }
        # TODO: the second ultrawide (same setup, its own uuid)
      ];
    };
    jankyborders.enable = false; # OmniWM draws the focused window's border
    sketchybar = {
      enable = true;
      position = "top";
      headset = "EC:66:D1:C6:F6:C9"; # Px8
      phoneHotspot = "tc thomaschrstnsn";
      # LT service health; gcx (extraPackages below) must be logged in
      health = {
        enable = true;
        grafanaUrl = "https://mftit.grafana.net";
        dashboard = "lt-svc-health";
      };
    };
    homebrew = {
      enable = true;
      extraCasks = [
        "arc"
        "chatgpt"
        "ghostty"
        "jetbrains-toolbox"
        "macpulse"
        "rancher"
        "shottr"
        "webcatalog"
        "whatcable"
      ];
      extraTaps = [
        "darrylmorley/whatcable"
      ];
    };
    skhd = {
      enable = true;
      # bundle ids: OmniWM matches windows by them
      browser = { name = "Zen"; bundleId = "app.zen-browser.zen"; };
      terminal = { name = "ghostty"; bundleId = "com.mitchellh.ghostty"; };
      extraAppShortcuts = {
        "hyper - c" = { name = "Rusty Teams"; bundleId = "app.rusty-teams.teams"; };
        "hyper - g" = { name = "Claude"; bundleId = "com.anthropic.claudefordesktop"; };
        "hyper - i" = { name = "Microsoft Outlook"; bundleId = "com.microsoft.Outlook"; };
        "hyper - z" = { name = "Microsoft Teams"; bundleId = "com.microsoft.teams2"; };
        "hyper - p" = { name = "todoist"; bundleId = "com.todoist.mac.Todoist"; };
        "hyper - v" = { name = "Azure VPN Client"; bundleId = "com.microsoft.AzureVpnMac"; };
      };
      extraAppShortcutsOnlySwitch = {
        "hyper - r" = { name = "JetBrains Rider"; bundleId = "com.jetbrains.rider"; };
      };
      extraShortcuts = { };
      prefixShortcuts = {
        leadingShortcut = "hyper - 9";
        appShortcuts = {
          # c = "Calendar";
        };
      };
    };
    sleepwatcher = {
      enable = true;
      bluetooth = {
        # autoConnectDevices = [ "c8-bc-c8-fc-fe-fc" ];
        powerOffOnSleep = true;
        powerOnOnWake = true;
      };
    };
  };

  extraPackages = pkgs: with pkgs; [
    azure-functions-core-tools
    bacon
    inputs.claude-code.packages.${stdenv.hostPlatform.system}.claude-code
    cmake
    devenv
    duckdb
    gcx
    kitty
    myPkgs.rustyTeams
    natscli
    # kubernetes tools
    kubectl
    k9s
    kubelogin
  ];

  inherit system;
}
