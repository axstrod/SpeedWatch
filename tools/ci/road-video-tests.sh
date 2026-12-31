#!/bin/bash
# "Add your own preview video": unit tests, then the whole flow in the newest
# iPhone simulator. PART=unit or PART=ui. Whole log: video.log, pictures: uishots/.
set -uo pipefail
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
print(next(dev["udid"] for k in reversed(ios) for dev in d[k] if dev["name"].startswith("iPhone")))
')
echo "Simulator $UDID"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcodebuild build-for-testing -project SpeedWatch.xcodeproj -scheme SpeedWatch \
  -destination "id=$UDID" -derivedDataPath build > video.log 2>&1 || {
    grep -E "error:" video.log | sort -u | head -20 | sed 's/^/::error title=Compile::/'; tail -5 video.log; exit 1; }
grep -E "RoadVideo[A-Za-z]*\.swift.*warning:" video.log | sort -u
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
xcrun simctl privacy "$UDID" grant location-always com.axstrod.SpeedWatch || true
xcrun simctl location "$UDID" set 37.3352,-121.8890 || true
xcrun simctl addmedia "$UDID" SpeedWatchTests/road-clip-1080.mp4
mkdir -p uishots
only=(-only-testing:SpeedWatchTests)
[ "${PART:-unit}" = ui ] && only=(-only-testing:SpeedWatchUITests/RoadVideoUITests)
status=0
TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme SpeedWatch \
  -destination "id=$UDID" -derivedDataPath build -parallel-testing-enabled NO "${only[@]}" \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 800 -maximum-test-execution-time-allowance 900 \
  >> video.log 2>&1 || status=$?
grep -E "Test Case .*failed|Test Case .*RoadVideo.*passed|Executed [0-9]+ test|ROADVIDEO" video.log | sort -u | head -60
grep -E "error:" video.log | sort -u | head -15 | cut -c1-900 | sed 's/^/::error title=Test::/'
for f in uishots/*.png; do
  [ -f "$f" ] || continue
  n=$(basename "$f" .png)
  sips -s format jpeg -s formatOptions 70 -Z 1400 "$f" --out "uishots/$n.jpg" >/dev/null
  echo "SCREENSHOT $n"; base64 -i "uishots/$n.jpg" | fold -w 4000; echo "SCREENSHOT END"
done
exit $status
