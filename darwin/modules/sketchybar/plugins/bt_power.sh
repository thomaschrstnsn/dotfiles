#!/bin/bash

# Bluetooth power toggle, icon only. Blue 󰂯 while on, dim 󰂲 while off.
#   bt_power.sh          - show current state (run by sketchybar)
#   bt_power.sh toggle   - switch Bluetooth off/on (blueutil)
#
# Meant for switching Bluetooth off before walking away from the desk, so a
# trackpad left there doesn't grab the laptop again from across the house.

source "$(dirname "$0")/../colors.sh"

ITEM=bt_power

if [[ "$1" = toggle ]]; then
	if [[ "$(blueutil --power)" = 1 ]]; then
		blueutil --power 0
	else
		blueutil --power 1
	fi
	# The headset item shows what is connected; let it catch up.
	sketchybar --trigger volume_change
fi

if [[ "$(blueutil --power)" = 1 ]]; then
	# 󰂯 = nf-md-bluetooth
	sketchybar --set $ITEM icon=󰂯 icon.color=$BLUE1
else
	# 󰂲 = nf-md-bluetooth_off
	sketchybar --set $ITEM icon=󰂲 icon.color=$DIM
fi
