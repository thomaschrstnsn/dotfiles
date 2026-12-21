{ pkgs, config, lib, ... }:
with lib;

# LaunchServices does not index apps behind Home Manager's symlinks, so
# `open -a`/`open -b` (hotkey launchers) find whichever Nix store version was
# registered last, often an old one. On macOS, apps are therefore copied into
# ~/Applications/Home Manager Apps (copyApps), which gives them a stable path
# that LaunchServices and TCC permissions follow across updates.
#
# With pruneStale, after each activation every installed app is registered
# and every Nix store bundle that shares its bundle id is unregistered.

let
  cfg = config.tc.launchServices;

  lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister";
in
{
  options.tc.launchServices = {
    pruneStale = mkEnableOption "unregistering old Nix store app versions from LaunchServices on activation";
  };

  config = mkIf pkgs.stdenv.hostPlatform.isDarwin (mkMerge [
    {
      targets.darwin.copyApps.enable = true;
      targets.darwin.linkApps.enable = false;
    }

    (mkIf cfg.pruneStale {
      home.activation.pruneStaleLaunchServices = lib.hm.dag.entryAfter [ "linkGeneration" "copyApps" ] ''
        # "bundle id<TAB>path" for every app bundle registered from the Nix store
        registered=$(${lsregister} -dump | /usr/bin/awk '
          function flush() { if (path ~ /^\/nix\/store\/.*\.app$/ && id != "") print id "\t" path; path = ""; id = "" }
          /^-----/ { flush() }
          /^path:/ { sub(/^path: +/, ""); sub(/ \(0x[0-9a-f]+\)$/, ""); path = $0 }
          /^identifier:/ { sub(/^identifier: +/, ""); id = $0 }
          END { flush() }' | sort -u)

        for link in "$HOME/Applications/Home Manager Apps"/*.app "/Applications/Nix Apps"/*.app; do
          [[ -e "$link" ]] || continue
          current=$(realpath "$link")
          id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$current/Contents/Info.plist" 2>/dev/null) || continue
          run ${lsregister} -f "$current" || true
          while IFS=$'\t' read -r reg_id reg_path; do
            if [[ "$reg_id" == "$id" && "$reg_path" != "$current" ]]; then
              verboseEcho "Unregistering stale $id: $reg_path"
              run ${lsregister} -u "$reg_path" || true
            fi
          done <<< "$registered"
        done
      '';
    })
  ]);
}
