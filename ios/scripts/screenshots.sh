#!/bin/bash
# Launches the simulator build on an iPhone and an iPad and screenshots every debug screen.
# Usage: scripts/screenshots.sh <path to Transfuse.app> <output dir>
# Optional env: TF_SCREENS="dvr sources" (subset), TF_ARGS="-TFServer http://…" (extra launch
# arguments), TF_TAG="-live" (file name suffix), TF_DEVICES="iphone" (default "iphone ipad"),
# TF_WAIT=3 (seconds before each screenshot).
set -euo pipefail
APP="$1"
OUT="$2"
BUNDLE=ca.zedtel.transfuse
mkdir -p "$OUT"

SCREENS=(home library live audio books search player player-live player-skip retro-guide retro-player
  multiview remote profiles pin kids audio-player podcast lyrics sleep subtitles airplay reader settings sources
  dvr conflict providers nas export program hub lineup favorites station artist coverflow playlists playlist
  smart tuner eq appearance devices manage-profiles server jellyfin)
if [ -n "${TF_SCREENS:-}" ]; then read -r -a SCREENS <<< "$TF_SCREENS"; fi
EXTRA=()
if [ -n "${TF_ARGS:-}" ]; then read -r -a EXTRA <<< "$TF_ARGS"; fi
TAG="${TF_TAG:-}"
WAIT="${TF_WAIT:-3}"
DEVICES="${TF_DEVICES:-iphone ipad}"

pick() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
prefix = sys.argv[1]
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    for d in devices[runtime]:
        if d["name"].startswith(prefix):
            print(d["udid"]); sys.exit()
' "$1"
}

shoot() {
  local device="$1" name="$2" appearances="$3"
  echo "== $name ($device)"
  xcrun simctl boot "$device" 2>/dev/null || true
  xcrun simctl bootstatus "$device" -b
  xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 || true
  xcrun simctl install "$device" "$APP"
  for appearance in $appearances; do
    xcrun simctl ui "$device" appearance "$appearance"
    for screen in "${SCREENS[@]}"; do
      xcrun simctl launch --terminate-running-process "$device" "$BUNDLE" -TFScreen "$screen" ${EXTRA[@]+"${EXTRA[@]}"} >/dev/null
      sleep "$WAIT"
      xcrun simctl io "$device" screenshot --type=png "$OUT/$name-$appearance-$screen$TAG.png" >/dev/null 2>&1 || echo "screenshot failed: $screen"
    done
  done
  xcrun simctl shutdown "$device" || true
}

IPHONE=$(pick "iPhone 17 Pro" || true); [ -n "$IPHONE" ] || IPHONE=$(pick "iPhone")
IPAD=$(pick "iPad Pro" || true); [ -n "$IPAD" ] || IPAD=$(pick "iPad")
case " $DEVICES " in *" iphone "*) shoot "$IPHONE" iphone "dark light" ;; esac
case " $DEVICES " in *" ipad "*) shoot "$IPAD" ipad "dark" ;; esac
ls "$OUT" | wc -l
