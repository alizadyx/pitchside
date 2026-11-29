#!/bin/bash
# Pitchside installer: Football Manager 27 (or 26), Steam version, Apple Silicon Mac.
#
#   bash install.sh                                   # default Steam folder for FM27
#   bash install.sh "/path/to/Football Manager 27"    # if your game is somewhere else
#
# What it does. None of the game's own files are changed or replaced:
#   1. Builds Pitchside's native reader (a small read-only library) on your Mac and adds
#      pitchside_launch.sh next to the game. This is the recommended way to scan.
#   2. Also adds the older BepInEx route as a fallback (mod loader, .NET 6 runtime for arm64,
#      about 30 MB the first time, and the Pitchside plugin). Skip it with --no-bepinex.
#   3. Prints the exact Steam launch option to paste.
# Safe to run again to update. To uninstall, see README.md.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
BEPINEX=1
if [ "${1:-}" = "--no-bepinex" ]; then BEPINEX=0; shift; fi
GAME="${1:-$HOME/Library/Application Support/Steam/steamapps/common/Football Manager 27}"
GAME="${GAME%/}"
SUPPORT="$HOME/Library/Application Support"
DATA="$SUPPORT/Pitchside"

if [ "$(uname -m)" != "arm64" ]; then
  echo "Pitchside needs an Apple Silicon Mac (M1 or newer). This Mac reports: $(uname -m)" >&2
  exit 1
fi
if ! command -v clang >/dev/null 2>&1; then
  echo "Apple's Command Line Tools are needed to build the reader. Run this once, then try again:" >&2
  echo "  xcode-select --install" >&2
  exit 1
fi
if [ ! -d "$GAME/fm.app" ]; then
  echo "Can't find the game (fm.app) in:" >&2
  echo "  $GAME" >&2
  echo "" >&2
  echo "Find your game folder in Steam: right-click the game → Manage → Browse local files." >&2
  echo "Then run:  bash install.sh \"/path/to/that/folder\"" >&2
  exit 1
fi
if pgrep -f "Football Manager 2[0-9].*fm.app" >/dev/null 2>&1 || pgrep -x fm >/dev/null 2>&1; then
  echo "Please quit Football Manager first, then run this again." >&2
  exit 1
fi

GAME_NAME="$(basename "$GAME")"

# Earlier versions of this project were called FMScoutMac: move their data across.
[ -d "$HOME/fmscout_bep" ] && [ ! -e "$HOME/pitchside_bep" ] && mv "$HOME/fmscout_bep" "$HOME/pitchside_bep"
[ -d "$SUPPORT/FMScoutMac" ] && [ ! -e "$DATA" ] && mv "$SUPPORT/FMScoutMac" "$DATA"

export FM26_GAME="$GAME"
export FM26_BEP="$HOME/pitchside_bep/$GAME_NAME"
COMPAT="$HERE/macos-compat"

echo "== Pitchside installer =="
echo "Game:          $GAME"
echo "Launcher copy: $FM26_BEP"
echo ""

echo "== 1/6 Native reader =="
clang -dynamiclib -O2 -arch arm64 -Wall -o "$GAME/pitchside_agent.dylib" "$HERE/agent/pitchside_agent.c"
codesign --force -s - "$GAME/pitchside_agent.dylib" >/dev/null 2>&1 || true
cp "$COMPAT/pitchside_launch.sh" "$GAME/pitchside_launch.sh"
chmod +x "$GAME/pitchside_launch.sh"
echo "   built pitchside_agent.dylib and added pitchside_launch.sh"

echo ""
if [ "$BEPINEX" = "1" ]; then
echo "== 2/6 BepInEx fallback: .NET runtime, injector and launcher =="
bash "$COMPAT/setup_arm64.sh"

echo ""
echo "== 3/6 BepInEx core =="
CORE="$GAME/BepInEx/core"
mkdir -p "$CORE" "$GAME/BepInEx/plugins" "$GAME/BepInEx/config"
if [ ! -d "$CORE/backup-stock" ] && ls "$CORE"/*.dll >/dev/null 2>&1; then
  mkdir -p "$CORE/backup-stock"
  find "$CORE" -maxdepth 1 -type f \( -name "*.dll" -o -name "*.dylib" \) -exec cp {} "$CORE/backup-stock/" \;
  echo "   backed up the BepInEx core you already had to BepInEx/core/backup-stock"
fi
cp "$COMPAT/dist/bepinex-core/"* "$CORE/"
find "$GAME/BepInEx" -name "._*" -delete 2>/dev/null || true
echo "   installed $(ls "$COMPAT/dist/bepinex-core" | wc -l | tr -d ' ') core files"

echo ""
echo "== 4/6 Pitchside plugin (fallback) =="
rm -rf "$GAME/BepInEx/plugins/FMScoutMac"          # the plugin's earlier name
mkdir -p "$GAME/BepInEx/plugins/Pitchside"
cp "$HERE/plugin/dist/Pitchside.dll" "$GAME/BepInEx/plugins/Pitchside/"
echo "   installed BepInEx/plugins/Pitchside/Pitchside.dll"

echo ""
else
  echo "== 2-4/6 BepInEx fallback skipped (--no-bepinex) =="
fi

echo ""
echo "== 5/6 Memory map for this game version =="
mkdir -p "$DATA"
case "$GAME_NAME" in
  *27*)
    SHIPPED="$HERE/plugin/offsets.fm27-mac.json"
    if [ ! -f "$DATA/offsets.json" ]; then
      cp "$SHIPPED" "$DATA/offsets.json"
      echo "   installed the FM27 memory map"
    elif ! cmp -s "$SHIPPED" "$DATA/offsets.json"; then
      backup="$DATA/offsets.backup-$(date +%Y%m%d-%H%M%S).json"
      cp "$DATA/offsets.json" "$backup"
      cp "$SHIPPED" "$DATA/offsets.json"
      echo "   updated the FM27 memory map (your previous one is saved as $(basename "$backup"))"
    else
      echo "   FM27 memory map already up to date"
    fi
    ;;
  *)
    echo "   using the plugin's built-in FM26 map"
    ;;
esac

echo ""
echo "== 6/6 Clear the download quarantine on the added files =="
for p in "$GAME/pitchside_launch.sh" "$GAME/pitchside_agent.dylib" "$GAME/BepInEx" "$GAME/libdoorstop.dylib" "$GAME/run_bepinex_arm64.sh" "$GAME/dotnet_arm64" "$FM26_BEP"; do
  [ -e "$p" ] && xattr -dr com.apple.quarantine "$p" 2>/dev/null || true
done
echo "   done"

LINE="\"$GAME/pitchside_launch.sh\" %command%"
OLD="\"$GAME/run_bepinex_arm64.sh\" %command%"
printf '%s' "$LINE" | pbcopy 2>/dev/null && COPIED=" (already copied to your clipboard)" || COPIED=""

echo ""
echo "================================================================"
echo " Last step, in Steam:"
echo "   right-click $GAME_NAME → Properties → General → Launch Options"
echo "   and replace what is there with this whole line$COPIED:"
echo ""
echo "   $LINE"
echo ""
echo " Then start the game from Steam as usual and load your save."
echo " Pitchside's status bar shows a green 'FM connected' dot when the"
echo " reader is running; scans then take a few seconds."
if [ "$BEPINEX" = "1" ]; then
echo ""
echo " Fallback: the old BepInEx launch option still works (and loads the"
echo " native reader too):"
echo "   $OLD"
fi
echo ""
echo " Problems? See $DATA/launch.log"
echo "================================================================"
