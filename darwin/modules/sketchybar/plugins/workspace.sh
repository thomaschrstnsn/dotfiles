#!/bin/sh

# Current workspace. The window manager triggers wm_workspace_change with the
# workspace in $FOCUSED_WORKSPACE (aerospace: exec-on-workspace-change, OmniWM:
# init.luau, both set in darwin/modules/sketchybar.nix); on startup/reload/wake
# ask whichever window manager is on PATH.
if [ "$SENDER" = "wm_workspace_change" ]; then
	WS="$FOCUSED_WORKSPACE"
elif command -v aerospace >/dev/null 2>&1; then
	WS="$(aerospace list-workspaces --focused 2>/dev/null)"
elif command -v omniwmctl >/dev/null 2>&1; then
	WS="$(omniwmctl query workspaces --current --fields display-name 2>/dev/null |
		/usr/bin/jq -r '[.. | .displayName? | strings][0] // empty')"
fi

[ -n "$WS" ] && sketchybar --set "$NAME" label="$WS"
