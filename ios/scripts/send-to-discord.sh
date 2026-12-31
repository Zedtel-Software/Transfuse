#!/usr/bin/env bash
# Posts the end of a build to a Discord channel, with the IPA attached if there is one. Never fails the build.
# Needs DISCORD_WEBHOOK_URL, a secret in Codemagic. Without it nothing is sent.
set -uo pipefail
cd "$(dirname "$0")/.."
[ -n "${DISCORD_WEBHOOK_URL:-}" ] || { echo "DISCORD_WEBHOOK_URL is not set, nothing sent"; exit 0; }
# A build is named by its commit, the same id the app shows in Settings.
number=$(git rev-parse --short HEAD)
change=$(git log -1 --format=%s)
ipa=Transfuse.ipa
if [ ! -s "$ipa" ]; then text="❌ **Transfuse build $number failed**, no IPA."
elif grep -q 'TEST SUCCEEDED' test.log 2>/dev/null; then text="✅ **Transfuse build $number** is ready, tests passed."
else text="⚠️ **Transfuse build $number** was made, but the tests failed or did not finish."; fi
files=()
if [ -s "$ipa" ]; then
  if [ "$(wc -c < "$ipa")" -le $((20 * 1024 * 1024)) ]; then files=(-F "files[0]=@$ipa;filename=Transfuse-$number.ipa")
  else text="$text The IPA is over Discord's 20 MB limit, download it from Codemagic."; fi
fi
body=$(mktemp); trap 'rm -f "$body"' EXIT
python3 -c 'import json, sys; print(json.dumps({"content": sys.argv[1][:1900], "allowed_mentions": {"parse": []}}))' "$text
$change" > "$body"
code=$(curl -s -o /dev/null -w '%{http_code}' --retry 3 --max-time 120 -F "payload_json=<$body;type=application/json" ${files[@]+"${files[@]}"} "$DISCORD_WEBHOOK_URL") || true
case $code in 2*) echo "Sent to Discord";; *) echo "Discord did not take it (HTTP $code)";; esac
exit 0
