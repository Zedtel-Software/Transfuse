#!/bin/bash
# Starts Diffuse (its latest release) with real recordings, for the app's integration tests and
# live-data screenshots in CI. Leaves it running on http://127.0.0.1:8000 (password ci-secret).
#   - a live test channel (ffmpeg testsrc2 → HLS on :8765), imported as four channels, two tuners
#   - an XMLTV guide for them from an hour ago to nine hours ahead
#   - two finished recordings, one recording in progress, upcoming one-offs, a series, a conflict
# Usage: scripts/server-fixture.sh <work dir>
set -euo pipefail
WORK="$1"
PASSWORD=ci-secret
mkdir -p "$WORK/src"

command -v ffmpeg >/dev/null || brew install ffmpeg
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) asset=diffuse-darwin-arm64 ;;
  Linux-x86_64) asset=diffuse-linux-amd64 ;;
  Linux-aarch64) asset=diffuse-linux-arm64 ;;
  Darwin-x86_64) asset= ;; # no release for Intel Macs, so build it
  *) echo "no Diffuse build for this machine" >&2; exit 1 ;;
esac
if [ -n "$asset" ]; then
  release=https://github.com/Zedtel-Software/Diffuse/releases/latest/download
  (cd "$WORK" && curl -fsSLO "$release/$asset" && curl -fsSLO "$release/SHA256SUMS" &&
    grep " $asset\$" SHA256SUMS | shasum -a 256 -c - && chmod +x "$asset" && mv "$asset" diffuse)
else
  command -v go >/dev/null || brew install go
  git clone -q --depth 1 https://github.com/Zedtel-Software/Diffuse.git "$WORK/diffuse-src"
  (cd "$WORK/diffuse-src" && CGO_ENABLED=0 go build -trimpath -o ../diffuse ./cmd/diffuse)
fi

ffmpeg -hide_banner -loglevel error -re \
  -f lavfi -i "testsrc2=size=1280x720:rate=30" -f lavfi -i "sine=frequency=440" \
  -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 60 -c:a aac \
  -f hls -hls_time 2 -hls_list_size 10 -hls_flags delete_segments "$WORK/src/live.m3u8" > "$WORK/source.log" 2>&1 &
echo $! > "$WORK/source.pid"
(cd "$WORK/src" && exec python3 -m http.server 8765 --bind 127.0.0.1) > "$WORK/http.log" 2>&1 &
echo $! > "$WORK/http.pid"

"$WORK/diffuse" --bind 127.0.0.1 --port 8000 --password "$PASSWORD" --tuners 2 \
  --name "Zedtel Media Server" --recordings-dir "$WORK/recordings" --data-dir "$WORK/data" > "$WORK/server.log" 2>&1 &
echo $! > "$WORK/server.pid"

for _ in $(seq 1 60); do
  curl -fs http://127.0.0.1:8000/api/v1/status >/dev/null && curl -fs http://127.0.0.1:8765/live.m3u8 >/dev/null && break
  sleep 1
done

python3 - "$PASSWORD" <<'PY'
import json, sys, time, urllib.request
from datetime import datetime, timedelta, timezone
from xml.sax.saxutils import escape

BASE = "http://127.0.0.1:8000/api/v1"
token = None

def call(method, path, body=None, raw=None):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(BASE + path, data=data, method=method)
    if body is not None:
        req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    with urllib.request.urlopen(req) as resp:
        text = resp.read()
        return json.loads(text) if text else None

def at(delta):
    return (datetime.now(timezone.utc) + delta).replace(microsecond=0).strftime("%Y-%m-%dT%H:%M:%SZ")

token = call("POST", "/login", {"password": sys.argv[1], "client": "ci-fixture"})["token"]
m3u = "#EXTM3U\n" + "".join(
    f'#EXTINF:-1 tvg-id="{tid}" tvg-chno="{num}" group-title="{group}",{name}\nhttp://127.0.0.1:8765/live.m3u8\n'
    for tid, num, group, name in [("apex", "2", "Drama", "Apex One"), ("meridian", "4", "Docuseries", "Meridian"),
                                  ("lumen", "7", "Sports", "Lumen Sports"), ("cascade", "16", "Nature", "Cascade")])
channels = call("POST", "/channels/import", raw=m3u.encode())["channels"]
ids = {c["name"]: c["id"] for c in channels}

