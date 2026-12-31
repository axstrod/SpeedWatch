#!/bin/bash
# FasTrak tolls layer. PART=tests runs all unit tests; PART=shots switches the layer on
# in the simulator, opens details and takes pictures. Whole log: tolls.log.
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
  -destination "id=$UDID" -derivedDataPath build > tolls.log 2>&1 || {
    grep -E "error:" tolls.log | sort -u | head -20 | sed 's/^/::error title=Compile::/'; tail -20 tolls.log; exit 1; }
grep -E "(TollLayer|MapScreen)\.swift.*warning:" tolls.log | sort -u
xcrun simctl bootstatus "$UDID" -b >/dev/null
run() { xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" \
  -derivedDataPath build -parallel-testing-enabled NO -test-timeouts-enabled YES "$@"; }
status=0
if [ "${PART:-tests}" = tests ]; then
  run -only-testing:SpeedWatchTests -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 >> tolls.log 2>&1 || status=$?
  grep -E "error:|Test Case .*failed|Test Case .*TollTests.*passed|Executed [0-9]+ test|TEST .*(SUCCEEDED|FAILED)" tolls.log | sort -u | head -60
  grep -E "error:" tolls.log | sort -u | head -15 | cut -c1-900 | sed 's/^/::error title=Test::/'
  exit $status
fi
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
xcrun simctl privacy "$UDID" grant location com.axstrod.SpeedWatch || true
xcrun simctl location "$UDID" set 37.3382,-121.8863 || true
mkdir -p uishots
TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" run -only-testing:SpeedWatchUITests/TollUITests \
  -default-test-execution-time-allowance 600 -maximum-test-execution-time-allowance 600 > ui.log 2>&1 || status=$?
grep -E "error:|Test Case .*(passed|failed)|Executed [0-9]+ test" ui.log | sort -u | cut -c1-500 | head -30
for f in uishots/*.png; do
  [ -f "$f" ] || continue
  n=$(basename "$f" .png)
  sips -s format jpeg -s formatOptions 60 -Z 1100 "$f" --out "$n.jpg" >/dev/null
  echo "SCREENSHOT $n"; base64 -i "$n.jpg" | fold -w 4000; echo "SCREENSHOT END"
done
exit $status
