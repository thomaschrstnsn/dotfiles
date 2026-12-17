#!/usr/bin/env bash
# Check every source in this repo that is not kept current by `tack update`:
#   1. tack pins: upstream drift (`tack look`)
#   2. fetchFromGitHub pins in *.nix: commits behind the default branch (found automatically)
#   3. GitHub release downloads (pkgs/*.nix): pinned version vs latest release
#   4. overrides that exist until nixpkgs catches up: is the override still needed?
#   5. sources that cannot be checked automatically
#
# Needs gh (logged in) and jq. Nothing is written; run from the repo root.
#
# usage: outdated.sh [section...]   sections: tack github releases nixpkgs manual (default: all)
set -euo pipefail

cd "$(dirname "$0")/.."

sections=("$@")
[[ ${#sections[@]} -gt 0 ]] || sections=(tack github releases nixpkgs manual)

bold=$'\e[1m' dim=$'\e[2m' red=$'\e[31m' green=$'\e[32m' yellow=$'\e[33m' reset=$'\e[0m'
if [[ ! -t 1 ]]; then
	bold="" dim="" red="" green="" yellow="" reset=""
fi

header() { printf '\n%s== %s ==%s\n' "$bold" "$1" "$reset"; }
row() { printf '  %-34s %-22s %-22s %s\n' "$1" "$2" "$3" "$4"; }
ok() { printf '%s%s%s' "$green" "$1" "$reset"; }
stale() { printf '%s%s%s' "$yellow" "$1" "$reset"; }
fail() { printf '%s%s%s' "$red" "$1" "$reset"; }

# newest of two versions (v prefix ignored)
version_newer() {
	local a="${1#v}" b="${2#v}"
	[[ "$a" != "$b" && "$(printf '%s\n%s\n' "$a" "$b" | sort -V | tail -1)" == "$a" ]]
}

# eval an expression against the tack-pinned nixpkgs, as `p`
nixpkgs_eval() {
	nix eval --raw --impure --expr \
		"let p = import (import ./.tack).nixpkgs { system = builtins.currentSystem; config.allowUnfree = true; }; in $1" 2>/dev/null
}

section_tack() {
	header "tack pins (just update [names...])"
	tack look | sed 's/^/  /'
}

# fetchFromGitHub { owner; repo; rev; } blocks, as "file:line owner repo rev"
github_pins() {
	rg -l --glob '*.nix' --glob '!.tack/**' 'fetchFromGitHub' . | sort | while read -r file; do
		awk -v file="${file#./}" '
			/^[[:space:]]*#/ { next }
			/fetchFromGitHub/ { inblock = 1; line = NR; owner = repo = rev = "" }
			inblock && match($0, /owner = "[^"]*"/) { owner = substr($0, RSTART + 9, RLENGTH - 10) }
			inblock && match($0, /repo = "[^"]*"/) { repo = substr($0, RSTART + 8, RLENGTH - 9) }
			inblock && match($0, /rev = "[^"]*"/) { rev = substr($0, RSTART + 7, RLENGTH - 8) }
			inblock && owner != "" && repo != "" && rev != "" {
				print file ":" line, owner, repo, rev
				inblock = 0
			}
		' "$file"
	done
}

section_github() {
	header "fetchFromGitHub pins (bump rev + hash in place)"
	row "repo" "pinned" "default branch" "status"
	local where owner repo rev head behind
	while read -r where owner repo rev; do
		if [[ "$rev" == *'$'* ]]; then
			row "$owner/$repo" "$rev" "-" "$(stale "interpolated rev, check by hand") ${dim}$where${reset}"
			continue
		fi
		if ! head=$(gh api "repos/$owner/$repo/commits/HEAD" --jq .sha 2>/dev/null); then
			row "$owner/$repo" "${rev:0:12}" "?" "$(fail "lookup failed") ${dim}$where${reset}"
			continue
		fi
		if [[ "$head" == "$rev" ]]; then
			row "$owner/$repo" "${rev:0:12}" "${head:0:12}" "$(ok "up to date")"
		else
			behind=$(gh api "repos/$owner/$repo/compare/$rev...$head" --jq .ahead_by 2>/dev/null || echo "?")
			row "$owner/$repo" "${rev:0:12}" "${head:0:12}" "$(stale "$behind commits behind") ${dim}$where${reset}"
		fi
	done < <(github_pins)
}

# name | file holding `version = "..."` | github repo with releases
releases=(
	"omniwm|pkgs/omniwm.nix|OmniNull/OmniWM"
	"rusty-teams|pkgs/rusty-teams.nix|danieldaeschle/rusty-teams"
	"sarasa|pkgs/sarasa.nix|be5invis/Sarasa-Gothic"
)

section_releases() {
	header "GitHub release downloads (bump version + hash)"
	row "package" "pinned" "latest release" "status"
	local entry name file repo pinned latest
	for entry in "${releases[@]}"; do
		IFS='|' read -r name file repo <<<"$entry"
		pinned=$(sed -nE 's/^[[:space:]]*version = "([^"]+)";.*/\1/p' "$file" | head -1)
		if ! latest=$(gh api "repos/$repo/releases/latest" --jq .tag_name 2>/dev/null); then
			row "$name" "$pinned" "?" "$(fail "lookup failed")"
			continue
		fi
		if version_newer "$latest" "$pinned"; then
			row "$name" "$pinned" "$latest" "$(stale "update available") ${dim}$file${reset}"
		else
			row "$name" "$pinned" "$latest" "$(ok "up to date")"
		fi
	done
}

section_nixpkgs() {
	header "overrides waiting on nixpkgs (drop when nixpkgs catches up)"
	row "override" "ours" "pinned nixpkgs" "status"
	local ours theirs src

	ours=$(sed -nE 's/^[[:space:]]*version = "([^"]+)";.*/\1/p' pkgs/omniwm.nix | head -1)
	theirs=$(nixpkgs_eval 'p.omniwm.version' || echo "?")
	if [[ "$theirs" != "?" ]] && ! version_newer "$ours" "$theirs"; then
		row "omniwm" "$ours" "$theirs" "$(ok "nixpkgs caught up: drop pkgs/omniwm.nix")"
	else
		row "omniwm" "$ours" "$theirs" "still needed"
	fi

	theirs=$(nixpkgs_eval 'p.tmux.version' || echo "?")
	src=$(nixpkgs_eval '"${p.tmux.src}"' || true)
	if [[ -n "$src" ]] && grep -rqs "pane-border-type" "$src"; then
		row "tmux-pane-border-type" "master" "$theirs" "$(ok "nixpkgs tmux has pane-border-type: drop pkgs/tmux-pane-border-type.nix")"
	else
		row "tmux-pane-border-type" "master" "$theirs" "still needed (no pane-border-type)"
	fi

	ours=$(awk '/fuzzback = /,/});/' overlays/default.nix | sed -nE 's/^[[:space:]]*version = "([^"]+)";.*/\1/p' | head -1)
	theirs=$(nixpkgs_eval 'p.tmuxPlugins.fuzzback.version' || echo "?")
	if [[ "$theirs" != "?" ]] && ! version_newer "${ours#unstable-}" "${theirs##*unstable-}"; then
		row "tmuxPlugins.fuzzback" "$ours" "$theirs" "$(ok "nixpkgs caught up: drop the overlay")"
	else
		row "tmuxPlugins.fuzzback" "$ours" "$theirs" "still needed"
	fi
}

section_manual() {
	header "not checked automatically"
	local url modified
	for url in $(grep -oE 'https://[^ ]+\.dmg' pkgs/apple-fonts/update.sh); do
		modified=$(curl -fsSI "$url" | sed -nE 's/^[Ll]ast-[Mm]odified: (.*)\r?$/\1/p' || true)
		row "apple-fonts/$(basename "$url")" "" "${modified:-?}" "${dim}unversioned; refresh with pkgs/apple-fonts/update.sh${reset}"
	done
	printf '  %s\n' \
		"${dim}patch-only overrides follow their input and break loudly when upstream changes:${reset}" \
		"${dim}  lig postPatch (home/modules/shell.nix), tmux-toggle-popup postPatch, party-hud/multiplexer-sidebar postPatch (home/modules/tmux.nix)${reset}"
}

for s in "${sections[@]}"; do
	"section_$s"
done
