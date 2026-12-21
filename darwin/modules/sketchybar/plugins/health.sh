#!/bin/bash

# Service health from a Grafana health dashboard, icon only:
#   green dot         all rules OK
#   green dot + 󰋚 N   OK now, but N alerts fired and stopped in the last hour
#   red dot + N       N alerts firing; the dot flashes
#   orange ?          the health data can't be read (login expired, offline, ...)
# Hovering opens a popup listing the firing and recently resolved alerts
# (or the error); a click opens the dashboard (set in sketchybarrc).
#   health.sh <dashboard-uid> <environment>
#
# helpers/health.py runs the dashboard's "Firing rules" queries through gcx
# and writes the result to $DATA. It runs at most once a minute: while an
# alert fires, update_freq drops to 1s for the flashing, and runs in
# between only redraw.

source "$(dirname "$0")/../colors.sh"

DASHBOARD="$1"
ENVIRONMENT="$2"
CACHE_DIR="$HOME/Library/Caches/sketchybar"
DATA="$CACHE_DIR/health.tsv"
DRAWN="$CACHE_DIR/health.drawn" # the $DATA the popup was last built from
LOCK="$CACHE_DIR/health.lock"

case "$SENDER" in
	mouse.entered) sketchybar --set "$NAME" popup.drawing=on; exit 0 ;;
	mouse.exited | mouse.exited.global) sketchybar --set "$NAME" popup.drawing=off; exit 0 ;;
esac

mkdir -p "$CACHE_DIR"
now=$(date +%s)
age() { echo $((now - $(stat -f %m "$1" 2>/dev/null || echo 0))); }

# Fetch when the data is a minute old, or straight after waking. The lock
# keeps overlapping 1s runs from fetching together; one left by a killed
# run is cleared after two minutes.
if [ "$SENDER" = system_woke ] || [ "$(age "$DATA")" -ge 60 ]; then
	if mkdir "$LOCK" 2>/dev/null; then
		python3 -I "$(dirname "$0")/../helpers/health.py" "$DASHBOARD" "$ENVIRONMENT" "$DATA"
		rmdir "$LOCK"
		now=$(date +%s)
	elif [ "$(age "$LOCK")" -gt 120 ]; then
		rmdir "$LOCK"
	fi
fi

IFS=$'\t' read -r _ status last_ok message < "$DATA" 2>/dev/null
firing=$(grep -c '^firing' "$DATA" 2>/dev/null)
resolved=$(grep -c '^resolved' "$DATA" 2>/dev/null)

# Unknown also when the helper hasn't managed to write for 5 minutes.
if [ "$status" != ok ] || [ "$(age "$DATA")" -gt 300 ]; then
	state=unknown
elif [ "$firing" -gt 0 ]; then
	state=firing
elif [ "$resolved" -gt 0 ]; then
	state=resolved
else
	state=ok
fi

##### Bar item #####
# 󰝥 = nf-md-circle, 󰋗 = nf-md-help_circle, 󰋚 = nf-md-history
case $state in
	ok)
		sketchybar --set "$NAME" update_freq=60 icon=󰝥 icon.color=$GREEN label.drawing=off
		;;
	resolved)
		sketchybar --set "$NAME" update_freq=60 icon=󰝥 icon.color=$GREEN \
			label.drawing=on label="󰋚 $resolved" label.color=$YELLOW
		;;
	unknown)
		sketchybar --set "$NAME" update_freq=60 icon=󰋗 icon.color=$YELLOW label.drawing=off
		;;
	firing)
		# Flash: fade between full and faint red, a step each second.
		if [ $((now % 2)) = 0 ]; then dot=$RED; else dot=0x40${RED#0xff}; fi
		sketchybar --set "$NAME" update_freq=1 \
			label.drawing=on label="$firing" label.color=$RED icon=󰝥 \
			--animate sin 30 --set "$NAME" icon.color=$dot
		;;
esac

##### Popup #####
# Rebuilt only when the data changed, not on every flash.
cmp -s "$DATA" "$DRAWN" 2>/dev/null && [ "$state" != unknown ] && exit 0

hhmm() { date -r "$1" +%H:%M; }
level_color() { if [ "$1" = DOWN ]; then echo $RED; else echo $YELLOW; fi; }

args=(--remove '/health\.row\..*/')
n=0
# row <text> [colour] [icon] [icon colour]
row() {
	args+=(--add item "health.row.$n" "popup.$NAME"
		--set "health.row.$n" label="$1" label.color="${2:-$TEXT}"
		icon="${3:-}" icon.drawing=$([ -n "$3" ] && echo on || echo off) icon.color="${4:-$TEXT}"
		icon.padding_left=10 icon.padding_right=6
		label.padding_left=$([ -n "$3" ] && echo 0 || echo 10) label.padding_right=10)
	n=$((n + 1))
}
header() { row "$1" $SUBTEXT; }
# Columns: the bar font is monospaced.
alert() { printf '%-12s %-14s %-4s %s' "$1" "$2" "$3" "$4"; }

case $state in
	unknown)
		header "Health data unavailable"
		row "${message:-no update for $(($(age "$DATA") / 60)) min}" $TEXT 󰋗 $YELLOW
		[ "${last_ok:-0}" -gt 0 ] && row "last good data $(hhmm "$last_ok")" $DIM
		;;
	ok)
		row "All services healthy" $TEXT 󰝥 $GREEN
		;;
esac

if [ "$state" = firing ]; then
	header "Firing"
	while IFS=$'\t' read -r _ level service rule since; do
		row "$(alert "$service" "$rule" "$level" "since $(hhmm "$since")")" $TEXT 󰝥 "$(level_color "$level")"
	done < <(grep '^firing' "$DATA")
fi

if [ "$state" = firing ] || [ "$state" = resolved ]; then
	[ "$resolved" -gt 0 ] && header "Resolved in the last hour"
	while IFS=$'\t' read -r _ level service rule from to; do
		row "$(alert "$service" "$rule" "$level" "$(hhmm "$from")–$(hhmm "$to")")" $SUBTEXT 󰋚 "$(level_color "$level")"
	done < <(grep '^resolved' "$DATA")
fi

row "Click to open the dashboard ($ENVIRONMENT)" $DIM

sketchybar "${args[@]}"
cp "$DATA" "$DRAWN"
