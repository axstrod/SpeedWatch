#!/bin/bash
# App Store screenshots from the large iPhone simulator (1320 x 2868), with the
# location set to San José City Hall so nobody's real position is in a picture.
# Writes shots/*.png. Used by .github/workflows/appstore-shots.yml.
set -uo pipefail
ID=com.axstrod.SpeedWatch
APP=build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
tmo() { perl -e 'alarm shift; exec @ARGV' "$@"; }   # macOS has no coreutils timeout
RUNTIME=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
r = [x for x in json.load(sys.stdin)["runtimes"] if x["isAvailable"] and x["identifier"].split(".")[-1].startswith("iOS")]
print(max(r, key=lambda x: [int(n) for n in x["version"].split(".")])["identifier"])')
for t in iPhone-17-Pro-Max iPhone-16-Pro-Max; do
  UDID=$(xcrun simctl create shots com.apple.CoreSimulator.SimDeviceType.$t "$RUNTIME" 2>/dev/null) && break
done
echo "Simulator $t $UDID on $RUNTIME"
xcrun simctl boot "$UDID" || true      # boots while the app builds
xcodebuild build -project SpeedWatch.xcodeproj -scheme SpeedWatch -configuration Debug \
  -destination "id=$UDID" -derivedDataPath build > shots.log 2>&1 || {
    grep -E "error:" shots.log | sort -u | head -15 | sed 's/^/::error title=Compile::/'; exit 1; }
tmo 600 xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP"
xcrun simctl privacy "$UDID" grant location-always $ID || xcrun simctl privacy "$UDID" grant location $ID
xcrun simctl location "$UDID" set 37.3382,-121.8863
xcrun simctl ui "$UDID" appearance dark
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 \
  --dataNetwork wifi --wifiBars 3 --cellularMode active --cellularBars 4 || true
mkdir -p shots
# The green look John uses (Forest colours with the serif font).
LOOK=(-appearanceAccent "#7CC47F" -appearanceBackground "#13211A" -appearanceFont serif)
snap() {   # name, seconds to wait, then launch arguments
  name=$1; wait=$2; shift 2
  tmo 30 xcrun simctl terminate "$UDID" $ID 2>/dev/null || true
  tmo 120 xcrun simctl launch --stdout="$PWD/shots/$name.txt" "$UDID" $ID "${LOOK[@]}" "$@" >/dev/null &
  sleep "$wait"
  tmo 60 xcrun simctl io "$UDID" screenshot "shots/$name.png" || echo "::warning::no picture for $name"
  grep -E "ERROR|ROADASK|BAYAREA" "shots/$name.txt" || true
}
snap warmup 60 -SWTab drive
snap drive 45 -SWTab drive -SWPlanTo "Alum Rock Park, San Jose"
snap bay-area-roads 35 -SWTab roads -SWBayArea calm
snap road-mount-hamilton 40 -SWTab roads -SWRoad rd-130
snap road-hicks 40 -SWTab roads -SWRoad rd-hicks
snap meet-map 40 -SWTab meets -SWMeetsMap YES
snap describe-your-drive 60 -SWTab roads -SWRoadAsk "Scenic drive with windy mountain roads, low traffic"
ls -la shots
