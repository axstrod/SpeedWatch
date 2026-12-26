#!/bin/bash
# App Store screenshots from the large iPhone simulator (1320 x 2868), with the
# location set to San José City Hall so nobody's real position is in a picture.
# Writes shots/*.png, curvecrew-screenshots.zip and shots-run.log, and fails if
# a picture is missing. Used by Codemagic and .github/workflows/appstore-shots.yml.
set -uo pipefail
OUT="$PWD/shots"
rm -rf "$OUT" curvecrew-screenshots.zip; mkdir -p "$OUT"
exec > >(tee "$PWD/shots-run.log") 2>&1
ID=com.axstrod.SpeedWatch
APP=build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
tmo() { perl -e 'alarm shift; exec @ARGV' "$@"; }   # macOS has no coreutils timeout

# The green look John uses (Forest colours with the serif font).
LOOK="-appearanceAccent|#7CC47F|-appearanceBackground|#13211A|-appearanceFont|serif"
# name|seconds to wait|launch arguments
SHOTS="drive|40|$LOOK|-SWTab|drive|-SWPlanTo|Alum Rock Park, San Jose
bay-area-roads|30|$LOOK|-SWTab|roads|-SWBayArea|calm
road-mount-hamilton|35|$LOOK|-SWTab|roads|-SWRoad|rd-130
road-hicks|35|$LOOK|-SWTab|roads|-SWRoad|rd-hicks
meet-map|40|$LOOK|-SWTab|meets|-SWMeetsMap|YES
describe-your-drive|50|$LOOK|-SWTab|roads|-SWRoadAsk|Scenic drive with windy mountain roads, low traffic"

RUNTIME=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
r = [x for x in json.load(sys.stdin)["runtimes"] if x["isAvailable"] and x["identifier"].split(".")[-1].startswith("iOS")]
print(max(r, key=lambda x: [int(n) for n in x["version"].split(".")])["identifier"])')
for t in iPhone-17-Pro-Max iPhone-16-Pro-Max; do
  UDID=$(xcrun simctl create shots com.apple.CoreSimulator.SimDeviceType.$t "$RUNTIME") && break
done
echo "Simulator $t $UDID on $RUNTIME"
xcrun simctl boot "$UDID" || true      # boots while the app builds
xcodebuild build-for-testing -project SpeedWatch.xcodeproj -scheme SpeedWatch -configuration Debug \
  -destination "id=$UDID" -derivedDataPath build > shots.log 2>&1 || {
    grep -E "error:" shots.log | sort -u | head -15 | sed 's/^/::error title=Compile::/'; exit 1; }
tmo 600 xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP" || exit 1
xcrun simctl privacy "$UDID" grant location-always $ID || xcrun simctl privacy "$UDID" grant location $ID
xcrun simctl location "$UDID" set 37.3382,-121.8863 || exit 1   # never fall back to another place
xcrun simctl ui "$UDID" appearance dark
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 \
  --dataNetwork wifi --wifiBars 3 --cellularMode active --cellularBars 4 || true

grab() {   # name: try simctl twice, the second time by way of /tmp
  tmo 60 xcrun simctl io "$UDID" screenshot --type=png "$OUT/$1.png"
  [ -s "$OUT/$1.png" ] && return 0
  rm -f "/tmp/$1.png"
  tmo 60 xcrun simctl io "$UDID" screenshot "/tmp/$1.png" && cp "/tmp/$1.png" "$OUT/$1.png"
  [ -s "$OUT/$1.png" ]
}
launch() {   # name, then launch arguments
  local name=$1; shift
  tmo 30 xcrun simctl terminate "$UDID" $ID 2>/dev/null || true
  tmo 120 xcrun simctl launch --stdout="$OUT/$name.txt" "$UDID" $ID "$@" </dev/null &
}

launch warmup -SWTab drive
sleep 60
if grab warmup; then
  while IFS= read -r line; do
    IFS='|' read -r -a p <<< "$line"
    launch "${p[0]}" "${p[@]:2}"
    sleep "${p[1]}"
    grab "${p[0]}" </dev/null || echo "simctl wrote no picture for ${p[0]}"
    grep -E "ERROR|ROADASK|BAYAREA" "$OUT/${p[0]}.txt" || true
  done <<< "$SHOTS"
else
  echo "simctl can't take pictures here"
  xcrun simctl io "$UDID" enumerate | head -40
fi
rm -f "$OUT/warmup.png"

missing=$(while IFS= read -r l; do [ -s "$OUT/${l%%|*}.png" ] || echo "$l"; done <<< "$SHOTS")
if [ -n "$missing" ]; then
  echo "Taking the missing pictures from a UI test"
  echo "$missing" > "$PWD/shot-list.txt"
  tmo 900 env TEST_RUNNER_SHOT_LIST="$PWD/shot-list.txt" TEST_RUNNER_SCREENSHOT_DIR="$OUT" \
    xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme SpeedWatch \
    -destination "id=$UDID" -derivedDataPath build -parallel-testing-enabled NO \
    -only-testing:SpeedWatchUITests/AppStoreShotsUITests >> shots.log 2>&1
  grep -E "SHOT |Test Case .*(passed|failed|skipped)|error:" shots.log | sort -u | tail -20
fi

ls -la "$OUT"
status=0
while IFS= read -r l; do
  [ -s "$OUT/${l%%|*}.png" ] || { echo "::error title=Screenshots::No picture for ${l%%|*}"; status=1; }
done <<< "$SHOTS"
(cd "$OUT" && zip -q ../curvecrew-screenshots.zip ./*.png) || status=1
exit $status