# Guide: each channel cycles through its shows from an hour ago, on half-hour boundaries.
shows = {
    "apex": [("Midnight Frequency", 75, "Drama", "S3 E1 · Static Bloom",
              "A late-night radio host starts receiving broadcasts that haven't happened yet. Season 3 premiere."),
             ("The Signal", 30, "Drama", "S1 E4", "Two engineers chase an echo across the northern grid."),
             ("Nightwatch News", 45, "News", None, "The day's headlines, weather and the overnight forecast.")],
    "meridian": [("The Coastal Line", 60, "Documentary", "S2 E5", "Following the last ferry crews of the outer islands."),
                 ("Deep Field", 60, "Documentary", "S3 E1", "What the darkest patch of sky can tell us about everything else."),
                 ("Archive", 30, "Documentary", None, "Rare footage from the national film vaults.")],
    "lumen": [("Harbor FC v Vale", 135, "Sports", "Premier Division", "Live from Harbor Stadium."),
              ("Full Time", 45, "Sports", None, "Highlights, reaction and the table.")],
    "cascade": [("Wildlands", 60, "Nature", "S1 E2", "Wolves return to the river valley."),
                ("Tidepools", 30, "Nature", None, "A day in the life of the intertidal zone."),
                ("Night Sky", 30, "Nature", None, "This month's meteor showers and planets.")],
}
now = datetime.now(timezone.utc)
cursor0 = now.replace(minute=(now.minute // 30) * 30, second=0, microsecond=0) - timedelta(hours=1)
fmt = lambda d: d.strftime("%Y%m%d%H%M%S +0000")
xml = ['<?xml version="1.0" encoding="UTF-8"?>', '<tv generator-info-name="transfuse-ci">']
for tid in shows:
    xml.append(f'  <channel id="{tid}"><display-name>{tid}</display-name></channel>')
for tid, items in shows.items():
    cursor, i = cursor0, 0
    while cursor < now + timedelta(hours=9):
        title, minutes, category, sub, desc = items[i % len(items)]
        stop = cursor + timedelta(minutes=minutes)
        xml.append(f'  <programme start="{fmt(cursor)}" stop="{fmt(stop)}" channel="{tid}">'
                   f'<title>{escape(title)}</title>' + (f'<sub-title>{escape(sub)}</sub-title>' if sub else '') +
                   f'<desc>{escape(desc)}</desc><category>{escape(category)}</category></programme>')
        cursor, i = stop, i + 1
xml.append('</tv>')
guide = call("POST", "/guide/import", raw="\n".join(xml).encode())
print("guide:", guide)

def record(title, channel, delta, seconds, force=False):
    return call("POST", "/recordings", {"title": title, "channelId": ids[channel], "start": at(delta),
                                        "durationSeconds": seconds, "force": force})

first = record("Midnight Frequency", "Apex One", timedelta(seconds=0), 20)
second = record("The Coastal Line", "Meridian", timedelta(seconds=24), 14)
record("Harbor FC v Vale", "Lumen Sports", timedelta(seconds=42), 3600)  # still recording during CI
record("Evening News", "Apex One", timedelta(hours=1, minutes=30), 1800)
series_start = datetime.now(timezone.utc) + timedelta(hours=2, minutes=10)
call("POST", "/series", {"title": "Wildlands", "channelId": ids["Cascade"], "weekdays": list(range(7)),
                         "startLocal": series_start.strftime("%H:%M"), "durationSeconds": 1800, "timeZone": "UTC"})
# Three overlapping recordings at +3h30 with two tuners: a conflict.
record("World in Focus", "Meridian", timedelta(hours=3), 3600)
record("Night Shift", "Apex One", timedelta(hours=3, minutes=15), 3600)
record("Deep Field", "Cascade", timedelta(hours=3, minutes=30), 3600, force=True)

deadline = time.time() + 120
while time.time() < deadline:
    done = {r["id"]: r for r in call("GET", "/recordings?status=completed")}
    if first["id"] in done and second["id"] in done:
        break
    time.sleep(2)
else:
    print("recordings did not complete:", json.dumps(call("GET", "/recordings"), indent=1))
    sys.exit(1)
recs = call("GET", "/recordings")
print("fixture ready:", ", ".join(f'{r["title"]} ({r["status"]})' for r in recs))
print("conflicts:", len(call("GET", "/conflicts")["conflicts"]))
PY
