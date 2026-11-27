#!/bin/bash

# Hidden item: on display changes, re-detect whether the bar is on the laptop
# screen (helpers/display.sh), fit front_app and meeting to it, and tell the
# items that hide there (weather, spotify) to re-run via bar_display_change.
#   display.sh <bar position: top|bottom>

source "$(dirname "$0")/../helpers/display.sh"

BAR_POSITION="$1"

detect_bar_on_laptop

if bar_on_laptop; then
	# At the top, the centre is behind the notch: put the app name right of it.
	if [ "$BAR_POSITION" = top ]; then app_pos=e; else app_pos=center; fi
	app_chars=16 # fits "Admin By Request"
	meeting_chars=25
else
	app_pos=center
	app_chars=0 # no limit
	meeting_chars=40
fi

sketchybar --set front_app position=$app_pos label.max_chars=$app_chars \
	--set meeting label.max_chars=$meeting_chars \
	--trigger bar_display_change
