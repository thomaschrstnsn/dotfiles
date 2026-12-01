{
  description = "User Config";

  outputs = { self }:
    let
      # all tack pins; passed on to machines/, pkgs/, overlays/ and as NixOS specialArgs
      inputs = import ./.tack;

      inherit (inputs)
        nixpkgs
        home-manager
        darwin
        nixos-wsl
        komorebi
        agenix
        lazyvim
        lig
        zen-browser
        determinate;

      inherit (nixpkgs) lib;

      insecure = [
      ];

      mkIfList = cond: xs: if cond then xs else [ ];

      mkDarwinSystem =
        { extraModules ? [ ]
        , system
        , config ? { }
        , homeManagerConfig ? { }
        }:
        let
          inherit (pkgsAndOverlaysForSystem system) overlays;
        in
        darwin.lib.darwinSystem {
          inherit system;
          modules = [
            { config.tc = config; }
            {
              nixpkgs = {
                inherit overlays;
                config.allowUnfree = true;
                config.permittedInsecurePackages = insecure;
              };
            }

            {
              nix = {
                registry.nixpkgs.flake = nixpkgs;

                nixPath = [
                  "nixpkgs=${nixpkgs.outPath}"
                ];
              };
            }
            ./base/nix.nix
            ./darwin/modules/bootstrap.nix

            {
              options.tc.user.homedir = lib.mkOption {
                type = lib.types.path;
                description = "home directory";
              };
              options.tc.user.name = lib.mkOption {
                type = lib.types.str;
                description = "username";
              };
            }

            home-manager.darwinModules.home-manager
            {
              home-manager = {
                users."${config.user.name}" = homeManagerConfig;
                useGlobalPkgs = true;
                useUserPackages = true;
              };
            }

            # komorebi tiling window manager for macOS
            komorebi.darwinModules.default

            {
              system.primaryUser = config.user.name;
            }

            ./darwin/modules
          ] ++ extraModules;
        };

      mkNixosSystem =
        { base ? { }
        , extraModules
        , system
        , config ? { }
        , homeManagerConfigs ? [ ]
        }:
        let
          inherit (pkgsAndOverlaysForSystem system) overlays;
        in
        lib.nixosSystem {
          inherit system;
          specialArgs = inputs;
          modules = [
            { config.tc = config; }
            {
              nixpkgs = { inherit overlays; };
              nixpkgs.config.allowUnfree = true;
              nixpkgs.config.permittedInsecurePackages = insecure;
            }

            home-manager.nixosModules.home-manager
            agenix.nixosModules.default

            {
              nix = {
                registry.nixpkgs.flake = nixpkgs;

                nixPath = [
                  "nixpkgs=${nixpkgs.outPath}"
                ];
                # Use the modern optimise setting instead of auto-optimise-store
                optimise.automatic = true;
              };
            }

            ./base/nix.nix
            ./nixos/modules/bootstrap.nix

            {
              home-manager = {
                users = homeManagerConfigs;
                useGlobalPkgs = true;
                useUserPackages = true;
              };
            }

            ./nixos/services
            ./nixos/modules

            base
          ] ++ extraModules;
        };

      mkHMUser' =
        { homeConfig
        , extraPackages ? _: [ ]
        , system
        }:
        let
          version = "21.11";
          inherit (homeConfig.user) username;
          inherit (pkgsAndOverlaysForSystem system) pkgs;
        in
        {
          modules = [
            {
              tc = homeConfig;
              home =
                {
                  stateVersion = version;
                  inherit username;
                  packages = extraPackages pkgs;
                };
            }
            lazyvim.homeManagerModules.default
            lig.homeModules.default
            zen-browser.homeModules.beta
            ./home/modules
          ];
          inherit pkgs;
        };

      mkHMUser =
        { homeConfig
        , extraPackages ? _: [ ]
        , system
        }:
        home-manager.lib.homeManagerConfiguration
          (mkHMUser' { inherit homeConfig extraPackages system; });

      pkgsAndOverlaysForSystem = system:
        let
          # First, create pkgs WITHOUT overlays (for use in overlay definitions)
          pkgsWithoutOverlays = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
            config.permittedInsecurePackages = insecure;
          };

          inherit (import ./pkgs {
            pkgs = pkgsWithoutOverlays;
            inherit nixpkgs system inputs;
          }) myPkgs;

          inherit (import ./overlays {
            inherit system lib myPkgs inputs;
            pkgs = pkgsWithoutOverlays; # Use the base pkgs
          }) overlays;

          # Now create the final pkgs WITH overlays applied
          pkgs = import nixpkgs {
            inherit system overlays;
            config.allowUnfree = true;
            config.permittedInsecurePackages = insecure;
          };
        in
        { inherit pkgs overlays; };

      machineToHome =
        machine:
        { home ? [ ]
        , extraPackages ? _: [ ]
        , system
        , ...
        }:
        let
          homeConfig = assertOnlyOneHomeConfiguration home;
        in
        {
          "${builtins.replaceStrings ["."] ["_"] homeConfig.user.username}" = mkHMUser {
            inherit homeConfig;
            inherit extraPackages;
            inherit system;
          };
        };

      assertOnlyOneHomeConfiguration = home:
        if home == [ ] then
          throw "expected exactly one home configuration, found none"
        else if builtins.tail home != [ ] then
          throw "expected exactly one home configuration, found ${builtins.length home}"
        else
          builtins.head home;

      machineToDarwin =
        machine:
        { system
        , darwin ? { }
        , home ? [ ]
        , extraPackages ? _: [ ]
        , ...
        }:
        let
          homeConfig = assertOnlyOneHomeConfiguration home;
          fixedUser = homeConfig.user // {
            homedir = null;
          };
          hmConfig = mkHMUser' {
            homeConfig = homeConfig // {
              user = fixedUser;
            };
            inherit extraPackages;
            inherit system;
          };
        in
        mkDarwinSystem {
          inherit system;
          config = darwin // {
            user.name = homeConfig.user.username;
            user.homedir = homeConfig.user.homedir;
          };
          homeManagerConfig = { imports = hmConfig.modules; manual.manpages.enable = false; };
        };

      machineToNixos =
        machine:
        { system
        , nixos
        , home ? [ ]
        , extraPackages ? _: [ ]
        , ...
        }:
        let
          # set/dict with keys that are user names, values are homemanager configs
          homeCfgs = builtins.listToAttrs (map
            (hc: {
              name = hc.user.username;
              value = {
                imports = (mkHMUser' {
                  homeConfig = hc;
                  inherit extraPackages;
                  inherit system;
                }).modules;
                manual.manpages.enable = false;
              };
            })
            home);
        in
        mkNixosSystem {
          inherit system;
          inherit (nixos) config;
          inherit (nixos) base;
          extraModules = lib.concatLists [
            (mkIfList (lib.attrsets.attrByPath [ "isWsl" ] false nixos) [ nixos-wsl.nixosModules.default ])
            (mkIfList (lib.attrsets.attrByPath [ "determinateNix" ] true nixos) [ determinate.nixosModules.default ])
          ];
          homeManagerConfigs = homeCfgs;
        };

      inherit (import ./machines { inherit inputs lib; })
        machines;

      mapAttrWhenHasAttr = f: musthave: attr:
        builtins.mapAttrs f (lib.filterAttrs (n: v: builtins.hasAttr musthave v) attr);
    in
    {
      homeManagerConfigurations =
        mapAttrWhenHasAttr machineToHome "home" machines;

      darwinConfigurations =
        mapAttrWhenHasAttr machineToDarwin "darwin" machines;

      nixosConfigurations =
        mapAttrWhenHasAttr machineToNixos "nixos" machines;
    };
}
