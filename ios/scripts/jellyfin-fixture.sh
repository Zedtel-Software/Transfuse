#!/bin/bash
# Starts a Jellyfin server with a small test library, for the app's Jellyfin tests and screenshots.
# Leaves it on http://127.0.0.1:8096 with user alex / jelly-secret.
#   - a movie (40 s), a 20 s MKV with two audio tracks, embedded and external subtitles, a series with two episodes, and albums by two artists (one song with LRC lyrics), made with ffmpeg
#   - setup wizard, user and Movies / Shows / Music libraries done through the API
# Usage: scripts/jellyfin-fixture.sh <work dir>
#   JELLYFIN_RUNNING=1 MEDIA_ROOT_IN_SERVER=/media  — use a server that is already running
#   (e.g. the jellyfin/jellyfin Docker image with <work dir>/media mounted at /media).
set -euo pipefail
WORK="$1"
mkdir -p "$WORK"
WORK="$(cd "$WORK" && pwd)"
MEDIA="$WORK/media"
mkdir -p "$MEDIA/movies/Neon Harvest (2025)" "$MEDIA/movies/Polyglot (2024)" "$MEDIA/tv/The Coastal Line/Season 02" "$MEDIA/music/Marah Vane/Slow Tides" "$MEDIA/music/The Lanterns/Northern Static"

command -v ffmpeg >/dev/null || brew install ffmpeg
ff() { ffmpeg -hide_banner -loglevel error -y "$@"; }
ff -f lavfi -i testsrc2=size=1280x720:rate=24 -f lavfi -i sine=frequency=330 -t 40 \
  -c:v libx264 -preset veryfast -pix_fmt yuv420p -c:a aac "$MEDIA/movies/Neon Harvest (2025)/Neon Harvest (2025).mp4"
# Track switching and chapters: English + German audio, English SubRip inside, French .srt beside it.
POLY="$MEDIA/movies/Polyglot (2024)"
printf '1\n00:00:01,000 --> 00:00:05,000\nHello from the subtitle track.\n\n2\n00:00:06,000 --> 00:00:12,000\nSecond cue.\n' > "$WORK/cues.srt"
printf ';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=6000\ntitle=Opening\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=6000\nEND=14000\ntitle=Second Act\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=14000\nEND=20000\ntitle=Finale\n' > "$WORK/chapters.txt"
ff -f lavfi -i testsrc2=size=640x360:rate=25 -f lavfi -i sine=frequency=440 -f lavfi -i sine=frequency=880 -i "$WORK/cues.srt" -i "$WORK/chapters.txt" -t 20 \
  -map 0:v -map 1:a -map 2:a -map 3:s -map_chapters 4 -c:v libx264 -preset veryfast -pix_fmt yuv420p -c:a aac -c:s srt \
  -metadata:s:a:0 language=eng -metadata:s:a:0 title="English Stereo" -metadata:s:a:1 language=deu -metadata:s:a:1 title="Deutsch" \
  -metadata:s:s:0 language=eng "$POLY/Polyglot (2024).mkv"
cp "$WORK/cues.srt" "$POLY/Polyglot (2024).fr.srt"
for e in 05 06; do
  ff -f lavfi -i testsrc=size=1280x720:rate=25 -f lavfi -i sine=frequency=440 -t 30 \
    -c:v libx264 -preset veryfast -pix_fmt yuv420p -c:a aac "$MEDIA/tv/The Coastal Line/Season 02/The Coastal Line - S02E$e.mp4"
done
n=1
for t in "Harbor Lights" "Amber Route" "Paper Cities"; do
  ff -f lavfi -i "sine=frequency=$((200 + n * 110)):duration=20" -c:a libmp3lame -b:a 128k \
    -metadata title="$t" -metadata artist="Marah Vane" -metadata album_artist="Marah Vane" -metadata album="Slow Tides" \
    -metadata track=$n -metadata date=2026 -metadata genre=Ambient "$MEDIA/music/Marah Vane/Slow Tides/0$n $t.mp3"
  n=$((n + 1))
done
printf '[ti:Harbor Lights]\n[ar:Marah Vane]\n[00:01.00]Lights along the harbor\n[00:05.50]Folding into the tide\n[00:10.00]I kept a lantern burning\n[00:15.00]For the ships that never arrive\n' \
  > "$MEDIA/music/Marah Vane/Slow Tides/01 Harbor Lights.lrc"
