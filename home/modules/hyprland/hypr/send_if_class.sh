#! /usr/bin/env bash
# usage: send_if_class.sh <class-regex> <mods> <key> <else-mods> <else-key>
# Sends <mods>+<key> to the active window when its class matches
# <class-regex>, otherwise passes <else-mods>+<else-key> through unchanged.
set -e

class_re="$1"
mods="$2"
key="$3"

active_window=$(hyprctl -j activewindow | jq -r .class)

if [[ ! "$active_window" =~ $class_re ]]; then
	mods="$4"
	key="$5"
fi

hyprctl dispatch "hl.dsp.send_shortcut({ mods = \"$mods\", key = \"$key\", window = \"activewindow\" })"
