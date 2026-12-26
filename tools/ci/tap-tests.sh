#!/bin/bash
# Taps places and camera pins on the Drive map, and "Drive saved" notifications,
# in the newest iPhone simulator.
# Used by GitHub Actions and Codemagic. Screenshots go to uishots/, the whole
# log to taps.log. Reuses the build folder if there is one.
set -uo pipefail
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
print(next(dev["udid"] for k in reversed(ios) for dev in d[k] if dev["name"].startswith("iPhone")))
')
echo "Simulator $UDID"
xcrun simctl boot "$UDID" 2>/dev/null || true      # boots while the app builds
xcodebuild build-for-testing -project SpeedWatch.xcodeproj -scheme SpeedWatch \
  -destination "id=$UDID" -derivedDataPath build > taps.log 2>&1 || {
    grep -E "error:" taps.log | sort -u | head -15 | sed 's/^/::error title=Compile::/'; exit 1; }
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
# Granted up front so the permission prompt doesn't cover the map.
xcrun simctl privacy "$UDID" grant location com.axstrod.SpeedWatch || true
xcrun simctl location "$UDID" set 37.3382,-121.8863 || true
mkdir -p uishots
status=0
TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" xcodebuild test-without-building \
  -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" -derivedDataPath build \
  -parallel-testing-enabled NO -only-testing:SpeedWatchUITests/PlaceTapUITests \
  -only-testing:SpeedWatchUITests/DriveSummaryUITests \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 300 -maximum-test-execution-time-allowance 300 \
  >> taps.log 2>&1 || status=$?
grep -E "Test Case .*(passed|failed)|Executed [0-9]+ test" taps.log | sort -u
grep -E "error:" taps.log | sort -u | head -8 | sed 's/^/::error title=Taps::/'
exit $status