n=1
for t in "Signal Fires" "Low Orbit"; do
  ff -f lavfi -i "sine=frequency=$((500 + n * 70)):duration=15" -c:a libmp3lame -b:a 128k \
    -metadata title="$t" -metadata artist="The Lanterns" -metadata album_artist="The Lanterns" -metadata album="Northern Static" \
    -metadata track=$n -metadata date=2024 -metadata genre=Synthpop "$MEDIA/music/The Lanterns/Northern Static/0$n $t.mp3"
  n=$((n + 1))
done

ROOT="${MEDIA_ROOT_IN_SERVER:-$MEDIA}"
if [ -z "${JELLYFIN_RUNNING:-}" ]; then
  # macOS: the Jellyfin app from Homebrew, run headless.
  [ -d /Applications/Jellyfin.app ] || brew install --cask jellyfin
  APP=/Applications/Jellyfin.app
  BIN=$(find "$APP/Contents" -type f -perm -u+x \( -name jellyfin -o -name Jellyfin.Server \) | head -1)
  FFMPEG=$(find "$APP/Contents" -type f -name ffmpeg | head -1)
  [ -n "$FFMPEG" ] || FFMPEG=$(command -v ffmpeg)
  echo "jellyfin: $BIN (ffmpeg $FFMPEG)"
  mkdir -p "$WORK/data" "$WORK/cache" "$WORK/config" "$WORK/log"
  "$BIN" --datadir "$WORK/data" --cachedir "$WORK/cache" --configdir "$WORK/config" --logdir "$WORK/log" \
    --ffmpeg "$FFMPEG" --nowebclient > "$WORK/jellyfin.log" 2>&1 &
  echo $! > "$WORK/jellyfin.pid"
fi
for _ in $(seq 1 90); do
  curl -fs http://127.0.0.1:8096/System/Info/Public >/dev/null && break
  sleep 2
done
curl -fsS http://127.0.0.1:8096/System/Info/Public; echo

python3 - "$ROOT" <<'PY'
import json, sys, time, urllib.request

BASE, ROOT = "http://127.0.0.1:8096", sys.argv[1]
AUTH = 'MediaBrowser Client="Transfuse CI", Device="CI", DeviceId="transfuse-ci-fixture", Version="0.1.0"'
token = None

def call(method, path, body=None):
    req = urllib.request.Request(BASE + path, data=json.dumps(body).encode() if body is not None else None, method=method)
    req.add_header("Authorization", AUTH + (f', Token="{token}"' if token else ""))
    req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=60) as resp:
        text = resp.read()
        return json.loads(text) if text else None

info = call("GET", "/System/Info/Public")
if not info.get("StartupWizardCompleted"):
    call("POST", "/Startup/Configuration", {"ServerName": "Zedtel Jellyfin", "UICulture": "en-US",
                                            "MetadataCountryCode": "CA", "PreferredMetadataLanguage": "en"})
    call("GET", "/Startup/User")
    call("POST", "/Startup/User", {"Name": "alex", "Password": "jelly-secret"})
    call("POST", "/Startup/RemoteAccess", {"EnableRemoteAccess": True})
    call("POST", "/Startup/Complete")
token = call("POST", "/Users/AuthenticateByName", {"Username": "alex", "Pw": "jelly-secret"})["AccessToken"]
# The test media is short: save resume points from the first second (default 5 min).
config = call("GET", "/System/Configuration")
config["MinResumeDurationSeconds"] = 0
config.setdefault("TrickplayOptions", {})["Interval"] = 2000  # scrub thumbnails every 2 s (default 10 s)
call("POST", "/System/Configuration", config)
existing = {v["Name"] for v in call("GET", "/Library/VirtualFolders")}
for name, kind, folder in [("Movies", "movies", "movies"), ("Shows", "tvshows", "tv"), ("Music", "music", "music")]:
    if name not in existing:
        path = urllib.request.quote(f"{ROOT}/{folder}")
        options = {"EnableChapterImageExtraction": True, "ExtractChapterImagesDuringLibraryScan": True,
                   "EnableTrickplayImageExtraction": True, "ExtractTrickplayImagesDuringLibraryScan": True} if kind == "movies" else {}
        call("POST", f"/Library/VirtualFolders?name={name}&collectionType={kind}&paths={path}&refreshLibrary=false", {"LibraryOptions": options})
# One full scan once every library exists (scans started per library overlap and can come back empty).
for attempt in range(90):
    if attempt % 30 == 0:
        call("POST", "/Library/Refresh")
    time.sleep(2)
    items = call("GET", "/Items?recursive=true&includeItemTypes=Movie,Episode,Audio")
    if items["TotalRecordCount"] >= 9:
        break
print("jellyfin ready:", ", ".join(f'{i["Type"]} {i["Name"]}' for i in items["Items"]))
if items["TotalRecordCount"] < 9:
    sys.exit("library scan did not find the test media")
PY
