#!/bin/sh

# front_app_switched passes the newly focused app's name in $INFO.
# On startup/reload ($SENDER=forced) there is no $INFO, so ask Launch Services
# (same display name as $INFO; System Events gives process names like "ghostty").
if [ "$SENDER" = "front_app_switched" ]; then
	APP="$INFO"
else
	APP="$(lsappinfo info "$(lsappinfo front)" | head -1 | cut -d'"' -f2)"
fi

# Shorten names: Ghostty becomes the Nerd Font terminal glyph (U+F120, written
# as UTF-8 bytes since /bin/sh's printf has no \u), and Microsoft apps drop
# the vendor ("Microsoft Teams" -> "Teams").
case "$APP" in
Ghostty | ghostty) APP="$(printf '\357\204\240')" ;;
"Microsoft "*) APP="${APP#Microsoft }" ;;
esac

[ -n "$APP" ] && sketchybar --set "$NAME" label="$APP"
