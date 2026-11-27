#!/bin/bash

# Network state, icon only (no network name), first match wins:
#   on the iPhone (Personal Hotspot or USB tethering) = gold 󰄜 (metered data)
#   wired (dock / USB LAN adapter)                     = blue 󰈀
#   Wi-Fi                                              = blue 󰖩
#   nothing                                            = muted 󰖪
#
#   network.sh [<phone hotspot SSID> [click]]
#
# A port counts as up when it has an IPv4 address that isn't link-local
# (169.254.x, self-assigned with no DHCP server). The SSID is <redacted> to
# scripts without Location permission, so the hotspot is recognised by its
# router instead: iPhone Personal Hotspot always hands out 172.20.10.x with
# the phone at 172.20.10.1.
# Runs on wifi_change, on wake and on a poll (nothing tells sketchybar about
# a cable being plugged in, and the IP can arrive after wifi_change fires).
#
# Click: with nothing connected and a hotspot SSID given
# (tc.sketchybar.phoneHotspot), join the phone's hotspot, switching Wi-Fi on
# first. The password comes from the keychain (the network is a saved one).
# Otherwise open Network settings.

source "$(dirname "$0")/../colors.sh"

PHONE_SSID="$1"
HOTSPOT_ROUTER=172.20.10.1

# IPv4 address of device $1, if it has a usable one.
addr() {
	local ip
	ip="$(ipconfig getifaddr "$1")"
	[[ -n "$ip" && "$ip" != 169.254.* ]] && echo "$ip"
}

wifi_dev=""
phone=0; wired=0; wifi=0
while IFS='|' read -r port dev; do
	[[ "$port" == "Wi-Fi" ]] && wifi_dev="$dev"
	[[ -n "$(addr "$dev")" ]] || continue
	case "$port" in
		"Wi-Fi")
			wifi=1
			[[ "$(ipconfig getoption "$dev" router)" == "$HOTSPOT_ROUTER" ]] && phone=1
			;;
		"iPhone USB"*) phone=1 ;;
		# Thunderbolt Bridge and its member ports, Bluetooth tethering: not wired LAN.
		"Thunderbolt Bridge" | "Thunderbolt "[0-9]* | "Bluetooth PAN"*) ;;
		*) wired=1 ;;
	esac
done < <(networksetup -listallhardwareports | awk '
	/^Hardware Port:/ { sub(/^Hardware Port: /, ""); port = $0 }
	/^Device:/ { print port "|" $2 }')

if [[ "$2" == click ]]; then
	if [[ $phone == 0 && $wired == 0 && $wifi == 0 && -n "$PHONE_SSID" && -n "$wifi_dev" ]]; then
		# Gold phone while joining; the state below shows how it went.
		sketchybar --set "$NAME" icon=󰄜 icon.color=$YELLOW
		networksetup -setairportpower "$wifi_dev" on
		networksetup -setairportnetwork "$wifi_dev" "$PHONE_SSID"
		# DHCP takes a moment after joining.
		sleep 3
		exec "$0" "$PHONE_SSID"
	fi
	open 'x-apple.systempreferences:com.apple.Network-Settings.extension'
	exit 0
fi

if [[ $phone == 1 ]]; then
	sketchybar --set "$NAME" icon=󰄜 icon.color=$YELLOW
elif [[ $wired == 1 ]]; then
	sketchybar --set "$NAME" icon=󰈀 icon.color=$BLUE
elif [[ $wifi == 1 ]]; then
	sketchybar --set "$NAME" icon=󰖩 icon.color=$BLUE
else
	sketchybar --set "$NAME" icon=󰖪 icon.color=$DIM
fi
