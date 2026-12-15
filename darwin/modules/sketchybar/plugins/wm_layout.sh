#!/bin/sh

# Layout of the current workspace (niri/dwindle). OmniWM's init.luau sends it
# as $WM_LAYOUT with wm_workspace_change (darwin/modules/omniwm.nix); on
# startup/reload/wake ask omniwmctl. aerospace sends none: the item stays
# hidden.
if [ "$SENDER" = "wm_workspace_change" ]; then
	LAYOUT="$WM_LAYOUT"
elif command -v omniwmctl >/dev/null 2>&1; then
	LAYOUT="$(omniwmctl query workspaces --current --fields layout 2>/dev/null |
		/usr/bin/jq -r '[.. | .layout? | strings][0] // empty')"
fi

if [ -n "$LAYOUT" ]; then
	sketchybar --set "$NAME" drawing=on label="$LAYOUT"
else
	sketchybar --set "$NAME" drawing=off
fi
