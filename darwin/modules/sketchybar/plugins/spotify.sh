#!/bin/bash

# Spotify pill: a note that bobs up and down while playing, then "Artist - Track".
# Every second (routine) the note glides to the other end of its bob; Spotify
# itself is asked only when it reports a change (spotify_change) or on
# startup (forced).

source "$(dirname "$0")/../colors.sh"
source "$(dirname "$0")/../helpers/display.sh"

STATE="${TMPDIR:-/tmp}/sketchybar_spotify_state"  # playing, paused or stopped
BOB=2  # px above/below centre

hide() {
	echo stopped > "$STATE"
	sketchybar --set "$NAME" drawing=off icon.y_offset=0 --set "sep.$NAME" drawing=off
	exit 0
}

if [ "$SENDER" = "routine" ]; then
	state="$(cat "$STATE" 2>/dev/null)"
	[ "$state" = "playing" ] || [ "$state" = "paused" ] || exit 0
	# Safety net for the race below: a run that started before the bar moved
	# to the laptop can draw the item after it was hidden. Cheap (reads the
	# cache), and hide() sets the state to stopped so this only fires once.
	bar_on_laptop && hide
	[ "$state" = "playing" ] || exit 0
	if [ $(( $(date +%s) % 2 )) = 0 ]; then y=$BOB; else y=-$BOB; fi
	# 60 frames = 1s, so each glide ends just as the next tick starts one.
	sketchybar --animate sin 60 --set "$NAME" icon.y_offset=$y
	exit 0
fi

# Not enough room on the laptop screen.
bar_on_laptop && hide

# Guard with pgrep: `tell application` would otherwise launch Spotify just to
# ask it what it is playing.
pgrep -xq Spotify || hide

PLAYER="$(osascript -e 'tell application "Spotify" to player state as string' 2>/dev/null)"
[ "$PLAYER" = "playing" ] || [ "$PLAYER" = "paused" ] || hide

TRACK="$(osascript -e 'tell application "Spotify" to (artist of current track) & " - " & (name of current track)' 2>/dev/null)"

# Check again: the bar may have moved to the laptop while osascript ran (a
# run started on spotify_change can finish after display.sh has updated the
# cache and the bar_display_change run has hidden the item).
bar_on_laptop && hide

echo "$PLAYER" > "$STATE"

if [ "$PLAYER" = "playing" ]; then
	sketchybar --set "sep.$NAME" drawing=on --set "$NAME" drawing=on label="$TRACK" label.color=$TEXT icon.color=$GREEN
else
	# Paused: note settles back to centre, everything dimmed
	sketchybar --animate sin 30 --set "$NAME" icon.y_offset=0
	sketchybar --set "sep.$NAME" drawing=on --set "$NAME" drawing=on label="$TRACK" label.color=$DIM icon.color=$DIM
fi
