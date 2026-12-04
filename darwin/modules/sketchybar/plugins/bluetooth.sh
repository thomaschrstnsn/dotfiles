#!/bin/bash

# Bluetooth audio device (headphones / speaker) and its battery.
#   bluetooth.sh [<headset address> [toggle]]
#
# - Devices come from system_profiler; "audio" means it offers A2DP.
# - Battery comes from `pmset -g accps`, which lists accessory batteries by
#   device name (system_profiler leaves it out for e.g. Bose headphones).
#   Devices that don't report a battery show just the name.
# - On the laptop screen (helpers/display.sh) only the battery is shown, no
#   name: there is no room right of the notch.
# - With a headset address (tc.sketchybar.headset) the item always shows: a
#   muted 󰟎 when nothing is connected. Clicking runs "toggle", which
#   disconnects the headset if connected, else connects it (blueutil),
#   switching Bluetooth on first. Without one, the item hides when nothing
#   is connected.

source "$(dirname "$0")/../colors.sh"
source "$(dirname "$0")/../helpers/display.sh"

HEADSET="$1"

if [ "$2" = toggle ] && [ -n "$HEADSET" ]; then
	if [ "$(blueutil --is-connected "$HEADSET")" = 1 ]; then
		blueutil --disconnect "$HEADSET"
	else
		# Gold while connecting: blueutil blocks until it connects or gives up.
		sketchybar --set "$NAME" icon=󰋋 icon.color=$YELLOW label.drawing=off
		blueutil --power 1
		blueutil --connect "$HEADSET"
	fi
	# The device list in system_profiler lags the (dis)connect a little.
	sleep 2
	exec "$0" "$HEADSET"
fi

bar_on_laptop && laptop=1 || laptop=0

devices="$(system_profiler SPBluetoothDataType -json 2>/dev/null | /usr/bin/python3 -I -c '
import json, sys
data = json.load(sys.stdin)["SPBluetoothDataType"][0]
for dev in data.get("device_connected") or []:
    for name, info in dev.items():
        if "A2DP" in info.get("device_services", ""):
            print(name + "\t" + info.get("device_minorType", ""))')"

if [ -z "$devices" ]; then
	if [ -n "$HEADSET" ]; then
		# 󰟎 = nf-md-headphones_off
		sketchybar --set "sep.$NAME" drawing=on --set "$NAME" drawing=on \
			icon=󰟎 icon.color=$DIM label.drawing=off icon.padding_right=2
	else
		sketchybar --set "$NAME" drawing=off --set "sep.$NAME" drawing=off
	fi
	exit 0
fi

batteries="$(pmset -g accps)"
labels=(); icon=󰋋; low=0
while IFS=$'\t' read -r name type; do
	pct="$(grep -F -- "-$name (" <<< "$batteries" | grep -Eo '[0-9]+%' | head -1)"
	if [ -n "$pct" ]; then
		if [ "$laptop" = 1 ]; then labels+=("$pct"); else labels+=("$name $pct"); fi
		[ "${pct%\%}" -le 20 ] && low=1
	elif [ "$laptop" = 0 ]; then
		labels+=("$name")
	fi
	case "$type" in
		*[Ss]peaker*) icon=󰓃 ;;
	esac
done <<< "$devices"

label="$(printf '%s, ' "${labels[@]}")"
label="${label%, }"
if [ "$low" = 1 ]; then color=$RED; else color=$BLUE1; fi

# Icon only when nothing is left to show (laptop, no battery reported).
# Icon-only keeps the right gap small, like the other right-side items.
if [ -n "$label" ]; then label_drawing=on; icon_pad=6; else label_drawing=off; icon_pad=2; fi

sketchybar --set "sep.$NAME" drawing=on --set "$NAME" drawing=on icon="$icon" icon.color=$color \
	label="$label" label.drawing=$label_drawing icon.padding_right=$icon_pad
