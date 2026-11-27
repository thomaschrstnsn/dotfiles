#!/bin/bash

# Sourced by plugins. The bar sits on the main display only (display=main),
# so it is "on the laptop" when the main display is the built-in panel: the
# laptop alone, or the laptop picked as main next to an external screen. In
# clamshell mode the built-in panel is not listed at all.
#
# system_profiler takes ~1s, so plugins/display.sh runs it on display changes
# and caches the answer; bar_on_laptop reads the cache (and fills it if a
# plugin runs before the display item has, e.g. on startup).

LAPTOP_CACHE="${TMPDIR:-/tmp}/sketchybar_bar_on_laptop" # "1" or "0"

detect_bar_on_laptop() {
	if system_profiler SPDisplaysDataType 2>/dev/null | awk '
		/^        [^ ].*:$/ { if (main && internal) found = 1; main = 0; internal = 0 }
		/Main Display: Yes/ { main = 1 }
		/Connection Type: Internal/ { internal = 1 }
		END { if (main && internal) found = 1; exit !found }'; then
		echo 1 >"$LAPTOP_CACHE"
	else
		echo 0 >"$LAPTOP_CACHE"
	fi
}

bar_on_laptop() {
	[ -f "$LAPTOP_CACHE" ] || detect_bar_on_laptop
	[ "$(cat "$LAPTOP_CACHE")" = 1 ]
}
