#!/bin/bash
# Opens the built app with sample data in a simulator and saves a picture of each main screen.
# Usage: screenshots.sh <path to SleepFactor.app> <output folder>
set -euo pipefail
app=$1 out=$2
mkdir -p "$out"
device=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = [d for runtime, items in json.load(sys.stdin)["devices"].items() if "iOS" in runtime for d in items]
names = [d for d in devices if re.fullmatch(r"iPhone \d+ Pro", d["name"])]
print(max(names, key=lambda d: int(d["name"].split()[1]))["udid"])')
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device"
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3
xcrun simctl install "$device" "$app"
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")

shoot() {
  name=$1; shift
  xcrun simctl launch --terminate-running-process "$device" "$bundle" -demo "$@"
  sleep 10
  xcrun simctl io "$device" screenshot "$out/$name.png"
}
shoot welcome -welcome
shoot onboarding -onboarding
for screen in today journal sleep insights; do shoot "$screen" -tab "$screen"; done
for screen in night insight drinks; do shoot "$screen" -open "$screen"; done
xcrun simctl ui "$device" appearance dark
for screen in today sleep insights; do shoot "$screen-dark" -tab "$screen"; done
shoot night-dark -open night
