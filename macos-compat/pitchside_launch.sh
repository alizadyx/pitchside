#!/bin/bash
# Pitchside launcher: starts Football Manager with Pitchside's small memory reader loaded.
# Steam launch option:   "/path/to/Football Manager 27/pitchside_launch.sh" %command%
#
# The reader (pitchside_agent.dylib, built on your Mac by install.sh) only reads memory and answers
# the Pitchside app over a private socket in ~/Library/Application Support/Pitchside. No game files
# are changed, no BepInEx, no .NET. Remove the launch option to play without it.

# Steam bootstrapper passthrough (same as the stock Unity script).
for a in "$@"; do
    if [ "$a" = "SteamLaunch" ]; then
        rotated=0; max=$#
        while [ $rotated -lt $max ]; do
            if [ "$1" != "${1#"${PWD%/}/"}" ]; then
                to_rotate=$(($# - rotated))
                set -- "$@" "$0"
                while [ $((to_rotate-=1)) -ge 0 ]; do set -- "$@" "$1"; shift; done
                exec "$@"
            else
                set -- "$@" "$1"; shift; rotated=$((rotated+1))
            fi
        done
        echo "Could not determine game executable launched by Steam" 1>&2
        exit 1
    fi
done

BASEDIR="$(cd "$(dirname "$0")" && pwd -P)"
game="${1:-$BASEDIR/fm.app}"
[ $# -gt 0 ] && shift
# Given the .app (or a folder), run the executable inside it.
case "$game" in
    *.app|*.app/)
        inner="$(defaults read "${game%/}/Contents/Info" CFBundleExecutable 2>/dev/null || echo fm)"
        game="${game%/}/Contents/MacOS/$inner" ;;
esac

agent="$BASEDIR/pitchside_agent.dylib"
log="$HOME/Library/Application Support/Pitchside/launch.log"
mkdir -p "$(dirname "$log")"
{ echo "[$(date '+%F %T')] launching $game"; [ -f "$agent" ] || echo "  reader missing: $agent (re-run install.sh)"; } >> "$log"

# Steam's DRM check wants the game folder as the working directory and the app id set.
cd "$BASEDIR" || exit 1
appid="$(tr -dc '0-9' < "$BASEDIR/steam_appid.txt" 2>/dev/null)"
if [ -n "$appid" ]; then export SteamAppId="$appid" SteamGameId="$appid" SteamOverlayGameId="$appid"; fi

inserts="$agent"
[ -n "${DYLD_INSERT_LIBRARIES:-}" ] && inserts="$inserts:$DYLD_INSERT_LIBRARIES"   # keep Steam's overlay
[ -f "$agent" ] || inserts="${DYLD_INSERT_LIBRARIES:-}"
export ARCHPREFERENCE="arm64"
# DYLD_* must go through `arch -e`, never exported: /usr/bin/arch itself must not load them.
exec arch -arm64 -e DYLD_INSERT_LIBRARIES="$inserts" "$game" "$@"
