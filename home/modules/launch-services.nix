{ pkgs, config, lib, ... }:
with lib;

# Every Nix app update leaves the previous store path registered in macOS
# LaunchServices under the same bundle id, so opening an app by bundle id
# (open -b, hotkey launchers) can start the old version. After each activation
# this unregisters every Nix store bundle that shares a bundle id with a
# currently linked app but is not that app's current store path.

let
  cfg = config.tc.launchServices;

  lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister";
in
{
  options.tc.launchServices = {
    pruneStale = mkEnableOption "unregistering old Nix store app versions from LaunchServices on activation";
  };

  config = mkIf (cfg.pruneStale && pkgs.stdenv.isDarwin) {
    home.activation.pruneStaleLaunchServices = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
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
        while IFS=$'\t' read -r reg_id reg_path; do
          if [[ "$reg_id" == "$id" && "$reg_path" != "$current" ]]; then
            verboseEcho "Unregistering stale $id: $reg_path"
            run ${lsregister} -u "$reg_path" || true
          fi
        done <<< "$registered"
      done
    '';
  };
}
