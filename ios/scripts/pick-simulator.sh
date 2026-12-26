#!/bin/bash
# Prints the UDID of the newest available simulator whose name starts with $1 (e.g. "iPhone 17 Pro").
xcrun simctl list devices available -j | python3 -c '
import json, sys
prefix = sys.argv[1]
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    for d in devices[runtime]:
        if d["name"].startswith(prefix):
            print(d["udid"]); sys.exit()
sys.exit(1)
' "$1"
